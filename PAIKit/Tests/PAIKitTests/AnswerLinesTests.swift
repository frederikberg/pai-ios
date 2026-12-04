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
        var draft = AnswerLines.settingDecision(9, answer: "yes,\n  later", in: "")
        XCTAssertEqual(draft, "D9: yes, later", "an empty draft starts with the line; breaks become spaces")
        draft = "Intro\n\(draft)\nOutro\n\n"
        draft = AnswerLines.settingDecision(9, answer: "no", in: draft)
        XCTAssertEqual(draft, "Intro\nD9: no\nOutro\n\n")
        draft = AnswerLines.settingDecision(2, answer: "shared", in: draft)
        XCTAssertEqual(draft, "Intro\nD9: no\nOutro\nD2: shared")
        draft = AnswerLines.settingDecision(9, answer: nil, in: draft)
        XCTAssertEqual(draft, "Intro\nOutro\nD2: shared")
        XCTAssertEqual(AnswerLines.settingDecision(9, answer: "  ", in: draft), draft, "a blank answer writes nothing")
    }

    /// Two items starting with the same words are told apart, so a line never answers the wrong one.
    func testACouldActLineNamesItsItemByAStartOnlyItHas() {
        let titles = ["Raise the Postgres memory request first", "Raise the Postgres memory limit too"]
        let draft = AnswerLines.settingAct(title: titles[0], others: titles, answer: "only for the test", in: "Hi")
        XCTAssertEqual(draft, "Hi\nDo (Raise the Postgres memory request…): only for the test")
        XCTAssertEqual(AnswerLines.actAnswer(title: titles[0], in: draft), "only for the test")
        XCTAssertNil(AnswerLines.actAnswer(title: titles[1], in: draft))
        XCTAssertEqual(AnswerLines.count(in: draft + "\nD2: yes"), 2)

        XCTAssertEqual(AnswerLines.actLine(title: "Rotate keys", answer: "do it"), "Do (Rotate keys): do it")
        XCTAssertEqual(AnswerLines.settingAct(title: titles[0], others: titles, answer: nil, in: draft), "Hi")
    }
}
