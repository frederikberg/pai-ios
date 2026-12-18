import Foundation
import XCTest

@testable import PAIKit

/// An encrypted todo's words exist in the clear only on screen: the queue, the cache and every
/// op carry envelopes, and the store opens them where it hands todos to the screens.
@MainActor
final class TodosEncryptionTests: XCTestCase {
    private func storage() -> FileTodosStorage {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("todos-e2e-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return FileTodosStorage(
            rootURL: root.appendingPathComponent("outbox"), cacheDirectory: root.appendingPathComponent("cache"))
    }

    private func store(_ storage: FileTodosStorage) -> TodosStore {
        let clock = TodosTestClock("2026-11-26T10:00:00+01:00")
        return TodosStore(storage: storage, scheduler: HeldScheduler(), now: { clock.now })
    }

    private func onDisk(_ url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    func testAnEncryptedTodoIsQueuedSentAndCachedAsEnvelopesOnly() async throws {
        let files = storage()
        let server = FakeTodosServer()
        let key = E2EKey.generate()
        let first = store(files)
        first.setKey(key)
        first.connect(server)
        await first.refresh()
        await server.set(network: .down)

        let changeId = try XCTUnwrap(
            first.captureSealed(text: "Call the clinic about the results", description: "Ask for Dr. Weiss"))
        await first.drain()
        let todoId = try XCTUnwrap(first.createdTodoId(ofChange: changeId))
        XCTAssertEqual(first.todos[todoId]?.title, "Call the clinic about the results")
        let queued = onDisk(files.rootURL.appendingPathComponent("outbox.json"))
        XCTAssertTrue(queued.contains(changeId))
        XCTAssertFalse(queued.contains("clinic"))
        XCTAssertFalse(queued.contains("Weiss"))

        await server.set(network: .up)
        first.retryNow()
        let outcome = await first.settled(changeId, timeout: 30)
        guard case .applied = outcome else { return XCTFail("not applied: \(outcome)") }
        await first.refresh()
        first.flushCache()
        let created = await server.createdOps[todoId]
        XCTAssertEqual(created?.string("title"), Todo.encryptedTitle)
        XCTAssertNil(created?.string("body"))
        let cached = onDisk(files.cacheURL)
        XCTAssertTrue(cached.contains(todoId))
        XCTAssertFalse(cached.contains("clinic"))
        XCTAssertEqual(first.todos[todoId]?.title, "Call the clinic about the results")

        // A phone without the key draws the lock; the key arriving opens it.
        let relaunched = store(files)
        XCTAssertEqual(relaunched.todos[todoId]?.title, Todo.encryptedTitle)
        XCTAssertEqual(relaunched.todos[todoId]?.isLocked, true)
        relaunched.setKey(key)
        XCTAssertEqual(relaunched.todos[todoId]?.title, "Call the clinic about the results")
        XCTAssertEqual(relaunched.todos[todoId]?.isLocked, false)
    }

    /// A new title waiting in the queue is drawn opened, as a title in the clear would be.
    func testAQueuedSealedTitleIsDrawnAtOnce() async throws {
        let server = FakeTodosServer()
        let key = E2EKey.generate()
        let store = store(storage())
        store.setKey(key)
        store.connect(server)
        let changeId = try XCTUnwrap(store.captureSealed(text: "First words"))
        let todoId = try XCTUnwrap(store.createdTodoId(ofChange: changeId))
        let outcome = await store.settled(changeId, timeout: 30)
        guard case .applied = outcome else { return XCTFail("not applied: \(outcome)") }
        await server.set(network: .down)

        store.submit([try XCTUnwrap(TodoSealedOps.title(todoId, "Second words", key: key))])
        XCTAssertEqual(store.todos[todoId]?.title, "Second words")
        XCTAssertEqual(store.base[todoId]?.title, Todo.encryptedTitle)
    }
}
