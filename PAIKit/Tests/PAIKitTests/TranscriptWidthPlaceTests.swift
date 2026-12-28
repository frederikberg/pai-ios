import XCTest

@testable import PAIKit

final class TranscriptWidthPlaceTests: XCTestCase {

    private typealias Row = TranscriptWidthPlace.Row

    /// Turns a list whose rows are `heights` tall at the new width; what is on screen before it is `rows`,
    /// top row first. Answers what is on screen afterwards.
    private func turn(
        _ place: inout TranscriptWidthPlace, from width: Double, to next: Double, _ rows: [Row], heights: [Int: Double],
        lowest: Double = -.infinity
    ) -> [Row] {
        let held = place.leave(width: width, top: rows[0]) { id in rows.first { $0.id == id } }
        let offset = max(lowest, place.offset(of: held, height: heights[held.id]!, width: next))
        place.put(at: offset)
        return [Row(id: held.id, offset: offset, height: heights[held.id]!)]
    }

    func testTurnedInsideALongMessageAndBackIsTheSamePlace() {
        var place = TranscriptWidthPlace()
        let before = Row(id: 7, offset: -3000, height: 4000)
        let there = turn(&place, from: 370, to: 718, [before], heights: [7: 2000])
        // Still three quarters into it, where 3000 points would be past its end.
        XCTAssertEqual(there, [Row(id: 7, offset: -1500, height: 2000)])
        XCTAssertEqual(turn(&place, from: 718, to: 370, there, heights: [7: 4000]), [before])
    }

    func testAPlaceTheOtherWidthCannotReachIsComeBackTo() {
        var place = TranscriptWidthPlace()
        let before = Row(id: 7, offset: 10, height: 60)
        // Close to the end of a list that ends higher up on the taller screen.
        let there = turn(&place, from: 718, to: 370, [before], heights: [7: 90], lowest: 400)
        XCTAssertEqual(there[0].offset, 400)
        XCTAssertEqual(turn(&place, from: 370, to: 718, there, heights: [7: 60]), [before])
    }

    func testAListThatMovedItselfStillLeadsBack() {
        var place = TranscriptWidthPlace()
        let before = Row(id: 7, offset: -11, height: 45)
        var there = turn(&place, from: 590, to: 660, [before], heights: [7: 45], lowest: 277)
        // The composer gives back a line, and a list at its end goes down with it.
        place.move(from: 277, to: 288.5)
        there = [Row(id: 7, offset: 288.5, height: 45)]
        XCTAssertEqual(turn(&place, from: 660, to: 590, there, heights: [7: 45]), [before])

        // Not so where the reader had moved before.
        place.move(from: 100, to: 288.5)
        let moved = [Row(id: 7, offset: 288.5, height: 45)]
        XCTAssertEqual(turn(&place, from: 590, to: 660, moved, heights: [7: 45]), moved)
    }

    func testReadingOnWhileTurnedIsThePlaceToKeep() {
        var place = TranscriptWidthPlace()
        _ = turn(&place, from: 370, to: 718, [Row(id: 7, offset: -30, height: 72)], heights: [7: 55])
        let readOn = [Row(id: 9, offset: 4, height: 55), Row(id: 7, offset: -90, height: 55)]
        let back = turn(&place, from: 718, to: 370, readOn, heights: [7: 72, 9: 72])
        XCTAssertEqual(back, [Row(id: 9, offset: 4, height: 72)])
    }

    func testTheLineChosenIsHeldBeforeTheTopRowAndTheOneHeldBefore() {
        var place = TranscriptWidthPlace()
        let top = Row(id: 1, offset: -20, height: 300)
        let first = Row(id: 5, offset: 400, height: 40)
        let second = Row(id: 9, offset: 600, height: 40)
        let find: (Int) -> Row? = { id in [top, first, second].first { $0.id == id } }

        XCTAssertEqual(place.leave(width: 1300, top: top, chosen: first, row: find), first)
        XCTAssertEqual(place.offset(of: first, height: 40, width: 780), 400)
        // The first line is still where it was put, and it is the second that is pressed now.
        XCTAssertEqual(place.leave(width: 780, top: top, chosen: second, row: find), second)
        XCTAssertEqual(place.offset(of: second, height: 40, width: 1300), 600)
    }

    func testAPaneDraggedThroughManyWidthsDoesNotDrift() {
        var place = TranscriptWidthPlace()
        let before = Row(id: 7, offset: -100, height: 400)
        var rows = [before]
        var width = 700.0
        for next in [650, 610, 560, 480, 590, 640, 700.0] {
            rows = turn(&place, from: width, to: next, rows, heights: [7: (280_000 / next).rounded()])
            width = next
        }
        XCTAssertEqual(rows, [before])
    }
}
