import XCTest

/// A session's transcript as it is by default, under a finger, on the ordinary corpus: after the same
/// moves, what stands where. Every step writes the texts on screen with their frames to
/// `PAI_SHOTS/today-<step>.json` and a picture beside it, for two builds to be compared by.
final class TodayTests: XCTestCase {

    @MainActor private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    @MainActor
    func testReadingSendingAndComingBack() throws {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
        let app = XCUIApplication(bundleIdentifier: "com.frederikberg.pai")
        app.launchArguments = ["-PaiFixtureMode", "-PaiFixtureRoute", "session", "-conversationOnly", "NO"]
        app.launch()
        XCTAssertTrue(app.collectionViews.firstMatch.waitForExistence(timeout: 60), "no transcript")
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "no composer")
        Thread.sleep(forTimeInterval: 6)
        let list = transcript(app)
        step("0-opened", app)

        // Reading back by three measured drags, which end without a fling.
        for index in 1...3 {
            drag(list, by: 420)
            Thread.sleep(forTimeInterval: 1.5)
            step("\(index)-dragged", app)
        }

        // Flings up through the pages that join.
        for _ in 0..<6 { list.swipeDown(velocity: .fast) }
        Thread.sleep(forTimeInterval: 3)
        step("4-flung", app)
        for _ in 0..<2 { list.swipeUp(velocity: .slow) }
        Thread.sleep(forTimeInterval: 2)
        step("5-forward", app)

        // The keyboard over the list, and words in the composer.
        app.textViews.firstMatch.tap()
        let introduction = app.buttons["Continue"].firstMatch
        if introduction.waitForExistence(timeout: 2) { introduction.tap() }
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 5)
        app.typeText("and the paint")
        Thread.sleep(forTimeInterval: 1.5)
        step("6-typed", app)
        // A tap on the conversation puts the keyboard away.
        list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        Thread.sleep(forTimeInterval: 1.5)
        step("7-keyboard-away", app)

        // The home screen and back.
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 3)
        app.activate()
        Thread.sleep(forTimeInterval: 3)
        step("8-back-in-front", app)

        // Turned and turned back.
        XCUIDevice.shared.orientation = isPad ? .portrait : .landscapeLeft
        Thread.sleep(forTimeInterval: 2.5)
        step("9-turned", app)
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
        Thread.sleep(forTimeInterval: 2.5)
        step("10-turned-back", app)

        // To the newest message.
        let latest = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Jump to latest'")).firstMatch
        if latest.waitForExistence(timeout: 3), latest.isHittable {
            latest.tap()
            Thread.sleep(forTimeInterval: 3)
        }
        step("11-latest", app)

        // A short pull away from the end, which must not be taken back.
        drag(list, by: 140)
        Thread.sleep(forTimeInterval: 2.5)
        step("12-short-pull", app)
    }

    // MARK: -

    /// The session's list, by its size in a build that does not name it: on an iPad the list of sessions
    /// stands beside it.
    @MainActor
    private func transcript(_ app: XCUIApplication) -> XCUIElement {
        let named = app.collectionViews["transcript-list"].firstMatch
        if named.exists { return named }
        let widest = app.collectionViews.allElementsBoundByIndex.max { $0.frame.width < $1.frame.width }
        return widest ?? app.collectionViews.firstMatch
    }

    /// The texts and buttons of the list with their frames, and a picture.
    @MainActor
    private func step(_ name: String, _ app: XCUIApplication) {
        guard let folder = ProcessInfo.processInfo.environment["PAI_SHOTS"] else { return }
        let list = transcript(app)
        var found: [[String: Any]] = []
        var frame: [String: Any] = [:]
        if let snapshot = try? list.snapshot() {
            frame = Self.box(snapshot.frame)
            Self.collect(snapshot, into: &found)
        }
        let latest = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Jump to latest'")).firstMatch
        let reading: [String: Any] = [
            "step": name, "list": frame, "texts": found, "jumpToLatest": latest.exists && latest.isHittable,
            "keyboard": app.keyboards.firstMatch.exists,
        ]
        let base = URL(fileURLWithPath: folder)
        if let data = try? JSONSerialization.data(withJSONObject: reading, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: base.appendingPathComponent("today-\(name).json"))
        }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(
            to: base.appendingPathComponent("screen-today-\(name).png"))
    }

    @MainActor
    private static func collect(_ node: any XCUIElementSnapshot, into found: inout [[String: Any]]) {
        if node.elementType == .staticText || node.elementType == .button, !node.label.isEmpty {
            var entry: [String: Any] = box(node.frame)
            entry["label"] = String(node.label.prefix(70))
            entry["type"] = node.elementType == .button ? "button" : "text"
            found.append(entry)
        }
        for child in node.children { collect(child, into: &found) }
    }

    private static func box(_ frame: CGRect) -> [String: Any] {
        [
            "x": Double(frame.minX).rounded(), "y": Double(frame.minY).rounded(), "w": Double(frame.width).rounded(),
            "h": Double(frame.height).rounded(),
        ]
    }

    /// A drag that ends where the finger stops: held there, it leaves no fling.
    @MainActor
    private func drag(_ element: XCUIElement, by points: CGFloat) {
        let from = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        from.press(
            forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: points)), withVelocity: .slow,
            thenHoldForDuration: 0.4)
    }
}
