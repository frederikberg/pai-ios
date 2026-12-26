import XCTest

/// Presses the button that puts an iPad's list column away, and again to bring it back, on a guest's
/// open session. A press is the one thing neither `simctl` nor a launch argument can do. The
/// pictures are written to `PAI_SHOTS`.
final class ListButtonTests: XCTestCase {
    @MainActor
    func testHideAndShowList() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication(bundleIdentifier: "com.frederikberg.pai")
        app.launchArguments = ["-PaiFixtureMode", "-PaiFixtureRole", "guest", "-PaiFixtureRoute", "session"]
        app.launch()

        let toggle = app.buttons["toggle-list"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 60))
        let back = app.buttons["leave-list"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        // Beside the list, the button stands past it; with the list away, at the window's edge.
        let beside = toggle.frame.minX
        XCTAssertGreaterThan(beside, 250)
        shot("list-shown")

        toggle.tap()
        XCTAssertTrue(eventually { toggle.frame.minX < 120 }, "the list did not go away")
        shot("list-hidden")

        toggle.tap()
        XCTAssertTrue(eventually { toggle.frame.minX > 250 }, "the list did not come back")
        shot("list-back")
    }

    @MainActor
    private func eventually(_ condition: () -> Bool) -> Bool {
        for _ in 0..<20 {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return false
    }

    @MainActor
    private func shot(_ name: String) {
        // Lets the column's animation end.
        Thread.sleep(forTimeInterval: 1)
        guard let folder = ProcessInfo.processInfo.environment["PAI_SHOTS"] else { return }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("screen-\(name).png")
        XCTAssertNoThrow(try XCUIScreen.main.screenshot().pngRepresentation.write(to: file))
    }
}
