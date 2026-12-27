import Foundation
import XCTest

@testable import PAIKit

final class WorkSummaryTests: XCTestCase {

    private func summary(_ json: String...) throws -> WorkSummary {
        let messages = try json.enumerated().map { index, fields in
            try JSONDecoder().decode(
                Message.self, from: Data(#"{"id": \#(index + 1), "session_id": "s", \#(fields)}"#.utf8))
        }
        return WorkSummary(of: messages)
    }

    private func call(_ id: String, _ name: String, _ input: String) -> String {
        #""type": "assistant", "timestamp": "2026-01-01T10:00:00Z", "tool_calls": [{"id": "\#(id)", "name": "\#(name)", "input": \#(input)}]"#
    }

    private func result(_ id: String, isError: Bool, diff: String = "null") -> String {
        #""type": "tool_result", "tool_result": {"tool_use_id": "\#(id)", "tool_name": "x", "content": "", "is_error": \#(isError), "bash_edit_diff": \#(diff)}"#
    }

    func testAFailedCallCountsOnceAndChangesNoFile() throws {
        let edit = call("e", "Edit", #"{"file_path": "/a/bad.ts", "old_string": "x", "new_string": "y"}"#)
        let kept = call("k", "Edit", #"{"file_path": "/a/good.ts", "old_string": "a\nb", "new_string": "a\nc\nd"}"#)
        let work = try summary(edit, kept, result("e", isError: true), result("e", isError: true))
        XCTAssertEqual(work.failed, 1)
        XCTAssertEqual(work.steps, 2)
        XCTAssertEqual(work.changed, .init(file: "good.ts", files: 1, added: 2, removed: 1))
    }

    /// A command that changed files and then failed has changed them all the same.
    func testARecordedDiffCountsWhateverBecameOfTheCommand() throws {
        let diff =
            #"{"files": [{"filePath": "/a/x", "hunks": [{"oldStart": 1, "oldLines": 1, "newStart": 1, "newLines": 1, "lines": ["-a", "+b", " c"]}]}], "moreFiles": 2}"#
        let work = try summary(call("b", "Bash", #"{"command": "sed"}"#), result("b", isError: true, diff: diff))
        XCTAssertEqual(work.failed, 1)
        XCTAssertEqual(work.changed, .init(file: nil, files: 3, added: 1, removed: 1))
    }

    func testTheHeadlineIsTheHeaviestKindOfWork() throws {
        let thought = #""type": "assistant", "thinking": "hm""#
        let read = call("r", "Read", #"{"file_path": "/a/b/c.ts"}"#)
        let command = call("b", "Bash", #"{"command": "make\nmore"}"#)
        let helper = call("h", "Agent", #"{"description": "d"}"#)
        XCTAssertEqual(try summary(thought).headlineText, "Thought")
        XCTAssertEqual(try summary(thought, read).headlineText, "Looked things up")
        XCTAssertEqual(try summary(read, command).headlineText, "Worked")
        XCTAssertEqual(try summary(command, helper).headlineText, "Asked a helper")
        XCTAssertEqual(try summary(helper, helper).headlineText, "Asked 2 helpers")
        XCTAssertEqual(try summary(command, read).latest, .init(kind: .read, detail: "c.ts"))
        XCTAssertEqual(try summary(read, command).latest, .init(kind: .command, detail: "make"))
    }

    func testDurationsReadAsOnTheWeb() {
        let read = [8, 19.3, 60, 130, 3120, 3900, 7200].map(WorkSummary.duration)
        XCTAssertEqual(read, ["8 s", "19 s", "1 min", "2 min 10 s", "52 min", "1 h 5 min", "2 h"])
    }

    /// A line whose run reaches past what is loaded would count on under the reader.
    func testAnOpenEndedLineSaysNoNumber() throws {
        let work = try summary(call("b", "Bash", #"{"command": "make"}"#), result("b", isError: true))
        let spoken = WorkLineState(turn: .finished, isOpenEnded: true).spoken(work)
        XCTAssertNil(spoken.rangeOfCharacter(from: .decimalDigits), spoken)
        XCTAssertTrue(spoken.contains(WorkSummary.notAllLoaded))
        XCTAssertTrue(WorkLineState(turn: .finished, isOpenEnded: false).spoken(work).contains("1 step, 1 failed"))
    }
}
