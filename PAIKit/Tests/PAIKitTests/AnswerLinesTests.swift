import XCTest

@testable import PAIKit

/// The answer lines are a contract with the server, which reads the same lines on send: what a
/// tap writes must be read back as the same answer, and only by the item it names.
final class AnswerLinesTests: XCTestCase {

    func testShortAndLongLinesAnswerTheirItemAndOnlyAtTheStartOfALine() {
        let draft = """
            Looks good. D4: not a line
            D9: yes
            D3 (Merge the branch: then tag): later, after the window
            D9: no
            """
        XCTAssertEqual(
            AnswerLines.itemAnswers(in: draft), ["D9": "yes", "D3": "later, after the window"],
            "the first line for a label counts; text mid-line is no answer")
    }

    func testSettingRewritesInPlaceRemovesAndAppendsOneLine() {
        XCTAssertEqual(
            AnswerLines.settingItem("D9", answer: "yes,\n  later", in: ""), "D9: yes, later\n",
            "an empty draft starts with the line; breaks become spaces; typing goes on below it")
        var draft = "Intro\nD9: yes\nOutro\n\n"
        draft = AnswerLines.settingItem("D9", answer: "no", in: draft)
        XCTAssertEqual(draft, "Intro\nD9: no\nOutro\n\n")
        draft = AnswerLines.settingItem("D2", answer: "shared", in: draft)
        XCTAssertEqual(draft, "Intro\nD9: no\nOutro\nD2: shared\n")
        draft = AnswerLines.settingItem("D9", answer: nil, in: draft)
        XCTAssertEqual(draft, "Intro\nOutro\nD2: shared\n")
        XCTAssertEqual(AnswerLines.settingItem("D9", answer: "  ", in: draft), draft, "a blank answer writes nothing")
        XCTAssertEqual(
            AnswerLines.itemAnswers(in: "D4:\n  D5 (x): ok"), ["D5": "ok"], "an empty line answers nothing")
    }

    func testASentMessageOfAnswersAloneIsReadWithoutTheirLabels() {
        XCTAssertEqual(AnswerLines.withoutLabels("D1 (Which train): ICE 685\n\nS2: Do it"), "ICE 685\nDo it")
        for kept in ["D1: yes\nAnd a window seat, please", "D1:", "Meet at 9: track 3", ""] {
            XCTAssertEqual(AnswerLines.withoutLabels(kept), kept)
        }
    }

    /// The labels go from the typed words only; the files sent with them stay.
    func testAnswersSentWithAFileKeepTheFile() {
        let sent = Message.pendingBubble(
            sessionId: "s", index: 0, text: "D1: yes\n\n/var/lib/app/.claude/attachments/s/ticket.pdf")
        let read = MessageRouting.withoutAnswerLabels(sent)
        let parts = MessageRouting.extractAttachmentPaths(read.content ?? "")
        XCTAssertEqual(parts.text, "yes")
        XCTAssertEqual(parts.paths, MessageRouting.extractAttachmentPaths(sent.content ?? "").paths)
        XCTAssertEqual(parts.paths.count, 1)
    }
}
