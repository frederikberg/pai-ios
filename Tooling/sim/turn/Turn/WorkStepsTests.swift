import XCTest

/// The steps of folded work under a finger: presses on lines, the sheet pulled up and away, a fling
/// through thousands of steps, a turn going on meanwhile, the keyboard, the phone turned, the app left
/// and come back to. The pictures are written to `PAI_SHOTS`. Buttons of the session's own screen go by
/// their labels: its identifier stands in place of theirs.
final class WorkStepsTests: XCTestCase {

    @MainActor private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    @MainActor
    func testPressPullAndPressAgain() throws {
        let app = launch()
        let line = try olderLine(in: app)
        let before = line.frame
        line.tap()
        let steps = app.collectionViews["work-steps-list"]
        XCTAssertTrue(steps.waitForExistence(timeout: 5), "no steps after a press")
        Thread.sleep(forTimeInterval: 1)
        assertStays(line, before, "the conversation moved")
        shot("pressed-open")

        // Another line in sight takes their place, and the same one closes them.
        let title = app.staticTexts["work-steps-title"].firstMatch
        XCTAssertTrue(title.exists || app.otherElements["work-steps-title"].exists)
        line.tap()
        XCTAssertTrue(eventually { !steps.exists }, "a second press did not close them")
        assertStays(line, before, "the conversation moved on closing")
        line.tap()
        XCTAssertTrue(steps.waitForExistence(timeout: 5))

        if !isPad {
            let handle = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Make the steps'")).firstMatch
            let low = steps.frame.height
            drag(handle, by: -300)
            XCTAssertTrue(eventually { steps.frame.height > low + 100 }, "pulled up, it is no taller")
            shot("pressed-tall")
            drag(handle, by: 220)
            XCTAssertTrue(eventually { abs(steps.frame.height - low) < 2 }, "pulled down, it is not low again")
            drag(handle, by: 260)
            XCTAssertTrue(eventually { !steps.exists }, "pulled down again, it is still there")
            XCTAssertEqual(line.frame, before, "the conversation moved with the sheet")

            // By the list itself, from its start.
            line.tap()
            XCTAssertTrue(steps.waitForExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 1)
            drag(steps, by: 260)
            XCTAssertTrue(eventually { !steps.exists }, "the list pulled past its start did not close them")
        } else {
            app.buttons["work-steps-close"].tap()
            XCTAssertTrue(eventually { !steps.exists })
            assertStays(line, before, "the conversation moved on closing with the cross")
            XCTAssertEqual(line.frame.width, before.width, accuracy: 1, "the conversation did not get its width back")
            shot("pressed-closed")
        }
    }

    /// Steps beside the conversation take their width from it: the line stays at its height on the screen.
    @MainActor
    private func assertStays(_ line: XCUIElement, _ before: CGRect, _ message: String) {
        if isPad {
            XCTAssertEqual(line.frame.minY, before.minY, accuracy: 1, message)
        } else {
            XCTAssertEqual(line.frame, before, message)
        }
    }

    /// A turn goes on while a finger reads: followed it stays at the end, scrolled up nothing moves.
    @MainActor
    func testReadingWhileATurnGoesOn() throws {
        let app = launch(["-PaiFixtureLive"])
        let running = app.buttons.matching(identifier: "work-line").matching(
            NSPredicate(format: "label BEGINSWITH 'Working'")
        ).firstMatch
        XCTAssertTrue(running.waitForExistence(timeout: 60))
        running.tap()
        let steps = app.collectionViews["work-steps-list"]
        XCTAssertTrue(steps.waitForExistence(timeout: 5))
        let latest = app.buttons["work-steps-latest"]
        Thread.sleep(forTimeInterval: 8)
        XCTAssertFalse(latest.exists, "they stopped following by themselves")

        steps.swipeDown(velocity: .slow)
        XCTAssertTrue(latest.waitForExistence(timeout: 5), "scrolled up, they still follow")
        Thread.sleep(forTimeInterval: 2)
        let read = try XCTUnwrap(
            steps.staticTexts.allElementsBoundByIndex.first { $0.isHittable && $0.frame.minY > steps.frame.minY + 20 })
        let (words, frame) = (read.label, read.frame)
        shot("pressed-reading")
        Thread.sleep(forTimeInterval: 8)
        XCTAssertEqual(read.label, words)
        XCTAssertEqual(read.frame, frame, "what is read moved while the turn went on")

        latest.tap()
        XCTAssertTrue(eventually { !latest.exists }, "Latest does not follow again")
        // Over the end of the turn and into the next one, which has its first step within half a minute.
        Thread.sleep(forTimeInterval: 20)
        XCTAssertFalse(latest.exists, "the next turn is not followed")
        shot("pressed-followed")
    }

    /// Rows join the list under a fling: it goes on, in both directions.
    @MainActor
    func testFlingThroughAVeryLongRun() throws {
        let app = launch(["-PaiFixtureJumpMessage", "4000"])
        let steps = app.collectionViews["work-steps-list"]
        XCTAssertTrue(steps.waitForExistence(timeout: 60), "a link into folded work opens no steps")
        Thread.sleep(forTimeInterval: 2)
        shot("pressed-linked")
        for direction in [true, false] {
            for _ in 0..<8 {
                let before = steps.staticTexts.allElementsBoundByIndex.prefix(6).map(\.label)
                if direction { steps.swipeDown(velocity: .fast) } else { steps.swipeUp(velocity: .fast) }
                let after = steps.staticTexts.allElementsBoundByIndex.prefix(6).map(\.label)
                XCTAssertNotEqual(before, after, "a fling went nowhere")
            }
        }
        shot("pressed-flung")
    }

    /// Stepping through hits with the keyboard up: the bar stays in reach whatever opens and closes.
    @MainActor
    func testSearchStepsIntoFoldedWork() throws {
        let app = launch(["-PaiFixtureSearchText", "hinge"])
        let next = app.buttons["Next hit"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 60))
        dismissKeyboardIntroduction(app)
        let steps = app.collectionViews["work-steps-list"]
        var opened = 0
        for _ in 0..<12 {
            XCTAssertTrue(next.isHittable, "the steps cover the button for the next hit")
            next.tap()
            Thread.sleep(forTimeInterval: 0.8)
            if steps.exists {
                opened += 1
                if opened == 1 { shot("pressed-search") }
            }
        }
        XCTAssertGreaterThan(opened, 0, "no hit in folded work was shown")
        shot("pressed-search-last")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 5), "the composer did not come back")
    }

    @MainActor
    func testAComposerInUseTheTurnedPhoneAndTheHomeScreen() throws {
        let app = launch()
        let line = try olderLine(in: app)
        line.tap()
        let steps = app.collectionViews["work-steps-list"]
        XCTAssertTrue(steps.waitForExistence(timeout: 5))

        app.textViews.firstMatch.tap()
        dismissKeyboardIntroduction(app)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(steps.exists, "the keyboard took the steps away")
        XCTAssertLessThanOrEqual(steps.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        shot("pressed-keyboard")
        app.typeText(" and the paint")
        steps.tap()

        XCUIDevice.shared.orientation = isPad ? .portrait : .landscapeLeft
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(steps.exists, "turning took the steps away")
        shot("pressed-turned")
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
        Thread.sleep(forTimeInterval: 2)

        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 3)
        app.activate()
        XCTAssertTrue(steps.waitForExistence(timeout: 10), "the steps did not survive the home screen")
        app.buttons["work-steps-close"].tap()
        XCTAssertTrue(eventually { !steps.exists })
    }

    /// The switch in the session's menu, and a look at the full view and back.
    @MainActor
    func testTheSwitchAndALook() throws {
        let app = launch(conversationOnly: false)
        let lines = app.buttons.matching(identifier: "work-line")
        let menu = app.buttons["session-actions-button"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 60))
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(lines.count, 0, "the full view has no lines")
        let toggle = app.buttons["conversation-only-toggle"].firstMatch
        menu.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        shot("pressed-menu")
        toggle.tap()
        XCTAssertTrue(lines.firstMatch.waitForExistence(timeout: 10), "the switch changes nothing")
        menu.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertTrue(toggle.isSelected, "the switch does not say that it is on")
        shot("pressed-menu-on")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(eventually { menu.isHittable })
        defer { if lines.count > 0 { menu.tap(); if toggle.waitForExistence(timeout: 5) { toggle.tap() } } }

        let line = try olderLine(in: app)
        let before = line.frame
        line.tap()
        let look = app.buttons["work-steps-in-place"]
        XCTAssertTrue(look.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        look.tap()
        let back = app.buttons["Back to the conversation"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertTrue(eventually { lines.count == 0 })
        shot("pressed-look")
        app.collectionViews["transcript-list"].firstMatch.swipeDown()
        back.tap()
        XCTAssertTrue(
            app.collectionViews["work-steps-list"].waitForExistence(timeout: 5), "the steps did not come back")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(line.frame.minY, before.minY, accuracy: 1, "the way back leads elsewhere")
        app.buttons["work-steps-close"].tap()
    }

    // MARK: -

    /// A finished line high enough on the screen for a sheet to leave it in sight.
    @MainActor
    private func olderLine(in app: XCUIApplication) throws -> XCUIElement {
        let lines = app.buttons.matching(identifier: "work-line").matching(
            NSPredicate(format: "label BEGINSWITH 'Worked'"))
        XCTAssertTrue(lines.firstMatch.waitForExistence(timeout: 60))
        Thread.sleep(forTimeInterval: 2)
        if isPad {
            // Away from the end, where a conversation that takes another width stays at its end instead.
            app.collectionViews["transcript-list"].firstMatch.swipeDown(velocity: .slow)
            Thread.sleep(forTimeInterval: 1)
        }
        let index = try XCTUnwrap(
            (0..<lines.count).first { lines.element(boundBy: $0).isHittable }, "no finished line on screen")
        let label = lines.element(boundBy: index).label
        // By its words, which stay when others come and go around it.
        return app.buttons.matching(identifier: "work-line").matching(NSPredicate(format: "label == %@", label))
            .firstMatch
    }

    @MainActor
    private func launch(_ arguments: [String] = [], conversationOnly: Bool = true) -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
        let app = XCUIApplication(bundleIdentifier: "com.frederikberg.pai")
        app.launchArguments =
            [
                "-PaiFixtureMode", "-PaiFixtureRole", "guest", "-PaiFixtureRoute", "session", "-PaiFixtureTranscript",
                "workday",
            ] + (conversationOnly ? ["-PaiFixtureConversationOnly"] : ["-conversationOnly", "NO"]) + arguments
        app.launch()
        return app
    }

    @MainActor
    private func drag(_ element: XCUIElement, by points: CGFloat) {
        let from = element.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: element.elementType == .button ? 0.5 : 0.15))
        from.press(
            forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: points)), withVelocity: .default,
            thenHoldForDuration: 0.2)
    }

    /// The page about sliding over the keys, which covers the keyboard of a fresh simulator.
    @MainActor
    private func dismissKeyboardIntroduction(_ app: XCUIApplication) {
        let on = app.buttons["Continue"].firstMatch
        if on.waitForExistence(timeout: 2) { on.tap() }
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
        guard let folder = ProcessInfo.processInfo.environment["PAI_SHOTS"] else { return }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("screen-\(name).png")
        XCTAssertNoThrow(try XCUIScreen.main.screenshot().pngRepresentation.write(to: file))
    }
}
