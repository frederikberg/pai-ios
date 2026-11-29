import XCTest

@testable import PAIKit

final class TodosHelpTests: XCTestCase {

    /// The pictures are made from one example tree: a row of a picture is a todo of the tree that
    /// matches, a parent named beside it is a todo of the tree that does not need to, and the one
    /// that does not match never stands as a row of its own.
    func testEveryPictureIsMadeOfTheExampleTree() {
        let example = TodoHelp.subtaskExample
        let titles = Set(example.map(\.title))
        let unmatched = Set(example.filter { !$0.matches }.map(\.title))
        XCTAssertFalse(unmatched.isEmpty, "the example needs a todo the search does not find")
        XCTAssertEqual(TodoHelp.subtaskModes.count, 3)
        for mode in TodoHelp.subtaskModes {
            XCTAssertFalse(mode.rows.isEmpty, mode.name)
            for row in mode.rows {
                XCTAssertTrue(titles.contains(row.title), "\(mode.name): \(row.title)")
                XCTAssertFalse(unmatched.contains(row.title), "\(mode.name): \(row.title) does not match")
                if let parent = row.parent { XCTAssertTrue(titles.contains(parent), "\(mode.name): \(parent)") }
            }
        }
    }

    /// Topics are addressed by id.
    func testTopicsCanBeToldApart() {
        XCTAssertEqual(Set(TodoHelp.topics.map(\.id)).count, TodoHelp.topics.count)
        XCTAssertTrue(TodoHelp.topics.contains { !$0.subtaskModes.isEmpty })
    }
}
