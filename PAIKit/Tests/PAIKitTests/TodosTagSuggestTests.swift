import Foundation
import XCTest

@testable import PAIKit

/// The tags the add line offers while a tag is typed: the word under the caret, checked against
/// the web's own `tagWordAt` (`Resources/todos/web-tagword-vectors.json`), the order of the row,
/// and the edit a tap makes.
final class TodosTagSuggestTests: XCTestCase {
    private func tag(_ name: String, _ count: Int, list: String = "personal") -> TodoTag {
        TodoTag(id: name + list, listId: list, name: name, color: nil, icon: nil, quiet: false, openCount: count)
    }

    private func word(_ text: String) throws -> TodoTagSuggest.Word {
        try XCTUnwrap(TodoTagSuggest.word(in: text, caret: text.utf16.count))
    }

    func testTheWordUnderTheCaretIsTheWebOnes() throws {
        struct Found: Decodable {
            let sigil: String
            let prefix: String
            let start: Int
        }
        struct Case: Decodable {
            let text: String
            let caret: Int
            let out: Found?
        }
        struct Vectors: Decodable { let cases: [Case] }
        let vectors = try TodosWireSamples.decode(Vectors.self, "web-tagword-vectors")
        XCTAssertGreaterThan(vectors.cases.filter { $0.out != nil }.count, 30)
        for vector in vectors.cases {
            let found = TodoTagSuggest.word(in: vector.text, caret: vector.caret)
            let label = "\(vector.text.debugDescription)|\(vector.caret)"
            XCTAssertEqual(found?.sigil, vector.out?.sigil, label)
            XCTAssertEqual(found?.prefix, vector.out?.prefix, label)
            XCTAssertEqual(found?.start, vector.out?.start, label)
        }
    }

    /// A caret inside a word still means the whole word, up to the next space or marker.
    func testTheWordReachesPastACaretInsideIt() throws {
        let inside = try XCTUnwrap(TodoTagSuggest.word(in: "x #pai now", caret: 5))
        XCTAssertEqual(inside.prefix, "pa")
        XCTAssertEqual(inside.end, 6)
        XCTAssertEqual(TodoTagSuggest.word(in: "#ab#cd", caret: 2)?.end, 3)
    }

    func testTheRowRanksWhatIsTypedAndOffersANewName() throws {
        let known = TodoTagSuggest.known(
            [
                tag("pai", 5), tag("kubernetes", 4), tag("pai/ios", 3), tag("ios-dev", 1), tag("studios", 2),
                tag("home", 2),
            ], listId: nil)
        func row(_ text: String, onTodo: [String] = [], limit: Int = 20) throws -> [String] {
            try TodoTagSuggest.items(for: word(text), known: known, onTodo: onTodo, limit: limit).map { item in
                (item.kind == .new ? "+" : item.kind == .exact ? "=" : "") + item.name
            }
        }
        XCTAssertEqual(try row("a #", limit: 3), ["pai", "kubernetes", "pai/ios"])
        XCTAssertEqual(try row("a #ios"), ["ios-dev", "pai/ios", "studios", "+ios"])
        XCTAssertEqual(try row("a #PAI"), ["=pai", "pai/ios"])
        XCTAssertEqual(try row("a #pai/"), ["pai/ios", "+pai/"])
        XCTAssertEqual(try row("a #zzz."), ["+zzz"])
        XCTAssertEqual(try row("a #12"), [])
        XCTAssertEqual(try row("a #", onTodo: ["PAI", "Kubernetes"], limit: 2), ["pai/ios", "home"])
    }

    func testKnownTagsMergeAcrossListsAndKeepToTheTodosList() {
        let tags = [tag("Home", 2, list: "a"), tag("home", 3, list: "b"), tag("work", 4, list: "b")]
        XCTAssertEqual(
            TodoTagSuggest.known(tags, listId: nil), [.init(name: "Home", count: 5), .init(name: "work", count: 4)])
        XCTAssertEqual(TodoTagSuggest.known(tags, listId: "a"), [.init(name: "Home", count: 2)])
        XCTAssertEqual(
            TodoTagSuggest.known(tags, listId: "a", adding: ["home", "Garden"]).map(\.name), ["Home", "Garden"])
        let known = TodoTagSuggest.known(tags, listId: nil)
        XCTAssertFalse(TodoTagSuggest.isNew("HOME", known: known))
        XCTAssertTrue(TodoTagSuggest.isNew("garden", known: known))
    }

    /// Tags typed elsewhere in the line are on the todo already; the word being typed is not.
    func testTagsTypedElsewhereInTheLineAreTheTodos() throws {
        let text = "Fix it #home @work. #pa and a#b #"
        let current = try XCTUnwrap(TodoTagSuggest.word(in: text, caret: 23))
        XCTAssertEqual(TodoTagSuggest.typedTags(in: text, except: current), ["home", "work"])
        XCTAssertEqual(TodoTagSuggest.typedTags(in: text, except: nil), ["home", "work", "pa"])
    }

    func testATapWritesTheWholeWordWithOneSpaceAfterIt() throws {
        func tapped(_ text: String, caret: Int, _ name: String) throws -> (String, Int) {
            let word = try XCTUnwrap(TodoTagSuggest.word(in: text, caret: caret))
            let edit = TodoTagSuggest.insertion(of: name, for: word, in: text)
            let out = (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
            return (out, edit.caret)
        }
        XCTAssertEqual(try tapped("Buy #ku", caret: 7, "kubernetes").0, "Buy #kubernetes ")
        XCTAssertEqual(try tapped("Buy #ku", caret: 7, "kubernetes").1, 16)
        XCTAssertEqual(try tapped("Buy #pa now", caret: 6, "pai").0, "Buy #pai now")
        XCTAssertEqual(try tapped("Buy #pa now", caret: 6, "pai").1, 9)
        XCTAssertEqual(try tapped("Buy #kxz now", caret: 6, "kubernetes").0, "Buy #kubernetes now")
        XCTAssertEqual(try tapped("Buy @Pai", caret: 8, "pai").0, "Buy @pai ")
        XCTAssertEqual(try tapped("🎉 #h", caret: 5, "home").0, "🎉 #home ")
    }

    func testTheMarkerKeepsClearOfTheWordsAroundIt() {
        func typed(_ text: String, caret: Int) -> (String, Int) {
            let edit = TodoTagSuggest.marker(in: text, caret: caret)
            return ((text as NSString).replacingCharacters(in: edit.range, with: edit.replacement), edit.caret)
        }
        XCTAssertTrue(typed("", caret: 0) == ("#", 1))
        XCTAssertTrue(typed("Buy milk", caret: 8) == ("Buy milk #", 10))
        XCTAssertTrue(typed("Buy milk ", caret: 9) == ("Buy milk #", 10))
        XCTAssertTrue(typed("Buy milk", caret: 3) == ("Buy # milk", 5))
        XCTAssertTrue(typed("Buymilk", caret: 3) == ("Buy # milk", 5))
    }
}

/// A tag the phone made with one todo is a known tag on the next one.
@MainActor
final class TodosNewTagTests: XCTestCase {
    func testATagMadeByACaptureIsKnownOnceApplied() async throws {
        let server = FakeTodosServer()
        let store = TodosStore(storage: InMemoryTodosStorage(), now: { Date() })
        store.connect(server)
        await store.refresh()
        let before = store.me?.tags.map(\.name) ?? []
        XCTAssertFalse(before.isEmpty)
        XCTAssertFalse(before.contains("stamps"))

        var picks = TodoAddDraft()
        picks.tags = ["stamps"]
        let added = store.capture(text: "Buy stamps", picks: picks)
        guard case .applied = await store.settled(added, timeout: 30) else { return XCTFail("not applied") }
        await store.drain()

        let created = await server.createdOps.values.first
        XCTAssertEqual(created?.strings("tags"), ["stamps"])
        XCTAssertTrue(store.me?.tags.contains { $0.name == "stamps" } ?? false)
    }
}
