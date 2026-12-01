import XCTest

@testable import PAIKit

/// What the two subagent writes put on the wire: a plain stop is an empty text, not a missing one
/// or a message, and each goes to its own route.
final class PaiApiClientSubagentTests: XCTestCase {
    override func tearDown() {
        PaiStubURLProtocol.reset()
        super.tearDown()
    }

    private func client() throws -> PaiApiClient {
        let factory = try PaiRequestFactory(
            baseURL: "https://pai.example.com", deviceName: "Test iPhone", tokenProvider: { "jwt" })
        return PaiApiClient(requestFactory: factory, urlSession: PaiStubURLProtocol.makeSession())
    }

    private func stub(_ json: String) {
        PaiStubURLProtocol.stub = .init(
            statusCode: 200, headers: ["Content-Type": "application/json"], body: Data(json.utf8))
    }

    private func sentText() throws -> String? {
        let body = try XCTUnwrap(PaiStubURLProtocol.capturedBody)
        return (try JSONSerialization.jsonObject(with: body) as? [String: Any])?["text"] as? String
    }

    func testStopCarriesTheTextAndAPlainStopAnEmptyOne() async throws {
        stub(PaiFixtures.subagentInterrupted)
        let answer = try await client().interruptSubagent(sessionId: "a1", text: "go on")
        XCTAssertEqual(answer.nudge?.kind, .interrupt)
        XCTAssertEqual(PaiStubURLProtocol.capturedRequest?.url?.path, "/api/session/a1/subagent-interrupt")
        XCTAssertEqual(PaiStubURLProtocol.capturedRequest?.httpMethod, "POST")
        XCTAssertEqual(try sentText(), "go on")

        _ = try await client().interruptSubagent(sessionId: "a1", text: "")
        XCTAssertEqual(try sentText(), "")
    }

    /// Ending a foreground agent answers with no row; that must decode, not fail the stop.
    func testAnEndedForegroundAgentAnswersWithoutARow() async throws {
        stub(#"{"stopped":true,"named":false,"nudge":null}"#)
        let answer = try await client().interruptSubagent(sessionId: "a1", text: "")
        XCTAssertTrue(answer.stopped)
        XCTAssertNil(answer.nudge)
    }

    func testAMessageGoesToTheNudgeRoute() async throws {
        stub(PaiFixtures.subagentNudgeQueued)
        let answer = try await client().sendSubagentNudge(sessionId: "a1", text: "hello")
        XCTAssertEqual(answer.nudge.lands, .nextToolRound)
        XCTAssertEqual(PaiStubURLProtocol.capturedRequest?.url?.path, "/api/session/a1/subagent-nudge")
        XCTAssertEqual(try sentText(), "hello")
    }
}
