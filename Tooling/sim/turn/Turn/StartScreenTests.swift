import XCTest

/// Presses the start screen's bar and its microphone, and follows a session started there back to
/// the start screen. The pictures are written to `PAI_SHOTS`.
final class StartScreenTests: XCTestCase {
    @MainActor
    func testAskOpensANewSessionAndBackReturns() throws {
        let app = launch([])
        let bar = app.buttons["start-ask"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 60))

        bar.tap()
        let close = app.buttons["create-session-back"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        shot("start-ask-typing")
        close.tap()
        XCTAssertTrue(eventually { bar.isHittable }, "the start screen did not come back")

        app.buttons["start-ask-voice"].firstMatch.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        shot("start-ask-speaking")
    }

    /// The new-session screen sends by itself here, through its own Send.
    @MainActor
    func testASessionStartedHereLeadsBackHere() throws {
        let app = launch(["-PaiFixtureAutoCreateSession"])
        let bar = app.buttons["start-ask"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 60))

        bar.tap()
        let apps = app.buttons["open-apps"].firstMatch
        XCTAssertTrue(apps.waitForExistence(timeout: 20), "the session did not open")
        XCTAssertTrue(eventually { !app.buttons["create-session-back"].exists }, "the new-session screen stayed")
        shot("start-session-opened")

        // A wide window has the list's own way back; a phone has the bar's.
        let leave = app.buttons["leave-list"].firstMatch
        let back = leave.exists ? leave : app.navigationBars.buttons.element(boundBy: 0)
        back.tap()
        XCTAssertTrue(eventually { bar.isHittable }, "Back did not lead to the start screen")
    }

    @MainActor
    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier: "com.frederikberg.pai")
        app.launchArguments = ["-PaiFixtureMode", "-PaiFixtureRole", "guest", "-PaiFixtureRoute", "apps"] + arguments
        app.launch()
        return app
    }

    @MainActor
    private func eventually(_ condition: () -> Bool) -> Bool {
        for _ in 0..<40 {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return false
    }

    @MainActor
    private func shot(_ name: String) {
        // The screen reads the server before it raises the keyboard or starts to listen.
        Thread.sleep(forTimeInterval: 4)
        guard let folder = ProcessInfo.processInfo.environment["PAI_SHOTS"] else { return }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("screen-\(name).png")
        XCTAssertNoThrow(try XCUIScreen.main.screenshot().pngRepresentation.write(to: file))
    }
}
