import Foundation
import XCTest

@testable import PAIKit

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// The day, the repeat and the nudges that count from a day or a deadline move together, on a
/// todo not made yet and on one that exists.
@MainActor
final class TodosDatesAndNudgesTests: XCTestCase {

    /// The sample parse of a line, patched to also read a repeat and a nudge before its day.
    private func repeatingAnswer() throws -> TodosParseAnswer {
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: TodosWireSamples.data("parse-fields")) as? [String: Any])
        var fields = try XCTUnwrap(json["fields"] as? [String: Any])
        fields["repeat"] = ["mode": "schedule", "every": 1, "unit": "week", "skip_missed": false]
        fields["nudges"] = [
            ["id": "typed-day", "before": ["basis": "when", "minutes": 60]],
            ["id": "typed-deadline", "before": ["basis": "deadline", "minutes": 60]],
        ]
        json["fields"] = fields
        return try JSONDecoder().decode(TodosParseAnswer.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func queued(_ ops: [TodoOp]) -> TodosQueuedChange {
        TodosQueuedChange(
            changeId: "c", summary: nil, ops: ops, source: "test", principal: nil, queuedAt: "2026-11-26T09:00:00+00:00"
        )
    }

    private func chips(_ picks: TodoAddDraft, _ answer: TodosParseAnswer) -> [String] {
        TodoAddChip.all(
            place: TodoCreatePlace(defaults: nil, listId: nil), dismissed: [], answer: answer, draft: picks,
            today: "2026-11-26", listName: { _ in nil }
        ).map(\.key)
    }

    /// A repeat the line typed is switched off with "No repeat", whether or not a day is set.
    func testARepeatTheLineTypedCanBeSwitchedOff() async throws {
        let answer = try repeatingAnswer()
        XCTAssertTrue(chips(TodoAddDraft(), answer).contains("repeat"))

        var picks = TodoAddDraft()
        picks.setRepeat(nil)
        XCTAssertFalse(picks.isEmpty, "the choice itself is kept")
        XCTAssertFalse(chips(picks, answer).contains("repeat"), "no chip with a day")
        let sent = TodoCreate.preview(
            title: "x", answer: answer, place: TodoCreatePlace(defaults: nil, listId: nil), dismissed: [], picks: picks,
            today: "2026-11-26")
        XCTAssertEqual(sent.fields["repeat"], .null)
        XCTAssertNil(TodoEntryValues(create: sent).repeatRule)

        // Switched on again, it is the chosen rule.
        picks.setRepeat(TodoFieldOps.defaultRepeat)
        XCTAssertFalse(picks.noRepeat)
        XCTAssertTrue(chips(picks, answer).contains("pick:repeat"))
    }

    /// "No date" takes the repeat and what counts from the day with it; a nudge on a deadline stays.
    func testNoDateTakesTheRepeatAndTheDaysNudges() async throws {
        let answer = try repeatingAnswer()
        var picks = TodoAddDraft()
        picks.nudges.append(TodoFieldOps.nudgeSpec(.before(basis: "when", minutes: 15), id: "picked-day"))
        picks.nudges.append(TodoFieldOps.nudgeSpec(.before(basis: "deadline", minutes: 15), id: "picked-deadline"))
        picks.setWhen(nil)
        XCTAssertTrue(picks.noDay)
        XCTAssertTrue(picks.noRepeat)

        let shown = chips(picks, answer)
        XCTAssertFalse(shown.contains("repeat"))
        XCTAssertFalse(shown.contains("nudge:typed-day"), "the typed nudge on the day goes")
        XCTAssertFalse(shown.contains("pick:nudge:picked-day"), "the picked one too")
        XCTAssertTrue(shown.contains("nudge:typed-deadline"), "a nudge on the deadline stays")
        XCTAssertTrue(shown.contains("pick:nudge:picked-deadline"))

        let sent = TodoCreate.preview(
            title: "x", answer: answer, place: TodoCreatePlace(defaults: nil, listId: nil), dismissed: [], picks: picks,
            today: "2026-11-26")
        XCTAssertEqual(sent.fields["when"], .null)
        XCTAssertEqual(sent.fields["repeat"], .null)
        let left = TodoEntryValues(create: sent).nudges
        XCTAssertEqual(left.map(\.basis), ["deadline", "deadline"])
    }

    /// Taking the deadline off takes the nudges that counted from it, and only those.
    func testNoDeadlineTakesTheDeadlinesNudges() async throws {
        var picks = TodoAddDraft()
        picks.nudges.append(TodoFieldOps.nudgeSpec(.before(basis: "when", minutes: 15), id: "d"))
        picks.nudges.append(TodoFieldOps.nudgeSpec(.before(basis: "deadline", minutes: 15), id: "l"))
        picks.nudges.append(TodoFieldOps.nudgeSpec(.at(date: "2026-12-01", time: "09:00"), id: "a"))
        picks.setDeadline(nil)
        XCTAssertEqual(picks.nudges.count, 2)
        XCTAssertTrue(picks.noDeadline)
    }

    private func existingTodo(repeating: Bool = true) async throws -> (TodosStore, FakeTodosServer, String) {
        let server = FakeTodosServer()
        let id = "11111111-0000-7000-8000-0000000000a1"
        try await server.seed(id: id, title: "Water the plants")
        let clock = TodosTestClock("2026-11-26T10:00:00+01:00")
        let store = TodosStore(storage: InMemoryTodosStorage(), scheduler: HeldScheduler(), now: { clock.now })
        store.connect(server)
        await store.refresh()
        return (store, server, id)
    }

    /// On an existing todo the day is cleared together with its repeat and the nudges counted from
    /// it, and the row says so at once: no repeat mark, no nudge mark.
    func testClearingTheDayOfATodoShowsNoRepeatAndNoNudgeAtOnce() async throws {
        let (store, _, id) = try await existingTodo()
        var todo = try XCTUnwrap(store.todos[id])
        todo.when = TodoWhen(date: "2026-11-27", time: nil)
        todo.repeat = try JSONDecoder().decode(
            TodoRepeat.self, from: Data(#"{"mode":"schedule","every":1,"unit":"week","skip_missed":false}"#.utf8))
        todo.hasNudge = true
        let dayNudge = TodoNudge(
            id: "n1", todoId: id, kind: "before", basis: "when", offsetMinutes: 60, state: .armed)
        let deadlineNudge = TodoNudge(
            id: "n2", todoId: id, kind: "before", basis: "deadline", offsetMinutes: 60, state: .armed)

        let ops = TodoFieldOps.clearingDay(todo, nudges: [dayNudge, deadlineNudge])
        XCTAssertEqual(ops.map(\.name), ["nudge.remove", "todo.update"], "the nudge on the deadline stays")
        XCTAssertEqual(ops[0].string("id"), "n1")
        XCTAssertEqual(ops[1].object("set")?.fields["when"], .null)
        XCTAssertEqual(ops[1].object("set")?.fields["repeat"], .null)

        // With only the day's nudge there is nothing left to mark.
        let onlyDay = TodoFieldOps.clearingDay(todo, nudges: [dayNudge])
        let overlaid = TodosOverlay.overlayTodos(
            base: [id: todo], changes: [queued(onlyDay)],
            context: TodosOverlay.Context(
                defaultListId: nil, now: "2026-11-26T09:00:00+00:00", principal: nil, displayName: nil))
        XCTAssertNil(overlaid[id]?.when)
        XCTAssertNil(overlaid[id]?.repeat, "a todo without a day repeats no longer")
        XCTAssertEqual(
            TodoFieldOps.nudgesKept(
                TodoWords.overlayNudges([dayNudge], ops: onlyDay, todoId: id), for: overlaid[id]
            ).count, 0)
    }

    /// The nudges a todo can have follow the day and the deadline it still has.
    func testANudgeCountsOnlyWhileItsBasisExists() async throws {
        func nudge(_ basis: String?, kind: String = "before") -> TodoNudge {
            TodoNudge(id: "n-\(basis ?? "at")", todoId: "t", kind: kind, basis: basis, state: .armed)
        }
        var todo = try TodosWireSamples.decode(TodosQueryAnswer.self, "query-open").todos[0]
        todo.when = nil
        todo.deadline = TodoDeadline(date: "2026-12-01", leadDays: nil)
        let all = [nudge("when"), nudge("deadline"), nudge(nil, kind: "at")]
        XCTAssertEqual(TodoFieldOps.nudgesKept(all, for: todo).map(\.id), ["n-deadline", "n-at"])
        todo.deadline = nil
        XCTAssertEqual(TodoFieldOps.nudgesKept(all, for: todo).map(\.id), ["n-at"])
    }

    /// A todo read with or without the retired inbox flag decodes the same.
    func testATodoDecodesWithAndWithoutTheInboxField() async throws {
        let data = try TodosWireSamples.data("query-open")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var rows = try XCTUnwrap(object["todos"] as? [[String: Any]])
        XCTAssertNotNil(rows[0]["inbox"], "the captured sample still carries the field")
        let with = try JSONDecoder().decode(TodosQueryAnswer.self, from: data)
        for index in rows.indices { rows[index]["inbox"] = nil }
        object["todos"] = rows
        let without = try JSONDecoder().decode(
            TodosQueryAnswer.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(with.todos, without.todos)
    }

    /// A list page shows a todo planned for tomorrow, asleep or not: nothing on the phone drops it.
    func testAListPageShowsATodoPlannedForTomorrow() async throws {
        var todo = try TodosWireSamples.decode(TodosQueryAnswer.self, "query-open").todos[0]
        todo.when = TodoWhen(date: "2026-11-27", time: nil)
        todo.asleep = true
        let result = TodoPageResult(
            groups: [TodoQueryGroup(key: "all", label: "All", ids: [todo.id])], total: 1, nextCursor: nil, seq: 1)
        let rows = TodoRows.build(
            result: result, pending: [], todos: [todo.id: todo], expanded: [], children: [:])
        XCTAssertEqual(rows, [.todo(id: todo.id, depth: 0, expandable: false, expanded: false)])
    }

    /// A section added from an add row lands under that row's section, between two existing ones.
    func testASectionAddedFromAnAddRowLandsBetweenTwoSections() async throws {
        let desk = [
            TodoDeskItem(id: "d1", kind: .divider, todoId: nil, title: "Morning"),
            TodoDeskItem(id: "i1", kind: .todo, todoId: "t1", title: nil),
            TodoDeskItem(id: "d2", kind: .divider, todoId: nil, title: "Evening"),
            TodoDeskItem(id: "i2", kind: .todo, todoId: "t2", title: nil),
        ]
        let position = TodoDeskSections.end(of: "d1", in: desk)
        let op = TodoFieldOps.deskSection(id: "d-new", title: "Noon", position: position)
        let drawn = TodosOverlay.applyDeskOps(
            desk, changes: [queued([op])], todos: [:])
        XCTAssertEqual(drawn.map(\.id), ["d1", "i1", "d-new", "d2", "i2"])
    }
}

/// Arranging the desk: a card dragged from one section to another, to a section's end and to the
/// desk's end lands where it was dropped, and the drawn desk and the ops agree.
@MainActor
final class TodosDeskDragTests: XCTestCase {
    private func desk() -> [TodoDeskItem] {
        [
            TodoDeskItem(id: "i1", kind: .todo, todoId: "t1", title: nil),
            TodoDeskItem(id: "i2", kind: .todo, todoId: "t2", title: nil),
            TodoDeskItem(id: "d1", kind: .divider, todoId: nil, title: "Evening"),
            TodoDeskItem(id: "i3", kind: .todo, todoId: "t3", title: nil),
            TodoDeskItem(id: "i4", kind: .todo, todoId: "t4", title: nil),
        ]
    }

    private func drawn(after from: Int, to destination: Int) throws -> [String] {
        let items = desk()
        let op = try XCTUnwrap(TodoDeskArrange.onMove(items, from: from, to: destination))
        let change = TodosQueuedChange(
            changeId: "c", summary: nil, ops: [op], source: "test", principal: nil,
            queuedAt: "2026-11-26T09:00:00+00:00")
        return TodosOverlay.applyDeskOps(items, changes: [change], todos: [:]).map(TodoDeskArrange.ref)
    }

    func testACardDraggedIntoAnotherSectionLandsThere() async throws {
        // t1 dropped under the second section's title, between its two cards, and at the end.
        XCTAssertEqual(try drawn(after: 0, to: 3), ["t2", "d1", "t1", "t3", "t4"], "first in the section")
        XCTAssertEqual(try drawn(after: 0, to: 4), ["t2", "d1", "t3", "t1", "t4"], "between its cards")
        XCTAssertEqual(try drawn(after: 0, to: 5), ["t2", "d1", "t3", "t4", "t1"], "end of the desk")
        XCTAssertEqual(try drawn(after: 4, to: 0), ["t4", "t1", "t2", "d1", "t3"], "up to the top section")
        XCTAssertEqual(try drawn(after: 4, to: 2), ["t1", "t2", "t4", "d1", "t3"], "to the end of the first section")
    }

    private func dropped(_ moving: String, _ place: TodoDeskArrange.Drop) throws -> [String]? {
        let items = desk()
        guard let op = TodoDeskArrange.drop(items, moving: moving, place) else { return nil }
        let change = TodosQueuedChange(
            changeId: "c", summary: nil, ops: [op], source: "test", principal: nil,
            queuedAt: "2026-11-26T09:00:00+00:00")
        return TodosOverlay.applyDeskOps(items, changes: [change], todos: [:]).map(TodoDeskArrange.ref)
    }

    /// Outside Arrange the list also holds each section's add row: dropping on one, or below the
    /// last, is the end of that section.
    func testACardDroppedOnASectionsAddRowGoesToItsEnd() async throws {
        XCTAssertEqual(try dropped("t1", .endOfSection(nil)), ["t2", "t1", "d1", "t3", "t4"])
        XCTAssertEqual(try dropped("t1", .endOfSection("d1")), ["t2", "d1", "t3", "t4", "t1"])
        XCTAssertEqual(try dropped("t3", .endOfSection(nil)), ["t1", "t2", "t3", "d1", "t4"])
        XCTAssertNil(try dropped("t2", .endOfSection(nil)), "already last in its section")
        XCTAssertNil(try dropped("t4", .endOfSection("d1")), "already last in its section")
        XCTAssertEqual(try dropped("t1", .before("t4")), ["t2", "d1", "t3", "t1", "t4"])
        XCTAssertEqual(try dropped("t4", .before("d1")), ["t1", "t2", "t4", "d1", "t3"], "above the next title")
        XCTAssertNil(try dropped("t1", .before("t2")), "already there")
    }
}
