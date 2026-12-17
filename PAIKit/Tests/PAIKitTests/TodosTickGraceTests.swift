import Foundation
import XCTest

@testable import PAIKit

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Sleeps until the test says the time is up; a sleep cancelled meanwhile throws, as a real one does.
final class ManualScheduler: DraftScheduler, @unchecked Sendable {
    private let lock = NSLock()
    private var fired = 0

    func fire() { lock.withLock { fired += 1 } }

    func sleep(seconds: TimeInterval) async throws {
        let start = lock.withLock { fired }
        while lock.withLock({ fired }) == start {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
    }
}

@MainActor
final class TodosTickGraceTests: XCTestCase {
    private let first = "11111111-0000-7000-8000-0000000000b1"
    private let second = "11111111-0000-7000-8000-0000000000b2"
    private let third = "11111111-0000-7000-8000-0000000000b3"

    private func shownIds(_ store: TodosStore, _ page: TodoPage) -> [String] {
        TodoRows.build(result: store.results[page.key], pending: [], todos: store.todos, expanded: [], children: [:])
            .compactMap { row in
                if case .todo(let id, _, _, _) = row { return id }
                return nil
            }
    }

    /// Ticked rows stay where they were while the page is read again, through a second tick, and
    /// leave together once the grace after the last tick runs out.
    func testTickedRowsStayInPlaceUntilTheGraceEnds() async throws {
        let server = FakeTodosServer()
        try await server.seed(id: first, title: "A")
        try await server.seed(id: second, title: "B")
        try await server.seed(id: third, title: "C")
        let scheduler = ManualScheduler()
        let store = TodosStore(storage: InMemoryTodosStorage(), scheduler: scheduler)
        store.connect(server)
        await store.refresh()
        let page = TodoPage.view("any")
        await store.loadPage(page)
        XCTAssertEqual(shownIds(store, page), [first, second, third])

        guard case .done = store.pressTick(todoId: first) else { return XCTFail("the first press ticks") }
        await store.drain()
        await store.loadPage(page)
        guard case .done = store.pressTick(todoId: second) else { return XCTFail("the second press ticks") }
        await store.drain()
        await store.loadPage(page)
        XCTAssertEqual(shownIds(store, page), [first, second, third], "nothing moves during the grace")
        XCTAssertEqual(Set(store.ticked.keys), [first, second])
        XCTAssertEqual(store.todos[first]?.status, .done)

        scheduler.fire()
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(shownIds(store, page), [third], "every ticked row leaves at once")
        XCTAssertTrue(store.ticked.isEmpty)
        XCTAssertEqual(store.tickGraceEnds, 1)
    }

    /// A second press on a repeating todo during the grace undoes its tick: the tick moved it to
    /// its next day, where a plain tick would complete the next round as well.
    func testASecondPressOnARepeatingTodoUndoesItsTick() async throws {
        var row = try XCTUnwrap(try TodosWireSamples.decode(TodosQueryAnswer.self, "query-open").todos.first)
        row.id = first
        row.status = .open
        row.repeat = try JSONDecoder().decode(
            TodoRepeat.self, from: Data(#"{"mode":"every","every":1,"unit":"day","skip_missed":false}"#.utf8))
        let storage = InMemoryTodosStorage()
        storage.saveCache(TodosCache(todos: [first: row]))
        let store = TodosStore(storage: storage, scheduler: HeldScheduler())

        guard case .done(let tick) = store.pressTick(todoId: first) else { return XCTFail("the first press ticks") }
        XCTAssertEqual(store.pressTick(todoId: first), .undo(changeId: tick))
        XCTAssertEqual(store.queue.count, 1, "no second tick was queued")
        XCTAssertNil(store.ticked[first])
    }
}
