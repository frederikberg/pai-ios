import Foundation
import Observation

/// The narrow slice of `PaiApiClient` this store needs — see `/subagents`' guidance on declaring
/// a protocol per consumer rather than mirroring the whole client. `PaiApiClient` already
/// conforms structurally; the conformance is declared here, next to the protocol it satisfies.
public protocol NotificationCenterApiClient: Sendable {
    func getNotifications(
        limit: Int?, beforeId: String?, channel: String?, source: NotificationSource,
        unreadOnly: Bool
    ) async throws -> NotificationsResponse
    func getNotification(id: String) async throws -> PaiNotification
    func getNotificationsSummary() async throws -> NotificationSummary
    @discardableResult func markNotificationsRead(ids: [String]) async throws -> Int
    @discardableResult func markNotificationsUnread(ids: [String]) async throws -> Int
    @discardableResult func markAllNotificationsRead(channel: String?, source: NotificationSource) async throws
        -> NotificationsReadResult
    @discardableResult func markSessionNotificationsRead(sessionId: String) async throws -> Int
    @discardableResult func clearAlerts(ids: [String]) async throws -> Int
}

extension PaiApiClient: NotificationCenterApiClient {}

/// The notification centre's list, paging and unread state.
///
/// Owns exactly what the screen shows and the rules for changing it, per this package's own
/// layering — the view stays thin enough to need no unit test of its own. Paging is a plain
/// backward cursor by id, the same shape `SessionListStore` and `TranscriptWindow` both already
/// use for the same reason: rows can arrive between pages, so an offset would skip or repeat one.
@MainActor
@Observable
public final class NotificationCenterStore {
    private let api: NotificationCenterApiClient

    public private(set) var rows: [PaiNotification] = []
    /// The account-wide unread count. Kept fresh from whichever response last reported it — the
    /// list endpoint always answers with the current total, not a per-page figure, so a filtered
    /// view still shows the true badge count.
    public private(set) var unread: Int = 0
    /// Unread rows per kind id, from the same answers as `unread`: what each chip counts.
    public private(set) var unreadByChannel: UnreadByChannel = [:]
    public private(set) var hasMoreRows = false
    public private(set) var isLoadingMoreRows = false
    public private(set) var loadError: String?
    /// The kinds with rows in the inbox, in the server's order and words: what the chips are drawn
    /// from. Empty until `configure` runs, which leaves only All.
    public private(set) var feedKinds: [NotificationKindInfo] = []
    public private(set) var source: NotificationSource = .any
    /// Whether the feed keeps only unread rows. A row marked read while this is on stays in place
    /// until the next load, so a list never shifts under a thumb mid-swipe or a tap in flight.
    public private(set) var unreadOnly = false

    /// What this device remembers as the kind choice: a kind id or `allKindID`. A remembered id the
    /// caller is not served (a guest on a phone where the owner chose Alerts, a kind that went away)
    /// stays remembered and reads as All through `kindID`.
    private var storedKindID = NotificationCenterStore.allKindID
    /// Whether this person has scheduled tasks to tell apart (the owner): the Sessions sub-choice is
    /// theirs alone.
    private var hasScheduledSource = false
    /// Whether a first page has been read, so a refresh has something to merge into.
    private var isListLoaded = false
    /// Whether the centre is on screen: arrivals and read changes touch the list only then.
    private var isAttached = false
    private var isRefreshing = false
    private var refreshQueued = false

    public static let allKindID = "all"
    private static let sessionsKindID = "sessions"

    /// A row's id, if a push or an in-app tap asked the screen to focus it the moment it opens —
    /// consumed by the screen (marking it read and, for an alert, expanding it), then cleared.
    /// Lives here rather than on `Router`, which stays agnostic of what a notification is.
    public private(set) var pendingFocusID: String?

    private static let pageLimit = 50

    /// Where the three filter choices are kept across launches, on this device only: a filter
    /// hides rows, and one chosen on another device would hide new ones here where nobody chose it.
    /// `nil` keeps nothing, which is what tests and fixture runs want.
    private let storage: UserDefaults?
    static let filterKey = "notificationsFilter"
    static let sourceKey = "notificationsSource"
    static let unreadOnlyKey = "notificationsUnreadOnly"

    public init(api: NotificationCenterApiClient, storage: UserDefaults? = nil) {
        self.api = api
        self.storage = storage
        if let raw = storage?.string(forKey: Self.filterKey) {
            storedKindID = Self.currentKindID(forStored: raw)
        }
        if let raw = storage?.string(forKey: Self.sourceKey), let kept = NotificationSource(rawValue: raw) {
            source = kept
        }
        unreadOnly = storage?.bool(forKey: Self.unreadOnlyKey) ?? false
    }

    /// The kind id a value stored by an earlier build names: it kept the wire kind (`agent`, `alert`,
    /// `reminder`), the filter keeps the kind id.
    static func currentKindID(forStored raw: String) -> String {
        switch raw {
        case "agent": "sessions"
        case "alert": "alerts"
        case "reminder": "reminders"
        default: raw
        }
    }

    // MARK: - The filter

    /// The kind showing: the remembered one when this person is served it, else All.
    public var kindID: String {
        storedKindID == Self.allKindID || feedKinds.contains { $0.id == storedKindID }
            ? storedKindID : Self.allKindID
    }

    /// The `channel` the list asks for; `nil` is every kind.
    private var channel: String? { kindID == Self.allKindID ? nil : kindID }

    /// Whether the Sessions sub-choice (scheduled runs or not) is on offer: the owner's, and under
    /// Sessions only.
    public var offersSourceChoice: Bool { hasScheduledSource && kindID == Self.sessionsKindID }

    /// The source the list applies: the remembered one under Sessions for the owner, else none.
    public var appliedSource: NotificationSource { offersSourceChoice ? source : .any }

    /// The label of the kind showing, for the empty state.
    public var kindLabel: String? { feedKinds.first { $0.id == kindID }?.label }

    /// Unread rows the showing kind holds; all of them under All.
    public var shownUnread: Int {
        kindID == Self.allKindID ? unread : (unreadByChannel[kindID] ?? 0)
    }

    /// Unread rows the showing kind hides: what the hint line names.
    public var hiddenUnread: Int { max(0, unread - shownUnread) }

    /// Sets the kinds this person has (`GET /api/settings`'s `notification_kinds`, the chips) and
    /// whether they have scheduled tasks. Answers whether the list's query changed, so the caller
    /// reloads — a remembered kind a guest is not served is now All.
    @discardableResult
    public func configure(kinds: [NotificationKindInfo], hasScheduledSource: Bool) -> Bool {
        let before = query
        feedKinds = kinds.filter(\.inFeed)
        self.hasScheduledSource = hasScheduledSource
        return query != before
    }

    private var query: String { "\(kindID)|\(appliedSource.rawValue)|\(unreadOnly)" }

    /// The first page, replacing whatever was loaded. Call this on first entry and when the
    /// filter changes — never on every re-entry to the screen, which is what would discard a
    /// reader's scroll position; see `NotificationCenterScreen`'s own loaded-once guard, which
    /// mirrors `SessionListView`'s for the same reason.
    public func loadInitialNotifications() async {
        loadError = nil
        let asked = query
        do {
            let response = try await api.getNotifications(
                limit: Self.pageLimit, beforeId: nil, channel: channel, source: appliedSource,
                unreadOnly: unreadOnly)
            guard asked == query else { return }
            rows = response.notifications
            applyCounts(unread: response.unread, byChannel: response.unreadByChannel)
            hasMoreRows = response.hasMore
            isListLoaded = true
        } catch {
            loadError = (error as? PaiError)?.userMessage ?? "Couldn't load notifications"
        }
    }

    public func setKind(_ kindID: String) async {
        guard kindID != self.kindID else { return }
        storedKindID = kindID
        storage?.set(kindID, forKey: Self.filterKey)
        await loadInitialNotifications()
    }

    public func setSource(_ source: NotificationSource) async {
        guard source != self.source else { return }
        self.source = source
        storage?.set(source.rawValue, forKey: Self.sourceKey)
        await loadInitialNotifications()
    }

    public func setUnreadOnly(_ unreadOnly: Bool) async {
        guard unreadOnly != self.unreadOnly else { return }
        self.unreadOnly = unreadOnly
        storage?.set(unreadOnly, forKey: Self.unreadOnlyKey)
        await loadInitialNotifications()
    }

    /// Takes the counts an answer carries; a server that sends no per-kind counts leaves them.
    private func applyCounts(unread: Int, byChannel: UnreadByChannel?) {
        self.unread = unread
        if let byChannel { unreadByChannel = byChannel }
    }

    /// Moves one kind's unread count and the total by `delta`, for a change made here before the
    /// server's counts come back.
    private func adjustUnread(channel: String, by delta: Int) {
        unread = max(0, unread + delta)
        if let count = unreadByChannel[channel] { unreadByChannel[channel] = max(0, count + delta) }
    }

    public func loadMoreRows() async {
        guard hasMoreRows, !isLoadingMoreRows, let lastID = rows.last?.id else { return }
        isLoadingMoreRows = true
        defer { isLoadingMoreRows = false }
        do {
            let asked = query
            let response = try await api.getNotifications(
                limit: Self.pageLimit, beforeId: lastID, channel: channel, source: appliedSource,
                unreadOnly: unreadOnly)
            guard asked == query else { return }
            rows.append(contentsOf: response.notifications)
            applyCounts(unread: response.unread, byChannel: response.unreadByChannel)
            hasMoreRows = response.hasMore
        } catch {
            // Matches `SessionListStore`'s own paging failure: the first page already loaded is
            // still worth showing, so this fails silently rather than replacing it with an error.
            // Scrolling back near the top retries, the same recovery `checkOlderPageTrigger` gives
            // the transcript's own older-page load.
        }
    }

    /// The cheap reconciliation fetch — what a badge renders from without opening the centre, and
    /// what self-heals it after a push notification the app never actually shows a banner for
    /// (delivered while backgrounded, or muted). Touches only `unread`, never `rows`.
    public func refreshSummary() async {
        guard let summary = try? await api.getNotificationsSummary() else { return }
        applyCounts(unread: summary.unread, byChannel: summary.unreadByChannel)
    }

    /// What `PaiNotificationStreamClient`'s `notification` and `read` events both apply — the
    /// live counterpart to `refreshSummary()`, for whichever session is actually watching the
    /// stream (see that client's own doc comment for why that is foreground-only). Touches only the
    /// counts; the rows follow through `insertArrival` and `refreshLoadedRows`.
    public func applyLiveUnread(_ value: Int, byChannel: UnreadByChannel? = nil) {
        applyCounts(unread: value, byChannel: byChannel)
    }

    // MARK: - Staying true while open

    /// Tells the store whether the centre is on screen. While it is not, arrivals and read changes
    /// leave the loaded rows alone (the screen refreshes them on coming back).
    public func setAttached(_ attached: Bool) {
        isAttached = attached
    }

    /// Whether `row` belongs in the list as filtered.
    func matchesFilter(_ row: PaiNotification) -> Bool {
        if kindID != Self.allKindID, row.channelID != kindID { return false }
        if unreadOnly, !row.isUnread { return false }
        switch appliedSource {
        case .any: return true
        case .scheduled: return row.taskName != nil
        case .notScheduled: return row.taskName == nil
        }
    }

    /// Puts a row that arrived live at the top when the filter would show it and it is not there
    /// already. The counts come from the same stream event (`applyLiveUnread`).
    public func insertArrival(_ row: PaiNotification) {
        guard isAttached, isListLoaded, matchesFilter(row), !rows.contains(where: { $0.id == row.id }) else {
            return
        }
        rows.insert(row, at: 0)
    }

    /// Reads the loaded rows again after a read change somewhere else, or on coming back to the
    /// screen: takes over their read state and alert state without removing any row, puts rows that
    /// arrived meanwhile at the top, and takes the counts. One request for the loaded window (at
    /// most 200 rows) with the filter's kind and source, whatever its Unread choice, since a row
    /// read elsewhere would be missing from an unread-only answer and could not be told from one
    /// that is simply not in the window.
    public func refreshLoadedRows() async {
        guard isAttached, isListLoaded else { return }
        guard !isRefreshing else {
            refreshQueued = true
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        repeat {
            refreshQueued = false
            await refreshLoadedRowsOnce()
        } while refreshQueued
    }

    private func refreshLoadedRowsOnce() async {
        let asked = query
        let window = min(max(rows.count, Self.pageLimit), Self.maxRefreshWindow)
        guard
            let response = try? await api.getNotifications(
                limit: window, beforeId: nil, channel: channel, source: appliedSource, unreadOnly: false),
            asked == query
        else { return }
        applyCounts(unread: response.unread, byChannel: response.unreadByChannel)
        let fetched = response.notifications
        let loadedIDs = Set(rows.map(\.id))
        let fresh = fetched.prefix { !loadedIDs.contains($0.id) }
        if !rows.isEmpty, fresh.count == fetched.count, !fetched.isEmpty {
            // The window holds none of what was loaded: more arrived than it covers, so a gap would
            // sit between the new rows and the old.
            rows = fetched.filter { !unreadOnly || $0.isUnread }
            hasMoreRows = response.hasMore
            return
        }
        let fetchedByID = Dictionary(fetched.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for index in rows.indices {
            guard let current = fetchedByID[rows[index].id] else { continue }
            rows[index] = rows[index].with(readAt: current.readAt, alert: current.alert)
        }
        let arrived = fresh.filter { !unreadOnly || $0.isUnread }
        if !arrived.isEmpty { rows.insert(contentsOf: arrived, at: 0) }
    }

    private static let maxRefreshWindow = 200

    /// Confirmed read state for a fixed set of ids, fetched independently of `rows`/paging and
    /// mutating neither — this exists only to answer "is this one still worth showing in the
    /// system's notification shade", never to feed the screen's own list. An id this fetch
    /// cannot confirm (a failed request) is simply absent from the result, so a caller reconciling
    /// the shade against it leaves that banner alone rather than guessing at a notification whose
    /// current state it does not actually know.
    public func readStatus(forIDs ids: [String]) async -> [String: Bool] {
        guard !ids.isEmpty else { return [:] }
        let api = self.api
        return await withTaskGroup(of: (String, Bool?).self) { group in
            for id in ids {
                group.addTask {
                    guard let notification = try? await api.getNotification(id: id) else { return (id, nil) }
                    return (id, !notification.isUnread)
                }
            }
            var result: [String: Bool] = [:]
            for await (id, isRead) in group where isRead != nil {
                result[id] = isRead
            }
            return result
        }
    }

    /// Marks one row read — the swipe action, and what a tap does before navigating. Optimistic
    /// and reverted on failure when the row is loaded locally; when it is not (a cold push tap
    /// resolves and opens a session directly, without ever visiting the centre — see
    /// `RootView.resolveAndOpenNotification`) this still tells the backend, just with nothing
    /// local to revert if it fails.
    public func markRead(_ id: String) async {
        guard let index = rows.firstIndex(where: { $0.id == id }) else {
            try? await api.markNotificationsRead(ids: [id])
            return
        }
        guard rows[index].isUnread else { return }
        let previous = rows[index]
        setReadAtNow(at: index)
        adjustUnread(channel: previous.channelID, by: -1)
        do {
            try await api.markNotificationsRead(ids: [id])
        } catch {
            if let back = rows.firstIndex(where: { $0.id == id }) { rows[back] = previous }
            adjustUnread(channel: previous.channelID, by: 1)
        }
    }

    /// Marks one read row unread again, so it is waiting when the reader comes back to it — the
    /// swipe action on a read row. Optimistic and reverted on failure, like `markRead`. The
    /// badge follows through `unread`, which `RootView` mirrors into the springboard count; a
    /// backgrounded phone is corrected by the server's silent push instead.
    public func markUnread(_ id: String) async {
        guard let index = rows.firstIndex(where: { $0.id == id }), !rows[index].isUnread else { return }
        let previous = rows[index]
        rows[index] = previous.with(readAt: nil, alert: previous.alert)
        adjustUnread(channel: previous.channelID, by: 1)
        do {
            try await api.markNotificationsUnread(ids: [id])
        } catch {
            if let back = rows.firstIndex(where: { $0.id == id }) { rows[back] = previous }
            adjustUnread(channel: previous.channelID, by: -1)
        }
    }

    /// Marks every unread notification belonging to one session read — what reaching that
    /// session, by any route, or one arriving while it is already on screen, both call. Never
    /// touches `rows`: nothing reads that list outside the centre screen, which reloads its own
    /// page on entry regardless (see this type's own doc comment), so there is nothing local
    /// worth reconciling here — only `unread`, which the live `read` broadcast this triggers
    /// already corrects everywhere, including this store, through `applyLiveUnread`.
    public func markSessionRead(_ sessionId: String) async {
        try? await api.markSessionNotificationsRead(sessionId: sessionId)
    }

    /// Marks every unread row the showing kind and its sub-choice cover read, loaded or not — what
    /// the header's mark-these-read does, so marking alerts read never sweeps away unread session
    /// messages. Answers what the server changed (`ids` are what `undoMarkRead` reverses), or `nil`
    /// when it was refused and nothing changed.
    public func markShownRead() async -> NotificationsReadResult? {
        guard shownUnread > 0 else { return NotificationsReadResult(marked: 0, ids: []) }
        guard let result = try? await api.markAllNotificationsRead(channel: channel, source: appliedSource) else {
            return nil
        }
        let changed = Set(result.ids ?? [])
        for index in rows.indices where rows[index].isUnread {
            // An answer without ids (an older server) names no row: take the loaded rows the filter
            // matches, which are the ones it covered.
            if changed.contains(rows[index].id) || (result.ids == nil && matchesScope(rows[index])) {
                setReadAtNow(at: index)
            }
        }
        unread = max(0, unread - result.marked)
        if let channel {
            unreadByChannel[channel] = max(0, (unreadByChannel[channel] ?? 0) - result.marked)
        } else {
            unreadByChannel = unreadByChannel.mapValues { _ in 0 }
        }
        return result
    }

    /// Whether `row` is among the ones the showing kind and sub-choice cover, whatever its Unread choice.
    private func matchesScope(_ row: PaiNotification) -> Bool {
        if kindID != Self.allKindID, row.channelID != kindID { return false }
        switch appliedSource {
        case .any: return true
        case .scheduled: return row.taskName != nil
        case .notScheduled: return row.taskName == nil
        }
    }

    /// Turns the rows `markShownRead` changed unread again. Loaded rows change at once; the counts
    /// are read from the server, which knows the kinds of the ones not loaded. Answers whether the
    /// server took it back.
    @discardableResult
    public func undoMarkRead(ids: [String]) async -> Bool {
        guard !ids.isEmpty, (try? await api.markNotificationsUnread(ids: ids)) != nil else { return false }
        let undone = Set(ids)
        for index in rows.indices where undone.contains(rows[index].id) && !rows[index].isUnread {
            rows[index] = rows[index].with(readAt: nil, alert: rows[index].alert)
        }
        await refreshSummary()
        return true
    }

    /// Called once, when a push or an in-app tap names a specific row the screen should land on
    /// and mark read the moment it appears.
    public func focus(id: String) {
        pendingFocusID = id
    }

    public func consumePendingFocus() -> String? {
        defer { pendingFocusID = nil }
        return pendingFocusID
    }

    /// The message a session row should jump to and highlight, re-fetching `id` fresh when the
    /// loaded row's anchor is still `nil`. Resolution is lazy-on-read on the server, so the list
    /// fetch that populated `rows` frequently ran before the transcript message it is about was
    /// even ingested -- the common case, not an edge case. Mirrors the web's own `?n=` fallback
    /// and `RootView.resolveAndOpenNotification`'s cold-push resolve, both of which already
    /// re-fetch for exactly this reason; a tap inside the centre used to be the one path that
    /// didn't.
    public func resolvedAnchorMessageID(for id: String) async -> Int? {
        if let cached = rows.first(where: { $0.id == id })?.anchor?.messageId {
            return cached
        }
        guard let notification = try? await api.getNotification(id: id) else { return nil }
        return notification.anchor?.messageId
    }

    /// Fetches `id` on its own and prepends it to `rows` if it is not already loaded — what
    /// makes a focused row from an old push visible at all when it falls outside the first page,
    /// mirroring the web's own splice-in (`NotificationsApp.tsx`'s `expandedAlertId` effect).
    /// Prepending rather than inserting at its true chronological position is deliberate, not a
    /// shortcut: it is what puts the row near the top of the list without any scroll-to-focus
    /// machinery, the same reason the web never built one either. A no-op, not an error, if the
    /// row is gone or already present.
    public func ensureLoaded(id: String) async {
        guard !rows.contains(where: { $0.id == id }) else { return }
        guard let notification = try? await api.getNotification(id: id) else { return }
        rows.insert(notification, at: 0)
    }

    /// Marks one alert's transition inactive, in place — the row itself stays, since it is a
    /// historical record regardless of whether the alert is still active (see
    /// `PaiNotificationAlert.id`'s own doc comment), only `active` flips. Mirrors the web's own
    /// patch (`NotificationsApp.tsx`'s `handleClear`) rather than a full reload, which would
    /// discard scroll position and every page loaded past the first. Returns whether the clear
    /// actually reached the backend, so the caller can leave the button visible on failure.
    @discardableResult
    public func clearAlert(_ id: String) async -> Bool {
        guard let index = rows.firstIndex(where: { $0.id == id }), let alert = rows[index].alert,
            let alertId = alert.id
        else { return false }
        guard (try? await api.clearAlerts(ids: [alertId])) != nil else { return false }
        let row = rows[index]
        rows[index] = row.with(
            readAt: row.readAt,
            alert: PaiNotificationAlert(
                id: alert.id, key: alert.key, severity: alert.severity, source: alert.source,
                transition: alert.transition, active: false))
        return true
    }

    private func setReadAtNow(at index: Int) {
        let row = rows[index]
        rows[index] = row.with(readAt: ISO8601DateFormatter().string(from: Date()), alert: row.alert)
    }
}
