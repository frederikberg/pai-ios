import XCTest

@testable import PAIKit

/// The answer lines are a contract with the server, which reads the same lines on send: what a
/// tap writes must be read back as the same answer, and only by the item it names.
final class AnswerLinesTests: XCTestCase {

    func testShortAndLongLinesAnswerTheirDecisionAndOnlyAtTheStartOfALine() {
        let draft = """
            Looks good. D4: not a line
            D9: yes
            D3 (Merge the branch: then tag): later, after the window
            D9: no
            """
        XCTAssertEqual(
            AnswerLines.decisionAnswers(in: draft), [9: "yes", 3: "later, after the window"],
            "the first line for a number counts; text mid-line is no answer")
    }

    func testSettingRewritesInPlaceRemovesAndAppendsOneLine() {
        XCTAssertEqual(
            AnswerLines.settingDecision(9, answer: "yes,\n  later", in: ""), "D9: yes, later\n",
            "an empty draft starts with the line; breaks become spaces; typing goes on below it")
        var draft = "Intro\nD9: yes\nOutro\n\n"
        draft = AnswerLines.settingDecision(9, answer: "no", in: draft)
        XCTAssertEqual(draft, "Intro\nD9: no\nOutro\n\n")
        draft = AnswerLines.settingDecision(2, answer: "shared", in: draft)
        XCTAssertEqual(draft, "Intro\nD9: no\nOutro\nD2: shared\n")
        draft = AnswerLines.settingDecision(9, answer: nil, in: draft)
        XCTAssertEqual(draft, "Intro\nOutro\nD2: shared\n")
        XCTAssertEqual(AnswerLines.settingDecision(9, answer: "  ", in: draft), draft, "a blank answer writes nothing")
        XCTAssertEqual(
            AnswerLines.decisionAnswers(in: "D4:\n  D5 (x): ok"), [5: "ok"], "an empty line answers nothing")
    }
}
