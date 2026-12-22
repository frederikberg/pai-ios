import XCTest

@testable import PAIKit

/// The person's order of apps: what it makes of the apps a client has, what a rearrangement on
/// one client leaves of another client's entries, and where switching between apps lands.
final class AppOrderTests: XCTestCase {
    private func entries(_ ids: [String]) -> [AppEntry] {
        ids.map { AppEntry(id: $0, title: $0, systemImage: "app", route: .canteen) }
    }

    func testTheLineSplitsShownDirectlyFromMoreAndUnnamedAppsComeLast() {
        let arranged = AppOrder.arrange(
            ["todos", "ghost", "sessions", AppOrder.line, "weather", "todos"],
            entries(["sessions", "notes", "todos", "weather", "alarm"]))
        XCTAssertEqual(arranged.pinned.map(\.id), ["todos", "sessions"], "an id this client has no app for is skipped")
        XCTAssertEqual(arranged.more.map(\.id), ["weather", "notes", "alarm"], "named ones first, a repeat is ignored")
    }

    func testAnOrderNobodySetPutsEveryAppUnderMoreInTheRegistryOrder() {
        let arranged = AppOrder.arrange([], entries(["sessions", "notes"]))
        XCTAssertTrue(arranged.pinned.isEmpty)
        XCTAssertEqual(arranged.more.map(\.id), ["sessions", "notes"])
    }

    func testARearrangementKeepsAnotherClientsAppsOnTheirSideOfTheLine() {
        let stored = ["sessions", "memory", "todos", AppOrder.line, "magic", "weather"]
        let next = AppOrder.reordered(stored: stored, sequence: ["todos", AppOrder.line, "weather", "sessions"])
        XCTAssertEqual(next, ["todos", "memory", AppOrder.line, "weather", "sessions", "magic"])
        // What this client then draws is exactly what the person arranged.
        let arranged = AppOrder.arrange(next, entries(["sessions", "todos", "weather"]))
        XCTAssertEqual(arranged.pinned.map(\.id), ["todos"])
        XCTAssertEqual(arranged.more.map(\.id), ["weather", "sessions"])
    }

    func testSleepModeKeepsThePersonsOrderWithoutTheAppsItPutsAway() {
        let order = ["weather", "sessions", "reports", "todos", AppOrder.line, "notes"]
        let owner = Capabilities(role: .owner)
        let awake = AppRegistry.arranged(for: owner, order: order, asleep: false)
        let night = AppRegistry.arranged(for: owner, order: order, asleep: true)
        XCTAssertEqual(awake.pinned.map(\.id), ["weather", "sessions", "reports", "todos"])
        XCTAssertEqual(night.pinned.map(\.id), ["weather", "todos"])
        XCTAssertEqual(night.more.first?.id, "notes")
        XCTAssertFalse(night.all.contains { $0.isNightBlocked })
    }

    // MARK: Switching

    private func app(_ id: String) throws -> AppEntry {
        try XCTUnwrap(AppRegistry.all.first { $0.id == id })
    }

    private func router(at path: [Route] = [], asleep: Bool = false) -> Router {
        let router = Router(gate: .ready)
        router.sleepMode = SleepModeStore.fixed(asleep: asleep)
        if !path.isEmpty { router.enter(path) }
        return router
    }

    func testAnAppOpensWhereItWasLeftAndTheSessionsReturnToTheOpenSession() throws {
        let inSession: [Route] = [.session(id: "s1"), .terminal(sessionID: "s1")]
        let router = router(at: inSession)

        router.open(try app("notes"))
        XCTAssertEqual(router.path, [.apps, .notes], "an app sits on the start screen, so Back leads there")

        router.push(.note(id: "n1"))
        router.open(try app("todos"), start: .todosPage(.view("today")))
        XCTAssertEqual(router.path, [.apps, .todosPage(.view("today"))])

        router.open(try app("notes"))
        XCTAssertEqual(router.path, [.apps, .notes, .note(id: "n1")])
        router.open(try app("sessions"))
        XCTAssertEqual(router.path, inSession)
    }

    func testPickingTheAppOneIsInChangesNothing() throws {
        let path: [Route] = [.apps, .notes, .note(id: "n1")]
        let router = router(at: path)
        router.open(try app("notes"))
        XCTAssertEqual(router.path, path)
    }

    func testWhileAsleepNothingIsPutBackThatSleepModePutsAway() throws {
        // A report was opened from a todo, and a session from the report.
        let router = router(at: [.apps, .todos, .report(id: "r1"), .session(id: "s1")])
        router.open(try app("weather"))
        router.sleepMode = SleepModeStore.fixed(asleep: true)
        router.open(try app("todos"))
        XCTAssertEqual(router.path, [.todos], "the sleep screen is the root, and the agents' screens stay away")
    }

    // MARK: Which app is open, by every way in

    /// Todos open, the arrival banner tapped: Notifications is an app of its own, so the centre and
    /// a session opened from it are the Notifications app's, and Todos keeps its page.
    func testTheArrivalBannerOpensTheNotificationsAppAndTodosKeepsItsPage() throws {
        let router = router()
        router.open(try app("todos"), start: .todosPage(.view("today")))
        XCTAssertEqual(router.currentAppID, "todos")

        router.surfaceInItsApp(.notifications)
        XCTAssertEqual(router.path, [.notifications])
        XCTAssertEqual(router.currentAppID, AppRegistry.notificationsID)
        router.push(.session(id: "s1"))
        XCTAssertEqual(router.currentAppID, AppRegistry.notificationsID, "a row of the centre opens its session")

        router.open(try app("todos"))
        XCTAssertEqual(router.path, [.apps, .todosPage(.view("today"))], "Todos is where it was left")
        router.open(try app(AppRegistry.notificationsID))
        XCTAssertEqual(router.path, [.apps, .notifications, .session(id: "s1")], "and so is the centre")
    }

    /// Tapped while a session is on screen, the banner opens the centre as its own app; the session
    /// stays where it was for the Sessions.
    func testTheArrivalBannerInTheSessionsLeavesTheSessionForTheSessionsApp() throws {
        let router = router(at: [.session(id: "s1")])
        router.places.isShowingApps = true
        router.surfaceInItsApp(.notifications)
        XCTAssertEqual(router.path, [.notifications])
        XCTAssertFalse(router.places.isShowingApps)
        router.surfaceInItsApp(.notifications)
        XCTAssertEqual(router.path, [.notifications], "never a second centre")
        router.open(try app(AppRegistry.sessionsID))
        XCTAssertEqual(router.path, [.session(id: "s1")])
    }

    /// A link, a tapped notification and a launcher tile arrive from outside the app on screen:
    /// the app they open is the one marked, and the app left keeps its screens.
    func testEveryArrivalFromOutsideMarksTheAppItOpens() throws {
        let arrivals: [([Route], String)] = [
            ([.notifications], AppRegistry.notificationsID),
            ([.session(id: "s")], AppRegistry.sessionsID),
            ([.createSession], AppRegistry.sessionsID),
            ([.notes, .note(id: "n")], "notes"),
            ([.notes], "notes"),
            ([.schedulerList, .reminder(id: "r")], "scheduler"),
            ([.todos, .todosSearch], "todos"),
            ([.todos, .todosCalendarSettings], "todos"),
            ([.todosPage(.list("l"))], "todos"),
            ([.quickActions], "quick-actions"),
            ([.alarm], "alarm"),
            ([.weather], "weather"),
            ([.reports, .report(id: "r")], "reports"),
            ([.browserList, .browser(name: "b")], "browser"),
        ]
        for (routes, appID) in arrivals {
            let router = router()
            router.open(try app("canteen"))
            router.places.isShowingApps = true
            router.enter(routes)
            XCTAssertEqual(router.currentAppID, appID, "\(routes)")
            XCTAssertFalse(router.places.isShowingApps, "an arrival closes the Apps list: \(routes)")
            router.open(try app("canteen"))
            XCTAssertEqual(router.path, [.apps, .canteen], "\(routes)")
        }
        // Every deep link lands in the app of its first screen.
        for link: DeepLink in [
            .session(id: "s"), .note(id: "n"), .notesList, .createSession, .quickActions, .notification(id: "n"),
            .browser(name: nil), .reports(id: "r"), .alarm(id: nil), .weather, .todos(page: nil, todo: nil),
            .trainer(),
        ] {
            let router = router(at: [.apps, .canteen])
            router.enter(link.routes)
            XCTAssertEqual(router.currentAppID, link.routes.first?.appID ?? AppRegistry.sessionsID, "\(link)")
        }
    }

    /// A tapped push for a session brings the mounted transcript back when the Sessions hold it or
    /// it is on screen; from inside another app it opens the session in the Sessions.
    func testATappedNotificationOpensItsSessionInTheSessions() {
        let inTodos: [Route] = [.apps, .todos, .report(id: "r"), .session(id: "s"), .terminal(sessionID: "s")]
        let router = router(at: inTodos)
        XCTAssertFalse(router.openSession(id: "s", messageID: 4), "built anew, with the jump target")
        XCTAssertEqual(router.path, [.session(id: "s")])
        XCTAssertEqual(router.currentAppID, AppRegistry.sessionsID)

        let reading = self.router(at: [.apps, .todos, .session(id: "s")])
        XCTAssertTrue(reading.openSession(id: "s", messageID: 4), "the transcript on screen stays")
        XCTAssertEqual(reading.path, [.apps, .todos, .session(id: "s")])
    }

    /// Back, the Start screen row and launch: the start screen is no app, and the app last open is
    /// still known.
    func testBackAndTheStartScreenLeaveNoAppOpen() throws {
        let router = router()
        router.push(.apps)
        XCTAssertNil(router.currentAppID, "launch lands on the start screen")
        XCTAssertNil(router.places.lastAppID, "and no app was open yet")

        router.open(try app("weather"))
        router.push(.settings)
        router.back(to: [.apps, .weather])
        XCTAssertEqual(router.currentAppID, "weather", "a Back inside an app")
        router.back(to: [.apps])
        XCTAssertNil(router.currentAppID)
        XCTAssertEqual(router.places.lastAppID, "weather")
        router.open(try app("weather"))
        XCTAssertEqual(router.path, [.apps, .weather], "backed out, an app opens on its first screen")

        router.push(.settings)
        router.openStart()
        XCTAssertNil(router.currentAppID)
        router.open(try app("weather"))
        XCTAssertEqual(router.path, [.apps, .weather, .settings], "the Start screen row keeps the app's screens")
    }

    /// While asleep the empty path is the sleep screen, not the session list.
    func testTheSleepScreenIsNoApp() throws {
        let router = router(at: [.apps, .todos, .session(id: "s")])
        router.sleepMode = SleepModeStore.fixed(asleep: true)
        router.sleepBegan()
        XCTAssertEqual(router.path, [])
        XCTAssertNil(router.currentAppID)
        router.open(try app("todos"))
        XCTAssertEqual(router.path, [.todos], "Todos comes back without the agents' screens")
        XCTAssertEqual(router.currentAppID, "todos")
    }

    // MARK: The app before

    func testTheAppBeforeIsTheOneLeftAndTwoAppsTakeTurns() throws {
        let router = router()
        let apps = AppRegistry.all
        XCTAssertNil(router.places.appBefore(current: router.currentAppID, in: apps), "nothing was open before")

        router.open(try app("todos"))
        XCTAssertNil(router.places.appBefore(current: router.currentAppID, in: apps), "the first app has none before")
        router.open(try app("notes"))
        XCTAssertEqual(router.places.appBefore(current: router.currentAppID, in: apps)?.id, "todos")

        router.open(try XCTUnwrap(router.places.appBefore(current: router.currentAppID, in: apps)))
        XCTAssertEqual(router.currentAppID, "todos")
        XCTAssertEqual(router.places.appBefore(current: router.currentAppID, in: apps)?.id, "notes")

        // An arrival from outside counts like a pick: the banner from Todos, then back to Todos.
        router.enter([.notifications])
        XCTAssertEqual(router.places.appBefore(current: router.currentAppID, in: apps)?.id, "todos")
        // From the start screen it is the app last open.
        router.openStart()
        XCTAssertEqual(router.places.appBefore(current: router.currentAppID, in: apps)?.id, AppRegistry.notificationsID)
        // Opening the app last open again from the start screen leaves the one before as it was.
        router.open(try app(AppRegistry.notificationsID))
        XCTAssertEqual(router.places.appBefore(current: router.currentAppID, in: apps)?.id, "todos")
    }

    /// The app before must be one this person can open now: a guest's apps, or the night's.
    func testTheAppBeforeIsOnlyOneThatCanBeOpenedNow() throws {
        let router = router()
        router.open(try app("reports"))
        router.open(try app("weather"))
        let night = AppRegistry.arranged(for: Capabilities(role: .owner), order: [], asleep: true).all
        XCTAssertNil(router.places.appBefore(current: router.currentAppID, in: night), "Reports is put away at night")
        XCTAssertEqual(router.places.appBefore(current: router.currentAppID, in: AppRegistry.all)?.id, "reports")
    }

    func testASecondTapIsCloseInTimeAndPlaceAndASingleTapWaitsForNothing() {
        var taps = AppsButtonTaps()
        let button = CGPoint(x: 360, y: 60)
        XCTAssertFalse(taps.touchDown(at: button, time: 10))
        taps.buttonTapped(time: 10.08)
        XCTAssertTrue(taps.touchDown(at: CGPoint(x: 366, y: 64), time: 10.3), "the second tap")
        XCTAssertFalse(taps.touchDown(at: button, time: 10.4), "a third is no second")

        taps.buttonTapped(time: 20)
        XCTAssertFalse(taps.touchDown(at: button, time: 20.5), "too late")
        taps.buttonTapped(time: 30)
        XCTAssertFalse(taps.touchDown(at: CGPoint(x: 200, y: 500), time: 30.1), "a row of the list, not the button")
        XCTAssertFalse(taps.touchDown(at: button, time: 30.2), "the wait ended with that touch")

        var fresh = AppsButtonTaps()
        fresh.buttonTapped(time: 1)
        XCTAssertFalse(fresh.touchDown(at: button, time: 1.1), "no touch went down on the button before")
    }

    /// The stack's root is the start screen: the session list and what is opened from it sit on
    /// the sessions entry, an app sits on the root, and Back from either leads to the start.
    func testTheStackPutsTheSessionsOnTheStartScreenAndBackLeadsThere() {
        let session = Route.session(id: "s")
        XCTAssertEqual(StackPath.shown(for: [], asleep: false), [.sessions])
        XCTAssertEqual(StackPath.shown(for: [session], asleep: false), [.sessions, session])
        XCTAssertEqual(StackPath.shown(for: [.notifications], asleep: false), [.notifications])
        XCTAssertEqual(StackPath.shown(for: [.apps], asleep: false), [])
        XCTAssertEqual(StackPath.shown(for: [.apps, .weather], asleep: false), [.weather])
        // A link into an app carries no start screen; Back from it leads there all the same.
        XCTAssertEqual(StackPath.shown(for: [.notes, .note(id: "n")], asleep: false), [.notes, .note(id: "n")])
        // The sleep screen is the root while asleep, with no session list on it.
        XCTAssertEqual(StackPath.shown(for: [], asleep: true), [])
        XCTAssertEqual(StackPath.shown(for: [.apps, .weather], asleep: true), [.weather])

        // Back from a session is the session list, Back from that the start screen.
        XCTAssertEqual(StackPath.path(from: [.sessions], asleep: false), [])
        XCTAssertEqual(StackPath.path(from: [], asleep: false), [.apps])
        XCTAssertEqual(StackPath.path(from: [.notes], asleep: false), [.apps, .notes])
        XCTAssertEqual(StackPath.path(from: [], asleep: true), [])
        // What Back leaves is what the stack shows again.
        for path: [Route] in [[], [session], [.apps], [.apps, .weather], [.settings]] {
            let shown = StackPath.shown(for: path, asleep: false)
            XCTAssertEqual(StackPath.shown(for: StackPath.path(from: shown, asleep: false), asleep: false), shown)
        }
    }

    /// Back out of the sessions onto the start screen, and their tile opens the list, not the
    /// session an earlier switch had kept.
    func testAnAppBackedOutOfOpensOnItsFirstScreen() throws {
        let inSession: [Route] = [.session(id: "s")]
        let router = router(at: inSession)
        router.open(try app("weather"))
        router.open(try app(AppRegistry.sessionsID))
        XCTAssertEqual(router.path, inSession)

        router.back(to: [])
        router.back(to: [.apps])
        router.open(try app(AppRegistry.sessionsID))
        XCTAssertEqual(router.path, [])
        // Asked for from inside a session, the start screen leaves the sessions where they were.
        router.push(.session(id: "s"))
        router.openStart()
        XCTAssertEqual(router.path, [.apps])
        router.open(try app(AppRegistry.sessionsID))
        XCTAssertEqual(router.path, inSession)
    }

    /// Reports left on an open report reopens on its list; the Back inside the report is untouched.
    func testSwitchingBackToReportsOpensTheListNotTheLastReport() throws {
        let router = router(at: [.reports, .report(id: "r")])
        router.open(try app("weather"))
        router.open(try app(AppRegistry.reportsID))
        XCTAssertEqual(router.path, [.apps, .reports])
        // From a session, a report's Back still leads to the session.
        let fromSession: [Route] = [.session(id: "s"), .report(id: "r")]
        let other = self.router(at: fromSession)
        other.back(to: [.session(id: "s")])
        XCTAssertEqual(other.path, [.session(id: "s")])
        other.open(try app("weather"))
        other.open(try app(AppRegistry.sessionsID))
        XCTAssertEqual(other.path, [.session(id: "s")])
    }

    func testTheAppOfAPathIsTheAppOfItsFirstScreen() {
        XCTAssertEqual(AppRegistry.appID(of: [], asleep: false), AppRegistry.sessionsID)
        XCTAssertNil(AppRegistry.appID(of: [], asleep: true), "the sleep screen")
        XCTAssertNil(AppRegistry.appID(of: [.apps], asleep: false))
        XCTAssertNil(AppRegistry.appID(of: [.apps, .settings], asleep: false), "Settings from the start screen")
        XCTAssertEqual(AppRegistry.appID(of: [.apps, .todos, .session(id: "s")], asleep: false), "todos")
        XCTAssertEqual(
            AppRegistry.appID(of: [.session(id: "s"), .report(id: "r")], asleep: false), AppRegistry.sessionsID)
        // Drawn over the session list, the screens of no app are in the Sessions.
        XCTAssertEqual(AppRegistry.appID(of: [.notifications], asleep: false), AppRegistry.notificationsID)
        // A session pushed from a row of the centre stays in the Notifications, as one pushed in Todos does.
        XCTAssertEqual(
            AppRegistry.appID(of: [.notifications, .session(id: "s")], asleep: false), AppRegistry.notificationsID)
        XCTAssertEqual(AppRegistry.appID(of: [.settings], asleep: false), AppRegistry.sessionsID)
        XCTAssertNil(AppRegistry.appID(of: [.settings], asleep: true), "Settings from the sleep screen")
        // Every app's own first screen is recognised as that app, or the Apps list could never
        // say where the person is.
        for entry in AppRegistry.all {
            XCTAssertEqual(AppRegistry.appID(of: entry.route.map { [$0] } ?? [], asleep: false), entry.id, entry.id)
        }
    }
}

/// Writing the order from the phone.
@MainActor
final class AppOrderSettingTests: XCTestCase {
    func testArrangingOnThePhoneWritesTheWholeOrderWithOtherClientsAppsKept() async throws {
        let base = try JSONDecoder().decode(SettingsResponse.self, from: Data(PaiFixtures.settingsRegistryOwner.utf8))
        var person = base.person
        person["app_order"] = .array(["sessions", "memory", AppOrder.line, "todos"].map(SettingValue.string))
        let api = FakeSettingsRegistryApi(
            response: SettingsResponse(schema: base.schema, person: person, instance: base.instance))
        let store = SettingsRegistryStore(api: api, cache: SettingsInMemoryKeyValueStore())
        await store.load()
        XCTAssertEqual(store.appOrder, ["sessions", "memory", AppOrder.line, "todos"])

        let taken = await store.setAppOrder(sequence: ["todos", "sessions", AppOrder.line, "notes"])
        XCTAssertTrue(taken)
        let patches = await api.personPatches
        XCTAssertEqual(
            patches.last?["app_order"]?.stringList, ["todos", "sessions", "memory", AppOrder.line, "notes"])
        XCTAssertEqual(store.appOrder, ["todos", "sessions", "memory", AppOrder.line, "notes"])
    }
}
