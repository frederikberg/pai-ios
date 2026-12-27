import XCTest

@testable import PAIKit

/// The gate over the start screen's re-reads: two calls a moment apart make one set of
/// requests, a running one is not joined, and Weather is spared while its answer is young.
final class StartStatusRefreshTests: XCTestCase {

    func testAFirstRefreshMayStart() {
        var gate = StartStatusRefresh()
        XCTAssertTrue(gate.begin(now: Date(timeIntervalSince1970: 1_000)))
    }

    func testARefreshWithinTheMinimumIntervalDoesNotStartAgain() {
        var gate = StartStatusRefresh()
        let start = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(gate.begin(now: start))
        gate.end()
        XCTAssertFalse(gate.begin(now: start.addingTimeInterval(2)))
        XCTAssertTrue(gate.begin(now: start.addingTimeInterval(StartStatusRefresh.minimumInterval)))
    }

    func testARefreshDoesNotJoinOneAlreadyRunning() {
        var gate = StartStatusRefresh()
        let start = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(gate.begin(now: start))
        XCTAssertFalse(gate.begin(now: start.addingTimeInterval(60)))
        gate.end()
        XCTAssertTrue(gate.begin(now: start.addingTimeInterval(60)))
    }

    func testWeatherIsDueWhenNothingHasAnswered() {
        XCTAssertTrue(StartStatusRefresh.weatherIsDue(arrivedAt: nil, now: Date(timeIntervalSince1970: 1_000)))
    }

    func testWeatherIsSparedWhileItsAnswerIsYoung() {
        let now = Date(timeIntervalSince1970: 10_000)
        XCTAssertFalse(
            StartStatusRefresh.weatherIsDue(
                arrivedAt: now.addingTimeInterval(-StartStatusRefresh.weatherMaxAge + 1), now: now))
        XCTAssertTrue(
            StartStatusRefresh.weatherIsDue(
                arrivedAt: now.addingTimeInterval(-StartStatusRefresh.weatherMaxAge), now: now))
        XCTAssertTrue(
            StartStatusRefresh.weatherIsDue(arrivedAt: now.addingTimeInterval(-3600), now: now))
    }
}
