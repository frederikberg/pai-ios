import Foundation
import XCTest

@testable import PAIKit

/// The block of a todo says each fact once: a set field stands as its chip, an empty one keeps
/// its rail button, and both rows read the one list `TodoAddChip.setBlockFields` derives from
/// the chips themselves.
@MainActor
final class TodoBlockFieldsTests: XCTestCase {

    private let today = "2026-11-26"

    private func nudge(_ id: String) -> TodoNudge {
        TodoNudge(id: id, todoId: "t", kind: "before", basis: "when", offsetMinutes: 60, state: .armed)
    }

    func testEmptyValuesSetNoField() async {
        var values = TodoEntryValues()
        values.horizon = .whenever
        XCTAssertEqual(TodoAddChip.setBlockFields(values, today: today, listName: nil), [])
        XCTAssertTrue(TodoAddChip.blockChips(values, today: today, listName: nil).isEmpty)
    }

    func testWhenStandsForDaySomedayAndRepeat() async {
        var values = TodoEntryValues()
        values.when = TodoWhen(date: "2026-11-28")
        XCTAssertEqual(TodoAddChip.setBlockFields(values, today: today, listName: nil), [.when])

        values = TodoEntryValues()
        values.someday = true
        XCTAssertEqual(TodoAddChip.setBlockFields(values, today: today, listName: nil), [.when])

        values = TodoEntryValues()
        values.repeatRule = ["mode": .string("schedule"), "every": .number(1), "unit": .string("week")]
        XCTAssertEqual(TodoAddChip.setBlockFields(values, today: today, listName: nil), [.when])
    }

    func testNudgeBellStandsForNoField() async {
        // A nudge's bell opens the When panel, but no day, repeat or length stands as a label,
        // so the rail keeps its When button next to the bell.
        var values = TodoEntryValues()
        values.nudges = [nudge("n1")]
        XCTAssertEqual(TodoAddChip.setBlockFields(values, today: today, listName: nil), [])
        XCTAssertEqual(TodoAddChip.blockChips(values, today: today, listName: nil).map(\.kind), ["nudge"])
        XCTAssertEqual(TodoAddChip.blockField(chipKind: "nudge"), .when)
    }

    func testWheneverIsNoHorizonValue() async {
        // `fields` keeps the Whenever chip; the block's own rows drop it, so no label stands for
        // the absence of a horizon and the rail keeps its button.
        var values = TodoEntryValues()
        values.horizon = .whenever
        XCTAssertTrue(TodoAddChip.fields(values, today: today, listName: nil).contains { $0.kind == "horizon" })
        XCTAssertFalse(TodoAddChip.blockChips(values, today: today, listName: nil).contains { $0.kind == "horizon" })
        XCTAssertFalse(TodoAddChip.setBlockFields(values, today: today, listName: nil).contains(.horizon))

        values.horizon = .week
        XCTAssertEqual(TodoAddChip.setBlockFields(values, today: today, listName: nil), [.horizon])

        values.horizon = .unrecognized("later")
        XCTAssertEqual(TodoAddChip.setBlockFields(values, today: today, listName: nil), [.horizon])
    }

    func testTagsDeadlineListAndDesk() async {
        var values = TodoEntryValues()
        values.tags = ["travel"]
        values.deadline = TodoDeadline(date: "2026-12-01")
        values.onDesk = true
        XCTAssertEqual(
            TodoAddChip.setBlockFields(values, today: today, listName: "Personal"),
            [.tags, .deadline, .list, .desk]
        )
        XCTAssertEqual(TodoAddChip.setBlockFields(values, today: today, listName: nil), [.tags, .deadline, .desk])
    }

    func testEveryChipKindMapsToItsField() async {
        // A chip the block shows must stand for a field, or the field would be in neither row.
        var values = TodoEntryValues()
        values.when = TodoWhen(date: "2026-11-28", time: "17:00", minutes: 90)
        values.someday = false
        values.repeatRule = ["mode": .string("schedule")]
        values.deadline = TodoDeadline(date: "2026-12-01")
        values.horizon = .soon
        values.tags = ["travel"]
        values.nudges = [nudge("n1"), nudge("n2")]
        values.onDesk = true
        let chips = TodoAddChip.blockChips(values, today: today, listName: "Personal")
        XCTAssertFalse(chips.isEmpty)
        for chip in chips {
            XCTAssertNotNil(TodoAddChip.blockField(chipKind: chip.kind), "chip kind \(chip.kind) maps to no field")
        }
        XCTAssertEqual(
            TodoAddChip.setBlockFields(values, today: today, listName: "Personal"),
            [.when, .horizon, .tags, .deadline, .list, .desk]
        )
    }

    func testChipKindsThatAreNoBlockField() async {
        XCTAssertNil(TodoAddChip.blockField(chipKind: "parent"))
        XCTAssertNil(TodoAddChip.blockField(chipKind: "something-else"))
        XCTAssertEqual(TodoAddChip.blockField(chipKind: "clear"), .when)
        XCTAssertEqual(TodoAddChip.blockField(chipKind: "repeat"), .when)
        XCTAssertEqual(TodoAddChip.blockField(chipKind: "nudge"), .when)
    }

    func testClearingAFieldEmptiesTheSet() async {
        // The way back: a value taken away in its picker brings the rail button back.
        var values = TodoEntryValues()
        values.tags = ["travel", "home"]
        values.deadline = TodoDeadline(date: "2026-12-01")
        XCTAssertEqual(TodoAddChip.setBlockFields(values, today: today, listName: nil), [.tags, .deadline])
        values.tags = []
        values.deadline = nil
        XCTAssertEqual(TodoAddChip.setBlockFields(values, today: today, listName: nil), [])
    }
}
