import Foundation
import XCTest

@testable import PAIKit

/// A timed todo's length: answers with and without it decode, ops send it only when it was set
/// on purpose, and the drawn todo follows the server's rule for what a `when` does to it.
@MainActor
final class TodosLengthTests: XCTestCase {

    private func when(_ json: String) throws -> TodoWhen {
        try JSONDecoder().decode(TodoWhen.self, from: Data(json.utf8))
    }

    private func drawn(_ todo: Todo, after ops: [TodoOp]) -> Todo? {
        let change = TodosQueuedChange(
            changeId: "c", summary: nil, ops: ops, source: "test", principal: nil, queuedAt: "2026-11-26T09:00:00+00:00"
        )
        return TodosOverlay.overlayTodos(
            base: [todo.id: todo], changes: [change],
            context: TodosOverlay.Context(
                defaultListId: nil, now: "2026-11-26T09:00:00+00:00", principal: nil, displayName: nil)
        )[todo.id]
    }

    private func timedTodo(minutes: Int?) throws -> Todo {
        var todo = try TodosWireSamples.decode(TodosQueryAnswer.self, "query-open").todos[0]
        todo.when = TodoWhen(date: "2026-11-27", time: "17:00", minutes: minutes)
        return todo
    }

    func testAnAnswerDecodesWithAndWithoutALength() async throws {
        XCTAssertNil(try when(#"{"date": "2026-11-27", "time": "17:00"}"#).minutes)
        XCTAssertNil(try when(#"{"date": "2026-11-27", "time": "17:00", "minutes": null}"#).minutes)
        XCTAssertEqual(try when(#"{"date": "2026-11-27", "time": "17:00", "minutes": 90}"#).minutes, 90)
    }

    func testAChangedDayDoesNotSendTheLengthAndAChosenLengthDoes() async throws {
        let day = TodoFieldOps.when("t", date: "2026-11-28", time: "17:00")
        XCTAssertNil(day.object("set")?.object("when")?.fields["minutes"], "left out, the server keeps it")

        let todo = try timedTodo(minutes: 60)
        let set = try XCTUnwrap(TodoFieldOps.length("t", of: try XCTUnwrap(todo.when), minutes: 90))
        XCTAssertEqual(set.object("set")?.object("when")?.fields["minutes"], .number(90))
        let cleared = try XCTUnwrap(TodoFieldOps.length("t", of: try XCTUnwrap(todo.when), minutes: nil))
        XCTAssertEqual(cleared.object("set")?.object("when")?.fields["minutes"], .null)
        XCTAssertNil(TodoFieldOps.length("t", of: TodoWhen(date: "2026-11-27"), minutes: 30), "no time, no length")
    }

    func testTheDrawnTodoKeepsClearsAndSetsTheLikeTheServer() async throws {
        let todo = try timedTodo(minutes: 60)
        let moved = drawn(todo, after: [TodoFieldOps.when("x", date: "2026-11-28", time: "18:00")].map(retarget(todo)))
        XCTAssertEqual(moved?.when?.minutes, 60, "a new day or time keeps the length")

        let untimed = drawn(todo, after: [TodoFieldOps.when("x", date: "2026-11-28")].map(retarget(todo)))
        XCTAssertNil(untimed?.when?.minutes, "a day without a time has no length")

        let lengthOp = try XCTUnwrap(TodoFieldOps.length(todo.id, of: try XCTUnwrap(todo.when), minutes: 45))
        XCTAssertEqual(drawn(todo, after: [lengthOp])?.when?.minutes, 45)
        let clearOp = try XCTUnwrap(TodoFieldOps.length(todo.id, of: try XCTUnwrap(todo.when), minutes: nil))
        XCTAssertNil(drawn(todo, after: [clearOp])?.when?.minutes)
    }

    private func retarget(_ todo: Todo) -> (TodoOp) -> TodoOp {
        { $0.setting("todo", .string(todo.id)) }
    }

    func testACreateCarriesTheLengthOnlyBesideATime() async {
        XCTAssertEqual(
            TodoWhen(date: "2026-11-27", time: "17:00", minutes: 90).json,
            .object(["date": .string("2026-11-27"), "time": .string("17:00"), "minutes": .number(90)]))
        XCTAssertEqual(
            TodoWhen(date: "2026-11-27", time: "17:00").json,
            .object(["date": .string("2026-11-27"), "time": .string("17:00")]))

        var draft = TodoAddDraft()
        draft.setWhen(TodoWhen(date: "2026-11-27", time: "17:00", minutes: 90))
        draft.setWhen(TodoWhen(date: "2026-11-27", time: nil, minutes: 90))
        XCTAssertNil(draft.when?.minutes, "taking the time off takes the length with it")
    }

    func testARowAndAChipSayTheWholeBlock() async {
        let mark = TodoDates.dayMark(
            TodoWhen(date: "2026-11-27", time: "17:00:00", minutes: 90), today: "2026-11-25")
        XCTAssertTrue(mark?.label.hasSuffix("17:00-18:30") == true, mark?.label ?? "")
        XCTAssertEqual(TodoDates.clockRange("23:30", minutes: 60), "23:30-00:30")
        XCTAssertEqual(TodoDates.clockRange("17:00", minutes: nil), "17:00")
        XCTAssertEqual(TodoDates.length(90), "1 h 30 min")
        XCTAssertEqual(TodoDates.length(45), "45 min")
    }

    func testBulkLengthTouchesOnlyTimedTodos() async throws {
        let timed = try timedTodo(minutes: nil)
        var plain = timed
        plain.id = "plain"
        plain.when = TodoWhen(date: "2026-11-27")
        let change = TodoBulk.change(.length(30), ids: [timed.id, "plain"], todos: [timed.id: timed, "plain": plain])
        XCTAssertEqual(change?.ops.count, 1)
        XCTAssertNil(TodoBulk.change(.length(30), ids: ["plain"], todos: ["plain": plain]))
    }
}
