import XCTest

/// The session's own list under a finger while a turn goes on: what a line says after its answer came, a
/// menu held open, a place read and the end followed. Every test writes what it saw to
/// `PAI_SHOTS/list-<name>.json` before it judges it.
final class SessionListTests: XCTestCase {

    @MainActor private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// The running turn answers and nothing follows: no line may go on saying that it works.
    @MainActor
    func testAnAnswerEndsTheLineAboveIt() throws {
        let app = launch(["-PaiFixtureAnswer"])
        let working = app.buttons.matching(identifier: "work-line").matching(
            NSPredicate(format: "label BEGINSWITH 'Working'")
        ).firstMatch
        XCTAssertTrue(working.waitForExistence(timeout: 60), "no running line to begin with")
        let before = lines(app)
        // Six seconds until the steps begin, then one message every half second up to the answer.
        Thread.sleep(forTimeInterval: 16)
        let after = lines(app)
        shot("list-answer")
        Thread.sleep(forTimeInterval: 6)
        let later = lines(app)
        note("answer", ["before": before, "after": after, "later": later, "texts": texts(app).suffix(12).map { $0 }])
        let changed = after.map { $0["label"] as? String ?? "" } != before.map { $0["label"] as? String ?? "" }
        XCTAssertTrue(changed, "nothing arrived, so nothing was tried")
        let stillWorking = later.filter { ($0["label"] as? String ?? "").hasPrefix("Working") }
        XCTAssertTrue(stillWorking.isEmpty, "a line says Working under its answer: \(stillWorking)")
    }

    /// A long press on an answer while a turn goes on: its menu stays until the reader is done with it.
    @MainActor
    func testAMenuHeldOpenWhileATurnGoesOn() throws {
        var seen: [String: Any] = [:]
        for conversationOnly in [true, false] {
            let name = conversationOnly ? "conversation" : "full"
            let app = launch(["-PaiFixtureLive"], conversationOnly: conversationOnly)
            let list = app.collectionViews["transcript-list"].firstMatch
            XCTAssertTrue(list.waitForExistence(timeout: 60))
            Thread.sleep(forTimeInterval: 8)
            list.swipeDown(velocity: .slow)
            Thread.sleep(forTimeInterval: 2)
            guard let read = talkFurtherUp(app, in: list) else {
                XCTFail("\(name): nothing said was found to press")
                continue
            }
            let element = app.staticTexts.matching(NSPredicate(format: "label == %@", read.label)).firstMatch
            element.press(forDuration: 1.3)
            let copy = app.buttons["Copy"].firstMatch
            let opened = copy.waitForExistence(timeout: 4)
            var kept: [Bool] = []
            for _ in 0..<6 {
                Thread.sleep(forTimeInterval: 1.5)
                kept.append(copy.exists)
            }
            if conversationOnly { shot("list-menu-held") }
            let held: [String: Any] = ["opened": opened, "keptEvery1500ms": kept, "on": read.label]
            seen[name] = held
            if copy.exists { copy.tap() }
            app.terminate()
        }
        note("menu-held", seen)
        for (name, value) in seen {
            guard let reading = value as? [String: Any] else { continue }
            XCTAssertEqual(reading["opened"] as? Bool, true, "\(name): a long press opened no menu")
            let kept = reading["keptEvery1500ms"] as? [Bool] ?? []
            XCTAssertFalse(kept.contains(false), "\(name): the menu closed by itself")
        }
    }

    /// Reading further up while a turn goes on, then to the end, then a short pull away from it.
    @MainActor
    func testReadingAndFollowingWhileATurnGoesOn() throws {
        var seen: [String: Any] = [:]
        for conversationOnly in [true, false] {
            let name = conversationOnly ? "conversation" : "full"
            let app = launch(["-PaiFixtureLive"], conversationOnly: conversationOnly)
            let list = app.collectionViews["transcript-list"].firstMatch
            XCTAssertTrue(list.waitForExistence(timeout: 60))
            Thread.sleep(forTimeInterval: 8)
            var reading: [String: Any] = [:]

            // Further up: what is read stays.
            list.swipeDown(velocity: .slow)
            list.swipeDown(velocity: .slow)
            Thread.sleep(forTimeInterval: 2.5)
            if let read = talkFurtherUp(app, in: list) {
                Thread.sleep(forTimeInterval: 9)
                let now = y(of: read.label, app)
                let place: [String: Any] = ["label": read.label, "y": read.y, "after9s": Self.orMissing(now)]
                reading["readFurtherUp"] = place
            } else {
                XCTFail("\(name): nothing said was found to read")
            }
            let latest = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Jump to latest'")).firstMatch
            reading["latestOffered"] = latest.exists && latest.isHittable

            // To the end: followed from there on.
            if latest.exists, latest.isHittable { latest.tap() }
            Thread.sleep(forTimeInterval: 3)
            var followed: [Bool] = []
            for _ in 0..<5 {
                Thread.sleep(forTimeInterval: 2)
                followed.append(!(latest.exists && latest.isHittable))
            }
            reading["followedEvery2s"] = followed

            // A short pull away from the end is not taken back.
            let from = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            from.press(
                forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 160)), withVelocity: .slow,
                thenHoldForDuration: 0.4)
            Thread.sleep(forTimeInterval: 1)
            if let read = talk(app, in: list) {
                Thread.sleep(forTimeInterval: 6)
                let now = y(of: read.label, app)
                let place: [String: Any] = ["label": read.label, "y": read.y, "after6s": Self.orMissing(now)]
                reading["afterAShortPull"] = place
            } else {
                reading["afterAShortPull"] = "nothing said is on screen"
            }
            reading["latestOfferedAfterPull"] = latest.exists && latest.isHittable
            if conversationOnly { shot("list-short-pull") }
            seen[name] = reading
            app.terminate()
        }
        note("reading-live", seen)
        for (name, value) in seen {
            guard let reading = value as? [String: Any] else { continue }
            for key in ["readFurtherUp", "afterAShortPull"] {
                guard let place = reading[key] as? [String: Any], let was = place["y"] as? Double else { continue }
                let now = (place["after9s"] ?? place["after6s"]) as? Double
                XCTAssertNotNil(now, "\(name), \(key): what was read left the screen")
                if let now { XCTAssertEqual(now, was, accuracy: 1.5, "\(name), \(key): what was read moved") }
            }
        }
    }

    // MARK: -

    /// Every line of work in the list: what it says, where, and whether it can be touched.
    @MainActor
    private func lines(_ app: XCUIApplication) -> [[String: Any]] {
        guard let snapshot = try? app.collectionViews["transcript-list"].firstMatch.snapshot() else { return [] }
        let frame = snapshot.frame
        var found: [[String: Any]] = []
        Self.walk(snapshot) { (node: any XCUIElementSnapshot) in
            guard node.identifier == "work-line" else { return }
            found.append([
                "label": node.label, "y": Double(node.frame.minY).rounded(),
                "onScreen": node.frame.minY >= frame.minY - 1 && node.frame.maxY <= frame.maxY + 1,
            ])
        }
        return found
    }

    @MainActor
    private func texts(_ app: XCUIApplication) -> [[String: Any]] {
        guard let snapshot = try? app.collectionViews["transcript-list"].firstMatch.snapshot() else { return [] }
        var found: [[String: Any]] = []
        Self.walk(snapshot) { (node: any XCUIElementSnapshot) in
            guard node.elementType == .staticText || node.identifier == "work-line", !node.label.isEmpty else { return }
            found.append(["label": String(node.label.prefix(70)), "y": Double(node.frame.minY).rounded()])
        }
        return found
    }

    /// Something said, which both views draw, well inside the list: its words and where it stands.
    @MainActor
    private func talk(_ app: XCUIApplication, in list: XCUIElement) -> (label: String, y: Double)? {
        guard let snapshot = try? list.snapshot() else { return nil }
        let frame = snapshot.frame
        var found: (label: String, y: Double)?
        Self.walk(snapshot) { (node: any XCUIElementSnapshot) in
            guard found == nil, node.elementType == .staticText, Self.isTalk(node.label),
                node.frame.minY > frame.minY + 90, node.frame.maxY < frame.maxY - 60
            else { return }
            found = (node.label, Double(node.frame.minY))
        }
        return found
    }

    /// The same, scrolled to: the full view has screens of nothing but work.
    @MainActor
    private func talkFurtherUp(_ app: XCUIApplication, in list: XCUIElement) -> (label: String, y: Double)? {
        for _ in 0..<15 {
            if let read = talk(app, in: list) { return read }
            list.swipeDown(velocity: .slow)
            Thread.sleep(forTimeInterval: 1.5)
        }
        return talk(app, in: list)
    }

    private static func orMissing(_ value: Double?) -> Any {
        if let value { return value }
        return "not on screen"
    }

    /// The answers and questions of the invented day, each of which names its turn.
    private static func isTalk(_ label: String) -> Bool {
        label.hasPrefix("Done, part") || label.hasPrefix("Is part") || label.contains("Turn ")
            || label.contains("for turn ") || label.contains("question ")
    }

    @MainActor
    private func y(of label: String, _ app: XCUIApplication) -> Double? {
        guard let snapshot = try? app.collectionViews["transcript-list"].firstMatch.snapshot() else { return nil }
        let frame = snapshot.frame
        var found: Double?
        Self.walk(snapshot) { (node: any XCUIElementSnapshot) in
            guard found == nil, node.elementType == .staticText, node.label == label,
                node.frame.maxY > frame.minY, node.frame.minY < frame.maxY
            else { return }
            found = Double(node.frame.minY)
        }
        return found
    }

    @MainActor
    private static func walk(_ node: any XCUIElementSnapshot, _ visit: (any XCUIElementSnapshot) -> Void) {
        visit(node)
        for child in node.children { walk(child, visit) }
    }

    @MainActor
    private func launch(_ arguments: [String] = [], conversationOnly: Bool = true) -> XCUIApplication {
        continueAfterFailure = true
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
    private func note(_ name: String, _ value: [String: Any]) {
        guard let folder = ProcessInfo.processInfo.environment["PAI_SHOTS"],
            let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
        else { return }
        try? data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("list-\(name).json"))
    }

    @MainActor
    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["PAI_SHOTS"] else { return }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("screen-\(name).png")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
    }
}
