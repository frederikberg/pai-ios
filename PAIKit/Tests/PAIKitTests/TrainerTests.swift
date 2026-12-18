import XCTest

@testable import PAIKit

// MARK: - Fakes

private actor FakeTrainerBackend: TrainerAskBackend, AppSessionApiClient {
    var session = SessionFixture.make(id: "trainer-session")
    /// The transcript as the server holds it; a read answers the rows after the id asked for.
    var rows: [Message] = []
    /// Rows the transcript gains with each read after the send, one batch per read.
    var arrivals: [[Message]] = []
    var failingReads = 0
    var resumeResult: Result<ResumeResponse, PaiError> = .success(
        ResumeResponse(status: .resumed, detail: nil, session: nil))
    private(set) var sends: [(message: String, clientMessageId: String, files: [PaiFileUpload])] = []
    private(set) var resumed: [String] = []
    private var takenIds: [String: Int] = [:]

    func set(rows: [Message]) { self.rows = rows }
    func set(arrivals: [[Message]]) { self.arrivals = arrivals }
    func set(failingReads: Int) { self.failingReads = failingReads }
    func set(resumeResult: Result<ResumeResponse, PaiError>) { self.resumeResult = resumeResult }
    func set(session: Session) { self.session = session }

    func getAppSession(appId: String) async throws -> AppSessionResponse {
        AppSessionResponse(session: session)
    }

    func freshAppSession(appId: String) async throws -> AppSessionResponse {
        var fresh = SessionFixture.make(id: session.id + "-fresh")
        fresh.app = appId
        session = fresh
        return AppSessionResponse(session: fresh)
    }

    func getMessages(sessionId: String, page: MessagesPage) async throws -> [Message] {
        switch page {
        case .tail(let limit):
            return Array(rows.suffix(limit ?? rows.count))
        case .after(let id, _):
            if failingReads > 0 {
                failingReads -= 1
                throw PaiError.transport("offline")
            }
            if !arrivals.isEmpty { rows += arrivals.removeFirst() }
            return rows.filter { $0.id > id }
        case .before:
            return []
        }
    }

    /// One message per client id, as the server keeps it: a repeat answers the first one's id.
    func sendToSession(
        sessionId: String, message: String, clientMessageId: String, files: [PaiFileUpload]
    ) async throws -> PostMessageResponse {
        if let taken = takenIds[clientMessageId] {
            return PostMessageResponse(sessionId: sessionId, messageId: taken, duplicate: true)
        }
        sends.append((message, clientMessageId, files))
        let id = 500 + sends.count
        takenIds[clientMessageId] = id
        return PostMessageResponse(sessionId: sessionId, messageId: id)
    }

    func resumeSession(sessionId: String) async throws -> ResumeResponse {
        resumed.append(sessionId)
        return try resumeResult.get()
    }
}

private func row(
    _ id: Int, _ type: MessageType, _ content: String? = nil, subtype: String? = nil, outboxId: Int? = nil,
    tools: [ToolCall]? = nil
) -> Message {
    Message(
        id: id, sessionId: "trainer-session", type: type, subtype: subtype, outboxId: outboxId,
        timestamp: nil, content: content, thinking: nil, toolCalls: tools, toolResult: nil, hookSummary: nil,
        tokens: nil, origin: nil, originMeta: nil, createdAt: nil)
}

private let picture = PaiFileUpload(filename: "quiz.png", mimeType: "image/png", data: Data([1, 2, 3]))

// MARK: - Reading an answer

final class TrainerReplyTests: XCTestCase {

    func testTheAnswerIsTheTurnAfterTheSendAndNothingAroundIt() {
        let rows = [
            row(10, .assistant, "An older answer"),
            row(11, .system, subtype: "duration"),
            row(12, .user, subtype: "image", outboxId: 501),
            row(13, .user, "What is the solution?"),
            row(14, .assistant, "B, `nmap -sS`."),
            row(15, .assistant, "A SYN scan never completes the handshake."),
            row(16, .system, subtype: "hook"),
            row(17, .user, "Why not C?", outboxId: 502),
            row(18, .assistant, "The answer to the next question"),
        ]
        let reading = TrainerReply.read(rows, answering: 501)
        XCTAssertEqual(reading.text, "B, `nmap -sS`.\n\nA SYN scan never completes the handshake.")
        XCTAssertTrue(reading.isComplete)

        // A turn that left no closing row ends where the next message landed.
        let unclosed = rows.filter { $0.type != .system }
        XCTAssertEqual(TrainerReply.read(unclosed, answering: 501), reading)
    }

    func testATurnStillRunningIsNotAnAnswerYet() {
        let tool = ToolCall(id: "t", name: "Read", input: [:])
        let running = [
            row(12, .user, outboxId: 501),
            row(13, .assistant, "Let me look at the picture.", tools: [tool]),
        ]
        let reading = TrainerReply.read(running, answering: 501)
        XCTAssertFalse(reading.isComplete)
        XCTAssertFalse(reading.restsOnText, "a tool is running behind these words")

        // The closing rows of the turn before, arriving after the send landed, end nothing.
        let early = [row(12, .user, outboxId: 501), row(13, .system, subtype: "duration")]
        XCTAssertFalse(TrainerReply.read(early, answering: 501).isComplete)

        XCTAssertEqual(TrainerReply.read([row(9, .assistant, "Unrelated")], answering: 501), .nothingYet)
    }
}

// MARK: - Asking

final class TrainerAskTests: XCTestCase {

    private func ask(_ backend: FakeTrainerBackend, settledReads: Int = 3, maxReads: Int = 12) -> TrainerAsk {
        TrainerAsk(
            backend: backend, timing: .init(pollSeconds: 0.001, settledReads: settledReads, maxReads: maxReads),
            pause: { _ in await Task.yield() })
    }

    func testAPictureIsSentToTheTrainersSessionAndItsAnswerComesBack() async throws {
        let backend = FakeTrainerBackend()
        await backend.set(rows: [row(40, .assistant, "Yesterday's answer"), row(41, .system, subtype: "hook")])
        await backend.set(arrivals: [
            [],
            [row(42, .user, subtype: "image", outboxId: 501)],
            [row(43, .assistant, "It is B.")],
            [row(44, .system, subtype: "duration")],
        ])
        let trainer = ask(backend)

        let sent = try await trainer.send(text: "  ", files: [picture], clientMessageId: "m1")
        XCTAssertEqual(sent, TrainerAsk.Sent(sessionId: "trainer-session", outboxId: 501, afterMessageId: 41))
        let sends = await backend.sends
        XCTAssertEqual(sends.map(\.files), [[picture]])

        let reading = try await trainer.answer(to: sent)
        XCTAssertEqual(reading.text, "It is B.")
        XCTAssertTrue(reading.isComplete)
    }

    func testAnAnswerWithNoClosingRowCountsOnceItStandsStill() async throws {
        let backend = FakeTrainerBackend()
        await backend.set(arrivals: [[row(2, .user, outboxId: 501)], [row(3, .assistant, "It is B.")]])
        let trainer = ask(backend, settledReads: 3, maxReads: 30)
        let sent = try await trainer.send(text: "Which one?", files: [], clientMessageId: "m1")
        let reading = try await trainer.answer(to: sent)
        XCTAssertEqual(reading.text, "It is B.")
        XCTAssertTrue(reading.isComplete)
    }

    func testTheWaitRunningOutAnswersWhatArrivedAndSaysItIsNotFinished() async throws {
        let backend = FakeTrainerBackend()
        let tool = ToolCall(id: "t", name: "Read", input: [:])
        await backend.set(arrivals: [
            [row(2, .user, outboxId: 501)], [row(3, .assistant, "Looking it up.", tools: [tool])],
        ])
        let trainer = ask(backend, settledReads: 2, maxReads: 8)
        let sent = try await trainer.send(text: "Which one?", files: [], clientMessageId: "m1")
        let reading = try await trainer.answer(to: sent)
        XCTAssertEqual(reading.text, "Looking it up.")
        XCTAssertFalse(reading.isComplete, "a tool was still running when the wait ended")
    }

    func testAReadThatFailsIsTriedAgainAndOnlyFailuresThrow() async throws {
        let backend = FakeTrainerBackend()
        await backend.set(arrivals: [
            [row(2, .user, outboxId: 501), row(3, .assistant, "It is B."), row(4, .system, subtype: "hook")]
        ])
        await backend.set(failingReads: 2)
        let trainer = ask(backend)
        let sent = try await trainer.send(text: "Which one?", files: [], clientMessageId: "m1")
        let reading = try await trainer.answer(to: sent)
        XCTAssertEqual(reading.text, "It is B.")

        await backend.set(failingReads: 100)
        do {
            _ = try await trainer.answer(to: sent)
            XCTFail("a wait in which no read succeeded has no answer to give")
        } catch {}
    }

    func testNothingToSendIsRefusedBeforeAnythingLeaves() async {
        let backend = FakeTrainerBackend()
        do {
            _ = try await ask(backend).send(text: " \n", files: [], clientMessageId: "m1")
            XCTFail("an empty message was sent")
        } catch {
            XCTAssertTrue(error is TrainerAsk.NothingToSend)
        }
        let sends = await backend.sends
        XCTAssertTrue(sends.isEmpty)
    }
}

// MARK: - The share sheet's Trainer

@MainActor
final class ShareTrainerStoreTests: XCTestCase {

    func testASharedPictureIsSentOnceAndItsAnswerShownEvenWhenReadingItFailedFirst() async {
        let backend = FakeTrainerBackend()
        await backend.set(arrivals: [
            [row(2, .user, outboxId: 501), row(3, .assistant, "It is B."), row(4, .system, subtype: "hook")]
        ])
        await backend.set(failingReads: 100)
        let share = ShareTrainerStore(
            sharedText: nil, files: [ShareItem(id: "f", name: "quiz.png") { picture }])
        share.start(
            TrainerAsk(
                backend: backend, timing: .init(pollSeconds: 0.001, settledReads: 3, maxReads: 4),
                pause: { _ in await Task.yield() }))
        XCTAssertTrue(share.canSend, "a picture alone can be sent")

        await share.send()
        guard case .failed = share.phase else { return XCTFail("\(share.phase)") }
        XCTAssertTrue(share.isSent)

        // Trying again reads the answer; it does not send the picture a second time.
        await backend.set(failingReads: 0)
        XCTAssertTrue(share.canSend)
        await share.send()
        XCTAssertEqual(share.phase, .answered(text: "It is B.", isComplete: true))
        let sends = await backend.sends
        XCTAssertEqual(sends.count, 1)
    }

    func testAFileThatCannotBeReadSendsNothingAndCanBeTriedAgain() async {
        let backend = FakeTrainerBackend()
        let share = ShareTrainerStore(
            sharedText: "Why B?", files: [ShareItem(id: "f", name: "broken.png") { throw URLError(.cannotOpenFile) }])
        share.start(TrainerAsk(backend: backend, pause: { _ in await Task.yield() }))
        await share.send()
        guard case .failed = share.phase else { return XCTFail("\(share.phase)") }
        XCTAssertFalse(share.isSent)
        XCTAssertTrue(share.canSend)
        let sends = await backend.sends
        XCTAssertTrue(sends.isEmpty)
    }

    func testOnlyTheOwnerIsOfferedTheTrainerAndPicturesOpenOnIt() async {
        XCTAssertFalse(ShareTarget.offered(to: Capabilities(role: .guest)).contains(.trainer))
        XCTAssertFalse(ShareTarget.offered(to: .unknown).contains(.trainer))
        let owner = ShareTarget.offered(to: Capabilities(role: .owner))
        XCTAssertEqual(ShareTarget.preselected(among: owner, picturesOnly: true), .trainer)
        XCTAssertEqual(ShareTarget.preselected(among: owner, picturesOnly: false), owner.first)
        let guest = ShareTarget.offered(to: Capabilities(role: .guest))
        XCTAssertEqual(ShareTarget.preselected(among: guest, picturesOnly: true), guest.first)
    }
}

// MARK: - The app's session in the session list store

@MainActor
final class AppSessionTests: XCTestCase {

    private func trainerSession(_ id: String, state: SessionState = .ready) -> Session {
        var session = SessionFixture.make(id: id, state: state)
        session.app = AppRegistry.trainerID
        return session
    }

    func testTheSessionAnAppShowsIsHeldForItsScreenAndIsNoRowOfTheList() async {
        let api = FakeSessionListApi()
        await api.setGetSessionsResult { _ in
            .success(SessionsPage(sessions: [SessionFixture.make(id: "ordinary")], nextCursor: nil))
        }
        let store = SessionListStore(api: api)
        // The app opened first, as a control tapped from cold does; the list loads after it.
        store.adoptAppSession(trainerSession("t1"))
        await store.loadInitialSessions()

        XCTAssertEqual(store.rows.map(\.id), ["ordinary"])
        XCTAssertEqual(store.session(withId: "t1")?.app, AppRegistry.trainerID, "the app's screen still finds its row")

        // A live status update rebuilds the row from itself and must not unmark it.
        store.applyLiveStatus(
            sessionId: "t1", state: .ready, blocker: nil, turnState: .working, displayState: .working,
            activityCounts: nil, secretGrantable: nil, secretPrompt: nil, liveModel: nil, model: nil,
            pendingModel: nil)
        XCTAssertEqual(store.rows.map(\.id), ["ordinary"])

        // A fresh session takes the app over: the one it showed is a row again.
        store.adoptAppSession(trainerSession("t2"))
        XCTAssertEqual(Set(store.rows.map(\.id)), ["ordinary", "t1"])
    }

    func testOpeningTellsTheRouterWhichSessionIsOnScreenAndAFailureSaysWhy() async {
        let backend = FakeTrainerBackend()
        await backend.set(session: trainerSession("t1"))
        let store = SessionListStore(api: FakeSessionListApi())
        let router = Router(gate: .ready)
        router.enter([.trainer])
        XCTAssertNil(router.openSessionID)

        let problem = await AppSessionOpening.load(
            appID: AppRegistry.trainerID, api: backend, sessions: store, router: router)
        XCTAssertNil(problem)
        XCTAssertEqual(router.openSessionID, "t1")
        XCTAssertNotNil(store.session(withId: "t1"))
        XCTAssertEqual(router.currentAppID, AppRegistry.trainerID)

        // A fresh session is the one on screen from then on, and the one before is listed again.
        let refusal = await AppSessionOpening.startFresh(
            appID: AppRegistry.trainerID, api: backend, sessions: store, router: router)
        XCTAssertNil(refusal)
        XCTAssertEqual(router.openSessionID, "t1-fresh")
        XCTAssertEqual(store.rows.map(\.id), ["t1"])
    }

    func testAClosedSessionIsStartedForTypingAndARefusedLaunchReadsClosedAgain() async {
        let backend = FakeTrainerBackend()
        let store = SessionListStore(api: FakeSessionListApi())
        store.adoptAppSession(trainerSession("t1", state: .closed))

        await backend.set(
            resumeResult: .success(ResumeResponse(status: .refused, detail: "No free slot", session: nil)))
        let problem = await AppSessionOpening.wake(sessionID: "t1", api: backend, sessions: store)
        XCTAssertEqual(problem, "No free slot")
        XCTAssertEqual(store.session(withId: "t1")?.state, .closed)

        await backend.set(resumeResult: .success(ResumeResponse(status: .resumed, detail: nil, session: nil)))
        let second = await AppSessionOpening.wake(sessionID: "t1", api: backend, sessions: store)
        XCTAssertNil(second)
        XCTAssertEqual(store.session(withId: "t1")?.state, .starting, "the composer is there before the launch ends")
        XCTAssertEqual(store.session(withId: "t1")?.app, AppRegistry.trainerID)

        // A session that is running is left alone.
        let third = await AppSessionOpening.wake(sessionID: "t1", api: backend, sessions: store)
        XCTAssertNil(third)
        let resumed = await backend.resumed
        XCTAssertEqual(resumed.count, 2)
    }
}

// MARK: - Navigation

final class TrainerNavigationTests: XCTestCase {

    func testTheShownSessionIsKeptAcrossLaunchesAndForgottenAtSignOut() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "trainer-test-\(UUID().uuidString)"))
        Router(gate: .ready, storage: defaults).showAppSession("t1", for: AppRegistry.trainerID)

        let relaunched = Router(gate: .ready, storage: defaults)
        XCTAssertEqual(relaunched.appSessionIDs[AppRegistry.trainerID], "t1")

        relaunched.forgetAppSessions()
        XCTAssertTrue(Router(gate: .ready, storage: defaults).appSessionIDs.isEmpty)
    }

    func testTheTrainersLinksOpenItAndOnlyTheOwnerHasTheApp() {
        XCTAssertEqual(DeepLink.from(url: URL(string: "pai://trainer")!), .trainer())
        XCTAssertEqual(DeepLink.from(path: "/apps/trainer"), .trainer())
        XCTAssertEqual(DeepLink.trainer(typing: true).routes, [.trainer])
        XCTAssertEqual(DeepLink.trainer(typing: true).url.flatMap(DeepLink.from(url:)), .trainer())

        let owner = AppRegistry.listed(for: Capabilities(role: .owner)).map(\.id)
        XCTAssertTrue(owner.contains(AppRegistry.trainerID))
        XCTAssertFalse(AppRegistry.listed(for: Capabilities(role: .guest)).map(\.id).contains(AppRegistry.trainerID))
        XCTAssertFalse(AppRegistry.listed(for: .unknown).map(\.id).contains(AppRegistry.trainerID))
    }
}

@MainActor
final class AppSessionTypingTests: XCTestCase {

    func testARequestRaisesTheKeyboardOnceAndNotOnALaterVisit() async {
        var clock = Date(timeIntervalSince1970: 1_000)
        let typing = AppSessionTyping(now: { clock })

        typing.arm()
        XCTAssertTrue(typing.consume())
        XCTAssertFalse(typing.consume(), "one request, one arrival")

        typing.expect(sessionID: "t1")
        XCTAssertFalse(typing.take(sessionID: "other"), "another session's composer is not the one asked for")
        XCTAssertTrue(typing.take(sessionID: "t1"))
        XCTAssertFalse(typing.take(sessionID: "t1"))

        // A request nothing answered is gone by the time the screen is next opened.
        typing.arm()
        typing.expect(sessionID: "t1")
        clock = clock.addingTimeInterval(AppSessionTyping.lifetime + 1)
        XCTAssertFalse(typing.consume())
        XCTAssertFalse(typing.take(sessionID: "t1"))
    }
}
