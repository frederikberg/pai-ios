import XCTest

@testable import PAIKit

/// A pick that fails to save is kept and sent again until it lands, newest text last.
@MainActor
final class PickSaverTests: XCTestCase {

    /// What the server answers, in order; once empty every write succeeds. Records the texts sent.
    private final class Script: @unchecked Sendable {
        var failures: [Error]
        var sent: [String?] = []
        init(_ failures: [Error] = []) { self.failures = failures }
        func send(_ id: String, _ pick: String?) async throws -> OpenItem {
            sent.append(pick)
            if !failures.isEmpty { throw failures.removeFirst() }
            return OpenItem(id: id, label: "D1", title: "Q", pick: pick)
        }
    }

    private let unavailable = PaiError.http(statusCode: 503, reason: "service unavailable")

    /// Waits the way a real pause would: until cancelled, which is what a retry or newer text does.
    private let longPause: @Sendable (Double) async -> Void = { _ in try? await Task.sleep(for: .seconds(3600)) }

    func testAServerErrorIsTriedAgainUntilItLandsAndNothingIsPendingAfter() async throws {
        let script = Script([unavailable, PaiError.transport("offline"), URLError(.notConnectedToInternet)])
        let saver = PickSaver(send: script.send, pause: { _ in })
        var waiting = 0
        let saved = try await saver.save("a", pick: "my own words") { waiting += 1 }
        XCTAssertEqual(saved.pick, "my own words")
        XCTAssertEqual(script.sent, ["my own words", "my own words", "my own words", "my own words"])
        XCTAssertEqual(waiting, 3)
        XCTAssertNil(saver.pending(for: "a"))
    }

    func testNewerTextEndsThePauseAndTheLatestTextWins() async throws {
        let script = Script([unavailable])
        let saver = PickSaver(send: script.send, pause: longPause)
        var waiting = false
        let first = Task { try await saver.save("a", pick: "ye") { waiting = true } }
        for _ in 0..<200 where !waiting { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(saver.pending(for: "a"), PickSaver.Pending(text: "ye"))
        let second = try await saver.save("a", pick: "yes")
        let older = try await first.value
        XCTAssertEqual(script.sent, ["ye", "yes"])
        XCTAssertEqual(second.pick, "yes")
        XCTAssertEqual(older.pick, "yes", "a call made earlier gets the outcome of the newest")
    }

    func testRetryNowEndsThePause() async throws {
        let script = Script([unavailable])
        let saver = PickSaver(send: script.send, pause: longPause)
        var waiting = false
        let saving = Task { try await saver.save("a", pick: "yes") { waiting = true } }
        for _ in 0..<200 where !waiting { try await Task.sleep(nanoseconds: 10_000_000) }
        saver.retryNow()
        let saved = try await saving.value
        XCTAssertEqual(saved.pick, "yes")
        XCTAssertEqual(script.sent.count, 2)
    }

    func testAnAnswerTheServerMeansEndsTheSaveWithItsError() async {
        let script = Script([PaiError.detail("closed", statusCode: 409)])
        let saver = PickSaver(send: script.send, pause: { _ in })
        do {
            _ = try await saver.save("a", pick: "yes")
            XCTFail("a 409 is a verdict, not a reason to retry")
        } catch {
            XCTAssertEqual(error as? PaiError, PaiError.detail("closed", statusCode: 409))
        }
        XCTAssertEqual(script.sent.count, 1)
        XCTAssertNil(saver.pending(for: "a"))
    }

    func testTheDelayGrowsToAHalfMinute() {
        XCTAssertEqual((1...8).map { PickSaver.delay(afterFailures: $0) }, [1, 2, 4, 8, 16, 30, 30, 30])
    }
}
