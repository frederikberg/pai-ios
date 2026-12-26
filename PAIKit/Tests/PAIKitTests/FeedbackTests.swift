import XCTest

@testable import PAIKit

@MainActor
final class FeedbackTests: XCTestCase {

    /// The report goes out as the route expects it: the three fields by name and each file as a
    /// `files` part, with the text sent even when empty.
    func testTheRequestBodyCarriesTheFieldsAndEveryFile() async throws {
        let files = [
            PaiFileUpload(filename: "a.png", mimeType: "image/png", data: Data([1, 2, 3])),
            PaiFileUpload(filename: "b.pdf", mimeType: "application/pdf", data: Data([4])),
        ]
        let body = PaiApiClient.feedbackBody(
            boundary: "B", sessionId: "s-1", text: "", clientMessageId: "m-1", files: files)
        let text = String(decoding: body, as: UTF8.self)
        for field in ["text", "session_id", "client_message_id"] {
            XCTAssertTrue(text.contains("name=\"\(field)\"\r\n\r\n"), field)
        }
        XCTAssertTrue(text.contains("name=\"session_id\"\r\n\r\ns-1\r\n"))
        XCTAssertTrue(text.contains("name=\"client_message_id\"\r\n\r\nm-1\r\n"))
        XCTAssertEqual(text.components(separatedBy: "name=\"files\"; filename=").count - 1, 2)
        XCTAssertTrue(text.hasSuffix("--B--\r\n"))
    }

    /// A report waits in the queue under its own key and is answered by the feedback route; it is
    /// neither one of the session's messages nor a new session's, and a retry keeps its id.
    func testAReportIsQueuedApartFromTheSessionsMessagesAndRetriedUnderOneId() async throws {
        let sender = FeedbackSender(failures: 1)
        let outbox = OutboxStore(api: sender, storage: OutboxInMemoryStorage())
        let entry = OutboxEntry(clientMessageId: "m-1", target: .feedback(sessionId: "s-1"), text: "good session")
        outbox.enqueue(entry)

        XCTAssertEqual(entry.draftKey, FeedbackWords.draftKey(sessionId: "s-1"))
        XCTAssertTrue(DraftKey.isLocal(entry.draftKey))
        XCTAssertTrue(outbox.entries(for: "s-1").isEmpty)
        XCTAssertTrue(outbox.newSessionEntries().isEmpty)
        XCTAssertEqual(outbox.feedbackEntries(for: "s-1").count, 1)

        let deadline = Date().addingTimeInterval(10)
        while await sender.sent.isEmpty, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        let sent = await sender.sent
        XCTAssertEqual(sent, [FeedbackSender.Call(sessionId: "s-1", text: "good session", clientMessageId: "m-1")])
        let attempts = await sender.attempts
        XCTAssertEqual(attempts, 2, "the first answer was a server error, the retry went out under the same id")
        XCTAssertTrue(outbox.feedbackEntries(for: "s-1").isEmpty, "a landed report is retired")
    }
}

private actor FeedbackSender: OutboxSending, FeedbackSending {
    struct Call: Equatable {
        let sessionId: String
        let text: String
        let clientMessageId: String
    }
    private(set) var sent: [Call] = []
    private(set) var attempts = 0
    private var failures: Int

    init(failures: Int) { self.failures = failures }

    func postFeedback(
        sessionId: String, text: String, clientMessageId: String, files: [PaiFileUpload], namespace: String?
    ) async throws
        -> FeedbackResponse
    {
        attempts += 1
        if failures > 0 {
            failures -= 1
            throw PaiError.http(statusCode: 503, reason: "unavailable")
        }
        sent.append(Call(sessionId: sessionId, text: text, clientMessageId: clientMessageId))
        return FeedbackResponse(id: clientMessageId, duplicate: false)
    }

    func postMessage(
        sessionId: String?, message: String, clientMessageId: String, files: [PaiFileUpload],
        draftAttachmentIds: [String], supersededUploadIds: [String], sessionType: String?, workingDir: String?,
        agent: String?, model: String?, thinking: String?, clientMode: String?, heldTake: HeldTake?, noMemory: Bool?,
        draftVersion: Int?, seenMessageId: Int?, fromReport: String?, namespace: String?
    ) async throws -> PostMessageResponse {
        fatalError("a report never goes to the messages route")
    }
}
