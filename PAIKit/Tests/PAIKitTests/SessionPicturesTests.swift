import XCTest

@testable import PAIKit

final class SessionPicturesTests: XCTestCase {

    private func message(_ id: Int, type: MessageType, content: String) -> Message {
        Message(
            id: id, sessionId: "s1", type: type, subtype: nil, outboxId: nil, timestamp: nil,
            content: content, thinking: nil, toolCalls: nil, toolResult: nil, hookSummary: nil,
            tokens: nil, origin: nil, originMeta: nil, createdAt: nil
        )
    }

    private func attached(_ names: String...) -> String {
        "look at these\n\n" + names.map { ".claude/attachments/u1/\($0)" }.joined(separator: " ")
    }

    func testPicturesComeInTranscriptOrderAcrossUserAttachmentsAndReplyMarkers() {
        let messages = [
            message(1, type: .user, content: attached("a.png", "notes.txt", "b.heic")),
            message(2, type: .assistant, content: "here\npai-file: /tmp/c.png\nand a doc\npai-file: /tmp/d.pdf"),
            message(3, type: .user, content: attached("e.jpg")),
        ]
        XCTAssertEqual(
            SessionPictures.pictures(in: messages).map(\.path),
            [
                ".claude/attachments/u1/a.png", ".claude/attachments/u1/b.heic", "/tmp/c.png",
                ".claude/attachments/u1/e.jpg",
            ])
    }

    func testAPathShownByTwoMessagesIsAPictureInEach() {
        let messages = [
            message(1, type: .assistant, content: "pai-file: /tmp/x.png\npai-file: /tmp/y.png\npai-file: /tmp/x.png"),
            message(2, type: .assistant, content: "pai-file: /tmp/x.png"),
        ]
        XCTAssertEqual(
            SessionPictures.pictures(in: messages),
            [
                SessionPicture(messageID: 1, path: "/tmp/x.png"), SessionPicture(messageID: 1, path: "/tmp/y.png"),
                SessionPicture(messageID: 2, path: "/tmp/x.png"),
            ])
    }

    func testAMarkerInsideACodeFenceIsNotAPicture() {
        let text = "```\npai-file: /tmp/shown-as-code.png\n```"
        XCTAssertEqual(SessionPictures.pictures(in: [message(1, type: .assistant, content: text)]), [])
    }

    func testNeighboursRunNearestFirstAwayFromThePicture() {
        XCTAssertEqual(SessionPictures.neighbours(of: 2, count: 4, direction: .previous), [1, 0])
        XCTAssertEqual(SessionPictures.neighbours(of: 1, count: 4, direction: .next), [2, 3])
    }

    func testNeighboursAtTheEndsAndOutsideTheListAreEmpty() {
        XCTAssertEqual(SessionPictures.neighbours(of: 0, count: 2, direction: .previous), [])
        XCTAssertEqual(SessionPictures.neighbours(of: 1, count: 2, direction: .next), [])
        XCTAssertEqual(SessionPictures.neighbours(of: -1, count: 2, direction: .next), [])
    }

    func testAPathSentAgainIsVersionedByItsLatestMessage() {
        let messages = [
            message(4, type: .assistant, content: "pai-file: /tmp/x.png\npai-file: /tmp/y.png"),
            message(7, type: .assistant, content: "again\npai-file: /tmp/x.png"),
        ]
        let versions = SessionPictures.versions(in: messages)
        XCTAssertEqual(versions["/tmp/x.png"], 7)
        XCTAssertEqual(versions["/tmp/y.png"], 4)
        XCTAssertNotEqual(
            SessionPictures.cacheKey(sessionID: "s1", path: "/tmp/x.png", version: 4),
            SessionPictures.cacheKey(sessionID: "s1", path: "/tmp/x.png", version: versions["/tmp/x.png"]))
    }
}
