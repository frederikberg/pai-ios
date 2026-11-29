import XCTest

@testable import PAIKit

final class TodosHelpTests: XCTestCase {

    /// The pictures are made of one sample: every row of a picture is a todo of it, and a
    /// subtask shown without its parent above it names the parent.
    func testEveryPictureIsMadeOfTheSampleTodos() {
        let titles = Set(TodoHelp.treeSample.map(\.title))
        XCTAssertEqual(TodoHelp.subtaskModes.count, 3)
        for mode in TodoHelp.subtaskModes {
            XCTAssertFalse(mode.rows.isEmpty, mode.name)
            for row in mode.rows {
                XCTAssertTrue(titles.contains(row.title), "\(mode.name): \(row.title)")
                if let parent = row.parent { XCTAssertTrue(titles.contains(parent), "\(mode.name): \(parent)") }
            }
        }
    }

    /// Topics are addressed by id, and every piece of text closes the code spans it opens.
    func testTopicsCanBeToldApartAndTheirCodeSpansClose() {
        XCTAssertEqual(Set(TodoHelp.topics.map(\.id)).count, TodoHelp.topics.count)
        for topic in TodoHelp.topics {
            let texts = [topic.lead] + topic.paragraphs + topic.rules + topic.entries.map(\.text)
            for text in texts { XCTAssertEqual(text.filter { $0 == "`" }.count % 2, 0, text) }
        }
    }
}
