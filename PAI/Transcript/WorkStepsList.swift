import PAIKit
import SwiftUI
import UIKit

/// The steps of a run of work as a list of their own: the rows the full view draws for that stretch,
/// drawn by the same cards.
///
/// It keeps to its end while it is followed, and otherwise to the row at its top, whatever grows. Only the
/// reader lets go of the end, by scrolling or by opening a row, and only the reader takes it again. The
/// session's list behind it is never touched from here.
final class WorkStepsController: TranscriptListController {

    /// This close to an edge of what is laid out, more rows join it.
    private static let nearEdge: CGFloat = 1500
    /// Pulled down further than this past its start, the list hands the pull on.
    private static let pullLimit: CGFloat = 60

    private let state: WorkStepsState
    /// The list was pulled down past its start and let go.
    var onPulledDown: (() -> Void)?

    private(set) var shown: WorkStepsState.Steps?
    private var ids: [Int] = []
    private var stretch = RowStretch.atStart(of: [])
    private var hasLanded = false
    private var isFitting = false
    private var askedTarget: Int?
    private var askedEnd = 0
    private var lastHeight: CGFloat = 0
    private var pullsFromStart = false
    /// What a search or a link brought into view, held there while the list changes its height (the
    /// keyboard comes with a search) until the reader moves it.
    private(set) var held: WorkStepsState.Target?

    #if DEBUG
        static weak var current: WorkStepsController?
    #endif

    init(
        sessionID: String, store: TranscriptStore, apiClient: PaiApiClient, searchState: TranscriptSearchState,
        state: WorkStepsState
    ) {
        self.state = state
        askedEnd = state.endAsked
        super.init(sessionID: sessionID, store: store, apiClient: apiClient, searchState: searchState)
        edgeFollow = EdgeFollowLatch(isPinned: state.isFollowing)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        #if DEBUG
            Self.current = self
        #endif
        view.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.accessibilityIdentifier = "work-steps-list"
        layout.topInset = 6
        // The last row stays clear of the button that leads to the newest step.
        layout.bottomInset = 52
        observeSearch()
        state.stepInView = { [weak self] in self?.stepInView }
    }

    // MARK: - What is shown

    /// Takes in what the steps hold now, where they are to go and whether they are to go to their end.
    func update(_ steps: WorkStepsState.Steps, target: (target: WorkStepsState.Target, asked: Int)?, endAsked: Int) {
        let isAnother = shown?.visit != steps.visit
        shown = steps
        ids = steps.content.entries.map(\.id)
        let isNewTarget = target != nil && target?.asked != askedTarget
        askedTarget = target?.asked
        let goesToEnd = endAsked != askedEnd
        askedEnd = endAsked
        if isAnother {
            revealed = []
            hasLanded = false
            edgeFollow = EdgeFollowLatch(isPinned: state.isFollowing)
            clearDeepLinkHighlight()
        }
        if let target, isAnother || isNewTarget { return land(at: .target(target.target)) }
        if isAnother { return land(at: firstPlace) }
        if goesToEnd { return land(at: .end) }
        remeasure()
    }

    private enum Landing {
        case start
        case end
        case place(TranscriptRowPosition)
        case target(WorkStepsState.Target)
    }

    /// Where these steps are begun: where the reader left them, otherwise at their end where they are
    /// followed and at their start where they are read.
    private var firstPlace: Landing {
        if let left = state.place, left.visit == shown?.visit {
            switch left.place {
            case .end: return .end
            case .at(let position): return .place(position)
            }
        }
        return state.isFollowing ? .end : .start
    }

    /// The list laid out anew around a place of it. Every height is known before the frame, so one write
    /// puts it there and nothing has to settle.
    private func land(at landing: Landing) {
        switch landing {
        case .start: stretch = .atStart(of: ids)
        case .end: stretch = .atEnd(of: ids)
        case .place(let position): stretch = stretch.showing(abs(position.messageId), of: ids)
        case .target(let target):
            stretch = stretch.showing(target.messageId, of: ids)
            if let hit = target.hit { revealed.insert(RevealKey(messageId: hit.messageId, cardIndex: hit.cardIndex)) }
        }
        pendingLanding = landing
        guard measurementWidth() > 0, !isApplyingRows else { return }
        pendingLanding = nil

        isApplyingRows = true
        layout.pendingAnchor = nil
        UIView.performWithoutAnimation {
            commitRows(measuredRows())
            collectionView.reloadData()
            collectionView.layoutIfNeeded()
        }
        isApplyingRows = false

        held = nil
        switch landing {
        case .start:
            follow(false)
            scrollTo(0)
        case .end:
            follow(true)
            scrollToEnd()
        case .place(let position):
            follow(false)
            if let top = layout.offsetTop(forRowId: position.messageId) { scrollTo(top - CGFloat(position.offset)) }
        case .target(let target):
            follow(false)
            held = target
            scroll(to: target)
            if target.isLink { beginDeepLinkHighlight(for: target.messageId) }
        }
        hasLanded = true
        notePlace()
        fit()
    }

    /// A landing asked for before there was a width to lay it out at.
    private var pendingLanding: Landing?

    override func widthChanged() {
        if let landing = pendingLanding { land(at: landing) } else { remeasure(atNewWidth: true) }
    }

    /// As the conversation lands on a hit: a third of the way down.
    private func scroll(to target: WorkStepsState.Target) {
        guard let offset = offset(of: target) else { return }
        scrollTo(offset - collectionView.bounds.height * 0.3)
    }

    /// Where in the list the target is: the words found, or the top of the row.
    func offset(of target: WorkStepsState.Target) -> CGFloat? {
        guard let row = rows.first(where: { $0.id == target.messageId }), let top = layout.offsetTop(forRowId: row.id)
        else { return nil }
        var offset = top
        if let hit = target.hit, let message = row.message {
            offset += CGFloat(self.offset(of: hit, in: message, row: row))
        }
        return offset
    }

    /// The end is followed, or no longer: here and for whoever shows it.
    private func follow(_ isFollowing: Bool) {
        // Steps that take in nothing more have no live edge.
        edgeFollow = EdgeFollowLatch(isPinned: isFollowing && shown?.isOnward == true)
        state.follow(edgeFollow.isPinned)
    }

    private func scrollToEnd() { scrollTo(maxContentOffsetY()) }

    /// The end with the room under it, where the reader's own scrolling comes to rest too.
    override func scrollToBottom(animated: Bool) {
        readerMotion.appScrolled()
        collectionView.setContentOffset(CGPoint(x: 0, y: maxContentOffsetY()), animated: animated)
    }

    // MARK: - Measuring

    private func measuredRows() -> [TranscriptRow] {
        guard let shown else { return [] }
        let entries = shown.content.entries
        let extent = stretch.extent(in: ids)
        let calendar = Calendar.current
        let environment = currentEnvironment()
        let metrics = Self.layoutMetrics(for: environment)
        var measured: [TranscriptRow] = []
        measured.reserveCapacity(extent.count + 1)
        // The entry above the stretch counts too, or a time would come and go as rows join.
        var previousDate = entries[..<extent.lowerBound].last { $0.message.timestamp != nil }.flatMap {
            rowMemo.date(of: $0.message)
        }
        func add(_ id: Int, _ content: TranscriptRow.Content, separator: String?) {
            let row = TranscriptRow(id: id, content: content, height: 0, timeSeparator: separator, openItems: [:])
            let cards = measuredCards(for: row)
            guard
                let height = TranscriptRowLayout.height(of: cards, hasTimeSeparator: separator != nil, metrics: metrics)
            else { return }
            measured.append(
                TranscriptRow(id: id, content: content, height: height, timeSeparator: separator, openItems: [:]))
        }
        for entry in entries[extent] {
            let date = rowMemo.date(of: entry.message)
            let separator = Self.timeSeparatorText(date: date, previousDate: previousDate, calendar: calendar)
            switch entry {
            case .step(let message): add(entry.rowId, .message(message), separator: separator)
            case .wrote(let message): add(entry.rowId, .wrote(message), separator: separator)
            }
            if date != nil { previousDate = date }
        }
        if extent.upperBound == entries.count, let ending = shown.ending,
            let last = shown.content.length ?? entries.last?.message
        {
            // The turn's length is a message of its own, which a link or a search can lead to.
            add(shown.content.length?.id ?? 0, .ending(last, ending), separator: nil)
        }
        if rowMemo.count > extent.count + 400 { rowMemo.retain(only: Set(ids[extent])) }
        return measured
    }

    override func measuredCards(for row: TranscriptRow) -> [MeasuredCard] {
        let plan: (message: Message, card: (Bool) -> TranscriptCardPlan)
        switch row.content {
        case .message, .work: return super.measuredCards(for: row)
        case .wrote(let message): plan = (message, { TranscriptRowPlan.wroteCard(for: message, isRevealed: $0) })
        case .ending(let message, let words): plan = (message, { _ in TranscriptRowPlan.endingCard(words) })
        }
        let width = measurementWidth()
        guard width > 0 else { return [] }
        let environment = currentEnvironment()
        let isRevealed = revealed.contains(RevealKey(messageId: row.id, cardIndex: 0))
        func measure() -> [MeasuredCard] {
            TranscriptRowLayout.measure(
                [plan.card(isRevealed)], width: width, environment: environment, measurer: measurer, cache: cache,
                metrics: Self.layoutMetrics(for: environment), hasTimeSeparator: row.timeSeparator != nil)
        }
        guard case .wrote = row.content else { return measure() }
        return rowMemo.cards(
            for: plan.message,
            inputs: TranscriptRowMemo.Inputs(
                width: width, environment: environment, revealedCards: isRevealed ? [0] : [],
                hasTimeSeparator: row.timeSeparator != nil),
            measure: measure)
    }

    override func content(of row: TranscriptRow) -> TranscriptRowContent? {
        let message: Message
        switch row.content {
        case .message, .work: return super.content(of: row)
        case .wrote(let said), .ending(let said, _): message = said
        }
        return TranscriptRowContent(
            message: message, cards: measuredCards(for: row), metrics: Self.layoutMetrics(for: currentEnvironment()),
            sessionID: sessionID, apiClient: apiClient,
            onToggleReveal: { [weak self] index in self?.toggleReveal(messageId: row.id, cardIndex: index) },
            timeSeparator: row.timeSeparator, isRinged: isRinged(row.id))
    }

    /// A row opened or closed by hand is being read: nothing may carry it away.
    override func toggleReveal(messageId: Int, cardIndex: Int) {
        held = nil
        follow(false)
        super.toggleReveal(messageId: messageId, cardIndex: cardIndex)
    }

    // MARK: - Applying

    override var holdsAnchorThroughReload: Bool { true }

    override func remeasure() { remeasure(atNewWidth: false) }

    private func remeasure(atNewWidth isNewWidth: Bool) {
        guard shown != nil, measurementWidth() > 0, hasLanded else { return }
        guard !isApplyingRows else {
            hasPendingRecompute = true
            Task { [weak self] in
                guard let self, self.hasPendingRecompute else { return }
                self.hasPendingRecompute = false
                self.remeasure(atNewWidth: isNewWidth)
            }
            return
        }
        if edgeFollow.isPinned { stretch = stretch.reachingEnd(of: ids) }
        let newRows = measuredRows()
        guard newRows != rows || isDrawnWithAnother else { return fit() }
        isApplyingRows = true
        defer { isApplyingRows = false }
        if edgeFollow.isPinned {
            let goesOnHere = rows.last.map { last in newRows.contains { $0.id == last.id } } ?? false
            guard goesOnHere else {
                // The next turn's steps in place of these.
                applyDelta(newRows) { [weak self] in self?.scrollToEnd() }
                return
            }
            applyDelta(newRows) { [weak self] in
                guard let self, self.edgeFollow.isPinned else { return }
                self.scrollToBottom(animated: true)
                self.fit()
            }
        } else if isNewWidth {
            applyAtNewWidth(newRows)
            if let held { scroll(to: held) }
            notePlace()
            fit()
        } else {
            let staying = firstVisibleRowId(among: Set(newRows.map(\.id)))
            let anchor = staying.flatMap { id in layout.offsetTop(forRowId: id).map { (id: id, offsetTop: $0) } }
            apply(newRows, holding: anchor) { [weak self] in self?.fit() }
        }
    }

    /// Has more rows laid out where the reader nears an edge of the ones there are.
    ///
    /// On the next turn of the run loop: this is asked from inside a scroll, where the list cannot be
    /// changed.
    private func fit() {
        guard hasLanded, !isFitting, fittedStretch != stretch else { return }
        isFitting = true
        Task { [weak self] in
            guard let self else { return }
            self.isFitting = false
            let fitted = self.fittedStretch
            guard fitted != self.stretch, !self.isApplyingRows else { return }
            let isCut = fitted.extent(in: self.ids).lowerBound > self.stretch.extent(in: self.ids).lowerBound
            self.stretch = fitted
            guard isCut else { return self.remeasure() }
            self.isApplyingRows = true
            self.applyTrimmedHead(self.measuredRows())
            self.isApplyingRows = false
            self.notePlace()
        }
    }

    private var fittedStretch: RowStretch {
        let offset = collectionView.contentOffset.y
        return stretch.fitted(
            to: ids, nearTop: offset < Self.nearEdge, nearBottom: maxContentOffsetY() - offset < Self.nearEdge,
            isFollowing: edgeFollow.isPinned)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The panel is pulled taller, the keyboard comes: the end stays the end.
        guard view.bounds.height != lastHeight else { return }
        lastHeight = view.bounds.height
        if hasLanded, edgeFollow.isPinned { scrollToEnd() }
        if hasLanded, let held { scroll(to: held) }
        fit()
    }

    // MARK: - The reader

    private func notePlace() {
        guard hasLanded, let visit = shown?.visit else { return }
        if edgeFollow.isPinned {
            state.place = (visit, .end)
        } else if let top = topVisibleRowId(), let offset = layout.offsetTop(forRowId: top) {
            state.place = (
                visit,
                .at(TranscriptRowPosition(messageId: top, offset: Double(offset - collectionView.contentOffset.y)))
            )
        }
    }

    override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        noteStanding()
        guard hasLanded, !isApplyingRows else { return }
        let reachesEnd = stretch.extent(in: ids).upperBound == ids.count
        edgeFollow.recordDistanceFromBottom(
            Double(maxContentOffsetY() - scrollView.contentOffset.y),
            hasNewer: shown?.isOnward != true || !reachesEnd, byReader: readerMotion.isReaderDriven)
        state.follow(edgeFollow.isPinned)
        notePlace()
        fit()
    }

    override func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        super.scrollViewWillBeginDragging(scrollView)
        held = nil
        pullsFromStart = scrollView.contentOffset.y <= 1
        state.follow(false)
    }

    override func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        super.scrollViewDidEndDragging(scrollView, willDecelerate: decelerate)
        if pullsFromStart, scrollView.contentOffset.y < -Self.pullLimit { onPulledDown?() }
    }

    override func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        held = nil
        state.follow(false)
        // The first step may not be among those laid out.
        if hasLanded, stretch.extent(in: ids).lowerBound > 0 {
            land(at: .start)
            return false
        }
        return super.scrollViewShouldScrollToTop(scrollView)
    }

    /// Where a step stands on the screen, for the full view to show it there: the one at the top, or the
    /// newest while the end is followed. Below the top of the window.
    private var stepInView: TranscriptRowPosition? {
        let id = edgeFollow.isPinned ? rows.last { $0.message != nil }?.id : topVisibleRowId()
        guard let id, let top = layout.offsetTop(forRowId: id) else { return nil }
        let entry = shown?.content.entries.first { $0.rowId == id }?.id ?? shown?.content.entries.last?.id
        let y = view.convert(CGPoint(x: 0, y: top - collectionView.contentOffset.y), to: nil).y
        return entry.map { TranscriptRowPosition(messageId: $0, offset: Double(y)) }
    }

    /// The words found, and which of them is stood on, are painted as they change.
    private func observeSearch() {
        withObservationTracking {
            _ = searchState.matchedIds
            _ = searchState.currentMessageId
            _ = searchState.inner?.ordinal
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.reconfigureVisibleCells()
                self?.observeSearch()
            }
        }
    }
}

/// ``WorkStepsController`` in the session's screen.
struct WorkStepsList: UIViewControllerRepresentable {
    let sessionID: String
    let state: WorkStepsState
    let steps: WorkStepsState.Steps
    let target: (target: WorkStepsState.Target, asked: Int)?
    let endAsked: Int
    let store: TranscriptStore
    let apiClient: PaiApiClient
    let searchState: TranscriptSearchState
    let onPulledDown: () -> Void

    func makeUIViewController(context: Context) -> WorkStepsController {
        let controller = WorkStepsController(
            sessionID: sessionID, store: store, apiClient: apiClient, searchState: searchState, state: state)
        update(controller)
        return controller
    }

    func updateUIViewController(_ controller: WorkStepsController, context: Context) {
        // Changes what this screen is drawn from, so not while it is being drawn.
        Task { update(controller) }
    }

    private func update(_ controller: WorkStepsController) {
        controller.onPulledDown = onPulledDown
        // As they are by now: this can have waited behind another change.
        guard let steps = state.steps else { return }
        controller.update(steps, target: state.target, endAsked: state.endAsked)
    }
}
