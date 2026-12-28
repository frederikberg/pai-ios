import PAIKit
import SwiftUI
import UIKit

/// One measured row, ready to hand to ``TranscriptLayout``.
struct TranscriptRow: Equatable {
    enum Content: Equatable {
        case message(Message)
        /// The work between two messages as one line, in the conversation view (``Conversation``).
        case work([Message], WorkLineState)
        /// What was written between two steps, and how the turn ended: only in a list of steps.
        case wrote(Message)
        case ending(Message, String)
    }

    let id: Int
    let content: Content
    let height: Double
    /// The time drawn above this row, or `nil` for the rows between. Decided once, when the window
    /// is measured, and read by both the height and the cell — a row that reserves a separator and
    /// then draws none is a gap, and the reverse is an overlap.
    let timeSeparator: String?
    /// What the open items this row draws show, by place, decided with its height and read by its
    /// cell. Part of the row's identity, so a pick that changes a card without changing its height
    /// still redraws the cell.
    let openItems: [OpenItemPlace: InlineItemDisplay]

    /// The message this row draws as itself; `nil` for a row that draws something else.
    var message: Message? {
        if case .message(let message) = content { message } else { nil }
    }
}

/// A list of transcript rows on ``TranscriptLayout``: the measuring, drawing, anchoring and scrolling
/// that every such list shares. What the rows are and when they change is a subclass's:
/// ``TranscriptCollectionViewController`` shows a session, ``WorkStepsController`` the steps of a run.
///
/// Row heights are computed synchronously on the main actor, using the real ``TextKitBlockMeasurer``
/// and a ``BlockHeightCache`` owned by this controller. A ``TranscriptRowMemo`` keeps each row's
/// measurement across passes, so a pass measures only the rows that are new or whose inputs changed.
class TranscriptListController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate,
    UIGestureRecognizerDelegate
{

    static let cellReuseIdentifier = "TranscriptRow"

    let sessionID: String
    let store: TranscriptStore
    let apiClient: PaiApiClient
    /// Shared with ``TranscriptSearchBar`` — a sibling view under the same `SessionDetailView`,
    /// not a parent or child of this one, so the shared `@Observable` instance is the only channel
    /// between them. Nothing here mutates it except ``searchState/isLoadingFullHistory``; every
    /// other field is the search bar's own, and this controller only ever reacts to it.
    let searchState: TranscriptSearchState

    let measurer = TextKitBlockMeasurer()
    let cache = BlockHeightCache()
    /// What lets a pass over the window measure only what changed — see ``TranscriptRowMemo``.
    let rowMemo = TranscriptRowMemo()
    let layout = TranscriptLayout()
    lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)

    var rows: [TranscriptRow] = []

    /// What cells are drawn with beside the row itself. Another one of these draws every cell again.
    struct DrawnWith: Equatable {
        let width: Double
        let environment: MeasurementEnvironment
        let revealed: Set<RevealKey>
    }
    /// What the rows as they are now were applied with.
    private var drawnWith: DrawnWith?
    /// Whether the rows are to be drawn again even where they stayed the same.
    var isDrawnWithAnother: Bool { drawnWith != currentlyDrawnWith }
    private var currentlyDrawnWith: DrawnWith {
        DrawnWith(width: measurementWidth(), environment: currentEnvironment(), revealed: revealed)
    }
    /// How many rows beyond the screen the list may keep cells ready for.
    private static let rowsKeptReady = 60

    /// One card the reader has opened, identified the same way a search hit identifies itself.
    struct RevealKey: Hashable {
        let messageId: Int
        let cardIndex: Int
    }

    /// Which cards the reader has opened. Session-scoped and deliberately not persisted: the
    /// bounded preview is the design, and a row left open is a reader's momentary choice, not a
    /// setting.
    var revealed: Set<RevealKey> = []

    var edgeFollow = EdgeFollowLatch()
    /// What lets `edgeFollow` tell the reader returning to the end from one of this controller's
    /// own scrolls passing through it — see `TranscriptReaderMotion`'s doc comment. Every
    /// programmatic write below calls `appScrolled()` before moving the viewport.
    var readerMotion = TranscriptReaderMotion()
    var lastMeasuredWidth: Double = -1
    /// Where the list stood when it last had its size. A list that gets another one can be moved by that
    /// itself, to what its rows, still of the old width, allow there, before anything here is asked.
    private var settled = Standstill()
    private struct Standstill {
        var size: CGSize = .zero
        var top: CGFloat = 0
        var distanceToEnd: CGFloat = 0
    }
    private var widthPlace = TranscriptWidthPlace()
    /// Set for the duration of `apply(_:intent:)`'s synchronous work — `apply()` forces a layout
    /// pass with `reloadData()`/`layoutIfNeeded()`, and UIKit can call back into
    /// `viewDidLayoutSubviews()` from inside that call, most reliably seen mid
    /// `_UINavigationParallaxTransition`, where the view's own bounds are still animating frame to
    /// frame. Recursing into a second `apply()` before the first one returns is how two calls end
    /// up disagreeing about `rows`/UIKit's own item count at once — see `recomputeRows(applying:)`.
    var isApplyingRows = false
    /// Set when a layout pass arrives while `isApplyingRows` is already true. The recompute it
    /// asked for is not dropped, only deferred to the next run-loop turn — by then
    /// `isApplyingRows` has settled back to `false`, so it is safe to apply for real. Coalesces
    /// naturally: several skipped passes in a row leave only the first deferred call still
    /// finding the flag set, and every recompute reads live state regardless of which one runs.
    var hasPendingRecompute = false

    /// The row currently wearing the deep-link ring, if any — see `beginDeepLinkHighlight(for:)`.
    var highlightedMessageId: Int?
    /// Clears `highlightedMessageId` after its window — cancelled and restarted, never left to
    /// race a second jump.
    var highlightClearTask: Task<Void, Never>?
    #if DEBUG
        /// The last message a deep link landed on, kept after the ring fades — read only by the
        /// debug bridge, so a check can confirm a landing without racing the fade.
        var lastDeepLinkLandingId: Int?
        /// The row each cell was last drawn from, and what the passes over the rows cost.
        var drawnRows: [ObjectIdentifier: TranscriptRow] = [:]
        var passCost = PassCost()
    #endif

    init(sessionID: String, store: TranscriptStore, apiClient: PaiApiClient, searchState: TranscriptSearchState) {
        self.sessionID = sessionID
        self.store = store
        self.apiClient = apiClient
        self.searchState = searchState
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { highlightClearTask?.cancel() }

    // MARK: - What a subclass decides

    /// Measures every row again and applies the result with the row at the top of the screen staying
    /// where it is.
    func remeasure() { preconditionFailure("a list measures its own rows") }

    /// The list has a width to lay rows out at, for the first time or another one than before.
    func widthChanged() { remeasure() }

    /// The list became taller or shorter: the keyboard, a composer that grows.
    func heightChanged() {}

    /// Whether a list that is replaced outright still holds the row an update was anchored on.
    var holdsAnchorThroughReload: Bool { false }

    /// What the row draws; `nil` for one that is not made of cards.
    func content(of row: TranscriptRow) -> TranscriptRowContent? {
        guard let message = row.message else { return nil }
        let messageId = row.id
        let highlights = searchHighlights(in: message)
        return TranscriptRowContent(
            message: message,
            cards: measuredCards(for: row),
            metrics: Self.layoutMetrics(for: currentEnvironment()),
            sessionID: sessionID,
            apiClient: apiClient,
            onToggleReveal: { [weak self] index in
                self?.toggleReveal(messageId: messageId, cardIndex: index)
            },
            timeSeparator: row.timeSeparator,
            highlights: highlights,
            currentHit: currentSearchHit(forMessageId: messageId, among: highlights),
            // The web rings a deep-link target and the current search hit identically —
            // "the two should not [visually] differ" (`MessageBubble.tsx`'s own comment) —
            // and a kind search has no needle at all to paint via `highlights`, so this is
            // the only ring a kind landing ever gets.
            isRinged: isRinged(messageId)
        )
    }

    /// The line of work a row draws; `nil` for any other row.
    func workLine(_ row: TranscriptRow) -> WorkLineView? { nil }

    /// Whether the row is the one a link or a search stands on.
    func isRinged(_ rowId: Int) -> Bool {
        [highlightedMessageId, searchState.currentMessageId].contains(rowId)
    }

    // MARK: - The view

    override func viewDidLoad() {
        super.viewDidLoad()
        // Every other screen now paints its own ground explicitly (`paiScreenBackground()`) —
        // this one relied on UIKit's own default (`.systemBackground`), which does not track the
        // app's screenBackground token and reads wrong the same way an unset screen did before
        // that modifier existed.
        view.backgroundColor = UIColor(PaiPalette.Semantic.screenBackground)
        collectionView.frame = view.bounds
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(UICollectionViewCell.self, forCellWithReuseIdentifier: Self.cellReuseIdentifier)
        // The composer's `UITextView` has no focus binding and Return is always a newline
        // (`ComposerTextEditor`'s own doc comment), so without this the keyboard has no route
        // down at all once it is up. `.interactive` — a drag on the transcript itself dismisses
        // it, tracking the gesture the way Messages.app does — rather than `.onDrag`, which only
        // commits at the end of the gesture and reads as unresponsive mid-drag.
        collectionView.keyboardDismissMode = .interactive
        // A drag dismisses; so does a tap on the conversation. `.interactive` alone requires
        // knowing to drag downward *through* the keyboard, while tapping an empty patch of
        // transcript is the gesture every other messaging app on this phone answers — and a
        // reader who tries it and gets nothing concludes the keyboard cannot be dismissed at all.
        // `cancelsTouchesInView = false` keeps this purely additive: a tap that lands on a card
        // still reaches the card, because this only ever ends editing and never consumes a touch.
        let dismissTap = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboardOnTap))
        dismissTap.cancelsTouchesInView = false
        dismissTap.delegate = self
        collectionView.addGestureRecognizer(dismissTap)
        view.addSubview(collectionView)
    }

    /// The dismiss tap must never be the reason a card's own tap is missed. UIKit resolves two
    /// recognizers competing for the same touch by letting only one win unless asked otherwise,
    /// and which one wins is not something to leave to chance in a list whose rows are tappable.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        true
    }

    @objc private func dismissKeyboardOnTap() {
        // The window rather than this view: the first responder is the composer's text view,
        // which is a sibling of this controller's view, not a descendant of it.
        view.window?.endEditing(true)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = measurementWidth()
        if width > 0, width != lastMeasuredWidth {
            lastMeasuredWidth = width
            widthChanged()
        }
        guard !isApplyingRows else {
            // Called from inside of an update: asked again once that is through.
            Task { [weak self] in self?.view.setNeedsLayout() }
            return
        }
        if collectionView.bounds.height != settled.size.height {
            if let id = widthPlace.heldRow, let row = rows.first(where: { $0.id == id }), let stood = asItStood(row),
                let now = placeOnScreen(ofRow: id)
            {
                widthPlace.move(from: stood.offset, to: now.offset)
            }
            heightChanged()
        }
        noteSize()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard traitCollection.preferredContentSizeCategory != previousTraitCollection?.preferredContentSizeCategory
        else {
            return
        }
        cache.invalidateAll()
        rowMemo.removeAll()
        remeasure()
    }

    // MARK: - The ring of a link

    /// Rings `messageId`'s card for a few seconds, or until the reader makes a deliberate gesture
    /// — `scrollViewWillBeginDragging` clears it early, matching the design's "fading out after
    /// ~4s or on the first deliberate gesture".
    func beginDeepLinkHighlight(for messageId: Int) {
        #if DEBUG
            lastDeepLinkLandingId = messageId
        #endif
        highlightedMessageId = messageId
        reconfigureVisibleCells()
        highlightClearTask?.cancel()
        highlightClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, !Task.isCancelled else { return }
            self.clearDeepLinkHighlight()
        }
    }

    func clearDeepLinkHighlight() {
        guard highlightedMessageId != nil else { return }
        highlightClearTask?.cancel()
        highlightClearTask = nil
        highlightedMessageId = nil
        reconfigureVisibleCells()
    }

    /// Forces every cell to redraw with whatever it should show right now — search
    /// highlighting turning on or off, or the deep-link ring beginning or fading. Shared by both
    /// rather than each keeping its own copy, since a cell's `UIHostingConfiguration` closure
    /// (`cellForItemAt`) already reads every one of these flags fresh on every call.
    func reconfigureVisibleCells() {
        let cells = existingCells()
        if !cells.isEmpty { collectionView.reconfigureItems(at: cells) }
    }

    /// The cells on screen and those kept ready around it: made ahead of a scroll, or scrolled off and
    /// brought back without being asked for again.
    private func existingCells() -> [IndexPath] {
        let visible = collectionView.indexPathsForVisibleItems.map(\.item)
        guard let first = visible.min(), let last = visible.max() else { return [] }
        let from = max(0, first - Self.rowsKeptReady)
        let to = min(rows.count, last + 1 + Self.rowsKeptReady)
        guard from < to else { return [] }
        return (from..<to).map { IndexPath(item: $0, section: 0) }
            .filter { collectionView.cellForItem(at: $0) != nil }
    }

    /// The cells that show something else than their row says now. `before` finds the row a cell was drawn
    /// from, or `nil` for a row that is new and whose cell was just made.
    private func outdatedCells(isRedrawn: Bool, before: (Int) -> TranscriptRow?) -> [IndexPath] {
        let outdated = existingCells().filter { path in
            guard let drawn = before(path.item) else { return false }
            return isRedrawn || drawn != rows[path.item]
        }
        #if DEBUG
            passCost.redrawn += outdated.count
            passCost.redrawnAsTheyWere += outdated.count { before($0.item) == rows[$0.item] }
        #endif
        return outdated
    }

    /// Draws the cells whose rows changed under an update that moved, added or removed others: the update
    /// itself asks only for the new ones. Straight into the cells, as an update of its own would run into
    /// the animation of the one before.
    private func drawOutdatedCells(isRedrawn: Bool, before: (Int) -> TranscriptRow?) {
        for path in outdatedCells(isRedrawn: isRedrawn, before: before) {
            guard let cell = collectionView.cellForItem(at: path) else { continue }
            draw(rows[path.item], in: cell)
        }
    }

    // MARK: - Row measurement

    /// Every card starts bounded. There is no preference behind this and no per-kind default —
    /// one automatic presentation, and a reveal that lasts only as long as the reader keeps the
    /// session open.
    func revealResolver(forMessageId messageId: Int) -> (Int) -> Bool {
        { [weak self] cardIndex in
            self?.revealed.contains(RevealKey(messageId: messageId, cardIndex: cardIndex)) ?? false
        }
    }

    func toggleReveal(messageId: Int, cardIndex: Int) {
        let key = RevealKey(messageId: messageId, cardIndex: cardIndex)
        if revealed.contains(key) {
            revealed.remove(key)
        } else {
            revealed.insert(key)
        }
        // Opening or closing a row is a height change, possibly above the reader — the same
        // anchoring path every other height change goes through.
        remeasure()
    }

    /// Which cards the reader has opened, per message — built once per pass rather than asked of
    /// `revealed` once per row.
    func revealedCardsByMessage() -> [Int: Set<Int>] {
        var byMessage: [Int: Set<Int>] = [:]
        for key in revealed { byMessage[key.messageId, default: []].insert(key.cardIndex) }
        return byMessage
    }

    /// One row's cards through ``rowMemo`` — the single path both a pass over the window and a
    /// cell drawing one row measure by, so the two cannot disagree about a height.
    func memoisedCards(
        for message: Message, width: Double, environment: MeasurementEnvironment, metrics: MessageLayoutMetrics,
        revealedCards: Set<Int>, hasTimeSeparator: Bool, openItems: [OpenItemPlace: InlineItemDisplay]
    ) -> [MeasuredCard] {
        let inputs = TranscriptRowMemo.Inputs(
            width: width, environment: environment, revealedCards: revealedCards, hasTimeSeparator: hasTimeSeparator,
            openItems: openItems)
        return rowMemo.cards(for: message, inputs: inputs) {
            TranscriptRowLayout.measure(
                for: message, width: width, environment: environment, isRevealed: { revealedCards.contains($0) },
                measurer: measurer, cache: cache, metrics: metrics, hasTimeSeparator: hasTimeSeparator,
                itemDisplays: openItems)
        }
    }

    func currentEnvironment() -> MeasurementEnvironment {
        MeasurementEnvironment(sizeCategoryToken: traitCollection.preferredContentSizeCategory.rawValue)
    }

    /// The same measured cards the row's own height was summed from.
    ///
    /// Recomputed rather than stored alongside the row: every block height behind it is already
    /// in `cache`, so this is an array walk, and computing it here means the cell can never draw
    /// from a plan the height was not taken from.
    func measuredCards(for row: TranscriptRow) -> [MeasuredCard] {
        let width = measurementWidth()
        guard width > 0, let message = row.message else { return [] }
        let environment = currentEnvironment()
        let revealedCards = Set(revealed.lazy.filter { $0.messageId == row.id }.map(\.cardIndex))
        return memoisedCards(
            for: message, width: width, environment: environment, metrics: Self.layoutMetrics(for: environment),
            revealedCards: revealedCards, hasTimeSeparator: row.timeSeparator != nil, openItems: row.openItems)
    }

    /// What one row's separator costs in a given version of the row list — `0` when that row is
    /// not in it, or carries none.
    func separatorHeight(forRowId id: Int, in list: [TranscriptRow]) -> Double {
        guard list.first(where: { $0.id == id })?.timeSeparator != nil else { return 0 }
        return TranscriptRowLayout.timeSeparatorHeight(metrics: Self.layoutMetrics(for: currentEnvironment()))
    }

    /// The label a row draws above itself, or `nil` for the rows between two.
    ///
    /// Formatting lives here rather than in the package because it is locale- and timezone-bound;
    /// the *decision* is `TranscriptTimeSeparator`'s, which is a pure function of two timestamps
    /// and proven on Linux.
    static func timeSeparatorText(date: Date?, previousDate: Date?, calendar: Calendar) -> String? {
        guard let date else { return nil }
        switch TranscriptTimeSeparator.style(previous: previousDate, current: date, calendar: calendar) {
        case .none: return nil
        case .time: return timeOnlyFormatter.string(from: date)
        case .dateAndTime: return dateAndTimeFormatter.string(from: date)
        }
    }

    static let timeOnlyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    static let dateAndTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    /// The line heights a visual clamp is capped by, read off the same fonts the views draw with.
    /// Resolved here rather than written down as constants: a clamp measured from one number and
    /// drawn from another is exactly the disagreement precomputed heights exist to rule out.
    static func layoutMetrics(for environment: MeasurementEnvironment) -> MessageLayoutMetrics {
        MessageLayoutMetrics(
            blockSpacing: TranscriptContentMetrics.blockSpacing,
            activityLineHeight: TextKitBlockMeasurer.codeLineHeight(for: environment),
            proseLineHeight: TextKitBlockMeasurer.proseLineHeight(for: environment),
            trailerLineHeight: TextKitBlockMeasurer.trailerLineHeight(for: environment))
    }

    // MARK: - Where search hits are

    /// Every occurrence of the current query inside the message's own rendered text, computed
    /// on demand from whatever is already loaded — never a precomputed array over the whole
    /// window, which is exactly the cost this design avoids. `TranscriptSearchIndex` still does
    /// the counting; only its SCOPE changed, from "the whole loaded window" to "one message at a
    /// time". Empty whenever there is no needle (kind mode has none to paint — matching the
    /// web's own `useSearchHighlight`, which clears rather than paints when `needle` is empty) or
    /// the message is not one `matchedIds` already says matches.
    func searchHighlights(in message: Message) -> [TranscriptSearchHit] {
        guard searchState.isActive, !searchState.query.isEmpty, searchState.matchedIds.contains(message.id) else {
            return []
        }
        return TranscriptSearchIndex.hits(in: [message], query: searchState.query).hits
    }

    /// Which of `hits` (already scoped to one message by ``searchHighlights(in:)``) is
    /// the current one, by ordinal — never by re-deriving "current" from anything else, since the
    /// ordinal `searchState.inner` already holds is the single source of truth for it.
    func currentSearchHit(forMessageId messageId: Int, among hits: [TranscriptSearchHit])
        -> TranscriptSearchHit?
    {
        guard messageId == searchState.currentMessageId, let ordinal = searchState.inner?.ordinal,
            hits.indices.contains(ordinal)
        else { return nil }
        return hits[ordinal]
    }

    /// How far below the row's own top the hit is.
    ///
    /// A row can run to thousands of points and one block inside it can run to hundreds of
    /// lines on its own — landing on the block's own top still leaves a hit on line 300 far
    /// below the viewport. A code block (never wraps) adds its hit line's offset; an expanded
    /// Thinking card (`.preformattedText`, wraps) adds the offset of the wrapped line holding
    /// the hit, laid out at the width the block draws at. Every other block lands on its own
    /// top, which is close enough for short wrapping blocks.
    func offset(of hit: TranscriptSearchHit, in message: Message, row: TranscriptRow) -> Double {
        let width = measurementWidth()
        let environment = currentEnvironment()
        let isRevealed = revealResolver(forMessageId: hit.messageId)
        var blockOffset =
            TranscriptRowLayout.blockOffset(
                cardIndex: hit.cardIndex, blockIndex: hit.blockIndex, for: message, width: width,
                environment: environment, isRevealed: isRevealed, measurer: measurer, cache: cache,
                metrics: Self.layoutMetrics(for: environment), hasTimeSeparator: row.timeSeparator != nil,
                itemDisplays: row.openItems) ?? 0
        if let code = codeBlockText(
            forMessage: message, cardIndex: hit.cardIndex, blockIndex: hit.blockIndex,
            isRevealed: isRevealed)
        {
            let position = CodeBlockHitGeometry.position(of: hit.range, in: code)
            let lineHeight = TextKitBlockMeasurer.codeLineHeight(for: environment)
            blockOffset += MarkdownCodeBlockLayout.lineOffset(
                line: position.line, lineHeight: lineHeight, padding: TranscriptRowMetrics.codeBlockPadding)
        } else if let wrapped = preformattedBlock(
            forMessage: message, cardIndex: hit.cardIndex, blockIndex: hit.blockIndex,
            isRevealed: isRevealed)
        {
            blockOffset += TextKitBlockMeasurer.preformattedLineOffset(
                of: hit.range, in: wrapped.text,
                width: TranscriptRowLayout.contentWidth(for: wrapped.register, cellWidth: width),
                environment: environment)
        }
        return blockOffset
    }

    /// The wrapping text inside `cardIndex`/`blockIndex`'s block and the register its card draws
    /// in (which sets the width it wraps at), or `nil` when that block is not a
    /// `.preformattedText` block — the expanded Thinking card's body.
    func preformattedBlock(
        forMessage message: Message, cardIndex: Int, blockIndex: Int, isRevealed: (Int) -> Bool
    ) -> (text: String, register: TranscriptCardPlan.Register)? {
        let cards = TranscriptRowPlan.cards(for: message, isRevealed: isRevealed)
        guard cards.indices.contains(cardIndex), cards[cardIndex].blocks.indices.contains(blockIndex),
            case .preformattedText(let text) = cards[cardIndex].blocks[blockIndex]
        else { return nil }
        return (text, cards[cardIndex].register)
    }

    /// The code inside `cardIndex`/`blockIndex`'s block, or `nil` when that block is not a code
    /// block at all — the same card list `TranscriptRowLayout.blockOffset` just walked, read again
    /// here rather than threaded through it, since only a code-block hit ever needs this.
    func codeBlockText(
        forMessage message: Message, cardIndex: Int, blockIndex: Int, isRevealed: (Int) -> Bool
    ) -> String? {
        let cards = TranscriptRowPlan.cards(for: message, isRevealed: isRevealed)
        guard cards.indices.contains(cardIndex), cards[cardIndex].blocks.indices.contains(blockIndex),
            case .codeBlock(_, let code) = cards[cardIndex].blocks[blockIndex]
        else { return nil }
        return code
    }

    // MARK: - Applying a new row list

    /// Applies `newRows` with the content of the row `anchor` names staying where it is on screen.
    func apply(
        _ newRows: [TranscriptRow], holding anchor: (id: Int, offsetTop: CGFloat)?, completion: (() -> Void)?
    ) {
        if let anchor {
            // 🚨 The anchor is the row's CONTENT, not its cell. A separator lives inside the
            // cell, above the first card, so a row that gains or loses one has its content
            // move within a cell the layout compensated perfectly — and the row this happens
            // to is the one most likely to be the anchor, since an older page arrives exactly
            // when the reader has reached the top of what is loaded. Biasing the recorded
            // offset by the difference makes the layout's own delta land on the content.
            let separatorDelta =
                separatorHeight(forRowId: anchor.id, in: rows)
                - separatorHeight(forRowId: anchor.id, in: newRows)
            layout.pendingAnchor = (id: anchor.id, offsetTopBeforeUpdate: anchor.offsetTop + separatorDelta)
        }
        applyDelta(newRows, completion: completion)
    }

    /// Applies rows measured for another width, in one write: the row being read stays where it is, and a
    /// reader who follows the end stays there.
    ///
    /// Not through the layout's anchor. A list whose size changed lays itself out as soon as its cells are
    /// asked to draw again, and that pass uses the anchor up on the old rows: nothing is corrected then.
    func applyAtNewWidth(_ newRows: [TranscriptRow]) {
        let isFollowing = edgeFollow.isPinned
        let kept = isFollowing ? nil : placeToKeep(among: Set(newRows.map(\.id)))
        layout.pendingAnchor = nil
        #if DEBUG
            let offsetBefore = settled.top
        #endif
        // Turning the device animates what is changed meanwhile, and the way from one offset to the other
        // is thousands of points of rows flying past.
        UIView.performWithoutAnimation {
            applyDelta(newRows, completion: nil)
            collectionView.layoutIfNeeded()
            if isFollowing {
                keepEnd()
                widthPlace.forget()
            } else if let kept {
                comeTo(kept)
            }
        }
        noteSize()
        #if DEBUG
            DebugLogBuffer.shared.append(
                .info, "transcript",
                "width \(Int(measurementWidth())): held=\(String(describing: kept?.row)) following=\(isFollowing) "
                    + "top \(offsetBefore) to \(viewportTop) of \(collectionView.contentSize.height)")
        #endif
    }

    /// The row to hold at another width before the one at the top of the screen, the first of these that was
    /// on screen; none here.
    func rowsToHold() -> [Int] { [] }

    /// The row at the top of the screen as it was before the list took another size, or the one held since
    /// the reader last moved, one of `ids`; and what leads back from there. One of ``rowsToHold()`` goes
    /// before both.
    func placeToKeep(among ids: Set<Int>) -> (row: TranscriptWidthPlace.Row, way: TranscriptWidthPlace)? {
        guard let width = drawnWith?.width, let top = topVisibleRowId(at: settled.top),
            let index = rows.firstIndex(where: { $0.id == top }),
            let first = rows[index...].first(where: { ids.contains($0.id) })
                ?? rows[..<index].last(where: { ids.contains($0.id) }),
            let stood = asItStood(first)
        else { return nil }
        let find: (Int) -> TranscriptWidthPlace.Row? = { [self] id in
            guard ids.contains(id) else { return nil }
            return rows.first { $0.id == id }.flatMap(asItStood)
        }
        let chosen = rowsToHold().lazy.compactMap(find).first { [settled] row in
            row.offset + row.height > 0 && row.offset < Double(settled.size.height)
        }
        var way = widthPlace
        let row = way.leave(width: width, top: stood, chosen: chosen, row: find)
        return (row, way)
    }

    /// Puts a place kept at one width where it belongs in the rows of this one.
    func comeTo(_ kept: (row: TranscriptWidthPlace.Row, way: TranscriptWidthPlace)) {
        widthPlace = kept.way
        guard let row = rows.first(where: { $0.id == kept.row.id }), let now = placeOnScreen(ofRow: row.id) else {
            return
        }
        let offset = widthPlace.offset(
            of: kept.row, height: contentHeight(of: row, in: rows), width: measurementWidth())
        scrollTo(collectionView.contentOffset.y + CGFloat(now.offset - offset))
        noteHeldPlace()
    }

    /// A row's content as it stood on screen before the list took another size.
    private func asItStood(_ row: TranscriptRow) -> TranscriptWidthPlace.Row? {
        guard let top = layout.offsetTop(forRowId: row.id) else { return nil }
        let offset = Double(top - settled.top) + separatorHeight(forRowId: row.id, in: rows)
        return TranscriptWidthPlace.Row(id: row.id, offset: offset, height: contentHeight(of: row, in: rows))
    }

    private func contentHeight(of row: TranscriptRow, in list: [TranscriptRow]) -> Double {
        row.height - separatorHeight(forRowId: row.id, in: list)
    }

    /// The row held is where it is now, wherever it was meant to go.
    func noteHeldPlace() {
        if let id = widthPlace.heldRow, let place = placeOnScreen(ofRow: id) { widthPlace.put(at: place.offset) }
    }

    /// A reader at the end stays as far above the very end as they were, which is at most the room under the
    /// last row.
    func keepEnd() {
        scrollTo(maxContentOffsetY() - min(max(0, settled.distanceToEnd), layout.bottomInset))
    }

    /// The rows fit the size the list has now, and stand where they are to stand.
    func noteSize() {
        settled.size = collectionView.bounds.size
        noteStanding()
    }

    var isSettled: Bool { collectionView.bounds.size == settled.size }

    /// Called on every scroll. One that comes with another size is not the reader's.
    func noteStanding() {
        guard isSettled else { return }
        settled.top = viewportTop
        settled.distanceToEnd = maxContentOffsetY() - collectionView.contentOffset.y
    }

    /// Drops the oldest rows under a reader at the end, who stays there.
    func applyTrimmedHead(_ newRows: [TranscriptRow]) {
        // Without animation, then one immediate write to the bottom in the same run-loop turn,
        // so no frame shows the shortened list at the old offset — rather than depending on
        // whether a delete-only update consults the layout's anchor.
        layout.pendingAnchor = nil
        UIView.performWithoutAnimation {
            applyDelta(newRows, completion: nil)
        }
        collectionView.layoutIfNeeded()
        scrollToBottom(animated: false)
    }

    /// Hands `newRows` to the data source and tells UIKit what changed.
    ///
    /// 🚨 The model is committed **inside** the update block, never before it. `performBatchUpdates`
    /// asks the data source for the pre-update count itself whenever its cached one is stale — a
    /// pending `reloadData()` that no layout pass has resolved yet, which is the normal state
    /// off screen and while the app runs in the background behind a recording. Commit first and
    /// that question is answered with the *new* count, so UIKit sees "462 before, 462 after, three
    /// inserts" and raises `_Bug_Detected_In_Client_Of_UICollectionView_...`. Committing inside the
    /// block is the documented contract and makes the arithmetic true whether or not the cache was
    /// fresh.
    func applyDelta(_ newRows: [TranscriptRow], completion: (() -> Void)?) {
        let oldRows = rows
        let oldCount = oldRows.count
        let isRedrawn = isDrawnWithAnother
        let delta = RowDelta.compute(old: rows.map(\.id), new: newRows.map(\.id))
        // `oldCount` is this controller's own bookkeeping (`rows.count` before the update it
        // describes) — not UIKit's, which tracks its own item count from the data source at its
        // last completed layout pass. The two normally agree, but the `isApplyingRows` guard
        // above exists precisely because a re-entrant layout pass could otherwise call this a
        // second time before the first has finished mutating `rows`/the collection view, and an
        // `insertItems(at:)` built against a count that no longer matches what UIKit actually has
        // on screen is exactly what `_Bug_Detected_In_Client_Of_UICollectionView_...` raises for.
        // Trust nothing the guard cannot also verify: a mismatch here falls back to a full reload,
        // same as `.replaced`, rather than asserting an insert UIKit did not ask for.
        let actualCount = collectionView.numberOfItems(inSection: 0)
        guard actualCount == oldCount || delta == .unchanged || delta == .replaced else {
            // A `reloadData()` here throws away the update `.pendingAnchor` was set for — leaving
            // it set would apply a stale snapshot's correction to whatever update next reaches
            // `.unchanged`, an arbitrary jump unrelated to anything that update actually moved.
            layout.pendingAnchor = nil
            self.commitRows(newRows)
            collectionView.reloadData()
            // Forces the new layout's `prepare()` to run before `completion?()` reads it — the
            // same reason `.initialLoad` already does this right after its own `reloadData()`.
            // Missing here, `TranscriptLayout.offsetTop(forRowId:)` still answered from the OLD
            // window for one run-loop turn, so a `locate` landing that reached this path (a jump
            // outside the loaded window, replacing it) read stale offsets, found its target
            // nowhere in them, and silently gave up — see `scrollToTarget`.
            collectionView.layoutIfNeeded()
            completion?()
            return
        }

        switch delta {
        case .unchanged:
            self.commitRows(newRows)
            // Row ids are unchanged — an id-based diff cannot distinguish "same rows, new
            // heights or content" (an expand/collapse toggle, a width or Dynamic Type change, a
            // streamed edit to the last loaded message) from a true no-op, so this branch always
            // runs for those. `reconfigureItems(at:)` re-runs `cellForItemAt` for the cells whose
            // rows changed, which is what actually redraws a card's content —
            // `invalidateLayout()` alone only re-applies frames, since `UIHostingConfiguration`
            // rebuilds on assignment, not on a size change.
            //
            // Done outside `performBatchUpdates`: its documented update-block contract is
            // inserts/deletes/moves/reloads, and a call with none of those has no item-count
            // change to animate, so nothing guarantees `targetContentOffset(forProposedContentOffset:)`
            // runs — the mechanism the `.appended`/`.prepended` branches below rely on, and a call
            // to `invalidateLayout()` with nothing to animate is a known source of layout-update
            // exceptions. `layoutIfNeeded()` forces the new layout's `prepare()` to run
            // synchronously, in the same run-loop turn, so the anchor's new offset can be read and
            // the same delta correction applied directly.
            let outdated = outdatedCells(isRedrawn: isRedrawn) { oldRows[$0] }
            if !outdated.isEmpty {
                collectionView.reconfigureItems(at: outdated)
            }
            let anchor = layout.pendingAnchor
            layout.pendingAnchor = nil
            collectionView.collectionViewLayout.invalidateLayout()
            collectionView.layoutIfNeeded()
            if let anchor, let newTop = layout.offsetTop(forRowId: anchor.id) {
                let correction = newTop - anchor.offsetTopBeforeUpdate
                if correction != 0 {
                    collectionView.contentOffset.y += correction
                }
            }
            completion?()

        case .appended(let count):
            let indexPaths = (oldCount..<(oldCount + count)).map { IndexPath(item: $0, section: 0) }
            collectionView.performBatchUpdates({
                self.commitRows(newRows)
                collectionView.insertItems(at: indexPaths)
            }) { _ in completion?() }
            drawOutdatedCells(isRedrawn: isRedrawn) { $0 < oldCount ? oldRows[$0] : nil }

        case .prepended(let count):
            let indexPaths = (0..<count).map { IndexPath(item: $0, section: 0) }
            collectionView.performBatchUpdates({
                self.commitRows(newRows)
                collectionView.insertItems(at: indexPaths)
            }) { _ in completion?() }
            drawOutdatedCells(isRedrawn: isRedrawn) { $0 >= count ? oldRows[$0 - count] : nil }

        case .headRemoved(let count):
            let indexPaths = (0..<count).map { IndexPath(item: $0, section: 0) }
            collectionView.performBatchUpdates({
                self.commitRows(newRows)
                collectionView.deleteItems(at: indexPaths)
            }) { _ in completion?() }
            drawOutdatedCells(isRedrawn: isRedrawn) { oldRows[$0 + count] }

        case .tailReplaced(let commonPrefix, let removed, let inserted):
            // Deletes index into the OLD list and inserts into the NEW one, which is exactly
            // `performBatchUpdates`' contract — so the two ranges legitimately overlap. Kept in
            // one batch, and not a reload, so `targetContentOffset(forProposedContentOffset:)`
            // still runs and the anchor set for this update is still honoured: everything above
            // `commonPrefix` is untouched, and the reader is sitting in it.
            let deletes = (commonPrefix..<(commonPrefix + removed)).map { IndexPath(item: $0, section: 0) }
            let inserts = (commonPrefix..<(commonPrefix + inserted)).map { IndexPath(item: $0, section: 0) }
            collectionView.performBatchUpdates({
                self.commitRows(newRows)
                if !deletes.isEmpty { collectionView.deleteItems(at: deletes) }
                if !inserts.isEmpty { collectionView.insertItems(at: inserts) }
            }) { _ in completion?() }
            drawOutdatedCells(isRedrawn: isRedrawn) { $0 < commonPrefix ? oldRows[$0] : nil }

        case .replaced:
            // Same reasoning as the count-mismatch fallback above: this reload discards whatever
            // update set `.pendingAnchor`, so the anchor must not survive it either.
            let anchor = layout.pendingAnchor
            layout.pendingAnchor = nil
            let offsetBefore = collectionView.contentOffset.y
            self.commitRows(newRows)
            collectionView.reloadData()
            if holdsAnchorThroughReload, let anchor {
                // Folded, an older page joined to the top is no pure prepend when it changes what the
                // first rows fold, so the reader's row is held through the reload.
                collectionView.layoutIfNeeded()
                if let newTop = layout.offsetTop(forRowId: anchor.id) {
                    scrollTo(offsetBefore + newTop - anchor.offsetTopBeforeUpdate)
                }
                completion?()
                return
            }
            // Same fix as the count-mismatch fallback above, and for the identical reason: a
            // `locate` into unloaded history that does not overlap the current window always
            // lands here (`TranscriptStore.locate`'s replace branch), so this was the exact path a
            // far jump took to silently fail.
            collectionView.layoutIfNeeded()
            completion?()
        }
    }

    /// The one place `rows` and the layout's copy of it change together — they describe the same
    /// list to two readers, and a pass where only one of them moved is a wrong height applied to
    /// the wrong row.
    func commitRows(_ newRows: [TranscriptRow]) {
        rows = newRows
        layout.rows = newRows.map { TranscriptLayout.Row(id: $0.id, height: $0.height) }
        drawnWith = currentlyDrawnWith
    }

    /// One immediate write by the app itself, within what there is to scroll.
    func scrollTo(_ offset: CGFloat) {
        readerMotion.appScrolled()
        let lowest = -collectionView.adjustedContentInset.top
        collectionView.setContentOffset(
            CGPoint(x: 0, y: max(lowest, min(maxContentOffsetY(), offset))), animated: false)
    }

    func scrollToBottom(animated: Bool) {
        guard !rows.isEmpty else { return }
        readerMotion.appScrolled()
        collectionView.scrollToItem(at: IndexPath(item: rows.count - 1, section: 0), at: .bottom, animated: animated)
    }

    func measurementWidth() -> Double {
        let width = view.bounds.width - view.safeAreaInsets.left - view.safeAreaInsets.right
        return Double(max(0, width - layout.horizontalInset(in: width) * 2))
    }

    // MARK: - Anchoring

    /// Where a row's content is, below the top of the viewport: a time above it is not part of what is
    /// read, and the two views do not draw the same ones.
    func placeOnScreen(ofRow id: Int) -> TranscriptRowPosition? {
        guard let top = layout.offsetTop(forRowId: id) else { return nil }
        return TranscriptRowPosition(
            messageId: id, offset: Double(top - viewportTop) + separatorHeight(forRowId: id, in: rows))
    }

    var viewportTop: CGFloat { collectionView.contentOffset.y + collectionView.adjustedContentInset.top }

    /// The row currently at the top of the viewport, from the layout's last completed `prepare()`
    /// — read before any mutation, never after.
    ///
    /// Rows are laid out top-to-bottom with a monotonically increasing offset (`TranscriptLayout`
    /// never reorders or overlaps them), so a binary search finds the last one whose top is at or
    /// above the viewport's own top edge in O(log n) — this runs on every `scrollViewDidScroll`,
    /// the one place on the transcript path that is on the main thread inside a scroll callback,
    /// so an O(rows-above-the-fold) scan is the one place it could show up as stutter.
    func topVisibleRowId() -> Int? { topVisibleRowId(at: viewportTop) }

    private func topVisibleRowId(at top: CGFloat) -> Int? {
        guard !rows.isEmpty else { return nil }
        var low = 0
        var high = rows.count - 1
        var candidate = rows[0].id
        while low <= high {
            let mid = (low + high) / 2
            guard let offset = layout.offsetTop(forRowId: rows[mid].id) else { break }
            if offset <= top {
                candidate = rows[mid].id
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return candidate
    }

    /// The first row on screen that is one of `ids`.
    func firstVisibleRowId(among ids: Set<Int>) -> Int? {
        guard let top = topVisibleRowId(), let start = rows.firstIndex(where: { $0.id == top }) else { return nil }
        let bottom = collectionView.contentOffset.y + collectionView.bounds.height
        return rows[start...].prefix { (layout.offsetTop(forRowId: $0.id) ?? .infinity) < bottom }
            .first { ids.contains($0.id) }?.id
    }

    func maxContentOffsetY() -> CGFloat {
        max(
            0,
            collectionView.contentSize.height - collectionView.bounds.height
                + collectionView.adjustedContentInset.bottom)
    }

    // MARK: - The reader's own scrolling

    // Here for the subclasses to override: the scroll view asks for an optional delegate method by its
    // Objective-C name, which one first written in a subclass does not get.
    func scrollViewDidScroll(_ scrollView: UIScrollView) {}

    /// A status-bar tap is the reader leaving the edge as surely as a drag is. Left pinned, the
    /// next live event carried them straight back down from the top they had just asked for.
    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        edgeFollow.recordScrollAway()
        return true
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        // iOS has no wheel-delta to read a direction from at the moment a drag begins, unlike the
        // web's asymmetric wheel/touch rule (`references/native.md`). Un-pinning unconditionally
        // here and re-pinning from `scrollViewDidScroll`'s distance sample once the drag actually
        // lands back within the latch's re-pin threshold reproduces the same end behaviour: a
        // short flick up still does not snap back down, since the distance never gets there.
        edgeFollow.recordScrollAway()
        readerMotion.beganDragging()
        // The deep-link ring's other release path — "fading out after ~4s or on the first
        // deliberate gesture". A drag is exactly that gesture.
        clearDeepLinkHighlight()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        readerMotion.endedDragging(willDecelerate: decelerate)
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        readerMotion.endedDecelerating()
    }

    // MARK: - UICollectionViewDataSource

    func numberOfSections(in collectionView: UICollectionView) -> Int { 1 }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        rows.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell
    {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: Self.cellReuseIdentifier, for: indexPath)
        // A cell is exactly as tall as the row was measured to be, and nothing it contains may
        // paint outside that. Belt to the braces of measuring correctly: a disagreement then shows
        // as a clipped edge on the row that caused it, never as text drawn over its neighbours,
        // where it reads as corruption and names the wrong row.
        cell.contentView.clipsToBounds = true
        cell.clipsToBounds = true
        guard indexPath.item < rows.count else { return cell }
        draw(rows[indexPath.item], in: cell)
        return cell
    }

    private func draw(_ row: TranscriptRow, in cell: UICollectionViewCell) {
        #if DEBUG
            drawnRows[ObjectIdentifier(cell)] = row
        #endif
        if case .work = row.content {
            configure(cell, asLine: row)
            return
        }
        // Weak throughout: `contentConfiguration` is retained by the cell, which the collection
        // view pools and keeps around off-screen — a strong `self` here would keep this
        // controller (and everything it owns, including the SSE connection) alive indefinitely.
        cell.contentConfiguration = UIHostingConfiguration { [weak self] in
            if let self, let content = self.content(of: row) {
                content
                    // Faded, at the same 0.6 the web uses, so a message still on its way is
                    // legible but visibly not yet part of the conversation. Opacity only — it
                    // must not change the row's geometry, which was measured for a full bubble.
                    .opacity(row.message?.isPendingBubble == true ? 0.6 : 1)
                    // An https link in a message gets the same accidental-tap guard notes already
                    // have — a touchscreen tap can land on one without meaning to. No `onNoteLink`:
                    // a transcript message is not known to carry an in-app note deep link, so one
                    // falls through to `.systemAction` exactly as it did before this row asked for
                    // anything at all.
                    .confirmingExternalLinks()
                    // Read by the pictures in a row, which step the full-screen viewer through the
                    // session's loaded messages, and by the open item cards in a reply, which write
                    // through the app's stores; a cell's tree does not inherit the screen's environment.
                    .environment(self.store)
                    .environment(AppEnvironment.shared)
            } else {
                EmptyView()
            }
        }
        .margins(.all, 0)
    }

    private func configure(_ cell: UICollectionViewCell, asLine row: TranscriptRow) {
        cell.contentConfiguration = UIHostingConfiguration { [weak self] in
            if let self, let line = self.workLine(row) {
                // Its own identity: a line keeps how long its words have stood, and a pooled cell goes
                // on to another line.
                line.id(row.id)
            } else {
                EmptyView()
            }
        }
        .margins(.all, 0)
    }
}
