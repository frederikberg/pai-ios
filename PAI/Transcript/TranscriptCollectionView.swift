import Observation
import PAIKit
import SwiftUI
import UIKit

/// A floating control shown once the reader has scrolled away from the live edge — the control
/// `EdgeFollowLatch.isAtLiveEdge`'s own doc comment names as its reason for being a stateless
/// check ("safe to compute … for whether to show a jump-to-bottom control"). Hosted as SwiftUI,
/// matching every other button in the app, rather than a bare `UIButton`.
///
/// Reads `store`/`sessionID` directly rather than taking a count parameter — `TranscriptStore` is
/// `@Observable`, so this view's own body re-renders on every change to
/// `pendingNewerIds[sessionID]` the same way any other SwiftUI reader of it would, with no manual
/// `rootView` reassignment needed from the controller.
private struct JumpToLatestButton: View {
    let store: TranscriptStore
    let sessionID: String
    let onTap: () -> Void

    private var pendingCount: Int { store.getPendingNewerCount(sessionID) }

    var body: some View {
        Button(action: onTap) {
            Image(systemName: "arrow.down")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 36, height: 36)
                .foregroundStyle(.white)
                .background(PaiPalette.primary500)
                .clipShape(Circle())
                .shadow(radius: 3)
                .overlay(alignment: .topTrailing) {
                    // "N new" (web's `ChatView.tsx` jump-to-latest badge) — the count of live
                    // messages held aside in `pendingNewerIds` while the window is not at the
                    // tail, otherwise invisible (once built and tested but shown
                    // nowhere).
                    if pendingCount > 0 {
                        Text(pendingCount > 99 ? "99+" : "\(pendingCount)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(PaiPalette.red500, in: Capsule())
                            .offset(x: 8, y: -8)
                    }
                }
        }
        .accessibilityLabel(pendingCount > 0 ? "Jump to latest, \(pendingCount) new" : "Jump to latest")
        .accessibilityIdentifier("transcript-jump-to-latest")
    }
}

/// One measured row, ready to hand to ``TranscriptLayout``.
private struct TranscriptRow: Equatable {
    enum Content: Equatable {
        case message(Message)
        /// The work between two messages as one line, in the conversation view (``Conversation``).
        case work([Message], WorkLineState)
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

    /// The message this row draws; `nil` for a line of work.
    var message: Message? {
        if case .message(let message) = content { message } else { nil }
    }
}

/// The transcript list: a `UICollectionView` on ``TranscriptLayout``, owning the bootstrap/SSE
/// lifecycle, the measured-height pipeline, and the scroll mechanics:
/// the edge-follow latch, the hold, identity-based anchoring, and older-page paging.
///
/// Row heights are computed synchronously on the main actor whenever the loaded window changes,
/// using the real ``TextKitBlockMeasurer`` and a ``BlockHeightCache`` owned by this controller.
/// A ``TranscriptRowMemo`` keeps each row's measurement across passes, so a pass measures only
/// the rows that are new or whose inputs changed; and a window followed at its live edge is
/// trimmed back to its tail once it outgrows `TranscriptStore.liveWindowLimit`, so what a pass
/// walks stays bounded however long the session stays open.
final class TranscriptCollectionViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate,
    UIGestureRecognizerDelegate
{

    private static let cellReuseIdentifier = "TranscriptRow"
    /// Rows from the top edge within which an older page is requested — a rough stand-in for
    /// "a screen or two ahead of the reader" (the web's 1500px `IntersectionObserver` margin),
    /// expressed in rows rather than points since this controller has no cheap way to convert a
    /// row count to a point distance before the rows are laid out.
    private static let olderPageTriggerRowMargin = 8
    /// The same margin in points for the conversation view, whose rows are too uneven to count: eight
    /// of them are eight short lines or eight long answers.
    private static let conversationPageMargin: CGFloat = 1500
    /// Messages asked for per page. Folded, a page draws a seventh of that many rows, and one inside a
    /// long run of work none at all, so there it is the most the server gives.
    private var pageLimit: Int { shownView == .conversation ? 500 : TranscriptStore.olderPageLimit }

    let sessionID: String
    private let store: TranscriptStore
    private let apiClient: PaiApiClient
    private let settings: SettingsStore
    /// See ``TranscriptCollectionView/outbox``'s own doc comment — read here only to exclude an
    /// id already drawn as its own bubble from the server-reported pending list this controller
    /// draws inline.
    private let outbox: OutboxStore
    /// See ``TranscriptCollectionView/onPullBackIntoComposer``'s own doc comment.
    private let onPullBackIntoComposer: () -> Void
    /// Opens "From this message" for a message; `nil` while the session does not offer it. Set
    /// again by the screen's `updateUIViewController`, since the session may only get its
    /// conversation after the transcript opens; rows already drawn keep what they had.
    var onForkMessage: ((Int) -> Void)?
    /// Owns the same `Authorization` header every other transport applies, per
    /// `PaiRequestFactory`'s own doc comment. `PaiApiClient` keeps its own copy private, so the
    /// stream needs one passed in rather than reached for through the client.
    private let requestFactory: PaiRequestFactory
    /// Shared with ``TranscriptSearchBar`` — a sibling view under the same `SessionDetailView`,
    /// not a parent or child of this one, so the shared `@Observable` instance is the only channel
    /// between them. Nothing here mutates it except ``searchState/isLoadingFullHistory``; every
    /// other field is the search bar's own, and this controller only ever reacts to it.
    private let searchState: TranscriptSearchState
    /// The session's open items, drawn where its replies embed them, with the live state the pin
    /// above the transcript shows, so a pick in either is the same pick. `nil` draws every marker
    /// as text.
    private let sessionItems: SessionItemsStore?
    /// The draft whose answer lines say whether a card's pick is in the message.
    private let drafts: DraftStore?
    /// The draft's answer lines and the session's items as the rows were last measured with.
    private var draftAnswers: [String: String] = [:]
    private var observedItems: [OpenItem]?
    /// The places each loaded reply embeds, remembered with the text they were read from so a pass
    /// over the window scans only the replies that are new or changed.
    private var embeddedItems: [Int: (content: String, places: [DecisionMarkers.Embedded])] = [:]

    private let measurer = TextKitBlockMeasurer()
    private let cache = BlockHeightCache()
    /// What lets a pass over the window measure only what changed — see ``TranscriptRowMemo``.
    private let rowMemo = TranscriptRowMemo()
    /// How far the memo may outgrow the window before it is pruned back to it — slack so a pass
    /// prunes once in a while rather than on every pass that follows a trim or an eviction.
    private static let rowMemoSlack = 200
    private let layout = TranscriptLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)

    private var rows: [TranscriptRow] = []

    /// Which of the two views is on screen; changed by ``show(_:)``.
    private(set) var shownView: TranscriptView
    /// The rows of the conversation view; `nil` in the full view, where every message is its own row.
    private var conversation: Conversation? { shownView == .conversation ? folded : nil }
    /// The conversation as last folded, kept while the full view is shown: it is what keeps a line's
    /// id, and what the next fold goes on from.
    private var folded: Conversation?
    private var viewSwitch = TranscriptViewSwitch()
    /// What a change to the full view cut off the loaded window, for the conversation to have back.
    private var setAside: TranscriptStretch?
    /// What the session's turn is doing, which the line nothing follows yet says.
    var turn: WorkLineState.Turn = .finished {
        didSet {
            guard turn != oldValue, shownView == .conversation, hasLanded else { return }
            recomputeRows(applying: .stickToBottomIfPinned)
        }
    }
    /// A press on a line of work, by its row id: ``foldedMessages(ofLine:)`` are the steps it stands
    /// for. `nil` makes lines that cannot be pressed.
    var onOpenLine: ((Int) -> Void)?
    /// The work of each line on screen as counted so far, up to its message `last`.
    private var workTallies: [Int: (first: Int?, count: Int, last: Int?, tally: WorkTally)] = [:]

    /// One card the reader has opened, identified the same way a search hit identifies itself.
    struct RevealKey: Hashable {
        let messageId: Int
        let cardIndex: Int
    }

    /// Which cards the reader has opened. Session-scoped and deliberately not persisted: the
    /// bounded preview is the design, and a row left open is a reader's momentary choice, not a
    /// setting.
    private var revealed: Set<RevealKey> = []
    /// The closed items the reader tapped open again, by id — kept like `revealed`.
    private var reopenedItems: Set<String> = []

    private var edgeFollow = EdgeFollowLatch()
    /// What lets `edgeFollow` tell the reader returning to the end from one of this controller's
    /// own scrolls passing through it — see `TranscriptReaderMotion`'s doc comment. Every
    /// programmatic write below calls `appScrolled()` before moving the viewport.
    private var readerMotion = TranscriptReaderMotion()
    private let holdController = TranscriptHoldController()
    private var isLoadingOlder = false
    private var lastMeasuredWidth: Double = -1
    /// Set for the duration of `apply(_:intent:)`'s synchronous work — `apply()` forces a layout
    /// pass with `reloadData()`/`layoutIfNeeded()`, and UIKit can call back into
    /// `viewDidLayoutSubviews()` from inside that call, most reliably seen mid
    /// `_UINavigationParallaxTransition`, where the view's own bounds are still animating frame to
    /// frame. Recursing into a second `apply()` before the first one returns is how two calls end
    /// up disagreeing about `rows`/UIKit's own item count at once — see `recomputeRows(applying:)`.
    private var isApplyingRows = false
    /// Set when a layout pass arrives while `isApplyingRows` is already true. The recompute it
    /// asked for is not dropped, only deferred to the next run-loop turn — by then
    /// `isApplyingRows` has settled back to `false`, so it is safe to apply for real. Coalesces
    /// naturally: several skipped passes in a row leave only the first deferred call still
    /// finding the flag set, and every recompute reads live state regardless of which one runs.
    private var hasPendingRecompute = false
    /// `bootstrap()` now retries indefinitely on failure (`TranscriptBootstrapBackoff`), so unlike
    /// a one-shot fetch it can genuinely still be running when this controller is torn down —
    /// stored so `deinit` can cancel it rather than leaving it retrying network calls against a
    /// session nothing is looking at anymore.
    private var bootstrapTask: Task<Void, Never>?
    private var sseClient: PaiSseClient?
    /// Where a session's own bootstrap-resolved restore target goes until it can actually be
    /// applied — `recomputeRows` is a no-op below a measured width of zero, and the bootstrap can
    /// resolve before `viewDidLayoutSubviews` has ever run once (see `apply(_:intent:)`'s
    /// `.initialLoad` case). Whichever of the two runs second is the one that applies it.
    private var pendingInitialLoad: TranscriptRestoreTarget?
    /// Every session's remembered read position, kept only for the life of the process — the
    /// view controller itself is recreated on every navigation into a session, so an instance
    /// property alone would forget it on every return. It also decides which scrolls may
    /// overwrite the position: none before this open has landed, none while the screen leaves.
    private static let positions = TranscriptReadPositions()
    /// What the server last had for this session, from `Session.readPosition*` — read once, in
    /// `bootstrap()`, to seed `positions` when the server holds a later save than this process.
    /// `nil` both when there has never been a recorded position and when the session was not yet
    /// loaded at the moment this screen was constructed (a cold deep link); either way the
    /// restore falls back to the bottom, same as it already does for an anchor the LRU evicted.
    private let persistedReadPosition: PersistedReadPosition?
    /// Debounces `putReadPosition` the same 2s the web does (`READ_POSITION_SAVE_DEBOUNCE_MS`) —
    /// one request per burst of scrolling, not one per frame.
    private var readPositionSaveTask: Task<Void, Never>?
    /// `nonisolated(unsafe)` so `deinit` — which is nonisolated — can unregister it, same
    /// discipline as `VoiceRecorderController`'s own observer tokens: written once on the main
    /// actor during setup and read once at deallocation, when nothing else holds a reference, so
    /// there is no concurrent access for the isolation to protect.
    private nonisolated(unsafe) var backgroundObserver: NSObjectProtocol?
    private nonisolated(unsafe) var streamWakeObserver: NSObjectProtocol?

    /// The row currently wearing the deep-link ring, if any — see `beginDeepLinkHighlight(for:)`.
    private var highlightedMessageId: Int?
    /// Clears `highlightedMessageId` after its window — cancelled and restarted, never left to
    /// race a second jump.
    private var highlightClearTask: Task<Void, Never>?
    /// A deep link's own retry ladder (search-virtualization design) — the id may not be
    /// ingested yet, arriving a moment after the link was generated. Matches the web's
    /// `DEEP_LINK_RETRY_DELAYS_MS`.
    private static let deepLinkRetryDelays: [Duration] = [
        .seconds(1.5), .seconds(3), .seconds(6), .seconds(12), .seconds(24),
    ]

    private lazy var jumpToLatestHostingController = UIHostingController(
        rootView: JumpToLatestButton(
            store: store, sessionID: sessionID, onTap: { [weak self] in self?.jumpToLatestTapped() }))

    /// Debounced 250ms after the last keystroke, matching the web's own `SearchBar` constant —
    /// longer than the client-only scan this replaced ever needed, since every fire now costs a
    /// network round trip rather than a re-scan of the loaded window.
    private static let findDebounce: Duration = .milliseconds(250)
    /// `pg_trgm`'s own floor — a shorter token gets no help from the index and falls back to a
    /// sequential scan on the server, measured at up to ~1s on a large session. A text query
    /// below this never even reaches the server; a kind pick has no floor, since it never touches
    /// `pg_trgm` at all.
    private static let minQueryLength = 3
    private var findDebounceTask: Task<Void, Never>?
    /// The server hit ids for the current query/kind — mirrors the web's `hitIdsRef`. Never in
    /// `TranscriptSearchState` itself: this can run to thousands of ids, and that type is meant
    /// to be lightweight UI state.
    private var hitIds: [Int] = []
    /// Supersedes every new `runFind()`/`landOn(index:direction:)` so a stale response can never
    /// overwrite a newer one's state.
    private var findToken = 0
    /// The reader's own position, captured once when a search opens — every result set this
    /// session computes starts from it, so typing a longer query does not silently re-anchor the
    /// start position to wherever the previous query happened to land.
    private var searchOpenedAtMessageId: Int?
    private var hasBegunCurrentSearchSession = false
    private var lastSearchedQuery: String?
    private var lastSearchedKind: MessageKind?

    /// Where to jump once bootstrap has loaded. Consumed once: bootstrap resolves it
    /// into this open's first landing (`TranscriptStore.deepLinkLanding`) and clears it, so a
    /// later reconnect or width change never re-triggers the jump.
    private var initialJumpMessageID: Int?
    /// True while bootstrap is resolving this open's first landing — a deep link, or a read
    /// position the tail does not hold — which may fetch a page first. Nothing may lay out the
    /// tail in that gap — the landing is about to replace it, and a tail painted first is
    /// exactly the bottom-then-jump this resolution exists to avoid. The landing itself
    /// recomputes every row from live state, so nothing held back meanwhile is lost.
    private var isResolvingLanding = false
    /// False until bootstrap has made this open's first landing. A jump request arriving before
    /// then is held in `queuedJumpMessageID` rather than run: run early, it would land on a window
    /// the tail bootstrap then replaces, and the bottom landing that follows would carry the
    /// reader away from the ring they had just been shown.
    private var hasLanded = false
    private var queuedJumpMessageID: Int?
    /// Bumped by every jump — a deep link, a search landing, a step. A deep link still walking its
    /// retry ladder when a newer jump begins drops its own result instead of landing over it.
    private var jumpToken = 0
    #if DEBUG
        /// The last message a deep link landed on, kept after the ring fades — read only by the
        /// debug bridge, so a check can confirm a landing without racing the fade.
        private var lastDeepLinkLandingId: Int?
    #endif
    /// A later jump request for this exact session, while this controller is already alive — see
    /// `TranscriptJumpRequests`'s own doc comment. `observeJumpRequests()` subscribes to it once,
    /// in `viewDidLoad`, independent of anything SwiftUI decides about the wrapping view.
    private let jumpRequests: TranscriptJumpRequests

    #if DEBUG
        /// The transcript screen currently on top, if any — how `/transcript/landing` answers
        /// "where did the jump actually land" without scraping a screenshot. `weak`, so a popped
        /// screen needs no explicit cleanup here: this controller is recreated on every
        /// navigation (see `positions`'s own doc comment), and a weak reference nils itself the
        /// moment `deinit` runs, with no ordering hazard against the next screen's own assignment.
        static weak var current: TranscriptCollectionViewController?
    #endif

    init(
        sessionID: String, store: TranscriptStore, apiClient: PaiApiClient, settings: SettingsStore,
        outbox: OutboxStore, requestFactory: PaiRequestFactory, searchState: TranscriptSearchState,
        sessionItems: SessionItemsStore? = nil, drafts: DraftStore? = nil,
        initialJumpMessageID: Int? = nil, jumpRequests: TranscriptJumpRequests,
        persistedReadPosition: PersistedReadPosition? = nil, view: TranscriptView = .everything,
        onPullBackIntoComposer: @escaping () -> Void = {}
    ) {
        self.sessionID = sessionID
        self.shownView = view
        self.sessionItems = sessionItems
        self.drafts = drafts
        self.store = store
        self.apiClient = apiClient
        self.settings = settings
        self.outbox = outbox
        self.requestFactory = requestFactory
        self.searchState = searchState
        self.initialJumpMessageID = initialJumpMessageID
        self.jumpRequests = jumpRequests
        self.persistedReadPosition = persistedReadPosition
        self.onPullBackIntoComposer = onPullBackIntoComposer
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        bootstrapTask?.cancel()
        highlightClearTask?.cancel()
        readPositionSaveTask?.cancel()
        if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) }
        if let streamWakeObserver { NotificationCenter.default.removeObserver(streamWakeObserver) }
        // `deinit` is nonisolated and `disconnect()` is not. Copy the reference out so the hop
        // captures the client rather than `self`, which is already being deallocated.
        let client = sseClient
        Task { @MainActor in client?.disconnect() }
        if let sessionItems {
            let sessionID = sessionID
            Task { @MainActor in sessionItems.unwatch(sessionId: sessionID) }
        }
        // This controller is recreated on every navigation into a session (`Route.session`'s own
        // doc comment), so `deinit` is exactly the moment the web's own per-session cleanup
        // effect flushes on — leaving these screens, not only quitting the app. `apiClient`,
        // `sessionID` and `store` are plain `let`s, safe to read synchronously here same as
        // `sseClient` above; everything isolated happens inside the `Task`, so `hasNewer` is
        // read live rather than a moment stale.
        let api = apiClient
        let sessionID = sessionID
        let store = store
        Task { @MainActor in
            Self.sendPendingReadPosition(sessionID: sessionID, store: store, client: api)
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        Self.positions.beginVisit(sessionId: sessionID)
        #if DEBUG
            Self.current = self
        #endif
        // Every other screen now paints its own ground explicitly (`paiScreenBackground()`) —
        // this one relied on UIKit's own default (`.systemBackground`), which does not track the
        // app's screenBackground token and reads wrong the same way an unset screen did before
        // that modifier existed.
        view.backgroundColor = UIColor(PaiPalette.Semantic.screenBackground)
        collectionView.frame = view.bounds
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = shownView == .conversation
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

        addChild(jumpToLatestHostingController)
        jumpToLatestHostingController.view.backgroundColor = .clear
        jumpToLatestHostingController.view.translatesAutoresizingMaskIntoConstraints = false
        jumpToLatestHostingController.view.isHidden = true
        view.addSubview(jumpToLatestHostingController.view)
        jumpToLatestHostingController.didMove(toParent: self)
        NSLayoutConstraint.activate([
            jumpToLatestHostingController.view.trailingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            jumpToLatestHostingController.view.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
        ])

        bootstrapTask = Task { [weak self] in await self?.bootstrap() }
        observeSearchState()
        observePendingBubbles()
        observeJumpRequests()
        if let sessionItems {
            Task { [sessionID] in await sessionItems.watch(sessionId: sessionID) }
            observeOpenItems()
        }
        // The debounce below never elapses on its own once the app stops running frames — same
        // reasoning as the web's `visibilitychange`/`pagehide` flush, the closest UIKit
        // equivalent to a tab actually closing.
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.flushReadPositionSaveNow() }
        }
        // Back in front of the reader, or the network returned: a transcript connection the OS
        // suspended looks open and delivers nothing, so replace it now rather than when the
        // stale watchdog next fires.
        streamWakeObserver = NotificationCenter.default.addObserver(
            forName: StreamWake.name, object: nil, queue: .main
        ) { [weak self] note in
            let force = StreamWake.isForced(note)
            Task { @MainActor [weak self] in self?.sseClient?.reviveIfStale(force: force) }
        }
    }

    /// Rows arrive here through this controller's own SSE handling, so a send tracked by the
    /// composer — a mutation of the same store from somewhere else entirely — would otherwise not
    /// redraw anything until the next unrelated event happened to. Same recursive re-registration
    /// as `observeSearchState`. `outbox.entries` is read inside the tracked block too — not
    /// because this controller draws them (``OutboxBubbleStack`` does, outside this list
    /// entirely), but because a send of this device's own reaching `.sent` changes
    /// ``pendingBubbleTexts(sessionId:excludingOutboxIds:)``'s own exclusion set, and this is the
    /// only way that change reaches this controller's observation at all.
    private func observePendingBubbles() {
        withObservationTracking {
            _ = store.pendingBubbleTexts(sessionId: sessionID, excludingOutboxIds: excludedOutboxIds())
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.recomputeRows(applying: .stickToBottomIfPinned)
                self.observePendingBubbles()
            }
        }
    }

    /// The server-assigned ids of this device's own outbox entries for this session — what keeps
    /// the server's own pending-sends list from drawing a second bubble for a send
    /// ``OutboxBubbleStack`` already draws with retry/put-back/discard, once a status event
    /// catches up and reports it too. An entry with no id yet (queued, sending) is not in this
    /// set at all, which is correct: the server cannot report a send it has never seen.
    private func excludedOutboxIds() -> Set<Int> {
        Set(outbox.entries(for: sessionID).compactMap(\.result?.messageId))
    }

    /// A tapped push notification for this exact session, arriving while this controller is
    /// already alive — see `TranscriptJumpRequests`'s own doc comment for why `Route` cannot
    /// deliver this on its own. A request already waiting when this first subscribes is taken
    /// too, since observation only reports changes made after it starts.
    private func observeJumpRequests() {
        if let messageID = jumpRequests.consume(sessionID: sessionID) {
            Task { await receiveJump(messageID) }
        }
        withObservationTracking {
            _ = jumpRequests.pendingMessageID(for: sessionID)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeJumpRequests() }
        }
    }

    /// Runs a jump now once this open has landed; before that, hands it to bootstrap — see
    /// `hasLanded`.
    private func receiveJump(_ messageID: Int) async {
        guard hasLanded else {
            queuedJumpMessageID = messageID
            return
        }
        await jumpToInitialMessage(messageID)
    }

    #if DEBUG
        /// The same request `RootView` makes for a notification tapped while this session is
        /// open, for the debug bridge's `POST /transcript/jump`.
        func requestJump(messageID: Int) {
            jumpRequests.request(sessionID: sessionID, messageID: messageID)
        }
    #endif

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
        guard width > 0, width != lastMeasuredWidth else { return }
        lastMeasuredWidth = width
        if let target = pendingInitialLoad {
            // The bootstrap already resolved a restore target before this ever ran — see
            // `pendingInitialLoad`'s doc comment.
            recomputeRows(applying: .initialLoad(target))
        } else {
            // A width change re-wraps every block; the whole window is re-measured and the
            // reader's own position is corrected by the anchor delta rather than lost.
            recomputeRows(applying: .compensateFromTopVisibleRow)
        }
    }

    /// The reader's position is what is on screen as the screen starts to leave. The transition
    /// that follows re-lays the list out, and none of that is the reader moving.
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        recordCurrentAnchor()
        Self.positions.suspend(sessionId: sessionID)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        Self.positions.resume(sessionId: sessionID)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard traitCollection.preferredContentSizeCategory != previousTraitCollection?.preferredContentSizeCategory
        else {
            return
        }
        cache.invalidateAll()
        rowMemo.removeAll()
        recomputeRows(applying: .compensateFromTopVisibleRow)
    }

    // MARK: - Bootstrap and streaming

    /// One tunnel blip or one 502 during a deploy used to strand the screen permanently — a
    /// failed fetch set the error and returned, and nothing ever called this again. Retries with
    /// `TranscriptBootstrapBackoff`'s capped schedule instead, the same shape `PaiSseClient` uses
    /// for its own reconnect, until it succeeds or `bootstrapTask` is cancelled. The error is
    /// shown between attempts (`setBootstrapError`) and the spinner returns just before the next
    /// one (`setBootstrapping`, which also clears it) — the two existing `TranscriptLoadState`
    /// states already cover this, so retrying needs no UI of its own.
    private func bootstrap() async {
        store.setBootstrapping(sessionID)
        var backoff = TranscriptBootstrapBackoff()
        let entries: [Message]
        while true {
            do {
                entries = try await apiClient.getMessages(
                    sessionId: sessionID, page: .tail(limit: TranscriptStore.tailLimit))
                break
            } catch {
                guard !Task.isCancelled else { return }
                store.setBootstrapError(sessionID, error: (error as? PaiError)?.userMessage ?? "Couldn't load messages")
                try? await Task.sleep(for: backoff.next())
                guard !Task.isCancelled else { return }
                store.setBootstrapping(sessionID)
            }
        }
        store.applyBootstrap(sessionId: sessionID, entries: entries, requestedLimit: TranscriptStore.tailLimit)
        // Taken before any `locate` below: once a deep link replaces the window, its newest id is
        // no longer the session's, and resuming the stream from there replays everything after it.
        let streamCursor = store.maxMessageId(for: sessionID)

        // A notification deep link is this open's first landing, not a jump made after
        // it. Landing at the bottom and jumping once the target loads is a visible jump, and a
        // jump issued before the first layout has no rows to land on, so it does nothing and the
        // pending bottom landing wins. Resolved into a restore target instead, which
        // `pendingInitialLoad` keeps until the view can lay it out. A request that arrived while
        // the tail was loading is the newer intent, so it takes the construction-time target's
        // place.
        if let queued = queuedJumpMessageID {
            queuedJumpMessageID = nil
            initialJumpMessageID = queued
        }
        if let jumpTarget = initialJumpMessageID {
            initialJumpMessageID = nil
            isResolvingLanding = true
            connectStream(initialCursor: streamCursor)
            let landing = await store.deepLinkLanding(
                for: jumpTarget, sessionId: sessionID, fetchAround: fetchAroundPage)
            isResolvingLanding = false
            guard !Task.isCancelled else { return }
            if let landing {
                land(on: landing)
                await finishLanding()
            } else {
                await fallBackToReadPosition()
                // Landed on the fallback, so a request arriving during the retry ladder below
                // runs straight away and supersedes it.
                hasLanded = true
                await jumpToInitialMessage(jumpTarget)
            }
            return
        }

        await fallBackToReadPosition()
        connectStream(initialCursor: streamCursor)
        await finishLanding()
    }

    /// Marks this open as landed and runs whatever jump arrived while it was still landing.
    private func finishLanding() async {
        hasLanded = true
        continuePagingIfFolded()
        if let queued = queuedJumpMessageID {
            queuedJumpMessageID = nil
            await jumpToInitialMessage(queued)
        }
    }

    /// Lands this open on `target` — right away when the view already has a width to lay rows out
    /// at, otherwise the moment `viewDidLayoutSubviews` first gives it one.
    private func land(on target: TranscriptRestoreTarget) {
        pendingInitialLoad = target
        recomputeRows(applying: .initialLoad(target))
    }

    private func fetchAroundPage(_ messageId: Int, limit: Int) async throws -> MessagesAroundResult {
        try await apiClient.messages(around: messageId, limit: limit, sessionId: sessionID)
    }

    /// The ordinary open's own target resolution (search-virtualization design: a deep link's
    /// retry ladder degrades to this once exhausted, never to silently loading nothing). The
    /// process's own position wins unless the server holds one saved later elsewhere.
    private func fallBackToReadPosition() async {
        let anchor = Self.positions.seed(sessionId: sessionID, persisted: persistedReadPosition)
        isResolvingLanding = true
        let target = await store.readPositionLanding(
            for: anchor, sessionId: sessionID, fetchAround: fetchAroundPage)
        isResolvingLanding = false
        guard !Task.isCancelled else { return }
        land(on: target)
    }

    /// A deep link's jump on a transcript that has already landed — the side channel for the
    /// session already on screen, and a cold open whose first attempt missed. `locate`s the
    /// target with the retry ladder a deep link needs — the id may not be ingested yet, arriving
    /// a moment after the link was generated — and rings the row once it lands. Degrades to
    /// ``fallBackToReadPosition()`` once the ladder is exhausted, never to silently loading
    /// nothing.
    private func jumpToInitialMessage(_ targetID: Int) async {
        let token = beginJump()
        let (loaded, _) = await locate(targetID, retryLadder: Self.deepLinkRetryDelays)
        guard token == jumpToken else { return }  // a newer jump superseded this one
        guard loaded else {
            await fallBackToReadPosition()
            return
        }
        // Always one immediate write, as the web's own transcript does: an animation is a stream
        // of positions nothing can tell apart from the reader scrolling, and it can still be in
        // flight when the next live event lands.
        revealRow(targetID, ringAsDeepLink: true, animated: false)
    }

    /// Rings `messageId`'s card for a few seconds, or until the reader makes a deliberate gesture
    /// — `scrollViewWillBeginDragging` clears it early, matching the design's "fading out after
    /// ~4s or on the first deliberate gesture".
    private func beginDeepLinkHighlight(for messageId: Int) {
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

    private func clearDeepLinkHighlight() {
        guard highlightedMessageId != nil else { return }
        highlightClearTask?.cancel()
        highlightClearTask = nil
        highlightedMessageId = nil
        reconfigureVisibleCells()
    }

    private func connectStream(initialCursor: Int?) {
        let callbacks = PaiSseClient.Callbacks(
            onInit: { [weak self] event in self?.applySseInit(event) },
            onBatch: { [weak self] event in self?.applySseBatch(event) },
            onStatus: { [weak self] event in self?.applyStatus(event) },
            onArc: { [weak self] event in
                guard let self else { return }
                self.store.applySseArc(sessionId: self.sessionID, event: event)
            },
            onActivity: { [weak self] in
                guard let self else { return }
                self.store.recordSseActivity(sessionId: self.sessionID, at: Date())
            },
            onConnected: { [weak self] in
                guard let self else { return }
                self.store.recordSseConnected(sessionId: self.sessionID, at: Date())
            },
            onDisconnected: { [weak self] in
                guard let self else { return }
                self.store.recordSseDisconnected(sessionId: self.sessionID)
            }
        )
        let client = PaiSseClient(
            sessionId: sessionID, requestFactory: requestFactory, callbacks: callbacks, initialCursor: initialCursor)
        sseClient = client
        client.connect()
    }

    /// Routed separately from ``applySseBatch(_:)`` — the two differ by exactly one call,
    /// `evictOldSessions()` (`TranscriptStore.applySseInit`'s own doc comment), which only the
    /// real init event should trigger.
    private func applySseInit(_ event: SseInitEvent) {
        store.applySseInit(sessionId: sessionID, event: event)
        recomputeRows(applying: .stickToBottomIfPinned)
    }

    private func applySseBatch(_ event: SseBatchEvent) {
        trimLiveWindowIfFollowing()
        store.applySseBatch(sessionId: sessionID, event: event)
        recomputeRows(applying: .stickToBottomIfPinned)
    }

    /// Drops the oldest rows of a window that has outgrown `TranscriptStore.liveWindowLimit` —
    /// only while the reader is following the live edge, the one moment the rows going are
    /// certainly nowhere near the viewport: everything they move is above a reader pinned to the
    /// bottom. A drag or fling in progress, a hold placing the view, a deep-link ring, an open
    /// search and a landing still resolving all keep every row; the window is trimmed on the
    /// first batch after they are done.
    ///
    /// Runs before the batch is applied rather than after, so the trim is an update of its own —
    /// a pure head removal — and the arrival that follows is the ordinary append it always was.
    private func trimLiveWindowIfFollowing() {
        guard hasLanded, edgeFollow.isPinned, !readerMotion.isReaderDriven, !holdController.isActive,
            !isResolvingLanding, !isApplyingRows, highlightedMessageId == nil, !searchState.isActive,
            measurementWidth() > 0
        else { return }
        var kept = TranscriptStore.tailLimit
        if shownView == .conversation {
            // Counted in rows, which is what is on screen: a window of almost only work, cut by its
            // messages, would no longer fill it and load them all back.
            guard rows.count > TranscriptStore.liveWindowLimit,
                let oldest = conversation?.firstMessage(ofRow: rows[rows.count - kept].id)
            else { return }
            kept = store.messages[sessionID]?.count { $0.id >= oldest } ?? kept
        }
        guard
            store.trimToTail(
                sessionId: sessionID, keepingNewest: kept, whenOver: TranscriptStore.liveWindowLimit)
        else { return }
        recomputeRows(applying: .trimmedHeadWhileFollowing)
    }

    private func applyStatus(_ event: SseStatusEvent) {
        store.applySseStatus(sessionId: sessionID, event: event)
    }

    // MARK: - Paging older

    private func loadOlder() {
        guard !isLoadingOlder else { return }
        let window = store.window(for: sessionID)
        guard window.hasOlder, let oldestId = window.oldestLoadedId else { return }
        let limit = pageLimit
        isLoadingOlder = true
        store.setLoadingOlder(sessionID, loading: true)
        Task { [weak self] in
            guard let self else { return }
            defer { self.isLoadingOlder = false }
            do {
                let entries = try await self.apiClient.getMessages(
                    sessionId: self.sessionID, page: .before(id: oldestId, limit: limit))
                // The edge this page belongs to can be gone by now, cut off or replaced by a jump;
                // joined to another one it would leave a gap.
                guard self.store.isLoaded(oldestId, sessionId: self.sessionID) else { return }
                self.store.prependOlder(sessionId: self.sessionID, entries: entries, requestedLimit: limit)
                self.recomputeRows(applying: .compensateFromTopVisibleRow)
            } catch {
                guard self.store.isLoaded(oldestId, sessionId: self.sessionID) else { return }
                self.store.setOlderError(
                    self.sessionID, error: (error as? PaiError)?.userMessage ?? "Couldn't load earlier messages")
            }
        }
    }

    /// A folded page can add no height at all, inside a long run of work: nothing scrolls, so nothing
    /// would ask for the next one, and the reader would stand at a top that is not the start. Run after
    /// every pass over the conversation; a page that fails is followed by none, so it ends the chain
    /// until the reader pulls again.
    private func continuePagingIfFolded() {
        guard shownView == .conversation, hasLanded, pendingInitialLoad == nil else { return }
        // On the next turn, when the page this follows is no longer the one in flight.
        Task { [weak self] in
            self?.checkOlderPageTrigger()
            self?.checkNewerPageTrigger()
        }
    }

    private func checkOlderPageTrigger() {
        guard !isLoadingOlder, store.window(for: sessionID).hasOlder else { return }
        if shownView == .conversation {
            if collectionView.contentOffset.y < Self.conversationPageMargin { loadOlder() }
            return
        }
        guard let firstVisible = collectionView.indexPathsForVisibleItems.map(\.item).min() else { return }
        if firstVisible < Self.olderPageTriggerRowMargin {
            loadOlder()
        }
    }

    // MARK: - Paging newer

    /// Symmetric to ``loadOlder()`` — reached only once a `locate` has landed a window somewhere
    /// other than the tail (search-virtualization design). Appending below never moves anything
    /// a reader is looking at, unlike a prepend, so this needs no scroll compensation of its own;
    /// `.stickToBottomIfPinned` already carries that reasoning for an ordinary SSE append.
    private func loadNewer() {
        guard !store.window(for: sessionID).loadingNewer else { return }
        let window = store.window(for: sessionID)
        guard window.hasNewer, let newestId = window.newestLoadedId else { return }
        let limit = pageLimit
        store.setLoadingNewer(sessionID, loading: true)
        Task { [weak self] in
            guard let self else { return }
            do {
                let entries = try await self.apiClient.getMessages(
                    sessionId: self.sessionID, page: .after(id: newestId, limit: limit))
                // See `loadOlder()`.
                guard self.store.isLoaded(newestId, sessionId: self.sessionID) else { return }
                self.store.appendNewer(sessionId: self.sessionID, entries: entries, requestedLimit: limit)
                await self.catchUpOnPendingNewerIfSettled()
                self.recomputeRows(applying: .stickToBottomIfPinned)
            } catch {
                guard self.store.isLoaded(newestId, sessionId: self.sessionID) else { return }
                self.store.setNewerError(
                    self.sessionID, error: (error as? PaiError)?.userMessage ?? "Couldn't load newer messages")
            }
        }
    }

    /// The reason `loadNewer()` is not a mirror-image one-liner of `loadOlder()`: the page above
    /// can come back short (settling `hasNewer` false) while a live message arrived via SSE in
    /// the exact gap between that query being issued and this line running. SSE cannot have
    /// appended it — `TranscriptStore.foldLiveEntries` holds it aside by id for precisely this
    /// reason while the window is not at the tail — so without this one more fetch, it would be
    /// silently lost from the window forever, with nothing left to notice.
    private func catchUpOnPendingNewerIfSettled() async {
        let settled = store.window(for: sessionID)
        guard !settled.hasNewer else { return }
        guard let highWaterMark = store.getPendingNewerHighWaterMark(sessionID), let newestId = settled.newestLoadedId,
            highWaterMark > newestId
        else {
            // Whatever was held aside is now either in the window already or was never actually
            // beyond it once this page's own results landed — either way, nothing is pending.
            store.clearPendingNewer(sessionID)
            return
        }
        store.setLoadingNewer(sessionID, loading: true)
        do {
            let entries = try await apiClient.getMessages(
                sessionId: sessionID, page: .after(id: newestId, limit: TranscriptStore.olderPageLimit))
            guard store.isLoaded(newestId, sessionId: sessionID) else { return }
            store.appendNewer(sessionId: sessionID, entries: entries, requestedLimit: TranscriptStore.olderPageLimit)
        } catch {
            // Best-effort: the pending set stays as a record that something is still missing,
            // and the next `loadNewer()` (another sentinel trigger, or a jump to the latest)
            // tries again.
            return
        }
        store.clearPendingNewer(sessionID)
    }

    private func checkNewerPageTrigger() {
        guard !store.window(for: sessionID).loadingNewer, store.window(for: sessionID).hasNewer else { return }
        if shownView == .conversation {
            if maxContentOffsetY() - collectionView.contentOffset.y < Self.conversationPageMargin { loadNewer() }
            return
        }
        guard let lastVisible = collectionView.indexPathsForVisibleItems.map(\.item).max() else { return }
        if lastVisible > rows.count - 1 - Self.olderPageTriggerRowMargin {
            loadNewer()
        }
    }

    // MARK: - Row measurement

    private enum UpdateIntent {
        /// A prepend, an expand/collapse, or a width/Dynamic-Type change — anything that can move
        /// content above the reader. Corrected by the delta the current top-visible row moved.
        case compensateFromTopVisibleRow
        /// New content arrived (SSE). Sticks to the bottom only if the latch says the reader was
        /// already following; otherwise nothing above the fold moves, so nothing is corrected.
        case stickToBottomIfPinned
        /// The very first load — lands at the resolved restore target (the live edge, or a row
        /// from a previous visit still in the loaded window) and begins the matching hold, since
        /// the layout is still settling immediately after `reloadData()`.
        case initialLoad(TranscriptRestoreTarget)
        /// The oldest rows were dropped while the reader follows the live edge — see
        /// ``trimLiveWindowIfFollowing()``. The reader stays on the bottom.
        case trimmedHeadWhileFollowing
        /// The other view of the same messages — see ``show(_:)``. A list of other rows, placed by
        /// the message being read.
        case viewChange(TranscriptViewLanding)
    }

    /// `onSettled` runs once the layout this call produces has actually landed — honoured only
    /// by `.compensateFromTopVisibleRow`, which is the only intent `reveal(_:)` ever recomputes
    /// under. That is what lets a locate-and-reveal expand a collapsed card and scroll to it
    /// with no settle hold at all: the layout precomputes every
    /// height synchronously, so this one completion, timed to the actual layout pass rather than
    /// to when the call returns, is all a caller needs.
    private func recomputeRows(applying intent: UpdateIntent, onSettled: (() -> Void)? = nil) {
        if isResolvingLanding {
            // See `isResolvingLanding`. `onSettled` still runs, so a caller waiting on a layout
            // is never left suspended on one that was skipped.
            guard case .initialLoad = intent else {
                onSettled?()
                return
            }
        }
        guard !isApplyingRows else {
            hasPendingRecompute = true
            Task { @MainActor [weak self] in
                guard let self, self.hasPendingRecompute else { return }
                self.hasPendingRecompute = false
                self.recomputeRows(applying: intent, onSettled: onSettled)
            }
            return
        }

        // Sends with no entry of their own yet ride along at the tail as ordinary rows — see
        // `Message.pendingBubble(sessionId:index:text:)` for why they are synthesised messages
        // rather than a row kind of their own.
        let pendingBubbles = asRead(
            store.pendingBubbleTexts(sessionId: sessionID, excludingOutboxIds: excludedOutboxIds())
                .enumerated().map { index, text in
                    Message.pendingBubble(sessionId: sessionID, index: index, text: text)
                })
        let width = measurementWidth()
        guard width > 0 else { return }
        let environment = MeasurementEnvironment(
            sizeCategoryToken: traitCollection.preferredContentSizeCategory.rawValue)
        let metrics = Self.layoutMetrics(for: environment)
        let revealedByMessage = revealedCardsByMessage()
        let calendar = Calendar.current

        let loaded = store.messages[sessionID] ?? []
        var shownRows: [ConversationRow]
        if shownView == .conversation {
            let conversation = Conversation(of: loaded, continuing: folded, reading: asRead)
            folded = conversation
            shownRows = conversation.rows
        } else {
            shownRows = TranscriptStore.displayMessages(asRead(loaded)).map(ConversationRow.message)
        }
        let itemsByRow = rowItems(
            for: shownRows.compactMap { row in
                if case .message(let message) = row { message } else { nil }
            })
        shownRows += pendingBubbles.map(ConversationRow.message)

        var newRows: [TranscriptRow] = []
        newRows.reserveCapacity(shownRows.count)
        // Against the previous message that actually produced a row, not the previous message in
        // the store: a run of hidden entries between two rows is not a pause in the conversation.
        var previousDate: Date?
        var isFirstRow = true
        for (index, shownRow) in shownRows.enumerated() {
            guard case .message(let message) = shownRow else {
                newRows.append(workRow(shownRow, at: index, metrics: metrics))
                // A line carries no time and does not stand for one: the next message is compared with
                // the one before the line, so an answer that took a while says when it came.
                continue
            }
            let date = rowMemo.date(of: message)
            let separator = Self.timeSeparatorText(
                date: date, previousDate: isFirstRow ? nil : previousDate, calendar: calendar)
            let openItems = itemsByRow[message.id] ?? [:]
            let cards = memoisedCards(
                for: message, width: width, environment: environment, metrics: metrics,
                revealedCards: revealedByMessage[message.id] ?? [], hasTimeSeparator: separator != nil,
                openItems: openItems)
            guard
                let height = TranscriptRowLayout.height(
                    of: cards, hasTimeSeparator: separator != nil, metrics: metrics)
            else { continue }
            newRows.append(
                TranscriptRow(
                    id: message.id, content: .message(message), height: height, timeSeparator: separator,
                    openItems: openItems))
            // Only a row that carries a time updates the reference. A row without one — a message
            // still on its way — says nothing about when the conversation was, and letting it
            // clear this would stamp a full date on the next ordinary row.
            if message.timestamp != nil { previousDate = date }
            isFirstRow = false
        }
        // What a change of view set aside is expected back, and its rows are measured already.
        if setAside == nil, rowMemo.count > loaded.count + Self.rowMemoSlack {
            let ids = Set(loaded.map(\.id)).union(pendingBubbles.map(\.id))
            rowMemo.retain(only: ids)
            embeddedItems = embeddedItems.filter { ids.contains($0.key) }
        }

        #if DEBUG
            // The one question a screenshot of this screen cannot answer: whether an empty
            // transcript means no messages arrived, no rows survived measurement, or rows exist
            // with no height. All three look identical, and every automated check passes for all
            // three.
            DebugLogBuffer.shared.append(
                .info, "transcript",
                "recomputeRows width=\(Int(width)) messages=\(loaded.count) "
                    + "rows=\(newRows.count) totalHeight=\(Int(newRows.reduce(0) { $0 + $1.height }))")
        #endif

        isApplyingRows = true
        defer { isApplyingRows = false }
        apply(newRows, intent: intent, onSettled: onSettled)
        continuePagingIfFolded()
    }

    private func workRow(_ row: ConversationRow, at index: Int, metrics: MessageLayoutMetrics) -> TranscriptRow {
        guard case .line(let id, let messages) = row, let conversation else {
            preconditionFailure("only the conversation view has lines")
        }
        let window = store.window(for: sessionID)
        let isLast = index == conversation.rows.count - 1
        let state = WorkLineState(
            turn: isLast && !window.hasNewer ? turn : .finished,
            isOpenEnded: (index == 0 && window.hasOlder) || (isLast && window.hasNewer))
        return TranscriptRow(
            id: id, content: .work(messages, state), height: TranscriptRowLayout.workLineHeight(metrics: metrics),
            timeSeparator: nil, openItems: [:])
    }

    /// What a line says. A line that grew at its end is counted on from where it was, so a run of
    /// thousands of steps costs each new one the same.
    private func workSummary(ofLine id: Int, _ messages: [Message]) -> WorkSummary {
        // Only lines on screen are ever asked for, so this holds a few screens of them.
        if workTallies.count > 100 { workTallies.removeAll() }
        var known = workTallies[id] ?? (messages.first?.id, 0, nil, WorkTally())
        let isGrown =
            known.first == messages.first?.id && known.count <= messages.count
            && (known.count == 0 || messages[known.count - 1].id == known.last)
        if !isGrown { known = (messages.first?.id, 0, nil, WorkTally()) }
        for message in messages[known.count...] { known.tally.add(message) }
        known.count = messages.count
        known.last = messages.last?.id
        workTallies[id] = known
        return known.tally.summary
    }

    /// The messages the line `id` folds, oldest first; empty for any other row.
    func foldedMessages(ofLine id: Int) -> [Message] {
        guard case .work(let messages, _)? = rows.first(where: { $0.id == id })?.content else { return [] }
        return messages
    }

    /// Every card starts bounded. There is no preference behind this and no per-kind default —
    /// one automatic presentation, and a reveal that lasts only as long as the reader keeps the
    /// session open.
    private func revealResolver(forMessageId messageId: Int) -> (Int) -> Bool {
        { [weak self] cardIndex in
            self?.revealed.contains(RevealKey(messageId: messageId, cardIndex: cardIndex)) ?? false
        }
    }

    private func toggleReveal(messageId: Int, cardIndex: Int) {
        let key = RevealKey(messageId: messageId, cardIndex: cardIndex)
        if revealed.contains(key) {
            revealed.remove(key)
        } else {
            revealed.insert(key)
        }
        // Opening or closing a row is a height change, possibly above the reader — the same
        // anchoring path every other height change goes through.
        recomputeRows(applying: .compensateFromTopVisibleRow)
    }

    /// Which cards the reader has opened, per message — built once per pass rather than asked of
    /// `revealed` once per row.
    private func revealedCardsByMessage() -> [Int: Set<Int>] {
        var byMessage: [Int: Set<Int>] = [:]
        for key in revealed { byMessage[key.messageId, default: []].insert(key.cardIndex) }
        return byMessage
    }

    /// One row's cards through ``rowMemo`` — the single path both a pass over the window and a
    /// cell drawing one row measure by, so the two cannot disagree about a height.
    private func memoisedCards(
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

    private func currentEnvironment() -> MeasurementEnvironment {
        MeasurementEnvironment(sizeCategoryToken: traitCollection.preferredContentSizeCategory.rawValue)
    }

    /// The same measured cards the row's own height was summed from.
    ///
    /// Recomputed rather than stored alongside the row: every block height behind it is already
    /// in `cache`, so this is an array walk, and computing it here means the cell can never draw
    /// from a plan the height was not taken from.
    private func measuredCards(for row: TranscriptRow) -> [MeasuredCard] {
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
    private func separatorHeight(forRowId id: Int, in list: [TranscriptRow]) -> Double {
        guard list.first(where: { $0.id == id })?.timeSeparator != nil else { return 0 }
        return TranscriptRowLayout.timeSeparatorHeight(metrics: Self.layoutMetrics(for: currentEnvironment()))
    }

    /// The label a row draws above itself, or `nil` for the rows between two.
    ///
    /// Formatting lives here rather than in the package because it is locale- and timezone-bound;
    /// the *decision* is `TranscriptTimeSeparator`'s, which is a pure function of two timestamps
    /// and proven on Linux.
    private static func timeSeparatorText(date: Date?, previousDate: Date?, calendar: Calendar) -> String? {
        guard let date else { return nil }
        switch TranscriptTimeSeparator.style(previous: previousDate, current: date, calendar: calendar) {
        case .none: return nil
        case .time: return timeOnlyFormatter.string(from: date)
        case .dateAndTime: return dateAndTimeFormatter.string(from: date)
        }
    }

    private static let timeOnlyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    private static let dateAndTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    /// The line heights a visual clamp is capped by, read off the same fonts the views draw with.
    /// Resolved here rather than written down as constants: a clamp measured from one number and
    /// drawn from another is exactly the disagreement precomputed heights exist to rule out.
    private static func layoutMetrics(for environment: MeasurementEnvironment) -> MessageLayoutMetrics {
        MessageLayoutMetrics(
            blockSpacing: TranscriptContentMetrics.blockSpacing,
            activityLineHeight: TextKitBlockMeasurer.codeLineHeight(for: environment),
            proseLineHeight: TextKitBlockMeasurer.proseLineHeight(for: environment),
            trailerLineHeight: TextKitBlockMeasurer.trailerLineHeight(for: environment))
    }

    // MARK: - Open items inside replies

    /// Re-measures the rows whenever the session's items change (a card appears, is picked or
    /// closes, wherever that happened) or the answer lines of its draft do. A keystroke that
    /// leaves the answer lines as they were re-measures nothing. Same recursive re-registration as
    /// `observePendingBubbles`.
    private func observeOpenItems() {
        guard let sessionItems else { return }
        withObservationTracking {
            _ = sessionItems.items(ofSession: sessionID)
            _ = drafts?.draftText(for: sessionID)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                let answers = self.currentDraftAnswers()
                let items = sessionItems.items(ofSession: self.sessionID)
                if answers != self.draftAnswers || items != self.observedItems {
                    self.draftAnswers = answers
                    self.observedItems = items
                    self.openItemsChanged()
                }
                self.observeOpenItems()
            }
        }
    }

    private func currentDraftAnswers() -> [String: String] {
        AnswerLines.itemAnswers(in: drafts?.draftText(for: sessionID) ?? "")
    }

    /// A card changing height is a height change like any other: anchored on the row at the top
    /// of the viewport, or kept on the bottom for a reader following the live edge.
    private func openItemsChanged() {
        recomputeRows(applying: edgeFollow.isPinned ? .stickToBottomIfPinned : .compensateFromTopVisibleRow)
    }

    private func inlineItemContext() -> InlineItemContext {
        guard let sessionItems, sessionItems.mayDecide else { return InlineItemContext(mayDecide: false, listed: nil) }
        return InlineItemContext(
            mayDecide: true, listed: sessionItems.items(ofSession: sessionID),
            draft: drafts?.draftText(for: sessionID) ?? "", reopened: reopenedItems)
    }

    private func toggleReopened(_ id: String) {
        if reopenedItems.remove(id) == nil { reopenedItems.insert(id) }
        // The same anchoring path as opening any other card in a row.
        recomputeRows(applying: .compensateFromTopVisibleRow)
    }

    /// What each loaded row's open items show: the ones its reply embeds, by `{{D<n>}}` or
    /// `{{S<n>}}` line or as a decision block.
    private func rowItems(for messages: [Message]) -> [Int: [OpenItemPlace: InlineItemDisplay]] {
        let context = inlineItemContext()
        var result: [Int: [OpenItemPlace: InlineItemDisplay]] = [:]
        for message in messages where message.type == .assistant {
            guard let content = message.content else { continue }
            let places: [DecisionMarkers.Embedded]
            if let known = embeddedItems[message.id], known.content == content {
                places = known.places
            } else {
                places = DecisionMarkers.places(in: content)
                embeddedItems[message.id] = (content, places)
            }
            guard !places.isEmpty else { continue }
            var displays: [OpenItemPlace: InlineItemDisplay] = [:]
            for embedded in places {
                displays[embedded.place] = context.display(
                    for: embedded.place, blockText: embedded.blockText, inMessage: message.id)
            }
            result[message.id] = displays
        }
        return result
    }

    /// What the items inside this transcript's replies ask of it; `nil` while items cannot be
    /// read, when the places are the marker text.
    private func inlineItemActions() -> InlineItemActions? {
        guard let sessionItems, sessionItems.mayDecide else { return nil }
        return InlineItemActions(toggleReopened: { [weak self] id in self?.toggleReopened(id) })
    }

    // MARK: - Search: find / locate / reveal / mark

    /// A guest reads their own answers without the labels.
    var hidesAnswerLabels = false

    /// The session's loaded messages, as this reader reads them.
    private var loadedMessages: [Message] { asRead(store.messages[sessionID] ?? []) }

    private func asRead(_ messages: [Message]) -> [Message] {
        hidesAnswerLabels ? messages.map(MessageRouting.withoutAnswerLabels) : messages
    }

    private func asRead(_ message: Message) -> Message {
        hidesAnswerLabels ? MessageRouting.withoutAnswerLabels(message) : message
    }

    /// Every occurrence of the current query inside `messageId`'s own rendered text, computed
    /// on demand from whatever is already loaded — never a precomputed array over the whole
    /// window, which is exactly the cost this design avoids. `TranscriptSearchIndex` still does
    /// the counting; only its SCOPE changed, from "the whole loaded window" to "one message at a
    /// time". Empty whenever there is no needle (kind mode has none to paint — matching the
    /// web's own `useSearchHighlight`, which clears rather than paints when `needle` is empty) or
    /// the message is not one `matchedIds` already says matches.
    private func searchHighlights(forMessageId messageId: Int) -> [TranscriptSearchHit] {
        guard searchState.isActive, !searchState.query.isEmpty, searchState.matchedIds.contains(messageId),
            let message = loadedMessages.first(where: { $0.id == messageId })
        else { return [] }
        return TranscriptSearchIndex.hits(in: [message], query: searchState.query).hits
    }

    /// Which of `hits` (already scoped to one message by ``searchHighlights(forMessageId:)``) is
    /// the current one, by ordinal — never by re-deriving "current" from anything else, since the
    /// ordinal `searchState.inner` already holds is the single source of truth for it.
    private func currentSearchHit(forMessageId messageId: Int, among hits: [TranscriptSearchHit])
        -> TranscriptSearchHit?
    {
        guard messageId == searchState.currentMessageId, let ordinal = searchState.inner?.ordinal,
            hits.indices.contains(ordinal)
        else { return nil }
        return hits[ordinal]
    }

    /// Recursive `withObservationTracking` registration — the standard way to react to an
    /// `@Observable` outside a SwiftUI view body. Every access inside the tracking closure is
    /// what is watched; `onChange` fires once per mutation and has to re-register itself to keep
    /// watching, or the second keystroke would go unnoticed.
    private func observeSearchState() {
        withObservationTracking {
            _ = searchState.isActive
            _ = searchState.query
            _ = searchState.kind
            _ = searchState.pendingStep
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.handleSearchStateChange()
                self?.observeSearchState()
            }
        }
    }

    private func handleSearchStateChange() {
        if searchState.isActive, !hasBegunCurrentSearchSession {
            hasBegunCurrentSearchSession = true
            searchOpenedAtMessageId = topVisibleRowId()
        } else if !searchState.isActive, hasBegunCurrentSearchSession {
            hasBegunCurrentSearchSession = false
            lastSearchedQuery = nil
            lastSearchedKind = nil
            findDebounceTask?.cancel()
            hitIds = []
            clearSearchHighlighting()
            // Supersedes any `runFind`/`landOn` still in flight — mirrors the web's own `clear()`
            // bumping `tokenRef`. Without this, a find that resolves after Done is tapped still
            // passes its token check and drives a `locate` + scroll on a closed search bar.
            findToken += 1
        }

        if searchState.query != lastSearchedQuery || searchState.kind != lastSearchedKind {
            scheduleFind()
        }

        if let step = searchState.consumePendingStep() {
            Task { [weak self] in await self?.performStep(step) }
        }
    }

    private func scheduleFind() {
        lastSearchedQuery = searchState.query
        lastSearchedKind = searchState.kind
        findDebounceTask?.cancel()
        let query = searchState.query
        guard query.isEmpty || query.count >= Self.minQueryLength || searchState.kind != nil else {
            // Below the trigram floor — no recall the index could have served anyway, so this
            // never reaches the server. Same "nothing to search" outcome `runFind()` gives an
            // empty query, without paying for the round trip.
            hitIds = []
            searchState.clearResults()
            reconfigureVisibleCells()
            return
        }
        findDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: Self.findDebounce)
            guard !Task.isCancelled else { return }
            await self?.runFind()
        }
    }

    /// `find`: asks the server for every id matching the query/kind, then lands on the first hit
    /// at or after where the reader is (search-virtualization design) — never a long journey to
    /// the oldest hit, the same convention the client-only version always used.
    private func runFind() async {
        let query = searchState.query
        let kind = searchState.kind
        findToken += 1
        let token = findToken

        // Instant highlight: whatever is already loaded and matches, painted the moment the
        // request is sent rather than once it answers. Kind mode has no client-side equivalent —
        // there is no needle to scan the loaded window for.
        let instant: Set<Int> =
            query.isEmpty
            ? []
            : Set(
                TranscriptSearchIndex.hits(
                    in: TranscriptStore.displayMessages(loadedMessages), query: query
                )
                .hits.map(\.messageId))
        searchState.beginFind(instantMatchedIds: instant)
        reconfigureVisibleCells()

        guard !query.isEmpty || kind != nil else {
            hitIds = []
            searchState.clearResults()
            reconfigureVisibleCells()
            return
        }

        do {
            let result = try await apiClient.findMessages(
                sessionId: sessionID, q: query.isEmpty ? nil : query, kind: kind?.rawValue,
                limit: TranscriptSearchIndex.maxHits)
            guard token == findToken else { return }  // a newer query/kind superseded this one
            hitIds = result.messageIds
            // Always the server's list, text mode included — see `applyFindResult`'s own doc
            // comment for why keeping the pre-fetch instant preview here was a real bug.
            searchState.applyFindResult(total: result.total, capped: result.capped, serverMatchedIds: result.messageIds)
            reconfigureVisibleCells()
            guard !result.messageIds.isEmpty else { return }
            var startIndex = 0
            if let openedAt = searchOpenedAtMessageId {
                if let forward = result.messageIds.firstIndex(where: { $0 >= openedAt }) {
                    startIndex = forward
                } else {
                    startIndex = result.messageIds.count - 1
                }
            }
            await landOn(index: startIndex, direction: .forward)
        } catch {
            guard token == findToken else { return }
            searchState.setError((error as? PaiError)?.userMessage ?? "Search failed")
        }
    }

    private enum StepDirection { case forward, backward }

    /// Lands on `hitIds[index]`: `locate`s it, counts its occurrences in the loaded, rendered
    /// text, reveals, and commits the new position.
    private func landOn(index: Int, direction: StepDirection) async {
        guard hitIds.indices.contains(index) else { return }
        let messageId = hitIds[index]
        let token = findToken
        beginJump()
        let (loaded, replaced) = await locate(messageId)
        guard token == findToken else { return }  // a newer step/search superseded this one
        guard loaded else {
            // A hit the server listed a moment ago is now gone (a reingest) — dropped rather
            // than retried, since a server-derived hit's own contract is "not here" means
            // "gone", not "not yet". Left where it was; the next explicit step tries its
            // neighbour.
            return
        }

        let query = searchState.query
        if !query.isEmpty, let message = loadedMessages.first(where: { $0.id == messageId }) {
            let hits = TranscriptSearchIndex.hits(in: [message], query: query).hits
            if !hits.isEmpty {
                let ordinal = direction == .backward ? hits.count - 1 : 0
                searchState.commitLanding(outerIndex: index, messageId: messageId, inner: (ordinal, hits.count))
                await revealHit(hits[ordinal], animated: !replaced)
                return
            }
        }
        // A kind hit, or a text hit that counted to zero here (the term sat in a field the
        // client does not render) — still a row-level landing, no inner counter.
        searchState.commitLanding(outerIndex: index, messageId: messageId, inner: nil)
        revealRow(messageId, ringAsDeepLink: false, animated: !replaced)
    }

    /// The inner ordinal steps first; the outer cursor only advances once it runs out, wrapping
    /// around the hit list the same way the stepping chevrons always have — the decision itself
    /// is `TranscriptSearchState`'s own pure function, this only ever executes it.
    private func performStep(_ step: TranscriptSearchState.PendingStep) async {
        let decision =
            step == .next ? searchState.next(hitCount: hitIds.count) : searchState.previous(hitCount: hitIds.count)
        switch decision {
        case .none:
            return
        case .innerOnly(let ordinal):
            beginJump()
            searchState.stepInner(to: ordinal)
            guard let messageId = searchState.currentMessageId,
                let message = loadedMessages.first(where: { $0.id == messageId })
            else { return }
            let hits = TranscriptSearchIndex.hits(in: [message], query: searchState.query).hits
            guard hits.indices.contains(ordinal) else { return }
            await revealHit(hits[ordinal])
        case .outerIndex(let index):
            await landOn(index: index, direction: step == .next ? .forward : .backward)
        }
    }

    /// Hands the current hold over to a jump — a search landing, a step, or a deep link resolving
    /// — rather than letting it inherit whatever `.initialLoad` began. `TranscriptHoldKind.jump`
    /// existed for exactly this and was never actually driven (a definition with no call site), so
    /// the SSE `init` settle kept reasserting the stale `.bottom`/`.restore` hold and yanked the
    /// reader back after every jump, worst of all right after a push notification's own jump.
    /// Releasing outright rather than beginning a new hold is correct, not merely simpler: "no
    /// settle hold" is the whole point of a jump once the layout precomputes every height
    /// synchronously (`native.md`'s own note on this) — `scrollToTarget`'s one write lands exactly,
    /// and a hold left active only fights it.
    @discardableResult
    private func beginJump() -> Int {
        jumpToken += 1
        viewSwitch.forget()
        holdController.release()
        edgeFollow = EdgeFollowLatch(isPinned: false)
        return jumpToken
    }

    /// `TranscriptStore.locate` (merge-or-replace, and the retry ladder), plus the one thing only
    /// this controller can do: settle the rows a merge or replace just changed, so the caller
    /// reads fresh `rows`/`layout` the moment this returns.
    ///
    /// `replaced` tells the caller whether the window was replaced outright rather than merged —
    /// every row on screen is then fresh and unmeasured a moment ago, so `scrollToTarget` must
    /// write the landing absolutely rather than animate a 20,000pt scroll across content that
    /// just changed out from under it (the flicker of content changing under the reader).
    private func locate(_ messageId: Int, retryLadder: [Duration] = []) async -> (loaded: Bool, replaced: Bool) {
        let outcome = await store.locate(
            messageId, sessionId: sessionID, retryLadder: retryLadder, fetchAround: fetchAroundPage)
        switch outcome {
        case .alreadyLoaded:
            return (true, false)
        case .notFound:
            return (false, false)
        case .merged, .replaced:
            await settleRows()
            return (true, outcome == .replaced)
        }
    }

    /// Recomputes rows and waits for the layout it produces to actually land, rather than
    /// returning as soon as the call is made — `reveal`'s whole "no settle hold" claim
    /// depends on the caller seeing FRESH `rows`/`layout` the instant this
    /// returns, not a moment later on some other run-loop turn.
    private func settleRows() async {
        guard measurementWidth() > 0 else { return }
        await withCheckedContinuation { continuation in
            recomputeRows(applying: .compensateFromTopVisibleRow) { continuation.resume() }
        }
    }

    /// Opens the hit's card if it is collapsed FIRST, and only scrolls once that settles — the
    /// ordering that makes "no settle hold" true at all: nothing changes height after the
    /// landing frame, because nothing can. Then reads the live viewport's own 30%-lead at the
    /// moment of the scroll itself, never a value computed earlier — a keyboard or safe-area
    /// change in between is what used to land it wrong.
    ///
    /// `animated` is `false` after a `locate` that replaced the window (see `locate`'s own doc
    /// comment) — every row on screen is fresh a moment after `reloadData()`, so animating across
    /// it is a flicker, not a smooth scroll.
    private func revealHit(_ hit: TranscriptSearchHit, animated: Bool = true) async {
        // A hit past the preview is not in the DOM until its own card is open, so reveal it
        // first and let the row settle at its new height before anything is positioned.
        let revealKey = RevealKey(messageId: hit.messageId, cardIndex: hit.cardIndex)
        if !revealed.contains(revealKey) {
            revealed.insert(revealKey)
            await settleRows()
        }
        let width = measurementWidth()
        guard width > 0 else { return }
        guard let index = rows.firstIndex(where: { $0.id == hit.messageId }), let message = rows[index].message else {
            // Inside folded work: the line stands for it.
            if conversation != nil { revealRow(hit.messageId, ringAsDeepLink: false, animated: animated) }
            return
        }
        let environment = MeasurementEnvironment(
            sizeCategoryToken: traitCollection.preferredContentSizeCategory.rawValue)
        let metrics = Self.layoutMetrics(for: environment)
        var blockOffset =
            TranscriptRowLayout.blockOffset(
                cardIndex: hit.cardIndex, blockIndex: hit.blockIndex, for: message, width: width,
                environment: environment, isRevealed: revealResolver(forMessageId: hit.messageId),
                measurer: measurer, cache: cache, metrics: metrics,
                hasTimeSeparator: rows[index].timeSeparator != nil,
                itemDisplays: rows[index].openItems) ?? 0
        // A row can run to thousands of points and one block inside it can run to hundreds of
        // lines on its own — landing on the block's own top still leaves a hit on line 300 far
        // below the viewport. A code block (never wraps) adds its hit line's offset; an expanded
        // Thinking card (`.preformattedText`, wraps) adds the offset of the wrapped line holding
        // the hit, laid out at the width the block draws at. Every other block lands on its own
        // top, which is close enough for short wrapping blocks.
        let isRevealed = revealResolver(forMessageId: hit.messageId)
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
        scrollToTarget(messageId: hit.messageId, blockOffset: blockOffset, animated: animated)
        reconfigureVisibleCells()
    }

    /// The wrapping text inside `cardIndex`/`blockIndex`'s block and the register its card draws
    /// in (which sets the width it wraps at), or `nil` when that block is not a
    /// `.preformattedText` block — the expanded Thinking card's body.
    private func preformattedBlock(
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
    private func codeBlockText(
        forMessage message: Message, cardIndex: Int, blockIndex: Int, isRevealed: (Int) -> Bool
    ) -> String? {
        let cards = TranscriptRowPlan.cards(for: message, isRevealed: isRevealed)
        guard cards.indices.contains(cardIndex), cards[cardIndex].blocks.indices.contains(blockIndex),
            case .codeBlock(_, let code) = cards[cardIndex].blocks[blockIndex]
        else { return nil }
        return code
    }

    /// Lands on the row's own top (minus the 30%-from-top lead) — the honest position for a
    /// target with no specific text occurrence: a kind hit, or a deep link, whose target is the
    /// whole message rather than one range inside it. `ringAsDeepLink` draws the deep-link ring
    /// instead of a search highlight, matching which caller this is. `animated` — see
    /// `revealHit`'s own doc comment.
    private func revealRow(_ messageId: Int, ringAsDeepLink: Bool, animated: Bool = true) {
        scrollToTarget(messageId: messageId, blockOffset: 0, animated: animated)
        if ringAsDeepLink {
            beginDeepLinkHighlight(for: messageId)
        } else {
            reconfigureVisibleCells()
        }
    }

    /// A row can run to thousands of points, so scrolling only to its top would not bring a hit
    /// deep inside it on screen. Lands a third of the way down the viewport rather than flush at
    /// the top, leaving room to read what comes before it (the web's own `SEARCH_ROW_LEAD`).
    ///
    /// No settle hold: the layout precomputes every row height synchronously before this ever
    /// runs, so this one write lands exactly, PROVIDED the caller already settled any height
    /// change (`revealHit`'s own expand-first step) and this reads the viewport live, which is
    /// exactly what it does.
    ///
    /// `messageId` may have no row of its own at all (a boundary id whose message routes
    /// `.hidden`/`.none` — `TranscriptLanding`'s own doc comment) — landing on the nearest
    /// following row instead of silently doing nothing. `blockOffset` only means anything for the
    /// exact row it was measured against, so a substituted landing ignores it.
    ///
    /// Returns whether it scrolled at all — `false` when nothing loaded sits at or past the target.
    @discardableResult
    private func scrollToTarget(messageId: Int, blockOffset: Double, animated: Bool) -> Bool {
        guard let landingId = rowId(showing: messageId),
            let rowTop = layout.offsetTop(forRowId: landingId)
        else { return false }
        let effectiveBlockOffset = landingId == messageId ? blockOffset : 0
        let lead = collectionView.bounds.height * 0.3
        let target = max(0, min(maxContentOffsetY(), CGFloat(rowTop + effectiveBlockOffset) - lead))
        // Released before the write, not after: the write itself reports scroll samples, and one
        // clamped onto the bottom reports being at the edge.
        edgeFollow = EdgeFollowLatch(isPinned: false)
        readerMotion.appScrolled()
        collectionView.setContentOffset(CGPoint(x: 0, y: target), animated: animated)
        updateJumpToLatestVisibility()
        return true
    }

    private func clearSearchHighlighting() {
        reconfigureVisibleCells()
    }

    /// The row a message is seen in: its own, the line that folds it, or the next one when it has none
    /// at all (``TranscriptLanding``).
    private func rowId(showing messageId: Int) -> Int? {
        TranscriptLanding.rowId(forTarget: conversation?.showing(messageId) ?? messageId, in: rows.map(\.id))
    }

    /// The index of the row a reader who was at the message is at. In the full view only the
    /// message's own.
    private func rowIndex(at messageId: Int) -> Int? {
        if let index = rows.firstIndex(where: { $0.id == messageId && $0.message != nil }) { return index }
        guard let conversation, let row = conversation.at(messageId) else { return nil }
        let shown = TranscriptLanding.rowId(forTarget: row, in: rows.map(\.id))
        return rows.firstIndex { $0.id == shown }
    }

    /// Whether the message, or the line that folds it, is the one a link or a search stands on.
    private func isRinged(_ rowId: Int) -> Bool {
        [highlightedMessageId, searchState.currentMessageId].contains { messageId in
            messageId.map { conversation?.showing($0) ?? $0 } == rowId
        }
    }

    /// Forces every visible cell to redraw with whatever it should show right now — search
    /// highlighting turning on or off, or the deep-link ring beginning or fading. Shared by both
    /// rather than each keeping its own copy, since a cell's `UIHostingConfiguration` closure
    /// (`cellForItemAt`) already reads every one of these flags fresh on every call.
    private func reconfigureVisibleCells() {
        let visible = collectionView.indexPathsForVisibleItems
        if !visible.isEmpty { collectionView.reconfigureItems(at: visible) }
    }

    // MARK: - Applying a new row list

    private func apply(_ newRows: [TranscriptRow], intent: UpdateIntent, onSettled: (() -> Void)? = nil) {
        let oldIds = rows.map(\.id)
        let newIds = newRows.map(\.id)
        let delta = RowDelta.compute(old: oldIds, new: newIds)

        switch intent {
        case .initialLoad(let target):
            pendingInitialLoad = nil
            commitRows(newRows)
            collectionView.reloadData()
            // `scrollToItem` right after `reloadData()` runs before the new layout's `prepare()`
            // has — forcing it here is the usual guard against landing at the wrong place, or not
            // moving at all.
            collectionView.layoutIfNeeded()
            switch target {
            case .bottom:
                edgeFollow = EdgeFollowLatch(isPinned: true)
                scrollToBottom(animated: false)
                holdController.begin(.bottom)
            case .message(let id), .lastSeen(let id):
                var index = rowIndex(at: id)
                if conversation != nil, case .lastSeen = target, index == rows.count - 1 {
                    // What arrived since is folded into the row last seen: nothing below it is unread.
                    index = nil
                }
                if let index {
                    edgeFollow = EdgeFollowLatch(isPinned: false)
                    readerMotion.appScrolled()
                    if case .lastSeen = target {
                        collectionView.scrollToItem(
                            at: IndexPath(item: index, section: 0), at: .bottom, animated: false)
                        holdController.begin(.lastSeen(messageId: rows[index].id))
                    } else {
                        collectionView.scrollToItem(at: IndexPath(item: index, section: 0), at: .top, animated: false)
                        holdController.begin(.restore(messageId: rows[index].id))
                    }
                } else {
                    // The row named by the restore target isn't in this load after all — the
                    // display filter can drop it even though `loadedMessageIds` at bootstrap said
                    // it was there. The bottom is the same predictable fallback
                    // `TranscriptRestore.target` itself uses when it cannot honour an anchor.
                    edgeFollow = EdgeFollowLatch(isPinned: true)
                    scrollToBottom(animated: false)
                    holdController.begin(.bottom)
                }
            case .deepLink(let id):
                // No hold, for the reason `beginJump()` gives a search landing: every height is
                // precomputed before this frame, so the one write lands exactly. `scrollToTarget`
                // also leaves the edge-follow latch released.
                if scrollToTarget(messageId: id, blockOffset: 0, animated: false) {
                    beginDeepLinkHighlight(for: id)
                } else {
                    // Nothing loaded sits at or past the target — the same predictable bottom an
                    // unresolvable restore falls back to.
                    edgeFollow = EdgeFollowLatch(isPinned: true)
                    scrollToBottom(animated: false)
                    holdController.begin(.bottom)
                }
            }
            // The restore is written; from here a scroll is the reader's position.
            Self.positions.finishLanding(sessionId: sessionID)
            updateJumpToLatestVisibility()
            return

        case .viewChange(let landing):
            applyViewChange(newRows, landing: landing)
            onSettled?()

        case .compensateFromTopVisibleRow:
            var anchorId = topVisibleRowId()
            var anchorOffsetBefore = anchorId.flatMap { layout.offsetTop(forRowId: $0) }
            if let conversation, let top = anchorId {
                // Folded, the top row itself can go: a note shown for itself joins the work an older
                // page brings. The first row on screen that stays is held instead, or the line where
                // the top row was.
                if let staying = firstVisibleRowId(among: Set(newIds)) {
                    anchorId = staying
                    anchorOffsetBefore = layout.offsetTop(forRowId: staying)
                } else {
                    anchorId = conversation.showing(top)
                }
            }
            if let anchorId, let anchorOffsetBefore {
                // 🚨 The anchor is the row's CONTENT, not its cell. A separator lives inside the
                // cell, above the first card, so a row that gains or loses one has its content
                // move within a cell the layout compensated perfectly — and the row this happens
                // to is the one most likely to be the anchor, since an older page arrives exactly
                // when the reader has reached the top of what is loaded. Biasing the recorded
                // offset by the difference makes the layout's own delta land on the content.
                let separatorDelta =
                    separatorHeight(forRowId: anchorId, in: rows)
                    - separatorHeight(forRowId: anchorId, in: newRows)
                layout.pendingAnchor = (
                    id: anchorId, offsetTopBeforeUpdate: anchorOffsetBefore + separatorDelta
                )
            }
            applyDelta(delta, newRows: newRows, oldCount: oldIds.count) { [weak self] in
                self?.reassertHoldIfNeeded()
                onSettled?()
            }

        case .stickToBottomIfPinned:
            edgeFollow.recordWindow(hasNewer: store.window(for: sessionID).hasNewer)
            let shouldStick = edgeFollow.isPinned
            let settle: () -> Void = { [weak self] in
                guard let self else { return }
                if self.reassertHoldIfNeeded() { return }
                // Not following: the reader stays put, and content growing below them is what
                // the jump-to-latest control exists to say — without a scroll, nothing else
                // would re-evaluate it.
                guard shouldStick else { return self.updateJumpToLatestVisibility() }
                self.scrollToBottom(animated: true)
            }
            // A pass that changed nothing — a status event, or the second pass the pending-bubble
            // observation makes for a batch already applied — has nothing to redraw. Going on
            // would reconfigure every visible cell for it.
            guard newRows != rows else { return settle() }
            applyDelta(delta, newRows: newRows, oldCount: oldIds.count, completion: settle)

        case .trimmedHeadWhileFollowing:
            // Without animation, then one immediate write to the bottom in the same run-loop turn,
            // so no frame shows the shortened list at the old offset — rather than depending on
            // whether a delete-only update consults the layout's anchor.
            layout.pendingAnchor = nil
            UIView.performWithoutAnimation {
                applyDelta(delta, newRows: newRows, oldCount: oldIds.count, completion: nil)
            }
            collectionView.layoutIfNeeded()
            scrollToBottom(animated: false)
            updateJumpToLatestVisibility()
            onSettled?()
        }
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
    private func applyDelta(
        _ delta: RowDelta, newRows: [TranscriptRow], oldCount: Int, completion: (() -> Void)?
    ) {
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
            // runs for those. `reconfigureItems(at:)` re-runs `cellForItemAt` for the cells
            // currently mounted, which is what actually redraws a card's content —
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
            let visible = collectionView.indexPathsForVisibleItems
            if !visible.isEmpty {
                collectionView.reconfigureItems(at: visible)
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

        case .prepended(let count):
            let indexPaths = (0..<count).map { IndexPath(item: $0, section: 0) }
            collectionView.performBatchUpdates({
                self.commitRows(newRows)
                collectionView.insertItems(at: indexPaths)
            }) { _ in completion?() }

        case .headRemoved(let count):
            let indexPaths = (0..<count).map { IndexPath(item: $0, section: 0) }
            collectionView.performBatchUpdates({
                self.commitRows(newRows)
                collectionView.deleteItems(at: indexPaths)
            }) { _ in completion?() }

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

        case .replaced:
            // Same reasoning as the count-mismatch fallback above: this reload discards whatever
            // update set `.pendingAnchor`, so the anchor must not survive it either.
            let anchor = layout.pendingAnchor
            layout.pendingAnchor = nil
            let offsetBefore = collectionView.contentOffset.y
            self.commitRows(newRows)
            collectionView.reloadData()
            if conversation != nil, let anchor {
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
    private func commitRows(_ newRows: [TranscriptRow]) {
        rows = newRows
        layout.rows = newRows.map { TranscriptLayout.Row(id: $0.id, height: $0.height) }
    }

    /// One immediate write by the app itself, within what there is to scroll.
    private func scrollTo(_ offset: CGFloat) {
        readerMotion.appScrolled()
        let lowest = -collectionView.adjustedContentInset.top
        collectionView.setContentOffset(
            CGPoint(x: 0, y: max(lowest, min(maxContentOffsetY(), offset))), animated: false)
    }

    private func scrollToBottom(animated: Bool) {
        guard !rows.isEmpty else { return }
        readerMotion.appScrolled()
        collectionView.scrollToItem(at: IndexPath(item: rows.count - 1, section: 0), at: .bottom, animated: animated)
    }

    private func measurementWidth() -> Double {
        let width = view.bounds.width - view.safeAreaInsets.left - view.safeAreaInsets.right
        return Double(max(0, width - layout.horizontalInset(in: width) * 2))
    }

    // MARK: - The two views

    /// Shows `next`, the message being read staying where it is (``TranscriptViewSwitch``).
    ///
    /// The full view lays out every loaded message, and the conversation can have loaded a whole day:
    /// it gets the stretch around the message the reader comes to, the size of the page a session
    /// opens with, and the conversation gets the rest back.
    func show(_ next: TranscriptView) {
        guard next != shownView else { return }
        let landing = leaveView()
        if next == .everything {
            let around = landing?.messageId ?? store.maxMessageId(for: sessionID)
            if let around, hasLanded {
                setAside =
                    store.cutAround(
                        around, sessionId: sessionID, keep: TranscriptStore.tailLimit,
                        whenOver: TranscriptStore.liveWindowLimit) ?? setAside
            }
        } else if let stretch = setAside {
            store.widen(with: stretch, sessionId: sessionID)
            setAside = nil
        }
        shownView = next
        collectionView.alwaysBounceVertical = next == .conversation
        // Without a landing nothing is on screen yet, and the one this open is still making places it.
        guard let landing else { return recomputeRows(applying: .stickToBottomIfPinned) }
        recomputeRows(applying: .viewChange(landing))
    }

    /// Where the reader comes to in the other view, read off what is on screen; `nil` before this
    /// open has landed.
    private func leaveView() -> TranscriptViewLanding? {
        guard hasLanded, !isResolvingLanding, !rows.isEmpty, measurementWidth() > 0 else { return nil }
        let folded = conversation ?? Conversation(of: store.messages[sessionID] ?? [], reading: asRead)
        return viewSwitch.leave(
            shownView, isFollowing: edgeFollow.isPinned, top: topVisibleRowId().flatMap(placeOnScreen),
            readable: readableRows(), conversation: folded, isLoaded: { store.isLoaded($0, sessionId: sessionID) })
    }

    /// Where a row's content is, below the top of the viewport: a time above it is not part of what is
    /// read, and the two views do not draw the same ones.
    private func placeOnScreen(ofRow id: Int) -> TranscriptRowPosition? {
        guard let top = layout.offsetTop(forRowId: id) else { return nil }
        return TranscriptRowPosition(
            messageId: id, offset: Double(top - viewportTop) + separatorHeight(forRowId: id, in: rows))
    }

    private var viewportTop: CGFloat { collectionView.contentOffset.y + collectionView.adjustedContentInset.top }

    /// The rows of which enough shows to be read, top to bottom.
    private func readableRows() -> [TranscriptRowPosition] {
        guard let top = topVisibleRowId(), let start = rows.firstIndex(where: { $0.id == top }) else { return [] }
        let height = Double(
            collectionView.bounds.height - collectionView.adjustedContentInset.top
                - collectionView.adjustedContentInset.bottom)
        var readable: [TranscriptRowPosition] = []
        for row in rows[start...] {
            guard let place = placeOnScreen(ofRow: row.id), place.offset < height else { break }
            let end = place.offset + row.height - separatorHeight(forRowId: row.id, in: rows)
            if min(end, height) - max(place.offset, 0) >= TranscriptViewSwitch.readableHeight { readable.append(place) }
        }
        return readable
    }

    /// The other view's rows, placed in one write: every height is known before the frame, so there is
    /// nothing to settle and nothing to hold.
    private func applyViewChange(_ newRows: [TranscriptRow], landing: TranscriptViewLanding) {
        layout.pendingAnchor = nil
        holdController.release()
        UIView.performWithoutAnimation {
            commitRows(newRows)
            collectionView.reloadData()
            collectionView.layoutIfNeeded()
        }
        var landedLine: Int?
        if case .at(let place, let ring) = landing, let index = rowIndex(at: place.messageId),
            let top = layout.offsetTop(forRowId: rows[index].id)
        {
            let content = top + CGFloat(separatorHeight(forRowId: rows[index].id, in: rows) - place.offset)
            scrollTo(content - collectionView.adjustedContentInset.top)
            // The folded list below the message can be shorter than the screen, which leaves the reader
            // at its end: that is following, as standing at the end is everywhere else.
            let isAtEnd = maxContentOffsetY() - collectionView.contentOffset.y <= EdgeFollowLatch.repinThreshold
            edgeFollow = EdgeFollowLatch(isPinned: isAtEnd && !store.window(for: sessionID).hasNewer)
            if ring { landedLine = rows[index].id }
        } else {
            edgeFollow = EdgeFollowLatch(isPinned: !store.window(for: sessionID).hasNewer)
            scrollToBottom(animated: false)
        }
        if let landedLine { beginDeepLinkHighlight(for: landedLine) } else { clearDeepLinkHighlight() }
        updateJumpToLatestVisibility()
    }

    // MARK: - Anchoring

    /// The row currently at the top of the viewport, from the layout's last completed `prepare()`
    /// — read before any mutation, never after.
    ///
    /// Rows are laid out top-to-bottom with a monotonically increasing offset (`TranscriptLayout`
    /// never reorders or overlaps them), so a binary search finds the last one whose top is at or
    /// above the viewport's own top edge in O(log n) — this runs on every `scrollViewDidScroll`,
    /// the one place on the transcript path that is on the main thread inside a scroll callback,
    /// so an O(rows-above-the-fold) scan is the one place it could show up as stutter.
    private func topVisibleRowId() -> Int? {
        guard !rows.isEmpty else { return nil }
        let top = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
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
    private func firstVisibleRowId(among ids: Set<Int>) -> Int? {
        guard let top = topVisibleRowId(), let start = rows.firstIndex(where: { $0.id == top }) else { return nil }
        let bottom = collectionView.contentOffset.y + collectionView.bounds.height
        return rows[start...].prefix { (layout.offsetTop(forRowId: $0.id) ?? .infinity) < bottom }
            .first { ids.contains($0.id) }?.id
    }

    /// Re-drives the held scroll target if a hold is active — the hold's entire purpose, since
    /// rows mounting or resizing while it is protecting a position otherwise move the reader off
    /// it. Re-extends the hold's own window too, matching ``TranscriptHold``'s doc comment ("call
    /// this every time the layout it is protecting settles again"). Returns whether it acted, so a
    /// caller with its own scroll for the same event can skip it rather than compete.
    @discardableResult
    private func reassertHoldIfNeeded() -> Bool {
        guard holdController.isActive, let hold = holdController.hold else { return false }
        holdController.extend()
        switch hold.kind {
        case .bottom:
            scrollToBottom(animated: false)
            return true
        case .restore(let messageId):
            guard let index = rows.firstIndex(where: { $0.id == messageId }) else { return false }
            readerMotion.appScrolled()
            collectionView.scrollToItem(at: IndexPath(item: index, section: 0), at: .top, animated: false)
            return true
        case .lastSeen(let messageId):
            guard let index = rows.firstIndex(where: { $0.id == messageId }) else { return false }
            readerMotion.appScrolled()
            collectionView.scrollToItem(at: IndexPath(item: index, section: 0), at: .bottom, animated: false)
            return true
        }
    }

    /// A stateless geometry check (`EdgeFollowLatch.isAtLiveEdge`'s own doc comment), deliberately
    /// not driven by `edgeFollow.isPinned` — a reader who scrolled up and drifted back close to the
    /// bottom without landing inside the latch's narrower re-pin threshold should still see the
    /// control disappear, since visually they are back at the edge.
    ///
    /// `|| hasNewer` on top of the geometry check (search-virtualization design, "a non-tail
    /// window has three obligations") — a window not at the true tail can sit at the bottom of
    /// what it has *loaded* while nowhere near the bottom of the conversation, and the geometry
    /// alone cannot tell the two apart.
    private func updateJumpToLatestVisibility() {
        let distance = maxContentOffsetY() - collectionView.contentOffset.y
        let atLiveEdge = EdgeFollowLatch.isAtLiveEdge(distanceFromBottom: Double(distance))
        jumpToLatestHostingController.view.isHidden = atLiveEdge && !store.window(for: sessionID).hasNewer
    }

    /// Reaches the true tail, not merely the bottom of whatever is loaded — `scrollToBottom` alone
    /// only does the latter, which after a `locate` into old history is not the end of the
    /// conversation (search-virtualization design's own note on `resetToTail`). Only pays for the
    /// reload when the window is not already at the tail; otherwise this is the cheap, no-network
    /// scroll it always was.
    private func jumpToLatestTapped() {
        edgeFollow = EdgeFollowLatch(isPinned: true)
        viewSwitch.forget()
        holdController.release()
        guard store.window(for: sessionID).hasNewer else {
            scrollToBottom(animated: true)
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                let entries = try await self.apiClient.getMessages(
                    sessionId: self.sessionID, page: .tail(limit: TranscriptStore.tailLimit))
                guard self.edgeFollow.isPinned else { return }  // a scroll away superseded this jump
                self.store.resetToTail(
                    sessionId: self.sessionID, entries: entries, requestedLimit: TranscriptStore.tailLimit)
                await self.settleRows()
                self.scrollToBottom(animated: true)
                self.updateJumpToLatestVisibility()
            } catch {
                // Best-effort, matching the web's own `jumpToLatest` — the control stays visible
                // and the reader can press it again.
            }
        }
    }

    private func maxContentOffsetY() -> CGFloat {
        max(
            0,
            collectionView.contentSize.height - collectionView.bounds.height
                + collectionView.adjustedContentInset.bottom)
    }

    private func recordCurrentAnchor() {
        guard let id = topVisibleRowId(), let offsetTop = layout.offsetTop(forRowId: id) else { return }
        let viewportOffset = offsetTop - collectionView.contentOffset.y
        let distance = maxContentOffsetY() - collectionView.contentOffset.y
        var lastSeen: TranscriptRowPosition?
        if EdgeFollowLatch.isAtLiveEdge(distanceFromBottom: Double(distance)),
            let newest = rows.last(where: { $0.message?.isPendingBubble != true }),
            let newestTop = layout.offsetTop(forRowId: newest.id)
        {
            // Folded, the newest message can be one its last row only stands for.
            lastSeen = TranscriptRowPosition(
                messageId: conversation?.newestId ?? newest.id,
                offset: Double(newestTop - collectionView.contentOffset.y))
        }
        let anchor = TranscriptAnchor(messageId: id, offset: Double(viewportOffset), lastSeen: lastSeen)
        // Refused before the landing and while leaving — see `positions`'s doc comment.
        guard Self.positions.record(anchor, sessionId: sessionID) else { return }
        scheduleReadPositionSave()
    }

    /// One request per burst of scrolling rather than one per frame — restarted on every new
    /// anchor, same shape as the web's `scheduleReadPositionSave`.
    private func scheduleReadPositionSave() {
        readPositionSaveTask?.cancel()
        readPositionSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.flushReadPositionSaveNow()
        }
    }

    /// Sends whatever is pending right now rather than waiting out the debounce — for the app
    /// backgrounding, or this controller being torn down, where the window might never otherwise
    /// elapse. Best-effort: the in-memory position and the next successful save stay the source
    /// of truth for this device: a lost write only costs a relaunch landing one scroll behind.
    private func flushReadPositionSaveNow() {
        readPositionSaveTask?.cancel()
        readPositionSaveTask = nil
        Self.sendPendingReadPosition(sessionID: sessionID, store: store, client: apiClient)
    }

    /// Nothing is sent when nothing was recorded since the last send. `hasNewer` is read live,
    /// not from whatever it was when the position was recorded — this can fire well after that
    /// scroll, and `loadNewer`'s catch-up can have settled the flag in between.
    private static func sendPendingReadPosition(sessionID: String, store: TranscriptStore, client: PaiApiClient) {
        guard let anchor = positions.takePendingSave(sessionId: sessionID) else { return }
        let payload = TranscriptAnchor.readPositionPayload(for: anchor, hasNewer: store.window(for: sessionID).hasNewer)
        Task { @MainActor in
            let ack = try? await client.putReadPosition(
                sessionId: sessionID, messageId: payload.messageId, offsetPx: payload.offsetPx,
                atBottom: payload.atBottom)
            if let savedAt = ack?.savedAt.flatMap(IsoTimestamp.date(from:)) {
                positions.recordSave(sessionId: sessionID, savedAt: savedAt)
            }
        }
    }

    #if DEBUG
        // MARK: - Debug bridge

        /// What `GET /transcript/landing` reports. Computed from the exact same calls this
        /// controller's own scroll and ring logic reads (`topVisibleRowId()`, `searchState`,
        /// `highlightedMessageId`) — never a shortcut invented for this route, per this repo's own
        /// rule that a debug endpoint must call the code the UI calls or it can report health while
        /// the screen is broken.
        struct LandingSnapshot: Encodable {
            let topVisibleRowId: Int?
            let contentOffsetY: Double
            let currentMessageId: Int?
            let highlightedMessageId: Int?
            let deepLinkLandedMessageId: Int?
            /// `edgeFollow.isPinned` — whether the next live event would carry the reader to the
            /// bottom. `nil` with no transcript on top.
            let isFollowingLiveEdge: Bool?
            /// Which of the two views is on screen, and what is loaded for it.
            var view: String?
            var loadedMessages: Int?
            var rows: Int?
        }

        func landingSnapshot() -> LandingSnapshot {
            LandingSnapshot(
                topVisibleRowId: topVisibleRowId(), contentOffsetY: Double(collectionView.contentOffset.y),
                currentMessageId: searchState.currentMessageId, highlightedMessageId: highlightedMessageId,
                deepLinkLandedMessageId: lastDeepLinkLandingId, isFollowingLiveEdge: edgeFollow.isPinned,
                view: shownView.rawValue, loadedMessages: store.messages[sessionID]?.count, rows: rows.count)
        }

        /// One row's laid-out height against the height the view actually draws to.
        ///
        /// The transcript places every row from an analytic height and never asks a cell its
        /// size, so a disagreement is invisible to every other check here and shows up only as
        /// the reader being dragged around — the failure the no-jump rule
        /// exists to rule out. `/markdown/measure` proves this for a markdown block; this proves
        /// it for a whole row, which is where the register's own chrome, the visual clamp and the
        /// trailer live.
        struct RowAgreement: Encodable {
            let messageId: Int
            let measured: Double
            let rendered: Double
            /// Zero is the only value that means the row is neither too short (content clips)
            /// nor wastefully tall.
            let delta: Double

            init(messageId: Int, measured: Double, rendered: Double) {
                self.messageId = messageId
                self.measured = measured
                self.rendered = rendered
                self.delta = measured - rendered
            }
        }

        /// Every loaded row, measured both ways. Reads the controller's own width, environment,
        /// cache and reveal state rather than values invented for this route — a report built
        /// from anything else could read healthy while the screen is wrong.
        func rowAgreementReport(limit: Int) -> [RowAgreement] {
            let width = measurementWidth()
            guard width > 0 else { return [] }
            let environment = currentEnvironment()
            let metrics = Self.layoutMetrics(for: environment)

            return rows.prefix(limit).compactMap { (row: TranscriptRow) -> RowAgreement? in
                if let line = workLine(row) {
                    return RowAgreement(
                        messageId: row.id, measured: row.height,
                        rendered: Self.drawnHeight(line.frame(width: width), width: width))
                }
                guard let message = row.message,
                    let measured = TranscriptRowLayout.height(
                        for: message, width: width, environment: environment,
                        isRevealed: revealResolver(forMessageId: row.id), measurer: measurer, cache: cache,
                        metrics: metrics, hasTimeSeparator: row.timeSeparator != nil,
                        itemDisplays: row.openItems)
                else { return nil }

                let content = TranscriptRowContent(
                    message: message,
                    cards: measuredCards(for: row),
                    metrics: metrics,
                    sessionID: sessionID,
                    apiClient: apiClient,
                    onToggleReveal: { _ in },
                    timeSeparator: row.timeSeparator
                )
                return RowAgreement(
                    messageId: row.id, measured: measured,
                    rendered: Self.drawnHeight(
                        content.frame(width: width).environment(store).environment(AppEnvironment.shared),
                        width: width))
            }
        }

        // MARK: - What only a running list can say about the two views

        /// Where a row's content stood on screen.
        struct Place: Encodable, Sendable {
            let view: String
            let row: Int?
            let offset: Double
            let isFollowing: Bool
            let loadedMessages: Int
            let rows: Int
        }

        /// One change of view and back, from one place.
        struct ThereAndBack: Encodable, Sendable {
            let from: Place
            let there: Place
            let back: Place
            /// The first message of the outgoing screen that the other view draws, and how far it moved;
            /// `nil` when only work was on screen.
            let keptMessage: Int?
            let keptMoved: Double?
            /// How far the row at the top of the screen is from where it was, after there and back.
            let backMoved: Double?
            /// The call itself, layout included, and until two frames later.
            let thereMs: Double
            let thereDrawnMs: Double
            let backMs: Double
        }

        /// Reading back through the whole session in the view on screen, page by page.
        struct ReadingBack: Encodable, Sendable {
            let pages: Int
            let seconds: Double
            /// The longest time without a frame while each page came in, first page first.
            let frameGapsMs: [Double]
            /// The furthest the row on screen moved while a page joined above it.
            let worstShift: Double
            let end: Place
        }

        /// Messages arriving one at a time.
        struct Arrivals: Encodable, Sendable {
            let count: Int
            let meanMs: Double
            let worstMs: Double
            /// The furthest the row at the top of the screen moved; 0 while following, where it has to.
            let worstShift: Double
            let distanceFromEnd: Double
            let end: Place
        }

        func place() -> Place {
            let top = topVisibleRowId()
            return Place(
                view: shownView.rawValue, row: top, offset: top.flatMap(placeOnScreen)?.offset ?? 0,
                isFollowing: edgeFollow.isPinned, loadedMessages: store.messages[sessionID]?.count ?? 0,
                rows: rows.count)
        }

        /// Scrolls as a finger does: through the delegate calls a drag makes.
        private func readerScroll(to offset: CGFloat) {
            scrollViewWillBeginDragging(collectionView)
            collectionView.setContentOffset(CGPoint(x: 0, y: max(0, min(maxContentOffsetY(), offset))), animated: false)
            scrollViewDidEndDragging(collectionView, willDecelerate: false)
        }

        /// Waits until no page is on its way and the list has been drawn since.
        private func settle() async {
            var quiet = 0
            for _ in 0..<600 where quiet < 6 {
                _ = await DebugFrames.next()
                let window = store.window(for: sessionID)
                quiet = isLoadingOlder || window.loadingOlder || window.loadingNewer ? 0 : quiet + 1
            }
        }

        private func milliseconds(_ work: () -> Void) -> Double {
            let began = CACurrentMediaTime()
            work()
            return (CACurrentMediaTime() - began) * 1000
        }

        /// Changes the view and back from `count` places spread over what is loaded, and from the end.
        func thereAndBack(places count: Int) async -> [ThereAndBack] {
            var readings: [ThereAndBack] = []
            let first = shownView
            let other: TranscriptView = first == .everything ? .conversation : .everything
            for index in 0...count {
                if index == count {
                    jumpToLatestTapped()
                    try? await Task.sleep(for: .seconds(1))
                } else {
                    readerScroll(to: maxContentOffsetY() * (CGFloat(index) + 0.5) / CGFloat(count))
                }
                await settle()
                let from = place()
                let folded = conversation ?? Conversation(of: store.messages[sessionID] ?? [])
                let kept = readableRows().first { folded.isRow($0.messageId) }

                let thereMs = milliseconds { show(other) }
                let there = place()
                let keptMoved = kept.flatMap { kept in
                    placeOnScreen(ofRow: kept.messageId).map { $0.offset - kept.offset }
                }
                let began = CACurrentMediaTime()
                _ = await DebugFrames.next()
                _ = await DebugFrames.next()
                let drawnMs = thereMs + (CACurrentMediaTime() - began) * 1000
                await settle()

                let backMs = milliseconds { show(first) }
                let backMoved = from.row.flatMap { placeOnScreen(ofRow: $0) }.map { $0.offset - from.offset }
                readings.append(
                    ThereAndBack(
                        from: from, there: there, back: place(), keptMessage: kept?.messageId, keptMoved: keptMoved,
                        backMoved: backMoved, thereMs: thereMs, thereDrawnMs: drawnMs, backMs: backMs))
                await settle()
            }
            return readings
        }

        func readBack() async -> ReadingBack {
            let began = CACurrentMediaTime()
            var frameGaps: [Double] = []
            var worstShift = 0.0
            while store.window(for: sessionID).hasOlder, CACurrentMediaTime() - began < 50 {
                let loaded = store.messages[sessionID]?.count ?? 0
                let gaps = DebugFrames.Gaps()
                readerScroll(to: 0)
                let top = topVisibleRowId().flatMap(placeOnScreen)
                await settle()
                let gap = gaps.stop() * 1000
                if let top, let now = placeOnScreen(ofRow: top.messageId) {
                    worstShift = max(worstShift, abs(now.offset - top.offset))
                }
                if store.messages[sessionID]?.count == loaded { break }
                frameGaps.append(gap)
            }
            return ReadingBack(
                pages: frameGaps.count, seconds: CACurrentMediaTime() - began, frameGapsMs: frameGaps,
                worstShift: worstShift, end: place())
        }

        /// Delivers `count` messages the way the stream does, to a reader at the end or halfway up.
        func receive(_ count: Int, atEnd: Bool) async -> Arrivals {
            if atEnd {
                jumpToLatestTapped()
            } else {
                readerScroll(to: maxContentOffsetY() / 2)
            }
            try? await Task.sleep(for: .seconds(1))
            await settle()
            let top = topVisibleRowId().flatMap(placeOnScreen)
            var times: [Double] = []
            var worstShift = 0.0
            for message in PaiFixtures.workdayArrivals(after: store.maxMessageId(for: sessionID) ?? 0, count: count) {
                let event = SseBatchEvent(entries: [message], sessionTokens: nil)
                times.append(milliseconds { applySseBatch(event) })
                _ = await DebugFrames.next()
                _ = await DebugFrames.next()
                if !atEnd, let top, let now = placeOnScreen(ofRow: top.messageId) {
                    worstShift = max(worstShift, abs(now.offset - top.offset))
                }
            }
            try? await Task.sleep(for: .seconds(1))
            return Arrivals(
                count: times.count, meanMs: times.reduce(0, +) / Double(max(times.count, 1)), worstMs: times.max() ?? 0,
                worstShift: worstShift, distanceFromEnd: Double(maxContentOffsetY() - collectionView.contentOffset.y),
                end: place())
        }

        /// Sent bubbles with and without a microphone, measured and drawn at every width a phone or a
        /// split window gives them: the microphone is an image inside the words, and where the two
        /// layouts break a line around it is what could differ.
        struct BubbleAgreement: Encodable, Sendable {
            let text: String
            let lineHeight: Double
            /// How tall one line of the words is drawn, beside what the measurer takes it for.
            let drawnLineHeight: Double
            let widths: Int
            let disagreeing: Int
            let worstDelta: Double
            let worstWidth: Double
            /// The most a bubble is drawn taller than measured, which cuts its last words: negative.
            let mostCut: Double
        }

        func signHeights() -> [String: Double] { SignVariants.heights(environment: currentEnvironment()) }

        func bubbleAgreement() -> [BubbleAgreement] {
            let environment = currentEnvironment()
            let metrics = Self.layoutMetrics(for: environment)
            let long = "the hinge sits lower than the plan says and the door still scrapes when it rains"
            let marker = VoiceRecordingResult.sttPrefix
            return [
                long, marker + long, "Two things: \(marker)first \(long), and then \(marker)\(long)",
                "typed line\n\(marker)\(long)\n\(marker)yes",
                (1...12).map { "\(marker)part \($0)" }.joined(separator: " "), marker + "ok",
            ].map { (text: String) -> BubbleAgreement in
                let message = Message.pendingBubble(sessionId: sessionID, index: 0, text: text)
                var deltas: [(width: Double, delta: Double)] = []
                for width in stride(from: 240.0, through: 480.0, by: 3) {
                    let cards = TranscriptRowLayout.measure(
                        for: message, width: width, environment: environment, isRevealed: { _ in false },
                        measurer: measurer, cache: cache, metrics: metrics)
                    let measured = TranscriptRowLayout.height(of: cards, hasTimeSeparator: false, metrics: metrics)
                    let content = TranscriptRowContent(
                        message: message, cards: cards, metrics: metrics, sessionID: sessionID, apiClient: apiClient,
                        onToggleReveal: { _ in })
                    let drawn = Self.drawnHeight(
                        content.frame(width: width).environment(store).environment(AppEnvironment.shared), width: width)
                    deltas.append((width, (measured ?? 0) - drawn))
                }
                let worst = deltas.max { abs($0.delta) < abs($1.delta) }
                return BubbleAgreement(
                    text: String(text.prefix(40)), lineHeight: metrics.proseLineHeight,
                    drawnLineHeight: Self.drawnHeight(Text("ok").font(PaiTypography.body.font), width: 400),
                    widths: deltas.count,
                    disagreeing: deltas.count { abs($0.delta) > 1 }, worstDelta: worst?.delta ?? 0,
                    worstWidth: worst?.width ?? 0, mostCut: deltas.map(\.delta).min() ?? 0)
            }
        }

        /// How tall `view` lays itself out at `width`.
        private static func drawnHeight(_ view: some View, width: Double) -> Double {
            let size = CGSize(width: width, height: .greatestFiniteMagnitude)
            return Double(UIHostingController(rootView: view).sizeThatFits(in: size).height)
        }
    #endif

    // MARK: - UIScrollViewDelegate (via UICollectionViewDelegate)

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        recordCurrentAnchor()
        let distance = maxContentOffsetY() - scrollView.contentOffset.y
        edgeFollow.recordDistanceFromBottom(
            Double(distance), hasNewer: store.window(for: sessionID).hasNewer, byReader: readerMotion.isReaderDriven)
        updateJumpToLatestVisibility()
        checkOlderPageTrigger()
        checkNewerPageTrigger()
        if holdController.isActive {
            holdController.extend()
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        // iOS has no wheel-delta to read a direction from at the moment a drag begins, unlike the
        // web's asymmetric wheel/touch rule (`references/native.md`). Un-pinning unconditionally
        // here and re-pinning from `scrollViewDidScroll`'s distance sample once the drag actually
        // lands back within the latch's re-pin threshold reproduces the same end behaviour: a
        // short flick up still does not snap back down, since the distance never gets there.
        edgeFollow.recordScrollAway()
        viewSwitch.forget()
        readerMotion.beganDragging()
        holdController.release()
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

    /// A status-bar tap is the reader leaving the edge as surely as a drag is. Left pinned, the
    /// next live event carried them straight back down from the top they had just asked for.
    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        edgeFollow.recordScrollAway()
        viewSwitch.forget()
        holdController.release()
        return true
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
        let row = rows[indexPath.item]
        let messageId = row.id
        guard let message = row.message else {
            configure(cell, asLine: row)
            return cell
        }
        // Weak throughout: `contentConfiguration` is retained by the cell, which the collection
        // view pools and keeps around off-screen — a strong `self` here would keep this
        // controller (and everything it owns, including the SSE connection) alive indefinitely.
        cell.contentConfiguration = UIHostingConfiguration { [weak self] in
            if let self {
                let highlights = self.searchHighlights(forMessageId: messageId)
                TranscriptRowContent(
                    message: message,
                    cards: self.measuredCards(for: row),
                    metrics: Self.layoutMetrics(for: self.currentEnvironment()),
                    sessionID: self.sessionID,
                    apiClient: self.apiClient,
                    onToggleReveal: { [weak self] index in
                        self?.toggleReveal(messageId: messageId, cardIndex: index)
                    },
                    onPullBackIntoComposer: self.onPullBackIntoComposer,
                    onFork: self.onForkMessage.map { fork in { fork(messageId) } },
                    timeSeparator: row.timeSeparator,
                    highlights: highlights,
                    currentHit: self.currentSearchHit(forMessageId: messageId, among: highlights),
                    // The web rings a deep-link target and the current search hit identically —
                    // "the two should not [visually] differ" (`MessageBubble.tsx`'s own comment) —
                    // and a kind search has no needle at all to paint via `highlights`, so this is
                    // the only ring a kind landing ever gets.
                    isRinged: self.isRinged(messageId),
                    itemActions: self.inlineItemActions()
                )
                // Faded, at the same 0.6 the web uses, so a message still on its way is
                // legible but visibly not yet part of the conversation. Opacity only — it
                // must not change the row's geometry, which was measured for a full bubble.
                .opacity(message.isPendingBubble ? 0.6 : 1)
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
        return cell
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

    private func workLine(_ row: TranscriptRow) -> WorkLineView? {
        guard case .work(let messages, let state) = row.content else { return nil }
        return WorkLineView(
            summary: workSummary(ofLine: row.id, messages), state: state,
            metrics: Self.layoutMetrics(for: currentEnvironment()), isRinged: isRinged(row.id),
            onOpen: onOpenLine.map { open in { open(row.id) } })
    }
}

/// `UIViewControllerRepresentable` wrapper — the seam between the SwiftUI screen and the UIKit
/// list, per the app's own decided architecture (see `PAI/Transcript/CLAUDE.md`-adjacent notes:
/// `UICollectionView`, not SwiftUI `List`).
struct TranscriptCollectionView: UIViewControllerRepresentable {
    let sessionID: String
    let store: TranscriptStore
    let apiClient: PaiApiClient
    let settings: SettingsStore
    /// This device's own outbox — read only to exclude an entry already drawn as an
    /// ``OutboxBubbleStack`` bubble from the server-reported pending list this controller still
    /// draws inline, so a send this device made is never shown twice once a status event catches
    /// up and reports it too.
    let outbox: OutboxStore
    let requestFactory: PaiRequestFactory
    let searchState: TranscriptSearchState
    /// The session's open items, drawn where its replies embed them; `nil` draws every marker line
    /// as text.
    var sessionItems: SessionItemsStore? = nil
    /// The drafts whose answer lines say whether a card's pick is in the message.
    var drafts: DraftStore? = nil
    /// Where to jump once the transcript is open. `nil` for an ordinary open.
    var initialJumpMessageID: Int? = nil
    /// Reaches this screen for a push notification's jump while it is already on top — see
    /// `TranscriptJumpRequests`'s own doc comment for why `initialJumpMessageID` alone cannot.
    let jumpRequests: TranscriptJumpRequests
    /// What the server last held for this session's read position — `nil` when there is none, or
    /// when the caller does not know yet (a cold deep link, before `ensureSessionLoaded` returns).
    var persistedReadPosition: PersistedReadPosition? = nil
    /// Row 59's withdraw-pending route, built by `SessionDetailView` (where `DraftStore` is
    /// reachable through the environment this cell's own SwiftUI tree is not a descendant of) and
    /// handed in like every other value this controller cannot build for itself. Fires the same
    /// way regardless of which pending bubble's context menu triggered it — the route withdraws
    /// everything pending for the session, not one row at a time.
    var onPullBackIntoComposer: () -> Void = {}
    /// See ``TranscriptCollectionViewController/onForkMessage``.
    var onForkMessage: ((Int) -> Void)? = nil
    /// See ``TranscriptCollectionViewController/hidesAnswerLabels``.
    var hidesAnswerLabels = false
    /// Which view to show; a change keeps the message being read where it is.
    var view: TranscriptView = .everything
    /// See ``TranscriptCollectionViewController/turn``.
    var turn: WorkLineState.Turn = .finished
    /// See ``TranscriptCollectionViewController/onOpenLine``.
    var onOpenLine: ((Int) -> Void)? = nil

    func makeUIViewController(context: Context) -> TranscriptCollectionViewController {
        let controller = TranscriptCollectionViewController(
            sessionID: sessionID, store: store, apiClient: apiClient, settings: settings, outbox: outbox,
            requestFactory: requestFactory, searchState: searchState, sessionItems: sessionItems, drafts: drafts,
            initialJumpMessageID: initialJumpMessageID,
            jumpRequests: jumpRequests, persistedReadPosition: persistedReadPosition, view: view,
            onPullBackIntoComposer: onPullBackIntoComposer
        )
        controller.onForkMessage = onForkMessage
        controller.hidesAnswerLabels = hidesAnswerLabels
        controller.turn = turn
        controller.onOpenLine = onOpenLine
        return controller
    }

    func updateUIViewController(_ uiViewController: TranscriptCollectionViewController, context: Context) {
        uiViewController.onForkMessage = onForkMessage
        uiViewController.onOpenLine = onOpenLine
        uiViewController.turn = turn
        // After this update: a change of view cuts or widens the window the screen around it reads.
        if view != uiViewController.shownView { Task { [view] in uiViewController.show(view) } }
    }
}
