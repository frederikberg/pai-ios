import XCTest

/// Turns the simulator it runs on, which `simctl` has no command for. The device stays as it was
/// left when the run ends. `sim_turn` in `Tooling/sim/lib.sh` runs one of the two.
final class TurnTests: XCTestCase {
    @MainActor
    func testLandscape() {
        // The device lies on its left side, so its content is turned a quarter to the right.
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertEqual(XCUIDevice.shared.orientation, .landscapeLeft)
    }

    @MainActor
    func testPortrait() {
        XCUIDevice.shared.orientation = .portrait
        XCTAssertEqual(XCUIDevice.shared.orientation, .portrait)
    }
}
