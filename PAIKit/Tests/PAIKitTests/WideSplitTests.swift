import XCTest

@testable import PAIKit

/// What a wide window shows beside what, and where a tap in its list column leads.
final class WideSplitTests: XCTestCase {
    private let a = Route.session(id: "a")
    private let b = Route.session(id: "b")

    private func split(_ path: [Route], asleep: Bool = false) throws -> WideSplit {
        try XCTUnwrap(WideSplit(path: path, asleep: asleep))
    }

    func testTheStartAndSleepScreensAreNotSplit() {
        XCTAssertNil(WideSplit(path: [.apps], asleep: false))
        XCTAssertNil(WideSplit(path: [], asleep: true))
    }

    func testAnAppWithAListShowsItBesideWhatWasOpenedFromIt() throws {
        let sessions = try split([a, .terminal(sessionID: "a")])
        XCTAssertEqual(sessions.list, .sessions)
        XCTAssertEqual(sessions.detail, [a, .terminal(sessionID: "a")])
        XCTAssertEqual(try split([]).detail, [], "nothing is picked yet")

        // The list last opened is the one shown, and leaving it returns to what was there before.
        let nested = try split([a, .notifications, b])
        XCTAssertEqual(nested.list, .notifications)
        XCTAssertEqual(nested.detail, [b])
        XCTAssertEqual(nested.pathBeforeList(asleep: false), [a])
        XCTAssertEqual(sessions.pathBeforeList(asleep: false), [.apps])
    }

    func testALinkStraightToOneItemStillShowsItsAppsList() throws {
        let note = try split([.note(id: "n")])
        XCTAssertEqual(note.list, .notes)
        XCTAssertEqual(note.detail, [.note(id: "n")])

        // A session started on the start screen: the list beside it, and leaving the list goes back there.
        let started = try split([.apps, a])
        XCTAssertEqual(started.list, .sessions)
        XCTAssertEqual(started.detail, [a])
        XCTAssertEqual(started.pathBeforeList(asleep: false), [.apps])
    }

    func testAnAppWithoutAListStandsBesideTheAppsList() throws {
        let weather = try split([.apps, .weather])
        XCTAssertEqual(weather.list, .apps)
        XCTAssertEqual(weather.detail, [.weather])
        XCTAssertEqual(weather.pathBeforeList(asleep: false), [.apps])
        XCTAssertEqual(try split([.apps, .weather], asleep: true).pathBeforeList(asleep: true), [])
    }

    /// The phone pushes Todos' views and lists over a page; beside it they are the list column.
    func testTodosAlwaysShowsAPageBesideItsViewsAndLists() throws {
        let page = Route.todosPage(.list("l"))
        for path: [Route] in [[.apps, page], [.apps, page, .todosBrowse]] {
            let todos = try split(path)
            XCTAssertEqual(todos.list, .todosBrowse)
            XCTAssertEqual(todos.detail, [page])
        }
        XCTAssertEqual(try split([.apps, .todosBrowse]).detail, [.todos])
    }

    /// Every Back of the detail column is written through this; a path that came back different
    /// would move the reader somewhere else.
    func testTheDetailColumnWritesBackThePathItWasReadFrom() throws {
        let paths: [[Route]] = [
            [], [a], [a, .terminal(sessionID: "a")], [a, .notifications, b], [.apps, .notes, .note(id: "n")],
            [.apps, .weather], [.apps, .todosPage(.list("l")), .todosSearch], [.settings],
            [.apps, .settings, .settingsCategory(.appearance)],
        ]
        for path in paths {
            let split = try split(path)
            XCTAssertEqual(split.path(showing: split.detail, asleep: false), path)
        }
        XCTAssertEqual(try split([a, .terminal(sessionID: "a")]).path(showing: [a], asleep: false), [a])
    }

    func testTheNewSessionSheetLeavesTheColumnsAsTheyAre() throws {
        XCTAssertEqual(try split([a, .createSession]).detail, [a])
    }

    func testAPickInTheListColumnReplacesWhatWasOpenBesideIt() {
        let router = Router(gate: .ready)
        router.enter([a, .terminal(sessionID: "a")])
        XCTAssertFalse(router.show(b, from: .sessions))
        XCTAssertEqual(router.path, [b])

        router.enter([.apps, .notes, .note(id: "1"), .note(id: "2")])
        router.show(.note(id: "3"), from: .notes)
        XCTAssertEqual(router.path, [.apps, .notes, .note(id: "3")])

        // A link opened the note without its list on the path.
        router.enter([.note(id: "1")])
        router.show(.note(id: "3"), from: .notes)
        XCTAssertEqual(router.path, [.apps, .notes, .note(id: "3")])

        router.enter([.apps, .todosPage(.list("l")), .todosSearch])
        router.show(.todosPage(.tag("t")), from: .todosBrowse)
        XCTAssertEqual(router.path, [.apps, .todosPage(.tag("t"))])
    }

    func testPickingTheOpenSessionAgainKeepsItAndSaysSo() {
        let router = Router(gate: .ready)
        router.enter([.notifications, a, .terminal(sessionID: "a")])
        XCTAssertTrue(router.show(.session(id: "a", messageID: 7), from: .notifications))
        XCTAssertEqual(router.path, [.notifications, a])
    }

    /// On a phone the same call is the push it always was.
    func testWithoutAListColumnAScreenIsPushed() {
        let router = Router(gate: .ready)
        router.enter([a])
        XCTAssertFalse(router.show(b, from: nil))
        XCTAssertEqual(router.path, [a, b])
    }
}
