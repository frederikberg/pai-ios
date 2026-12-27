import XCTest
@testable import PAIKit

/// The "N waiting on you" chip and its filter: the count rides the poll the list already makes,
/// the filter itself is the server's own `waiting=true` page (never a client-side derivation),
/// live rows patch it, and the filter ends by itself when nothing waits anymore. The ordinary
/// list stays mounted underneath either way — `rows` never changes with the filter, the filter
/// reads `waitingRows` and its own paging and empty state.
@MainActor
final class SessionListWaitingTests: XCTestCase {

    private func makeStore(api: FakeSessionListApi) -> SessionListStore {
        SessionListStore(api: api)
    }

    private func blocked(_ id: String, _ activity: String, title: String? = nil) -> Session {
        SessionFixture.make(
            id: id, state: .blocked, displayState: .blocked, title: title, updatedAt: activity,
            lastActivityAt: activity
        )
    }

    private func ready(_ id: String, _ activity: String) -> Session {
        SessionFixture.make(
            id: id, state: .ready, displayState: .done, title: id, updatedAt: activity,
            lastActivityAt: activity
        )
    }

    /// Poll until the condition holds, or fail after a generous ceiling — a scheduled refetch
    /// lands on its own tick, not on the test's schedule.
    private func awaitCondition(
        _ timeout: Duration = .seconds(5), _ condition: () async -> Bool,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        let deadline = ContinuousClock().now + timeout
        while ContinuousClock().now < deadline {
            if await condition() { return }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        XCTFail("condition did not hold within \(timeout)", file: file, line: line)
    }

    private func waitingCallCount(_ api: FakeSessionListApi) async -> Int {
        await api.getSessionsCalls.filter(\.waiting).count
    }

    func testCountRidesTheInitialLoad() async {
        let api = FakeSessionListApi()
        await api.setGetSessionsResult { call in
            .success(SessionsPage(sessions: [], nextCursor: nil, waitingCount: call.waitingCount ? 3 : nil))
        }
        let store = makeStore(api: api)
        await store.loadInitialSessions()
        XCTAssertEqual(store.waitingCount, 3)
        let calls = await api.getSessionsCalls
        XCTAssertEqual(calls.count, 1)
        XCTAssertTrue(calls[0].waitingCount)
        XCTAssertFalse(calls[0].waiting)
    }

    func testNoHeaderMeansNoCountAndNoFault() async {
        // An older server sends no X-Waiting-Count: the phone derives nothing and shows no chip.
        let api = FakeSessionListApi()
        await api.setGetSessionsResult { _ in .success(SessionsPage(sessions: [], nextCursor: nil)) }
        let store = makeStore(api: api)
        await store.loadInitialSessions()
        XCTAssertNil(store.waitingCount)
    }

    func testFilterOnFetchesTheServersWaitingPage() async {
        let api = FakeSessionListApi()
        let waiting = blocked("w1", "2026-01-03T00:00:00Z")
        let ordinary = ready("o1", "2026-01-04T00:00:00Z")
        await api.setGetSessionsResult { call in
            if call.waiting { return .success(SessionsPage(sessions: [waiting], nextCursor: nil)) }
            return .success(SessionsPage(sessions: [ordinary], nextCursor: nil, waitingCount: 1))
        }
        let store = makeStore(api: api)
        await store.loadInitialSessions()
        XCTAssertEqual(store.rows.map(\.id), ["o1"])

        await store.setWaitingOnly(true)
        XCTAssertTrue(store.waitingOnly)
        // The filter is its own view over the ordinary list, not a narrowing of it: the ordinary
        // rows do not change, the filter reads its own.
        XCTAssertEqual(store.rows.map(\.id), ["o1"])
        XCTAssertEqual(store.waitingRows.map(\.id), ["w1"])
        let calls = await api.getSessionsCalls
        XCTAssertEqual(calls.filter(\.waiting).count, 1)
        XCTAssertEqual(calls.filter(\.waiting).first?.kind, .listed)
    }

    func testFilterOffLeavesTheOrdinaryListUntouched() async {
        let api = FakeSessionListApi()
        let waiting = blocked("w1", "2026-01-03T00:00:00Z")
        let ordinary = ready("o1", "2026-01-04T00:00:00Z")
        await api.setGetSessionsResult { call in
            if call.waiting { return .success(SessionsPage(sessions: [waiting], nextCursor: nil)) }
            return .success(SessionsPage(sessions: [ordinary], nextCursor: nil, waitingCount: 1))
        }
        let store = makeStore(api: api)
        await store.loadInitialSessions()
        await store.setWaitingOnly(true)
        XCTAssertEqual(store.waitingRows.map(\.id), ["w1"])
        await store.setWaitingOnly(false)
        XCTAssertFalse(store.waitingOnly)
        XCTAssertEqual(store.rows.map(\.id), ["o1"])
        // Turning the filter off costs no request: the ordinary list never moved.
        let calls = await api.getSessionsCalls
        XCTAssertEqual(calls.count, 2)
    }

    func testLiveRowsPatchThePage() async {
        // A blocked row the synced list holds livelier than the page's copy shows its live self.
        let api = FakeSessionListApi()
        let staleCopy = blocked("w1", "2026-01-03T00:00:00Z", title: "old title")
        let liveCopy = blocked("w1", "2026-01-05T00:00:00Z", title: "live title")
        await api.setGetSessionsResult { call in
            if call.waiting { return .success(SessionsPage(sessions: [staleCopy], nextCursor: nil)) }
            return .success(SessionsPage(sessions: [liveCopy], nextCursor: nil, waitingCount: 1))
        }
        let store = makeStore(api: api)
        await store.loadInitialSessions()
        await store.setWaitingOnly(true)
        XCTAssertEqual(store.waitingRows.map(\.id), ["w1"])
        XCTAssertEqual(store.waitingRows.first?.displayTitle, "live title")
    }

    func testLiveWaitingRowJoinsACompletePage() async {
        // The page is complete (no cursor): a live blocked row it does not carry joins.
        let api = FakeSessionListApi()
        let onPage = blocked("w1", "2026-01-03T00:00:00Z")
        let liveOnly = blocked("w2", "2026-01-02T00:00:00Z")
        let ordinary = ready("o1", "2026-01-04T00:00:00Z")
        await api.setGetSessionsResult { call in
            if call.waiting { return .success(SessionsPage(sessions: [onPage], nextCursor: nil)) }
            return .success(
                SessionsPage(sessions: [liveOnly, ordinary], nextCursor: nil, waitingCount: 2))
        }
        let store = makeStore(api: api)
        await store.loadInitialSessions()
        await store.setWaitingOnly(true)
        XCTAssertEqual(store.waitingRows.map(\.id), ["w1", "w2"])
    }

    func testLiveRowBeyondAnIncompletePageStaysOut() async {
        // The page has more pages behind its cursor: a live row older than the page's oldest
        // fetched activity does not join — it belongs to a page not loaded yet.
        let api = FakeSessionListApi()
        let onPage = blocked("w1", "2026-01-03T00:00:00Z")
        let tooOld = blocked("w0", "2026-01-01T00:00:00Z")
        await api.setGetSessionsResult { call in
            if call.waiting {
                return .success(SessionsPage(sessions: [onPage], nextCursor: "cursor-2"))
            }
            return .success(SessionsPage(sessions: [tooOld], nextCursor: nil, waitingCount: 2))
        }
        let store = makeStore(api: api)
        await store.loadInitialSessions()
        await store.setWaitingOnly(true)
        XCTAssertEqual(store.waitingRows.map(\.id), ["w1"])
        XCTAssertTrue(store.waitingHasMoreRows)
    }

    func testHiddenAndSubagentRowsNeverJoin() async {
        let api = FakeSessionListApi()
        let hidden = SessionFixture.make(
            id: "h1", state: .blocked, displayState: .blocked, updatedAt: "2026-01-03T00:00:00Z",
            lastActivityAt: "2026-01-03T00:00:00Z", hiddenAt: "2026-01-02T00:00:00Z"
        )
        let subagent = SessionFixture.make(
            id: "s1", state: .blocked, displayState: .blocked, updatedAt: "2026-01-03T00:00:00Z",
            lastActivityAt: "2026-01-03T00:00:00Z", kind: .subagent
        )
        await api.setGetSessionsResult { call in
            if call.waiting { return .success(SessionsPage(sessions: [], nextCursor: nil)) }
            return .success(SessionsPage(sessions: [hidden, subagent], nextCursor: nil, waitingCount: 2))
        }
        let store = makeStore(api: api)
        await store.loadInitialSessions()
        await store.setWaitingOnly(true)
        XCTAssertTrue(store.waitingRows.isEmpty)
        XCTAssertEqual(store.waitingEmptyState, .noWaitingSessions)
    }

    func testLiveCopyThatStoppedWaitingLeavesAtOnce() async {
        // One conversation stops waiting while another starts: the count does not move, so no
        // refetch is scheduled — the live copies alone take the stale row out and bring the new
        // one in.
        let api = FakeSessionListApi()
        let onPage = blocked("w1", "2026-01-03T00:00:00Z")
        let stillWaiting = blocked("w2", "2026-01-04T00:00:00Z")
        let answered = ready("w1", "2026-01-06T00:00:00Z")
        let started = blocked("w3", "2026-01-05T00:00:00Z")
        await api.setGetSessionsResult { call in
            if call.waiting { return .success(SessionsPage(sessions: [onPage, stillWaiting], nextCursor: nil)) }
            if call.since != nil {
                return .success(SessionsPage(sessions: [answered, started], nextCursor: nil, waitingCount: 2))
            }
            return .success(SessionsPage(sessions: [onPage, stillWaiting], nextCursor: nil, waitingCount: 2))
        }
        let store = makeStore(api: api)
        await store.loadInitialSessions()
        await store.setWaitingOnly(true)
        XCTAssertEqual(store.waitingRows.map(\.id), ["w2", "w1"])
        let before = await waitingCallCount(api)
        await store.pollSyncedSessions()
        XCTAssertEqual(store.waitingCount, 2)
        // w1 answered and leaves; w3 started and joins — a new row waits at the bottom for the
        // next settle, so it sorts under w2.
        XCTAssertEqual(store.waitingRows.map(\.id), ["w2", "w3"])
        let after = await waitingCallCount(api)
        XCTAssertEqual(after, before)
    }

    func testCoveredListDoesNotPageWhileTheFilterIsOn() async {
        // The ordinary list has another page behind its cursor; while the filter covers it, its
        // own paging ask fetches nothing.
        let api = FakeSessionListApi()
        let ordinary = ready("o1", "2026-01-04T00:00:00Z")
        let waiting = blocked("w1", "2026-01-03T00:00:00Z")
        await api.setGetSessionsResult { call in
            if call.waiting { return .success(SessionsPage(sessions: [waiting], nextCursor: nil)) }
            return .success(SessionsPage(sessions: [ordinary], nextCursor: "cursor-2", waitingCount: 1))
        }
        let store = makeStore(api: api)
        await store.loadInitialSessions()
        XCTAssertTrue(store.hasMoreRows)
        await store.setWaitingOnly(true)
        let before = await api.getSessionsCalls.count
        await store.loadMoreRows()
        let after = await api.getSessionsCalls.count
        XCTAssertEqual(after, before)
        XCTAssertEqual(store.rows.map(\.id), ["o1"])
    }

    func testFilterEndsByItselfWhenNothingWaitsAnymore() async {
        let api = FakeSessionListApi()
        let waiting = blocked("w1", "2026-01-03T00:00:00Z")
        let ordinary = ready("o1", "2026-01-04T00:00:00Z")
        await api.setGetSessionsResult { call in
            if call.waiting { return .success(SessionsPage(sessions: [waiting], nextCursor: nil)) }
            if call.since != nil {
                // The poll answers: nothing waits anymore.
                return .success(SessionsPage(sessions: [], nextCursor: nil, waitingCount: 0))
            }
            return .success(SessionsPage(sessions: [ordinary], nextCursor: nil, waitingCount: 1))
        }
        let store = makeStore(api: api)
        await store.loadInitialSessions()
        await store.setWaitingOnly(true)
        XCTAssertTrue(store.waitingOnly)
        await store.pollSyncedSessions()
        XCTAssertFalse(store.waitingOnly)
        XCTAssertEqual(store.waitingCount, 0)
        XCTAssertEqual(store.rows.map(\.id), ["o1"])
    }

    func testMovedCountRefetchesTheWaitingPage() async {
        let api = FakeSessionListApi()
        let waiting = blocked("w1", "2026-01-03T00:00:00Z")
        await api.setGetSessionsResult { call in
            if call.waiting { return .success(SessionsPage(sessions: [waiting], nextCursor: nil)) }
            if call.since != nil {
                return .success(SessionsPage(sessions: [], nextCursor: nil, waitingCount: 5))
            }
            return .success(SessionsPage(sessions: [], nextCursor: nil, waitingCount: 1))
        }
        let store = makeStore(api: api)
        await store.loadInitialSessions()
        await store.setWaitingOnly(true)
        let before = await waitingCallCount(api)
        XCTAssertEqual(before, 1)
        await store.pollSyncedSessions()
        await awaitCondition { await self.waitingCallCount(api) > before }
        let after = await waitingCallCount(api)
        XCTAssertEqual(after, 2)
        XCTAssertEqual(store.waitingCount, 5)
    }

    func testLoadMoreWaitingRowsPagesTheFilter() async {
        let api = FakeSessionListApi()
        let first = blocked("w1", "2026-01-03T00:00:00Z")
        let second = blocked("w2", "2026-01-02T00:00:00Z")
        await api.setGetSessionsResult { call in
            if call.waiting {
                if call.cursor == "cursor-2" {
                    return .success(SessionsPage(sessions: [second], nextCursor: nil))
                }
                return .success(SessionsPage(sessions: [first], nextCursor: "cursor-2"))
            }
            return .success(SessionsPage(sessions: [], nextCursor: nil, waitingCount: 2))
        }
        let store = makeStore(api: api)
        await store.loadInitialSessions()
        await store.setWaitingOnly(true)
        XCTAssertEqual(store.waitingRows.map(\.id), ["w1"])
        XCTAssertTrue(store.waitingHasMoreRows)
        await store.loadMoreWaitingRows()
        XCTAssertEqual(store.waitingRows.map(\.id), ["w1", "w2"])
        XCTAssertFalse(store.waitingHasMoreRows)
    }

    func testSessionLookupAlsoSeesTheWaitingPage() async {
        let api = FakeSessionListApi()
        let waiting = blocked("w1", "2026-01-03T00:00:00Z")
        await api.setGetSessionsResult { call in
            if call.waiting { return .success(SessionsPage(sessions: [waiting], nextCursor: nil)) }
            return .success(SessionsPage(sessions: [], nextCursor: nil, waitingCount: 1))
        }
        let store = makeStore(api: api)
        await store.loadInitialSessions()
        await store.setWaitingOnly(true)
        XCTAssertEqual(store.session(withId: "w1")?.id, "w1")
    }

    func testCoveredListKeepsItsOrderWhileTheFilterIsOn() async {
        // The ordinary list is scrolled away from its top. The filter goes on; the waiting
        // list, at its own top, reports where the list stands and that it is scrolling — those
        // reports describe the covered list and are ignored. Activity arrives; when the filter
        // comes off, the order is what it was.
        let api = FakeSessionListApi()
        let a = ready("a", "2026-01-01T00:00:00Z")
        let b = ready("b", "2026-01-02T00:00:00Z")
        let aBusier = ready("a", "2026-01-03T00:00:00Z")
        let waiting = blocked("w1", "2026-01-04T00:00:00Z")
        await api.setGetSessionsResult { call in
            if call.waiting { return .success(SessionsPage(sessions: [waiting], nextCursor: nil)) }
            if call.since != nil {
                return .success(SessionsPage(sessions: [aBusier], nextCursor: nil, waitingCount: 1))
            }
            return .success(SessionsPage(sessions: [a, b], nextCursor: nil, waitingCount: 1))
        }
        let store = SessionListStore(
            api: api,
            orderTiming: .init(
                settle: 20_000_000, settleMax: 100_000_000, interactionIdle: 20_000_000,
                release: 10_000_000)
        )
        await store.loadInitialSessions()
        XCTAssertEqual(store.rows.map(\.id), ["b", "a"])
        store.setListAwayFromTop(true)
        await store.setWaitingOnly(true)
        store.setListAwayFromTop(false)
        store.noteListInteraction()
        await store.pollSyncedSessions()
        try? await Task.sleep(nanoseconds: 200_000_000)
        await store.setWaitingOnly(false)
        XCTAssertEqual(store.rows.map(\.id), ["b", "a"])
    }

    func testAnyOtherAskEndsTheWaitingFilter() async {
        let api = FakeSessionListApi()
        let waiting = blocked("w1", "2026-01-03T00:00:00Z")
        let ordinary = ready("o1", "2026-01-04T00:00:00Z")
        await api.setGetSessionsResult { call in
            if call.waiting { return .success(SessionsPage(sessions: [waiting], nextCursor: nil)) }
            return .success(SessionsPage(sessions: [ordinary], nextCursor: nil, waitingCount: 1))
        }
        let store = makeStore(api: api)
        await store.loadInitialSessions()

        await store.setWaitingOnly(true)
        store.setHideClosed(true)
        XCTAssertFalse(store.waitingOnly)

        await store.setWaitingOnly(true)
        store.updateFilterText("hallo")
        XCTAssertFalse(store.waitingOnly)

        await store.setWaitingOnly(true)
        store.setScope(.scheduled)
        XCTAssertFalse(store.waitingOnly)

        await store.setWaitingOnly(true)
        store.setMachineFilter("laptop")
        XCTAssertFalse(store.waitingOnly)

        await store.setWaitingOnly(true)
        store.setTimeWindow(.preset(.last30Days))
        XCTAssertFalse(store.waitingOnly)

        await store.setWaitingOnly(true)
        store.setSearching(true)
        XCTAssertFalse(store.waitingOnly)

        // Re-applying a persisted machine choice is not a new ask: it leaves the filter on.
        let suite = "pai-test-waiting-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("laptop", forKey: SessionListStore.machineKey)
        let restored = SessionListStore(api: api, storage: defaults)
        await restored.loadInitialSessions()
        await restored.setWaitingOnly(true)
        restored.restoreMachineFilter(knownSlugs: ["laptop"])
        XCTAssertEqual(restored.machineFilter, "laptop")
        XCTAssertTrue(restored.waitingOnly)
    }
}
