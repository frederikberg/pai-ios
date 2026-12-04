import XCTest

@testable import PAIKit

/// What the phone sends and shows for decisions: the wire, the gate in front of every request,
/// the groups Open items draws, and answers written as lines of the session's draft.
@MainActor
final class DecisionsTests: XCTestCase {

    override func tearDown() {
        PaiStubURLProtocol.reset()
        super.tearDown()
    }

    // MARK: - Fakes and fixtures

    private func decision(
        _ number: Int, session: String = "s1", title: String = "Ship it", recommendation: String = "yes",
        state: DecisionState = .open, updatedAt: String = "2026-09-01T08:15:00.506812+00:00"
    ) -> Decision {
        Decision(
            id: "d-\(session)-\(number)", sessionId: session, sessionTitle: "Title \(session)", number: number,
            title: title, recommendation: recommendation, state: state, updatedAt: updatedAt)
    }

    /// Answers from a script and records what it was asked. `firstRead` can hold the first
    /// `getOpenDecisions` open so a test can let a newer read overtake it.
    private final class FakeApi: DecisionsApiClient, @unchecked Sendable {
        private let lock = NSLock()
        private var _requests: [String] = []
        var reads: [OpenDecisionsResponse] = []
        /// One session's reads in turn; once used up, a read fails and the store keeps what it has.
        var sessionReads: [SessionDecisionsResponse] = []
        var heldFirstRead: CheckedContinuation<OpenDecisionsResponse, Error>?
        var holdFirstRead = false
        var failNextRead = false
        let firstReadStarted: AsyncStream<Void>
        private let startedSignal: AsyncStream<Void>.Continuation

        init() {
            (firstReadStarted, startedSignal) = AsyncStream<Void>.makeStream()
        }

        var requests: [String] { lock.withLock { _requests } }

        func getOpenDecisions() async throws -> OpenDecisionsResponse {
            let (hold, fail) = lock.withLock { () -> (Bool, Bool) in
                _requests.append("read")
                defer {
                    holdFirstRead = false
                    failNextRead = false
                }
                return (holdFirstRead, failNextRead)
            }
            if fail { throw PaiError.http(statusCode: 503, reason: "unavailable") }
            if hold {
                return try await withCheckedThrowingContinuation { continuation in
                    heldFirstRead = continuation
                    startedSignal.yield()
                }
            }
            return lock.withLock { reads.isEmpty ? OpenDecisionsResponse(decisions: []) : reads.removeFirst() }
        }

        func getSessionDecisions(sessionId: String) async throws -> SessionDecisionsResponse {
            try lock.withLock {
                _requests.append("session \(sessionId)")
                guard !sessionReads.isEmpty else { throw PaiError.http(statusCode: 503, reason: "unavailable") }
                return sessionReads.removeFirst()
            }
        }

        func withdrawDecision(sessionId: String, number: Int) async throws -> Decision {
            lock.withLock { _requests.append("withdraw") }
            return Decision(id: "x", sessionId: sessionId, number: number, title: "t", recommendation: "r")
        }

        func takeDecision(sessionId: String, number: Int, into takerId: String) async throws -> TakenDecision {
            lock.withLock { _requests.append("take \(sessionId) \(number) into \(takerId)") }
            let original = Decision(id: "x", sessionId: sessionId, number: number, title: "t", recommendation: "r")
            return TakenDecision(decision: original, copy: original)
        }
    }

    private func makeStore(_ api: FakeApi, known: Bool = true) -> DecisionsStore {
        DecisionsStore(api: api, capabilities: { known ? Capabilities(role: .guest) : .unknown })
    }

    /// Drafts held in memory, keyed like the app's.
    private final class Drafts: ComposerDrafts {
        var texts: [String: String] = [:]
        func draftText(for key: String) -> String { texts[key] ?? "" }
        func setDraftText(key: String, text: String) { texts[key] = text }
    }

    private func makeClient() throws -> PaiApiClient {
        let factory = try PaiRequestFactory(
            baseURL: "https://pai.example.com", deviceName: "Test iPhone", tokenProvider: { "jwt" })
        return PaiApiClient(requestFactory: factory, urlSession: PaiStubURLProtocol.makeSession())
    }

    // MARK: - Wire

    func testADecisionWithAnUnknownStateAndAnExtraFieldStillDecodes() async throws {
        let json = """
            {"id":"i","session_id":"s","session_title":null,"number":4,"title":"t","context":"","recommendation":"yes",
            "options":["yes","no"],"blocks":false,"state":"parked","answer":null,"created_at":"c","updated_at":"u",
            "resolved_at":null,"priority":"high"}
            """
        let decoded = try JSONDecoder().decode(Decision.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.state, .unrecognized("parked"))
        XCTAssertEqual(decoded.number, 4)
    }

    func testWithdrawPostsToTheDecisionsOwnPathWithoutABody() async throws {
        PaiStubURLProtocol.stub = .init(
            statusCode: 200, headers: ["Content-Type": "application/json"],
            body: Data(
                """
                {"decision":{"id":"i","session_id":"s1","session_title":null,"number":3,"title":"t","context":"",\
                "recommendation":"yes","options":[],"blocks":false,"state":"withdrawn","answer":null,\
                "created_at":"c","updated_at":"u","resolved_at":"r"}}
                """.utf8))
        let client = try makeClient()
        let withdrawn = try await client.withdrawDecision(sessionId: "s1", number: 3)

        XCTAssertEqual(PaiStubURLProtocol.capturedRequest?.httpMethod, "POST")
        XCTAssertTrue(
            PaiStubURLProtocol.capturedRequest?.url?.path.hasSuffix("/api/session/s1/decisions/3/withdraw") ?? false)
        XCTAssertEqual(withdrawn.state, .withdrawn)
    }

    // MARK: - Store

    /// Until `/api/me` says who is signed in, no request leaves.
    func testNoRequestLeavesBeforeTheRoleIsKnown() async {
        let api = FakeApi()
        let store = makeStore(api, known: false)
        await store.refresh()
        await store.watch(sessionId: "s1")
        await store.refresh()
        XCTAssertEqual(api.requests, [])
    }

    /// A transcript on screen keeps its session's decisions current through every refresh the
    /// stream triggers, and stops costing a read once it is gone.
    func testRefreshRereadsAWatchedSessionUntilItIsUnwatched() async {
        let api = FakeApi()
        api.sessionReads = [
            SessionDecisionsResponse(decisions: [decision(3)]),
            SessionDecisionsResponse(decisions: [decision(3, state: .answered)]),
        ]
        let store = makeStore(api)
        await store.watch(sessionId: "s1")
        XCTAssertEqual(store.bySession["s1"]?.first?.state, .open)
        await store.refresh()
        XCTAssertEqual(store.bySession["s1"]?.first?.state, .answered)

        store.unwatch(sessionId: "s1")
        await store.refresh()
        XCTAssertEqual(api.requests.filter { $0 == "session s1" }.count, 2)
    }

    func testAnOlderSlowReadDoesNotOverwriteANewerOne() async {
        let api = FakeApi()
        api.holdFirstRead = true
        api.reads = [OpenDecisionsResponse(decisions: [decision(9)])]
        let store = makeStore(api)

        let slow = Task { await store.refresh() }
        for await _ in api.firstReadStarted { break }
        await store.refresh()
        XCTAssertEqual(store.open.map(\.number), [9])

        api.heldFirstRead?.resume(returning: OpenDecisionsResponse(decisions: [decision(1)]))
        await slow.value
        XCTAssertEqual(store.open.map(\.number), [9])
    }

    func testGroupsPutTheSessionWithTheNewestDecisionFirstAndSortAWithinByNumber() async {
        let api = FakeApi()
        api.reads = [
            OpenDecisionsResponse(decisions: [
                decision(5, session: "b"), decision(2, session: "a"), decision(1, session: "b"),
            ])
        ]
        let store = makeStore(api)
        await store.refresh()

        XCTAssertEqual(store.groups.map(\.sessionId), ["b", "a"])
        XCTAssertEqual(store.groups.first?.decisions.map(\.number), [1, 5])
        XCTAssertEqual(store.groups.first?.sessionTitle, "Title b")
    }

    // MARK: - A report's totals line, and continuing a session

    private func inReport(_ number: Int, state: DecisionState = .open) -> Decision {
        Decision(
            id: "r-\(number)", sessionId: "s1", number: number, title: "t", recommendation: "yes", state: state,
            reportId: "r1", reportTitle: "Plan")
    }

    /// A report with fourteen decisions of which nine are open reads "9 of 14 open" once its
    /// session's listing is read, and "9 open" until then.
    func testAReportsLineSaysHowManyOfItsDecisionsAreOpen() async throws {
        let api = FakeApi()
        let all = (1...14).map { inReport($0, state: $0 <= 9 ? .open : .answered) } + [decision(15)]
        api.reads = [OpenDecisionsResponse(decisions: all.filter { $0.state == .open })]
        api.sessionReads = [SessionDecisionsResponse(decisions: all)]
        let store = makeStore(api)
        await store.refresh()
        let group = try XCTUnwrap(store.groups.first { $0.reportId == "r1" })

        XCTAssertNil(store.total(of: group))
        XCTAssertEqual(group.openLine(total: store.total(of: group)), "9 open")
        await store.loadTotals(for: store.groups)
        XCTAssertEqual(store.total(of: group), 14)
        XCTAssertEqual(group.openLine(total: store.total(of: group)), "9 of 14 open")
        XCTAssertNil(store.total(of: try XCTUnwrap(store.groups.first { $0.reportId == nil })))
    }

    /// Continuing a session moves its own open decisions (not a report's) into the new session.
    func testContinuingASessionTakesItsPlainOpenDecisionsOnly() async {
        let api = FakeApi()
        api.reads = [
            OpenDecisionsResponse(decisions: [decision(1), decision(2), inReport(3), decision(4, session: "s2")])
        ]
        let store = makeStore(api)
        await store.refresh()

        let summary = await store.takeOpenDecisions(from: "s1", into: "new")

        XCTAssertEqual(summary, TakeSummary(moved: 2, refused: 0))
        XCTAssertEqual(api.requests.filter { $0.hasPrefix("take") }, ["take s1 1 into new", "take s1 2 into new"])
    }

    func testTheTakeBodyNamesTheTakingSession() async throws {
        let row =
            #"{"id":"i","session_id":"s","number":1,"title":"t","context":"","recommendation":"yes","options":[],"blocks":false,"state":"open","answer":null,"created_at":"c","updated_at":"u","resolved_at":null}"#
        PaiStubURLProtocol.stub = .init(
            statusCode: 200, headers: ["Content-Type": "application/json"],
            body: Data(#"{"decision":\#(row),"copy":\#(row)}"#.utf8))
        _ = try await makeClient().takeDecision(sessionId: "s", number: 1, into: "n")

        let request = try XCTUnwrap(PaiStubURLProtocol.capturedRequest)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertTrue(request.url?.path.hasSuffix("/api/session/s/decisions/1/take") ?? false)
    }

    // MARK: - A read that was overtaken by one that failed

    /// A newer read that fails (or is cancelled with the view that asked for it) says nothing
    /// about the older one still in the air, which succeeded: its list is the freshest there is.
    func testAnOlderReadStillLandsWhenTheNewerOneFailed() async {
        let api = FakeApi()
        api.holdFirstRead = true
        let store = makeStore(api)

        let older = Task { await store.refresh() }
        for await _ in api.firstReadStarted { break }
        api.failNextRead = true
        await store.refresh()
        XCTAssertEqual(store.open.map(\.number), [])

        api.heldFirstRead?.resume(returning: OpenDecisionsResponse(decisions: [decision(4)]))
        await older.value
        XCTAssertEqual(store.open.map(\.number), [4])
    }

    // MARK: - Groups

    /// A report's decisions are one group apart from the rest of their session, and a group
    /// holding a blocking decision comes first whatever its age.
    func testAReportsDecisionsGroupApartAndBlockingGroupsComeFirst() async {
        func report(_ d: Decision, _ id: String) -> Decision {
            Decision(
                id: d.id, sessionId: d.sessionId, sessionTitle: d.sessionTitle, number: d.number, title: d.title,
                recommendation: d.recommendation, blocks: d.number == 7, reportId: id, reportTitle: "Plan")
        }
        let groups = DecisionsStore.groups([
            decision(1, session: "a"), report(decision(2, session: "a"), "r1"), report(decision(7, session: "b"), "r2"),
        ])
        XCTAssertEqual(groups.map(\.id), ["report:r2", "a", "report:r1"])
        XCTAssertEqual(groups.last?.title, "Plan")
    }

    // MARK: - Answers as lines of the draft

    /// A tap writes the line, a second tap on another answer rewrites it where it stands, and a
    /// tap on the answer the line already holds takes it out; what was typed around it stays.
    func testChoosingWritesRewritesAndRemovesTheLineInPlace() async {
        let store = makeStore(FakeApi())
        let drafts = Drafts()
        drafts.texts["s1"] = "Looks good."
        let d = decision(9)

        store.choose("yes", for: d, drafts: drafts)
        drafts.texts["s1"]! += "And tell me when it starts."
        store.choose("no", for: d, drafts: drafts)
        XCTAssertEqual(drafts.texts["s1"], "Looks good.\nD9: no\nAnd tell me when it starts.")
        XCTAssertEqual(store.answerInDraft(d, drafts: drafts), "no")

        store.choose("no", for: d, drafts: drafts)
        XCTAssertEqual(drafts.texts["s1"], "Looks good.\nAnd tell me when it starts.")
        XCTAssertNil(store.answerInDraft(d, drafts: drafts))
    }

    /// All as recommended fills only what the message does not answer yet.
    func testAllAsRecommendedLeavesAnAnswerAlreadyInTheMessage() async {
        let store = makeStore(FakeApi())
        let drafts = Drafts()
        drafts.texts["s1"] = "D1: not yet"
        store.writeAllRecommended([decision(1), decision(2, recommendation: "shared")], drafts: drafts)
        XCTAssertEqual(drafts.texts["s1"], "D1: not yet\nD2: shared\n")
    }
}
