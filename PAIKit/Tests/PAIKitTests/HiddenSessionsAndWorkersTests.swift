import XCTest

@testable import PAIKit

/// Hiding a session, the workers a session started, and the strip that leads back to a recording.
@MainActor
final class HiddenSessionsAndWorkersTests: XCTestCase {
    private func loaded(_ sessions: [Session], api: FakeSessionListApi = FakeSessionListApi()) async -> (
        SessionListStore, FakeSessionListApi
    ) {
        await api.setGetSessionsResult { _ in .success(SessionsPage(sessions: sessions, nextCursor: nil)) }
        let store = SessionListStore(api: api, debounceNanos: 1_000_000)
        await store.loadInitialSessions()
        return (store, api)
    }

    // MARK: Row copies

    func testTheHiddenMarkAndTheStarterSurviveEveryCopyOfARow() async throws {
        let json = """
            {"id":"w1","session_type":"home","status":"active","state":"ready","blocker":null,"title":null,
             "title_locked":null,"initial_message":null,"session_tokens":0,"claude_session_id":null,"cse_id":null,
             "created_at":null,"updated_at":null,"last_activity_at":null,"working_dir":null,
             "hidden_at":"2026-12-26T10:00:00+00:00","started_by_session_id":"boss","pinned_at":"2026-12-26T09:00:00Z"}
            """
        let row = try JSONDecoder().decode(Session.self, from: Data(json.utf8))
        XCTAssertTrue(row.isHidden)
        let copies = [
            row.withPinnedAt(nil),
            row.withLastActivityAt("2026-12-26T11:00:00Z"),
            row.withLiveStatus(
                state: .ready, blocker: nil, turnState: nil, displayState: nil, activityCounts: nil,
                secretGrantable: nil, secretPrompt: nil, liveModel: nil, model: nil, pendingModel: nil),
        ]
        for copy in copies {
            XCTAssertEqual(copy.hiddenAt, "2026-12-26T10:00:00+00:00")
            XCTAssertEqual(copy.startedBySessionId, "boss")
        }
        let shown = row.withHiddenAt(nil, pinnedAt: row.pinnedAt)
        XCTAssertFalse(shown.isHidden)
        XCTAssertEqual(shown.startedBySessionId, "boss")
    }

    // MARK: The list

    func testHiddenSessionsLeaveTheListUnlessShownOrSearchedFor() async {
        let (store, _) = await loaded([
            SessionFixture.make(id: "a", title: "Alpha"),
            SessionFixture.make(id: "b", title: "Bravo", hiddenAt: "2026-12-26T10:00:00Z"),
        ])
        XCTAssertEqual(store.rows.map(\.id), ["a"])
        store.setShowHidden(true)
        XCTAssertEqual(Set(store.rows.map(\.id)), ["a", "b"])
        XCTAssertEqual(store.rows.first { $0.id == "b" }?.isHidden, true)
        store.setShowHidden(false)
        store.updateFilterText("bravo")
        XCTAssertEqual(store.rows.map(\.id).contains("b"), true, "a search is a deliberate look")
    }

    func testAListOfOnlyHiddenSessionsIsNotNoSessionsYet() async {
        let (store, _) = await loaded([SessionFixture.make(id: "b", hiddenAt: "2026-12-26T10:00:00Z")])
        XCTAssertEqual(store.emptyState, .noMatchingSessions)
    }

    func testHidingTakesThePinOffAtOnceAndAFailedHidePutsTheRowBack() async throws {
        let pinned = SessionFixture.make(id: "a", pinnedAt: "2026-12-25T10:00:00Z")
        let (store, api) = await loaded([pinned])
        await api.setSetHiddenResult(.failure(.http(statusCode: 500, reason: "server error")))
        let failure = await store.setHidden(id: "a", hidden: true)
        XCTAssertNotNil(failure)
        let after = try XCTUnwrap(store.session(withId: "a"))
        XCTAssertFalse(after.isHidden)
        XCTAssertNotNil(after.pinnedAt, "the pin comes back with the row")

        await api.setSetHiddenResult(
            .success(SessionFixture.make(id: "a", pinnedAt: nil, hiddenAt: "2026-12-26T10:00:00Z")))
        let ok = await store.setHidden(id: "a", hidden: true)
        XCTAssertNil(ok)
        let hidden = try XCTUnwrap(store.session(withId: "a"))
        XCTAssertTrue(hidden.isHidden)
        XCTAssertNil(hidden.pinnedAt)
        XCTAssertTrue(store.rows.isEmpty)
    }

    // MARK: Workers

    private final class FakeWorkersApi: WorkersApiClient, @unchecked Sendable {
        var found: [Session] = []
        func getWorkers(startedBy sessionId: String) async throws -> [Session] { found }
    }

    func testWorkersMergeWhatWasFetchedWithTheLiveRowsOfTheListNewestFirst() async {
        let api = FakeWorkersApi()
        api.found = [
            SessionFixture.make(id: "w1", lastActivityAt: "2026-12-26T09:00:00Z", startedBySessionId: "boss"),
            SessionFixture.make(id: "w2", lastActivityAt: "2026-12-26T08:00:00Z", startedBySessionId: "boss"),
            SessionFixture.make(id: "other", startedBySessionId: "someone-else"),
        ]
        let store = SessionWorkersStore(starterId: "boss", api: api)
        await store.load()
        let live = [
            SessionFixture.make(
                id: "w2", state: .blocked, lastActivityAt: "2026-12-26T12:00:00Z", startedBySessionId: "boss"),
            SessionFixture.make(id: "w3", lastActivityAt: "2026-12-26T10:00:00Z", startedBySessionId: "boss"),
        ]
        let workers = store.workers(in: live)
        XCTAssertEqual(workers.map(\.id), ["w2", "w3", "w1"])
        XCTAssertEqual(workers.first?.state, .blocked, "the list's live row wins over the fetched one")
        XCTAssertTrue(workers.contains(where: WorkersPresenter.wantsYou))
        XCTAssertEqual(WorkersPresenter.label(count: 1), "1 worker")
        XCTAssertEqual(WorkersPresenter.label(count: 3), "3 workers")
    }

    // MARK: The recording strip

    private func strip(
        state: VoiceRecordingState = .recording, muted: Bool = false, key: String?, title: String? = "Fix the parser"
    ) -> RecordingReturn? {
        RecordingReturn.make(state: state, isMuted: muted, sttMode: .live, draftKey: key, sessionTitle: title)
    }

    func testTheStripNamesTheSessionTheTakeWritesInto() throws {
        let take = try XCTUnwrap(strip(key: "sess-1"))
        XCTAssertEqual(take.label, "Rec · live · Fix the parser")
        XCTAssertEqual(take.destination, .session("sess-1"))
        XCTAssertFalse(take.isAmber)
        XCTAssertEqual(try XCTUnwrap(strip(key: "sess-1", title: nil)).label, "Rec · live · a session")
        XCTAssertEqual(try XCTUnwrap(strip(state: .stopping, key: "sess-1")).label, "Finishing · live · Fix the parser")
        XCTAssertTrue(try XCTUnwrap(strip(state: .stopping, key: "sess-1")).isAmber)
        XCTAssertEqual(try XCTUnwrap(strip(muted: true, key: "sess-1")).label, "Muted · live · Fix the parser")
        let fresh = try XCTUnwrap(strip(key: DraftKey.newSession))
        XCTAssertEqual(fresh.label, "Rec · live · New session")
        XCTAssertEqual(fresh.destination, .newSession)
    }

    func testTheStripLeavesOutWhatHasItsOwnScreenAndWhatIsNotRecording() {
        XCTAssertNil(strip(state: .idle, key: "sess-1"))
        XCTAssertNil(strip(key: SelfReportStore.dictationKey))
        XCTAssertNil(strip(key: RecordingKind.todosDraftPrefix + "x"))
        XCTAssertNil(strip(key: RecordingKind.feedbackDraftPrefix + "s"))
        XCTAssertEqual(strip(key: nil)?.destination, .recordings)
    }

    func testTheStripHidesOnTheScreenItLeadsToAndWhileACallOwnsTheStrip() throws {
        let take = try XCTUnwrap(strip(key: "sess-1"))
        XCTAssertFalse(take.isShown(onTop: .session(id: "sess-1"), callIsLive: false))
        XCTAssertTrue(take.isShown(onTop: .session(id: "sess-2"), callIsLive: false))
        XCTAssertTrue(take.isShown(onTop: nil, callIsLive: false))
        XCTAssertFalse(take.isShown(onTop: nil, callIsLive: true))
        let fresh = try XCTUnwrap(strip(key: DraftKey.newSession))
        XCTAssertFalse(fresh.isShown(onTop: .createSession, callIsLive: false))
        XCTAssertTrue(fresh.isShown(onTop: .session(id: "sess-1"), callIsLive: false))
    }
}
