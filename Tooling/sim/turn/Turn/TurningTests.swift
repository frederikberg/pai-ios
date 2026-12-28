import XCTest

/// The device turned and turned back while a session is read: further up, inside a message taller than the
/// screen, at the end, with words in the composer, and with the steps of a run open. The app says before,
/// in between and after where its list stands; `check-turned.py` judges `PAI_SHOTS/turned-<name>.json`.
final class TurningTests: XCTestCase {

    @MainActor private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    @MainActor
    func testTheFullView() { read(conversationOnly: false) }

    @MainActor
    func testTheConversation() { read(conversationOnly: true) }

    @MainActor
    func testTheStepsOfARun() {
        let app = launch(conversationOnly: true)
        _ = Bridge.post("/transcript/steps?do=press&line=longest")
        var seen: [Any] = []
        for place in ["0.4", "0.7"] {
            let before = Bridge.post("/transcript/steps?do=scroll&to=\(place)")
            turn()
            let there = Bridge.post("/transcript/steps?do=state")
            turnBack()
            let back = Bridge.post("/transcript/steps?do=state")
            let reading: [String: Any] = ["name": place, "before": before, "there": there, "back": back]
            seen.append(reading)
        }
        note("steps", ["steps": seen])
        logs("steps")
        app.terminate()
    }

    // MARK: -

    @MainActor
    private func read(conversationOnly: Bool) {
        let name = conversationOnly ? "conversation" : "full"
        let app = launch(conversationOnly: conversationOnly)
        var places: [Any] = []
        for at in ["0.3", "0.55", "0.8", "nearEnd", "tallest"] {
            places.append(turned("place \(at)", from: at, twice: at == "0.55"))
            if at == "0.55" { shot("turned-\(name)-back") }
        }

        // Read on while it is turned, which is the place to keep from there on.
        _ = stand("0.5")
        turn()
        let onward = stand("0.25")
        turnBack()
        let after = stand(nil, asking: onward)

        let end = turned("end", from: "end", twice: true)

        // The keyboard and a composer that grows, at the end and further up. The words stay for the turns
        // after: at another width they take another height.
        var composer: [Any] = []
        for at in ["end", "0.6"] {
            let before = stand(at)
            app.textViews.firstMatch.tap()
            let introduction = app.buttons["Continue"].firstMatch
            if at == "end", introduction.waitForExistence(timeout: 2) { introduction.tap() }
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "no keyboard")
            Thread.sleep(forTimeInterval: 1.5)
            let keyboard = stand(nil, asking: before)
            shot("turned-\(name)-keyboard-\(at)")
            app.typeText("and the paint which dries slower than anybody thought it would on such a day, again ")
            Thread.sleep(forTimeInterval: 1.5)
            let typed = stand(nil, asking: before)
            // A tap on the conversation puts the keyboard away.
            app.collectionViews["transcript-list"].firstMatch
                .coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.3)).tap()
            Thread.sleep(forTimeInterval: 1.5)
            let away = stand(nil, asking: before)
            let reading: [String: Any] = [
                "name": at, "before": before, "keyboard": keyboard, "typed": typed, "away": away,
            ]
            composer.append(reading)
        }
        places.append(turned("with a draft", from: "0.4", twice: false))
        let endWithDraft = turned("end with a draft", from: "end", twice: false)

        let readOnward: [String: Any] = ["there": onward, "back": after]
        note(name, ["places": places, "ends": [end, endWithDraft], "composer": composer, "readOnward": readOnward])
        logs(name)
        app.terminate()
    }

    /// What the app says it did about each width, beside where it says it stands.
    @MainActor
    private func logs(_ name: String) {
        note("log-\(name)", ["log": Bridge.ask("GET", "/logs?level=info&limit=400")])
    }

    /// Puts the reader somewhere, turns the device and turns it back.
    @MainActor
    private func turned(_ name: String, from at: String, twice: Bool) -> [String: Any] {
        let before = stand(at)
        var seen: [String: Any] = ["name": name, "before": before]
        turn()
        seen["there"] = stand(nil, asking: before)
        shot("turned-\(name.replacingOccurrences(of: " ", with: "-"))-there")
        turnBack()
        seen["back"] = stand(nil, asking: before)
        if twice {
            turn()
            seen["thereAgain"] = stand(nil, asking: before)
            turnBack()
            seen["backAgain"] = stand(nil, asking: before)
        }
        return seen
    }

    /// Where the list stands, after scrolling to `at` if there is one; also of the row that was at the top
    /// in `earlier`.
    @MainActor
    private func stand(_ at: String?, asking earlier: Any? = nil) -> Any {
        var query: [String] = []
        if let at { query.append("at=\(at)") }
        if let row = (earlier as? [String: Any])?["row"] as? Int { query.append("row=\(row)") }
        return Bridge.post("/transcript/stand?" + query.joined(separator: "&"))
    }

    @MainActor
    private func turn() {
        XCUIDevice.shared.orientation = isPad ? .portrait : .landscapeLeft
        Thread.sleep(forTimeInterval: 2.5)
    }

    @MainActor
    private func turnBack() {
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
        Thread.sleep(forTimeInterval: 2.5)
    }

    @MainActor
    private func launch(conversationOnly: Bool) -> XCUIApplication {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
        let app = XCUIApplication(bundleIdentifier: "com.frederikberg.pai")
        app.launchArguments =
            [
                "-PaiFixtureMode", "-PaiFixtureRole", "guest", "-PaiFixtureRoute", "session", "-PaiFixtureTranscript",
                "workday",
            ] + (conversationOnly ? ["-PaiFixtureConversationOnly"] : ["-conversationOnly", "NO"])
        app.launch()
        XCTAssertTrue(app.collectionViews["transcript-list"].firstMatch.waitForExistence(timeout: 60), "no transcript")
        // The end is held for a while after a session opened, which would answer for the turn.
        Thread.sleep(forTimeInterval: 8)
        return app
    }

    @MainActor
    private func note(_ name: String, _ value: [String: Any]) {
        guard let folder = ProcessInfo.processInfo.environment["PAI_SHOTS"],
            let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
        else { return XCTFail("nowhere to write \(name)") }
        try? data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("turned-\(name).json"))
    }

    @MainActor
    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["PAI_SHOTS"] else { return }
        let file = URL(fileURLWithPath: folder).appendingPathComponent("screen-\(name).png")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
    }
}
