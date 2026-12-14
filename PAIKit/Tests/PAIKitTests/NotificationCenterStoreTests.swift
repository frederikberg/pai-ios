import XCTest

@testable import PAIKit

private actor FakeNotificationCenterApi: NotificationCenterApiClient {
    var listResult: Result<NotificationsResponse, PaiError> = .success(
        NotificationsResponse(unread: 0, hasMore: false, notifications: []))
    var summaryResult: Result<NotificationSummary, PaiError> = .success(NotificationSummary(unread: 0, latestId: nil))
    var markReadResult: Result<Int, PaiError> = .success(1)
    var markUnreadResult: Result<Int, PaiError> = .success(1)
    var markAllReadResult: Result<NotificationsReadResult, PaiError> = .success(
        NotificationsReadResult(marked: 0, ids: []))
    var markSessionReadResult: Result<Int, PaiError> = .success(0)
    var getNotificationResult: Result<PaiNotification, PaiError> = .failure(.transport("not configured"))
    var clearAlertsResult: Result<Int, PaiError> = .success(1)
    /// Per-id overrides for `getNotification`, checked before the single shared
    /// `getNotificationResult` above — what `readStatus(forIDs:)`'s tests need to prove a
    /// heterogeneous batch (some read, some not, one failed) resolves each id independently.
    var getNotificationResultsById: [String: Result<PaiNotification, PaiError>] = [:]

    /// Answers consumed one per call before `listResult` applies, for a test that pages.
    var listPages: [NotificationsResponse] = []
    func setListPages(_ pages: [NotificationsResponse]) { listPages = pages }
    private(set) var listCalls:
        [(limit: Int?, beforeId: String?, channel: String?, source: NotificationSource, unreadOnly: Bool)] =
            []
    private(set) var markReadCalls: [[String]] = []
    private(set) var markUnreadCalls: [[String]] = []
    private(set) var markAllReadCalls: [(channel: String?, source: NotificationSource)] = []
    private(set) var markSessionReadCalls: [String] = []
    private(set) var getNotificationCalls: [String] = []
    private(set) var clearAlertsCalls: [[String]] = []

    func setListResult(_ result: Result<NotificationsResponse, PaiError>) { listResult = result }
    func setMarkReadResult(_ result: Result<Int, PaiError>) { markReadResult = result }
    func setMarkAllReadResult(_ result: Result<NotificationsReadResult, PaiError>) { markAllReadResult = result }
    func setMarkUnreadResult(_ result: Result<Int, PaiError>) { markUnreadResult = result }
    func setGetNotificationResult(_ result: Result<PaiNotification, PaiError>) { getNotificationResult = result }
    func setGetNotificationResult(_ result: Result<PaiNotification, PaiError>, forId id: String) {
        getNotificationResultsById[id] = result
    }
    func setClearAlertsResult(_ result: Result<Int, PaiError>) { clearAlertsResult = result }

    func getNotifications(
        limit: Int?, beforeId: String?, channel: String?, source: NotificationSource,
        unreadOnly: Bool
    ) async throws -> NotificationsResponse {
        listCalls.append((limit, beforeId, channel, source, unreadOnly))
        if !listPages.isEmpty { return listPages.removeFirst() }
        switch listResult {
        case let .success(response): return response
        case let .failure(error): throw error
        }
    }

    func getNotificationsSummary() async throws -> NotificationSummary {
        switch summaryResult {
        case let .success(summary): return summary
        case let .failure(error): throw error
        }
    }

    @discardableResult
    func markNotificationsRead(ids: [String]) async throws -> Int {
        markReadCalls.append(ids)
        switch markReadResult {
        case let .success(count): return count
        case let .failure(error): throw error
        }
    }

    @discardableResult
    func markNotificationsUnread(ids: [String]) async throws -> Int {
        markUnreadCalls.append(ids)
        switch markUnreadResult {
        case let .success(count): return count
        case let .failure(error): throw error
        }
    }

    @discardableResult
    func markAllNotificationsRead(channel: String?, source: NotificationSource) async throws
        -> NotificationsReadResult
    {
        markAllReadCalls.append((channel, source))
        switch markAllReadResult {
        case let .success(count): return count
        case let .failure(error): throw error
        }
    }

    @discardableResult
    func markSessionNotificationsRead(sessionId: String) async throws -> Int {
        markSessionReadCalls.append(sessionId)
        switch markSessionReadResult {
        case let .success(count): return count
        case let .failure(error): throw error
        }
    }

    func getNotification(id: String) async throws -> PaiNotification {
        getNotificationCalls.append(id)
        switch getNotificationResultsById[id] ?? getNotificationResult {
        case let .success(notification): return notification
        case let .failure(error): throw error
        }
    }

    @discardableResult
    func clearAlerts(ids: [String]) async throws -> Int {
        clearAlertsCalls.append(ids)
        switch clearAlertsResult {
        case let .success(count): return count
        case let .failure(error): throw error
        }
    }
}

@MainActor
final class NotificationCenterStoreTests: XCTestCase {

    private static let ownerKinds = [
        NotificationKindInfo(id: "sessions", label: "Sessions"),
        NotificationKindInfo(id: "alerts", label: "Alerts"),
        NotificationKindInfo(id: "todos", label: "Todos"),
        NotificationKindInfo(id: "reports", label: "Reports"),
        NotificationKindInfo(id: "reminders", label: "Reminders"),
        NotificationKindInfo(id: "alarm", label: "Alarms", inFeed: false),
    ]
    private static let guestKinds = [
        NotificationKindInfo(id: "sessions", label: "Sessions"),
        NotificationKindInfo(id: "todos", label: "Todos"),
        NotificationKindInfo(id: "reports", label: "Reports"),
    ]

    /// A store as the screen configures it: the served kinds are known before the first page.
    private func configuredStore(
        _ api: FakeNotificationCenterApi, kinds: [NotificationKindInfo] = ownerKinds, owner: Bool = true,
        storage: UserDefaults? = nil
    ) -> NotificationCenterStore {
        let store = NotificationCenterStore(api: api, storage: storage)
        store.configure(kinds: kinds, hasScheduledSource: owner)
        store.setAttached(true)
        return store
    }

    private func makeNotification(
        id: String, kind: PaiNotificationKind = .agent, readAt: String? = nil, sessionId: String? = "s1",
        anchor: PaiNotificationAnchor? = nil, alert: PaiNotificationAlert? = nil, taskId: String? = nil,
        taskName: String? = nil
    ) -> PaiNotification {
        PaiNotification(
            id: id, kind: kind, title: "Title \(id)", body: "Body \(id)", createdAt: "2026-01-01T00:00:00Z",
            readAt: readAt, sessionId: sessionId, sessionTitle: "Session", anchor: anchor, alert: alert,
            taskId: taskId, taskName: taskName
        )
    }

    func testLoadInitialReplacesRowsAndTracksUnread() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(
                NotificationsResponse(unread: 2, hasMore: true, notifications: [makeNotification(id: "1")])))
        let store = NotificationCenterStore(api: api)

        await store.loadInitialNotifications()

        XCTAssertEqual(store.rows.map(\.id), ["1"])
        XCTAssertEqual(store.unread, 2)
        XCTAssertTrue(store.hasMoreRows)
    }

    /// The filter change requeries with the new kind and replaces the page — never appends, since
    /// switching segments is a fresh view of the feed, not a continuation of it.
    func testChangingFilterReloadsWithTheNewKind() async {
        let api = FakeNotificationCenterApi()
        let store = configuredStore(api)
        await store.loadInitialNotifications()

        await store.setKind("alerts")

        let calls = await api.listCalls
        XCTAssertEqual(calls.count, 2)
        XCTAssertNil(calls[0].channel)
        XCTAssertEqual(calls[1].channel, "alerts")
        XCTAssertEqual(store.kindID, "alerts")
    }

    /// The source filter combines with the kind filter rather than replacing it, and a changed
    /// source requeries from the first page.
    func testChangingSourceReloadsAndKeepsTheKindFilter() async {
        let api = FakeNotificationCenterApi()
        let store = configuredStore(api)
        await store.setKind("sessions")

        await store.setSource(.scheduled)
        await store.setSource(.notScheduled)

        let calls = await api.listCalls
        XCTAssertEqual(calls.map(\.source), [.any, .scheduled, .notScheduled])
        XCTAssertEqual(calls.map(\.channel), ["sessions", "sessions", "sessions"])
        XCTAssertEqual(calls.map(\.beforeId), [nil, nil, nil])
        XCTAssertEqual(store.source, .notScheduled)
    }

    func testPagingKeepsTheSourceFilter() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(NotificationsResponse(unread: 0, hasMore: true, notifications: [makeNotification(id: "1")])))
        let store = configuredStore(api)
        await store.setKind("sessions")
        await store.setSource(.scheduled)

        await store.loadMoreRows()

        let calls = await api.listCalls
        XCTAssertEqual(calls.last?.beforeId, "1")
        XCTAssertEqual(calls.last?.source, .scheduled)
    }

    /// A row is rebuilt from itself when it is marked read or its alert clears; the task it came
    /// from must survive both, or the chip would vanish the moment a row is tapped.
    func testRebuildingARowKeepsItsTask() async {
        let api = FakeNotificationCenterApi()
        let alert = PaiNotificationAlert(
            id: "a1", key: "k", severity: "error", source: "s", transition: "raised", active: true)
        await api.setListResult(
            .success(
                NotificationsResponse(
                    unread: 2, hasMore: false,
                    notifications: [
                        makeNotification(id: "1", taskId: "t1", taskName: "Nightly backup"),
                        makeNotification(id: "2", kind: .alert, alert: alert, taskId: "t2", taskName: "Other"),
                    ])))
        let store = NotificationCenterStore(api: api)
        await store.loadInitialNotifications()

        await store.markRead("1")
        _ = await store.clearAlert("2")

        XCTAssertEqual(store.rows.map(\.taskName), ["Nightly backup", "Other"])
        XCTAssertEqual(store.rows.map(\.taskId), ["t1", "t2"])
        XCTAssertFalse(store.rows[0].isUnread)
        XCTAssertEqual(store.rows[1].alert?.active, false)
    }

    /// Setting the same filter again must not requery — the whole point of the guard is to leave
    /// the loaded page and its scroll position untouched.
    func testSettingTheSameFilterIsANoOp() async {
        let api = FakeNotificationCenterApi()
        let store = configuredStore(api)
        await store.loadInitialNotifications()

        await store.setKind("all")

        let calls = await api.listCalls
        XCTAssertEqual(calls.count, 1)
    }

    func testLoadMoreAppendsRatherThanReplacing() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(NotificationsResponse(unread: 0, hasMore: true, notifications: [makeNotification(id: "1")])))
        let store = NotificationCenterStore(api: api)
        await store.loadInitialNotifications()

        await api.setListResult(
            .success(NotificationsResponse(unread: 0, hasMore: false, notifications: [makeNotification(id: "2")])))
        await store.loadMoreRows()

        XCTAssertEqual(store.rows.map(\.id), ["1", "2"])
        XCTAssertFalse(store.hasMoreRows)
        let calls = await api.listCalls
        XCTAssertEqual(calls[1].beforeId, "1")
    }

    /// `loadMoreRows` with nothing more to load, or already loading, must not double-fetch.
    func testLoadMoreDoesNothingWithoutMoreRows() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(NotificationsResponse(unread: 0, hasMore: false, notifications: [makeNotification(id: "1")])))
        let store = NotificationCenterStore(api: api)
        await store.loadInitialNotifications()

        await store.loadMoreRows()

        let calls = await api.listCalls
        XCTAssertEqual(calls.count, 1)
    }

    func testMarkReadIsOptimisticAndDecrementsUnread() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(NotificationsResponse(unread: 1, hasMore: false, notifications: [makeNotification(id: "1")])))
        let store = NotificationCenterStore(api: api)
        await store.loadInitialNotifications()

        await store.markRead("1")

        XCTAssertFalse(store.rows[0].isUnread)
        XCTAssertEqual(store.unread, 0)
        let calls = await api.markReadCalls
        XCTAssertEqual(calls, [["1"]])
    }

    /// A read state the server never recorded must not stick locally — the next launch's
    /// `refreshSummary()` would disagree with it forever otherwise.
    func testMarkReadRevertsOnFailure() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(NotificationsResponse(unread: 1, hasMore: false, notifications: [makeNotification(id: "1")])))
        await api.setMarkReadResult(.failure(.transport("offline")))
        let store = NotificationCenterStore(api: api)
        await store.loadInitialNotifications()

        await store.markRead("1")

        XCTAssertTrue(store.rows[0].isUnread)
        XCTAssertEqual(store.unread, 1)
    }

    /// Marking an already-read row read again is a no-op — no call, no unread underflow.
    func testMarkReadOnAnAlreadyReadRowDoesNothing() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(
                NotificationsResponse(
                    unread: 0, hasMore: false,
                    notifications: [makeNotification(id: "1", readAt: "2026-01-01T00:00:00Z")])))
        let store = NotificationCenterStore(api: api)
        await store.loadInitialNotifications()

        await store.markRead("1")

        let calls = await api.markReadCalls
        XCTAssertTrue(calls.isEmpty)
    }

    func testMarkUnreadIsOptimisticAndIncrementsUnread() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(
                NotificationsResponse(
                    unread: 0, hasMore: false,
                    notifications: [makeNotification(id: "1", readAt: "2026-01-01T00:00:00Z")])))
        let store = NotificationCenterStore(api: api)
        await store.loadInitialNotifications()

        await store.markUnread("1")

        XCTAssertTrue(store.rows[0].isUnread)
        XCTAssertEqual(store.unread, 1)
        let calls = await api.markUnreadCalls
        XCTAssertEqual(calls, [["1"]])
    }

    /// An unread state the server never recorded must not stick locally, for the same reason a
    /// read one must not.
    func testMarkUnreadRevertsOnFailure() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(
                NotificationsResponse(
                    unread: 0, hasMore: false,
                    notifications: [makeNotification(id: "1", readAt: "2026-01-01T00:00:00Z")])))
        await api.setMarkUnreadResult(.failure(.transport("offline")))
        let store = NotificationCenterStore(api: api)
        await store.loadInitialNotifications()

        await store.markUnread("1")

        XCTAssertFalse(store.rows[0].isUnread)
        XCTAssertEqual(store.unread, 0)
    }

    func testMarkUnreadOnAnUnreadRowDoesNothing() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(NotificationsResponse(unread: 1, hasMore: false, notifications: [makeNotification(id: "1")])))
        let store = NotificationCenterStore(api: api)
        await store.loadInitialNotifications()

        await store.markUnread("1")

        let calls = await api.markUnreadCalls
        XCTAssertTrue(calls.isEmpty)
        XCTAssertEqual(store.unread, 1)
    }

    func testMarkShownReadUnderAllMarksEveryUnreadRowAndAnswersTheIdsForUndo() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(
                NotificationsResponse(
                    unread: 2, hasMore: false,
                    notifications: [makeNotification(id: "1"), makeNotification(id: "2")],
                    unreadByChannel: ["sessions": 2, "alerts": 0])))
        await api.setMarkAllReadResult(.success(NotificationsReadResult(marked: 2, ids: ["1", "2"])))
        let store = configuredStore(api)
        await store.loadInitialNotifications()

        let result = await store.markShownRead()

        XCTAssertEqual(result?.ids, ["1", "2"])
        XCTAssertTrue(store.rows.allSatisfy { !$0.isUnread })
        XCTAssertEqual(store.unread, 0)
        XCTAssertEqual(store.unreadByChannel["sessions"], 0)
        let calls = await api.markAllReadCalls
        XCTAssertEqual(calls.count, 1)
        XCTAssertNil(calls[0].channel)
    }

    /// Marking what one kind shows never touches another kind's unread rows: the request carries the
    /// kind, and the loaded rows of other kinds stay unread.
    func testMarkShownReadFollowsTheFilter() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(
                NotificationsResponse(
                    unread: 3, hasMore: false,
                    notifications: [
                        makeNotification(id: "a", kind: .alert, sessionId: nil),
                        makeNotification(id: "s"),
                    ], unreadByChannel: ["sessions": 2, "alerts": 1])))
        await api.setMarkAllReadResult(.success(NotificationsReadResult(marked: 1, ids: ["a"])))
        let store = configuredStore(api)
        await store.loadInitialNotifications()
        await store.setKind("alerts")
        XCTAssertEqual(store.shownUnread, 1)
        XCTAssertEqual(store.hiddenUnread, 2)

        _ = await store.markShownRead()

        let calls = await api.markAllReadCalls
        XCTAssertEqual(calls.first?.channel, "alerts")
        XCTAssertEqual(store.unread, 2)
        XCTAssertEqual(store.unreadByChannel["alerts"], 0)
        XCTAssertEqual(store.unreadByChannel["sessions"], 2)
    }

    func testTheSessionsSubChoiceRidesTheMarkRequestOnlyUnderSessionsForTheOwner() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(
                NotificationsResponse(
                    unread: 1, hasMore: false, notifications: [makeNotification(id: "s")],
                    unreadByChannel: ["sessions": 1])))
        let store = configuredStore(api)
        await store.setKind("sessions")
        await store.setSource(.scheduled)
        XCTAssertTrue(store.offersSourceChoice)

        _ = await store.markShownRead()
        await store.setKind("alerts")
        XCTAssertFalse(store.offersSourceChoice)
        XCTAssertEqual(store.appliedSource, .any, "remembered, not applied, under another kind")

        let marks = await api.markAllReadCalls
        XCTAssertEqual(marks.first?.source, .scheduled)
        let lists = await api.listCalls
        XCTAssertEqual(lists.last?.channel, "alerts")
        XCTAssertEqual(lists.last?.source, .any)
    }

    func testAGuestNeverAppliesARememberedSourceNorAKindTheyAreNotServed() async {
        await withDefaults { defaults in
            defaults.set("alerts", forKey: NotificationCenterStore.filterKey)
            defaults.set(NotificationSource.scheduled.rawValue, forKey: NotificationCenterStore.sourceKey)
            let api = FakeNotificationCenterApi()
            let store = configuredStore(api, kinds: Self.guestKinds, owner: false, storage: defaults)

            XCTAssertEqual(store.kindID, "all", "Alerts is not served to a guest")
            await store.setKind("sessions")
            XCTAssertFalse(store.offersSourceChoice)
            await store.loadInitialNotifications()

            let calls = await api.listCalls
            XCTAssertEqual(calls.map(\.channel), ["sessions", "sessions"])
            XCTAssertEqual(calls.last?.source, NotificationSource.any)
            XCTAssertFalse(calls.contains { $0.channel == "alerts" })
        }
    }

    func testUndoTurnsExactlyThoseRowsUnreadAndReadsTheCountsAgain() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(
                NotificationsResponse(
                    unread: 0, hasMore: false,
                    notifications: [
                        makeNotification(id: "1", readAt: "2026-01-01T00:00:00Z"),
                        makeNotification(id: "2", readAt: "2026-01-01T00:00:00Z"),
                    ])))
        let store = configuredStore(api)
        await store.loadInitialNotifications()

        let undone = await store.undoMarkRead(ids: ["1"])

        XCTAssertTrue(undone)
        XCTAssertEqual(store.rows.map(\.isUnread), [true, false])
        let calls = await api.markUnreadCalls
        XCTAssertEqual(calls, [["1"]])
    }

    func testAFailedMarkChangesNothing() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(
                NotificationsResponse(
                    unread: 1, hasMore: false, notifications: [makeNotification(id: "1")],
                    unreadByChannel: ["sessions": 1])))
        await api.setMarkAllReadResult(.failure(.transport("offline")))
        let store = configuredStore(api)
        await store.loadInitialNotifications()

        let result = await store.markShownRead()

        XCTAssertNil(result)
        XCTAssertTrue(store.rows[0].isUnread)
        XCTAssertEqual(store.unread, 1)
    }

    // MARK: - Staying true while open

    func testALiveArrivalGoesToTheTopWhenTheFilterShowsItAndOnlyOnce() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(NotificationsResponse(unread: 1, hasMore: false, notifications: [makeNotification(id: "old")])))
        let store = configuredStore(api)
        await store.setKind("alerts")
        await store.loadInitialNotifications()

        store.insertArrival(makeNotification(id: "s1"))
        XCTAssertEqual(store.rows.map(\.id), ["old"], "a session row does not belong under Alerts")

        let alert = PaiNotification(
            id: "a1", kind: .alert, title: "t", body: "b", createdAt: "2026-01-02T00:00:00Z", readAt: nil,
            sessionId: nil, sessionTitle: nil, anchor: nil, alert: nil, taskId: nil, taskName: nil, channel: "alerts")
        store.insertArrival(alert)
        store.insertArrival(alert)
        XCTAssertEqual(store.rows.map(\.id), ["a1", "old"])
    }

    func testArrivalsAreMatchedByChannelEvenWhenTheKindIsServedAsAgent() async {
        let api = FakeNotificationCenterApi()
        let store = configuredStore(api)
        await store.setKind("reports")
        let row = PaiNotification(
            id: "r1", kind: .agent, title: "t", body: "b", createdAt: "2026-01-02T00:00:00Z", readAt: nil,
            sessionId: nil, sessionTitle: nil, anchor: nil, alert: nil, taskId: nil, taskName: nil, channel: "reports")
        store.insertArrival(row)
        XCTAssertEqual(store.rows.map(\.id), ["r1"])
    }

    func testAnArrivalIsIgnoredWhileTheCentreIsNotOnScreen() async {
        let api = FakeNotificationCenterApi()
        let store = configuredStore(api)
        await store.loadInitialNotifications()
        store.setAttached(false)

        store.insertArrival(makeNotification(id: "s1"))

        XCTAssertTrue(store.rows.isEmpty)
    }

    /// A row read on another device turns read in place and a row that arrived meanwhile appears at
    /// the top; no loaded row is removed, also under Unread.
    func testARefreshTakesOverReadStateAndNewRowsWithoutRemovingAnyRow() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(
                NotificationsResponse(
                    unread: 2, hasMore: false,
                    notifications: [makeNotification(id: "1"), makeNotification(id: "2")],
                    unreadByChannel: ["sessions": 2])))
        let store = configuredStore(api)
        await store.setUnreadOnly(true)
        await store.loadInitialNotifications()
        XCTAssertEqual(store.rows.map(\.id), ["1", "2"])

        await api.setListResult(
            .success(
                NotificationsResponse(
                    unread: 2, hasMore: false,
                    notifications: [
                        makeNotification(id: "3"), makeNotification(id: "1", readAt: "2026-01-02T00:00:00Z"),
                        makeNotification(id: "2"),
                    ], unreadByChannel: ["sessions": 2])))
        await store.refreshLoadedRows()

        XCTAssertEqual(store.rows.map(\.id), ["3", "1", "2"])
        XCTAssertEqual(store.rows.map(\.isUnread), [true, false, true])
        let calls = await api.listCalls
        XCTAssertEqual(calls.last?.unreadOnly, false, "read-elsewhere rows must appear in the answer")
    }

    // MARK: - Counts

    func testCountsComeFromEveryAnswerAndASingleReadMovesItsKind() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(
                NotificationsResponse(
                    unread: 2, hasMore: false,
                    notifications: [
                        makeNotification(id: "1"), makeNotification(id: "a", kind: .alert, sessionId: nil),
                    ],
                    unreadByChannel: ["sessions": 1, "alerts": 1])))
        let store = configuredStore(api)
        await store.loadInitialNotifications()

        await store.markRead("a")
        XCTAssertEqual(store.unreadByChannel["alerts"], 0)
        XCTAssertEqual(store.unreadByChannel["sessions"], 1)
        XCTAssertEqual(store.unread, 1)

        store.applyLiveUnread(5, byChannel: ["sessions": 5])
        XCTAssertEqual(store.unreadByChannel["sessions"], 5)
        store.applyLiveUnread(6)
        XCTAssertEqual(store.unread, 6)
        XCTAssertEqual(store.unreadByChannel["sessions"], 5, "an event without per-kind counts keeps them")
    }

    /// A cold push tap resolves and opens a session directly, without the centre ever having
    /// loaded a page — `markRead` still has to tell the backend in that case.
    func testMarkReadOnARowNotLocallyLoadedStillCallsTheBackend() async {
        let api = FakeNotificationCenterApi()
        let store = NotificationCenterStore(api: api)

        await store.markRead("not-loaded")

        let calls = await api.markReadCalls
        XCTAssertEqual(calls, [["not-loaded"]])
        XCTAssertTrue(store.rows.isEmpty)
    }

    /// What reaching a session, by any route, or one arriving while it is already on screen,
    /// both call — the session-scoped form the backend's own `/api/notifications/read` takes,
    /// rather than walking a locally loaded row list this store may not even have.
    func testMarkSessionReadCallsTheSessionScopedEndpoint() async {
        let api = FakeNotificationCenterApi()
        let store = NotificationCenterStore(api: api)

        await store.markSessionRead("s1")

        let calls = await api.markSessionReadCalls
        XCTAssertEqual(calls, ["s1"])
    }

    /// A row's anchor is often still null at tap time -- resolution is lazy-on-read on the
    /// server, so the list fetch that populated `rows` frequently ran before the transcript
    /// message was even ingested. A row that already carries one needs no round trip.
    func testResolvedAnchorMessageIDReturnsTheLoadedRowsAnchorWithoutFetching() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(
                NotificationsResponse(
                    unread: 0, hasMore: false,
                    notifications: [makeNotification(id: "1", anchor: PaiNotificationAnchor(messageId: 42))])))
        let store = NotificationCenterStore(api: api)
        await store.loadInitialNotifications()

        let messageId = await store.resolvedAnchorMessageID(for: "1")

        XCTAssertEqual(messageId, 42)
        let calls = await api.getNotificationCalls
        XCTAssertTrue(calls.isEmpty)
    }

    /// The common case: the loaded row's anchor is still null, so this re-fetches the
    /// notification fresh, which is what triggers the server's own lazy resolution.
    func testResolvedAnchorMessageIDRefetchesWhenTheLoadedRowHasNoAnchorYet() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(NotificationsResponse(unread: 0, hasMore: false, notifications: [makeNotification(id: "1")])))
        await api.setGetNotificationResult(
            .success(makeNotification(id: "1", anchor: PaiNotificationAnchor(messageId: 99))))
        let store = NotificationCenterStore(api: api)
        await store.loadInitialNotifications()

        let messageId = await store.resolvedAnchorMessageID(for: "1")

        XCTAssertEqual(messageId, 99)
        let calls = await api.getNotificationCalls
        XCTAssertEqual(calls, ["1"])
    }

    /// Still unresolved after the re-fetch (or the row is gone) -- `nil`, the same "land at the
    /// normal restored position, no jump" degrade the web's own `?n=` fallback settles on.
    func testResolvedAnchorMessageIDIsNilWhenStillUnresolved() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(NotificationsResponse(unread: 0, hasMore: false, notifications: [makeNotification(id: "1")])))
        await api.setGetNotificationResult(.success(makeNotification(id: "1")))
        let store = NotificationCenterStore(api: api)
        await store.loadInitialNotifications()

        let messageId = await store.resolvedAnchorMessageID(for: "1")

        XCTAssertNil(messageId)
    }

    func testFocusIsConsumedOnce() {
        let api = FakeNotificationCenterApi()
        let store = NotificationCenterStore(api: api)
        store.focus(id: "n1")

        XCTAssertEqual(store.consumePendingFocus(), "n1")
        XCTAssertNil(store.consumePendingFocus())
    }

    /// An old alert outside the loaded page has to be fetched on its own and spliced in before
    /// it can ever be expanded — this is what makes that possible.
    func testEnsureLoadedFetchesAndPrependsARowNotAlreadyPresent() async {
        let api = FakeNotificationCenterApi()
        await api.setGetNotificationResult(.success(makeNotification(id: "old", kind: .alert)))
        let store = NotificationCenterStore(api: api)
        await store.loadInitialNotifications()

        await store.ensureLoaded(id: "old")

        XCTAssertEqual(store.rows.map(\.id), ["old"])
        let calls = await api.getNotificationCalls
        XCTAssertEqual(calls, ["old"])
    }

    /// A row already loaded needs no fetch — the whole point of checking first, since fetching
    /// on every focus would be a redundant round trip for the ordinary case.
    func testEnsureLoadedIsANoOpWhenTheRowIsAlreadyPresent() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(NotificationsResponse(unread: 0, hasMore: false, notifications: [makeNotification(id: "1")])))
        let store = NotificationCenterStore(api: api)
        await store.loadInitialNotifications()

        await store.ensureLoaded(id: "1")

        XCTAssertEqual(store.rows.map(\.id), ["1"])
        let calls = await api.getNotificationCalls
        XCTAssertTrue(calls.isEmpty)
    }

    /// The row itself stays — it is a historical record regardless of whether the alert it
    /// describes is still active — only `active` flips, in place.
    func testClearAlertPatchesTheRowInPlaceRatherThanReloading() async {
        let api = FakeNotificationCenterApi()
        let alert = PaiNotificationAlert(
            id: "a1", key: "disk", severity: "warning", source: "vm", transition: "raised", active: true)
        await api.setListResult(
            .success(
                NotificationsResponse(
                    unread: 0, hasMore: false, notifications: [makeNotification(id: "1", kind: .alert, alert: alert)]))
        )
        let store = NotificationCenterStore(api: api)
        await store.loadInitialNotifications()

        let cleared = await store.clearAlert("1")

        XCTAssertTrue(cleared)
        XCTAssertEqual(store.rows.first?.alert?.active, false)
        XCTAssertEqual(store.rows.first?.alert?.id, "a1", "the alert id itself is untouched by the patch")
        let calls = await api.clearAlertsCalls
        XCTAssertEqual(calls, [["a1"]])
        // No second `getNotifications` call beyond the initial load — a reload would have made
        // one, and this is exactly the reload this method exists to avoid.
        let listCalls = await api.listCalls
        XCTAssertEqual(listCalls.count, 1)
    }

    func testClearAlertLeavesTheRowUntouchedOnFailure() async {
        let api = FakeNotificationCenterApi()
        let alert = PaiNotificationAlert(
            id: "a1", key: "disk", severity: "warning", source: "vm", transition: "raised", active: true)
        await api.setListResult(
            .success(
                NotificationsResponse(
                    unread: 0, hasMore: false, notifications: [makeNotification(id: "1", kind: .alert, alert: alert)]))
        )
        await api.setClearAlertsResult(.failure(.transport("offline")))
        let store = NotificationCenterStore(api: api)
        await store.loadInitialNotifications()

        let cleared = await store.clearAlert("1")

        XCTAssertFalse(cleared)
        XCTAssertEqual(store.rows.first?.alert?.active, true)
    }

    /// A row with no `alert.id` (the alert itself has since been purged) has nothing to clear —
    /// the guard rather than a call that would fail anyway.
    func testClearAlertOnARowWithNoAlertIdDoesNothing() async {
        let api = FakeNotificationCenterApi()
        let alert = PaiNotificationAlert(
            id: nil, key: "disk", severity: "warning", source: "vm", transition: "raised", active: false)
        await api.setListResult(
            .success(
                NotificationsResponse(
                    unread: 0, hasMore: false, notifications: [makeNotification(id: "1", kind: .alert, alert: alert)]))
        )
        let store = NotificationCenterStore(api: api)
        await store.loadInitialNotifications()

        let cleared = await store.clearAlert("1")

        XCTAssertFalse(cleared)
        let calls = await api.clearAlertsCalls
        XCTAssertTrue(calls.isEmpty)
    }

    // MARK: unread-only filter

    func testUnreadOnlyRequeriesWithTheParameterAndKeepsItAcrossPages() async {
        let api = FakeNotificationCenterApi()
        await api.setListPages([
            NotificationsResponse(unread: 2, hasMore: true, notifications: [makeNotification(id: "2")]),
            NotificationsResponse(unread: 2, hasMore: false, notifications: [makeNotification(id: "1")]),
        ])
        let store = NotificationCenterStore(api: api)

        await store.setUnreadOnly(true)
        await store.loadMoreRows()

        let calls = await api.listCalls
        XCTAssertEqual(calls.map(\.unreadOnly), [true, true])
        XCTAssertEqual(calls.last?.beforeId, "2")
        XCTAssertEqual(store.rows.map(\.id), ["2", "1"])
    }

    /// Reading a row while the filter is on leaves it where it is until the next load.
    func testARowMarkedReadStaysUntilTheNextLoad() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(NotificationsResponse(unread: 1, hasMore: false, notifications: [makeNotification(id: "1")])))
        let store = NotificationCenterStore(api: api)
        await store.setUnreadOnly(true)

        await store.markRead("1")

        XCTAssertEqual(store.rows.map(\.id), ["1"])
        XCTAssertEqual(store.unread, 0)
    }

    func testTurningUnreadOnlyOffReloadsWithoutIt() async {
        let api = FakeNotificationCenterApi()
        let store = NotificationCenterStore(api: api)
        await store.setUnreadOnly(true)
        await store.setUnreadOnly(false)
        await store.setUnreadOnly(false)

        let calls = await api.listCalls
        XCTAssertEqual(calls.map(\.unreadOnly), [true, false])
    }

    /// What `PaiNotificationStreamClient`'s live events apply — a plain count set, with `rows`
    /// left exactly as loaded.
    func testApplyLiveUnreadSetsTheCountWithoutTouchingRows() async {
        let api = FakeNotificationCenterApi()
        await api.setListResult(
            .success(NotificationsResponse(unread: 1, hasMore: false, notifications: [makeNotification(id: "1")])))
        let store = NotificationCenterStore(api: api)
        await store.loadInitialNotifications()

        store.applyLiveUnread(4)

        XCTAssertEqual(store.unread, 4)
        XCTAssertEqual(store.rows.map(\.id), ["1"])
    }

    /// A heterogeneous batch — one confirmed read, one confirmed still unread, one the fetch
    /// failed for — resolves each id independently, and the failed one is simply absent rather
    /// than defaulted either way.
    func testReadStatusReturnsConfirmedStateAndOmitsFailures() async {
        let api = FakeNotificationCenterApi()
        await api.setGetNotificationResult(
            .success(makeNotification(id: "read1", readAt: "2026-01-01T00:00:00Z")), forId: "read1")
        await api.setGetNotificationResult(.success(makeNotification(id: "unread1")), forId: "unread1")
        await api.setGetNotificationResult(.failure(.transport("offline")), forId: "fail1")
        let store = NotificationCenterStore(api: api)

        let status = await store.readStatus(forIDs: ["read1", "unread1", "fail1"])

        XCTAssertEqual(status, ["read1": true, "unread1": false])
    }

    /// An empty request makes no calls at all — the common case, since most delivered
    /// notifications are already accounted for.
    func testReadStatusWithNoIDsMakesNoCalls() async {
        let api = FakeNotificationCenterApi()
        let store = NotificationCenterStore(api: api)

        let status = await store.readStatus(forIDs: [])

        XCTAssertTrue(status.isEmpty)
        let calls = await api.getNotificationCalls
        XCTAssertTrue(calls.isEmpty)
    }

    // MARK: - Filters kept across launches

    private func withDefaults(_ body: (UserDefaults) async -> Void) async {
        let suite = "pai-test-notifications-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        await body(defaults)
        defaults.removePersistentDomain(forName: suite)
    }

    func testTheThreeFiltersComeBackInANewStoreAndShapeItsFirstRequest() async {
        await withDefaults { defaults in
            let first = configuredStore(FakeNotificationCenterApi(), storage: defaults)
            await first.setKind("sessions")
            await first.setSource(.scheduled)
            await first.setUnreadOnly(true)

            let api = FakeNotificationCenterApi()
            let second = configuredStore(api, storage: defaults)
            XCTAssertEqual(second.kindID, "sessions")
            XCTAssertEqual(second.source, .scheduled)
            XCTAssertTrue(second.unreadOnly)

            await second.loadInitialNotifications()
            let calls = await api.listCalls
            XCTAssertEqual(calls.first?.channel, "sessions")
            XCTAssertEqual(calls.first?.source, .scheduled)
            XCTAssertEqual(calls.first?.unreadOnly, true)
        }
    }

    /// An earlier build stored the wire kind; it still opens on the same kind.
    func testAValueStoredByAnEarlierBuildIsTranslatedToTheKindId() async {
        await withDefaults { defaults in
            for (old, new) in [("agent", "sessions"), ("alert", "alerts"), ("reminder", "reminders"), ("all", "all")] {
                defaults.set(old, forKey: NotificationCenterStore.filterKey)
                XCTAssertEqual(configuredStore(FakeNotificationCenterApi(), storage: defaults).kindID, new)
            }
        }
    }

    /// The remembered kind survives a stretch where it is not served, and applies again once it is.
    func testAKindNotServedReadsAsAllWithoutForgettingIt() async {
        await withDefaults { defaults in
            defaults.set("alerts", forKey: NotificationCenterStore.filterKey)
            let store = NotificationCenterStore(api: FakeNotificationCenterApi(), storage: defaults)
            XCTAssertEqual(store.kindID, "all", "no kinds served yet")
            store.configure(kinds: Self.ownerKinds, hasScheduledSource: true)
            XCTAssertEqual(store.kindID, "alerts")
        }
    }

    func testAFreshStoreStartsUnfilteredAndAStoreWithoutStorageKeepsNothing() async {
        await withDefaults { defaults in
            let store = configuredStore(FakeNotificationCenterApi(), storage: defaults)
            XCTAssertEqual(store.kindID, "all")
            XCTAssertEqual(store.source, .any)
            XCTAssertFalse(store.unreadOnly)

            let unstored = NotificationCenterStore(api: FakeNotificationCenterApi())
            await unstored.setUnreadOnly(true)
            XCTAssertFalse(NotificationCenterStore(api: FakeNotificationCenterApi(), storage: defaults).unreadOnly)
        }
    }

    func testClearingAFilterIsRemembered() async {
        await withDefaults { defaults in
            let first = NotificationCenterStore(api: FakeNotificationCenterApi(), storage: defaults)
            await first.setUnreadOnly(true)
            await first.setUnreadOnly(false)
            XCTAssertFalse(NotificationCenterStore(api: FakeNotificationCenterApi(), storage: defaults).unreadOnly)
        }
    }
}
