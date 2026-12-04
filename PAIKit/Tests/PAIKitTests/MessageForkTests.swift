import XCTest

@testable import PAIKit

/// Clone and reset from a message: which sessions offer them, what is sent, what the dialog and
/// the toast say, and that the answer's row reaches the session list.
@MainActor
final class MessageForkTests: XCTestCase {

    private final class FakeApi: MessageForkApiClient, @unchecked Sendable {
        private let lock = NSLock()
        private var _calls: [String] = []
        var answer: Result<ForkResponse, Error>
        init(_ answer: Result<ForkResponse, Error>) { self.answer = answer }
        var calls: [String] { lock.withLock { _calls } }

        func forkSession(sessionId: String, messageId: Int, action: ForkAction) async throws -> ForkResponse {
            lock.withLock { _calls.append("\(action.rawValue) \(sessionId) \(messageId)") }
            return try answer.get()
        }
    }

    private func conversation(_ id: String = "s1") -> Session {
        SessionFixture.make(id: id, claudeSessionId: "c1")
    }

    func testOnlyAMemoryKeepingClaudeConversationOfItsOwnOffersIt() {
        XCTAssertTrue(MessageFork.isOffered(for: conversation()))
        XCTAssertFalse(MessageFork.isOffered(for: SessionFixture.make(claudeSessionId: nil)), "no conversation yet")
        XCTAssertFalse(MessageFork.isOffered(for: SessionFixture.make(claudeSessionId: "c", noMemory: true)))
        XCTAssertFalse(MessageFork.isOffered(for: SessionFixture.make(kind: .subagent, claudeSessionId: "c")))
        XCTAssertFalse(MessageFork.isOffered(for: SessionFixture.make(claudeSessionId: "c", model: "hermes:kimi")))
        var moved = conversation()
        moved.transferredToSessionId = "other"
        XCTAssertFalse(MessageFork.isOffered(for: moved))
    }

    /// A launch that failed is told apart from a clean finish, in both actions.
    func testTheResponseDecodesAndALaunchErrorChangesTheToast() throws {
        let json = """
            {"status":"reset","session":{"id":"s1","session_type":"default","status":"active","state":"ready",
            "session_tokens":0},"launch_error":null,"removed":2}
            """
        let response = try JSONDecoder().decode(ForkResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.removed, 2)
        let failed = ForkResponse(status: "reset", session: response.session, launchError: "no agent", removed: 2)
        for action in [ForkAction.clone, .reset] {
            XCTAssertNotEqual(
                MessageFork.toastText(for: response, action: action),
                MessageFork.toastText(for: failed, action: action))
            XCTAssertTrue(MessageFork.toastText(for: failed, action: action).contains("no agent"))
        }
    }

    func testACloneSendsTheMessageAndPutsTheCopyInTheList() async throws {
        let copy = conversation("s2")
        let api = FakeApi(.success(ForkResponse(status: "cloned", session: copy)))
        let list = SessionListStore(api: FakeSessionListApi())
        let store = MessageForkStore(sessionId: "s1", messageId: 42, sessionList: list, api: api)

        let response = await store.run(.clone)

        XCTAssertEqual(response?.session.id, "s2")
        XCTAssertEqual(api.calls, ["clone s1 42"])
        XCTAssertNotNil(list.session(withId: "s2"))
        XCTAssertNil(store.busy)
    }

    func testARefusalStaysInTheDialogInTheServersWords() async {
        let api = FakeApi(.failure(PaiError.detail("The agent is offline.", statusCode: 502)))
        let store = MessageForkStore(
            sessionId: "s1", messageId: 42, sessionList: SessionListStore(api: FakeSessionListApi()), api: api)

        let response = await store.run(.reset)

        XCTAssertNil(response)
        XCTAssertEqual(store.errorMessage, "The agent is offline.")
    }

    func testTheRoutesAndBodyAreTheWebs() async throws {
        PaiStubURLProtocol.stub = .init(
            statusCode: 200, headers: ["Content-Type": "application/json"],
            body: Data(
                """
                {"status":"cloned","session":{"id":"s2","session_type":"default","status":"active","state":"ready","session_tokens":0},
                "launch_error":null,"removed":0}
                """.utf8))
        let factory = try PaiRequestFactory(
            baseURL: "https://pai.example.com", deviceName: "Test iPhone", tokenProvider: { "jwt" })
        let client = PaiApiClient(requestFactory: factory, urlSession: PaiStubURLProtocol.makeSession())
        _ = try await client.forkSession(sessionId: "s1", messageId: 7, action: .clone)
        defer { PaiStubURLProtocol.reset() }

        let request = try XCTUnwrap(PaiStubURLProtocol.capturedRequest)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertTrue(request.url?.path.hasSuffix("/api/session/s1/clone") ?? false)
    }
}
