import Foundation
import Observation

#if DEBUG
    import Foundation
#endif

/// A destination the app can navigate to.
///
/// `NavigationStack` accepts a plain array binding, so routing needs no SwiftUI and lives here
/// rather than in the app target — which means it is covered by the package's tests instead of
/// waiting on an Apple runner.
///
/// Routes carry identifiers rather than models. A `Session` fetched when a row was tapped is
/// stale by the time the screen it opened is still on top of the stack, and a path restored
/// after a relaunch has no models to carry at all.
public enum Route: Hashable, Sendable {
    /// `messageID` is where to jump once the transcript is open, never part of the route's
    /// identity — two pushes of the same session that differ only in where they jump to are the
    /// same screen, so equality and hashing below ignore it deliberately. Nil for an ordinary
    /// open; set when arrived at from a notification.
    case session(id: String, messageID: Int? = nil)
    case terminal(sessionID: String)
    case settings
    /// The session list's own "+" button presents `CreateSessionView` as a plain sheet with no
    /// route at all — this route exists for the OTHER two ways in: the fixture screenshot
    /// workflow, and a real home-screen shortcut/Siri intent (`DeepLink.createSession`,
    /// `SessionIntents.swift`), which is why `RootView` still has to reproduce the real
    /// presentation (a sheet over a blank screen) rather than pushing the view directly — what
    /// gets shown is what the user actually sees, not a second `NavigationStack` nested inside the
    /// first with its own, different chrome.
    case createSession
    /// One conversation's own subagents — reached from its actions menu, never from a subagent
    /// itself (a subagent's own children are flattened into its top-level parent, so it has
    /// nothing of its own to show here).
    case subagents(parentID: String)
    /// The note index.
    case notes
    /// One note's editor. Reached from the index, from a wikilink in another note, and from a
    /// home-screen shortcut — which is why it carries only an id: a shortcut is configured once
    /// and opened months later, so anything richer would be stale by the time it is used.
    case note(id: String)
    /// The note containers screen — which directories on which machines are synced.
    case noteContainers
    /// The same note, opened on its rendered page rather than its source. Reached by tapping a
    /// wikilink inside another note's own rendered page (``NoteBodyView``) — staying in preview
    /// there is the point, since reading is what that tap was doing — and by the fixture
    /// screenshot workflow, for the same reason it always has been: the preview is otherwise only
    /// a toggle inside the editor, and it is the screen whose *rendering* most needs photographing.
    ///
    /// `heading` is the heading a link to `[[Note#Heading]]` names, which the page opens scrolled
    /// to. Like `session`'s `messageID` it is where to land, not which screen this is, and is
    /// ignored by equality.
    case notePreview(id: String, heading: String? = nil)
    /// The notification centre — every alert transition and every agent push, as a
    /// persistent, filterable log.
    case notifications
    /// Past Recordings. Reached only from the fixture screenshot workflow, the same way
    /// `.createSession` is: real usage presents `RecordingsSheet` from the composer's plus-icon,
    /// never by pushing a route, so `RootView` reproduces that sheet presentation here rather
    /// than pushing the view directly. Without this the picker's "Recovered" row is never drawn
    /// anywhere free — no route means the screenshot workflow can never reach it at all,
    /// regardless of whether the list underneath has anything in it.
    case recordings
    /// One spec's timeline — reached from a session's "Spec" action, never a home-screen
    /// shortcut or a notification, so unlike `.note`/`.session` it carries no separate identity
    /// concern: nothing ever replaces one `.arcSpec` destination with a different one at the
    /// same stack depth.
    case arcSpec(specUuid: String)
    /// The start screen: every app as a tile, in the person's order. Where the app lands when it
    /// is opened, and what every app but the sessions sits on (``AppPlaces``).
    case apps
    /// Every ARC spec, not just the ones bound to one conversation — reached from Apps' "Arc"
    /// row. Carries no identity concern of its own for the same reason `.arcSpec` does not:
    /// nothing ever replaces one `.arcSpecList` destination with a different one at the same
    /// stack depth.
    case arcSpecList
    /// One report a row or a block leader's `r` field names, full page — reached by tapping a
    /// report chip in the block/unassigned detail sheet, which pushes this BEFORE dismissing
    /// itself (`CreateSessionView`'s documented order) and then dismisses, so the sheet never
    /// reappears underneath. Pushed on top of `.arcSpec`, so the native back gesture returns
    /// there directly — the same "one level, to the spec view" shape the web's own Escape rule
    /// gives the equivalent report page, achieved here for free by `NavigationStack` rather than
    /// needing a parallel `sessionOrigin`-style field.
    case arcReport(specUuid: String, reportUuid: String)
    /// Reached only from the fixture screenshot workflow, the same way `.createSession`/
    /// `.recordings`/`.apps` are: real usage never pushes this, it presents the overview as a
    /// sheet from `ArcSpecView`'s own header button. `RootView` reproduces that sheet
    /// presentation here for the same reason those three do.
    case arcOverview(specUuid: String)
    /// PAI's own scheduler — reached from Apps' "Scheduler" row. Carries no identity concern of
    /// its own, the same reason `.arcSpecList` does not.
    case schedulerList
    /// One scheduled task's own form — `nil` for the create flow, an id for editing an existing
    /// one. Mirrors the web's `SchedulerApp.tsx`, whose three routes (list/new/id) are the same
    /// shape with `nil` standing in for its `new` segment.
    case schedulerTask(id: String?)
    /// One reminder — reached from the Scheduler's reminder list and from a reminder notification.
    /// Carries the reminder's id; a reminder deleted since says so on arrival.
    case reminder(id: String)
    /// The tile launcher the hardware Action Button lands on, and the first entry under Apps.
    ///
    /// Pushed rather than presented, and always as the whole path (`DeepLink.quickActions`), so
    /// that whatever the app happened to be showing when the button was pressed is not left
    /// underneath it — a hardware button is a fresh start, not a detour from wherever the app
    /// was last left.
    case quickActions
    /// The voice screen: Computer, and the PAI session a call is inside. One screen with two
    /// faces, which the call itself decides between.
    ///
    /// Pushed like any other destination rather than presented as a cover, because the call
    /// outlives it — backing out to browse notes or read a session is the point, and a cover
    /// with its dismissal disabled is the shape of a screen that may not be left. Reached from
    /// the launcher's Computer tile, from any composer's plus menu, and from the session a call
    /// is currently inside; `Router.surface(_:)` is what makes all three land on the one screen
    /// rather than stacking copies of it.
    case computerCall
    /// The canteen's forwarded mails — reached from Apps' "Canteen" row. Carries no identity
    /// concern of its own, the same reason `.schedulerList` does not.
    case canteen
    /// Plan usage — reached from Apps' "Usage" row and by tapping the usage figure in a
    /// session's header. Carries no identity concern of its own.
    case usage
    /// Open items: every open decision and could-act item — reached from Apps' "Open items" row
    /// and the Reports app's second tab. Carries no identity concern of its own.
    case openItems
    /// The agent's live browser sessions — reached from Apps' "Browser" row. Carries no identity
    /// concern of its own, the same reason `.canteen` does not.
    case browserList
    /// One agent browser session, live — reached from the list and from the link the agent drops
    /// in chat. The name is the session's identity; nothing else about it is worth carrying.
    case browser(name: String)
    /// The Reports app: every dynamic report the agents published for this person, newest first —
    /// reached from Apps' "Reports" row and `/apps/reports`. Carries no identity concern of its
    /// own, the same reason `.browserList` does not.
    case reports
    /// One report's page — reached from the list and from the link an agent puts in its reply,
    /// which pushes it onto the session's own screen so Back returns to that session.
    case report(id: String)
    /// The Alarm app — reached from Apps' "Alarm" row, the Control Center control and a tapped
    /// alarm push. Carries no identity concern of its own, the same reason `.canteen` does not.
    case alarm
    /// The Weather app — reached from Apps' "Weather" row and `pai://weather`.
    case weather
    /// The Camera Import app — reached from Apps' "Camera Import" row. Carries no identity concern
    /// of its own, the same reason `.canteen` does not.
    case cameraImport
    /// The Me app (Today, 14 days, Diary) — reached from Apps' "Me" row. Carries no identity
    /// concern of its own, the same reason `.canteen` does not.
    case me
    /// Todos' home: the first favourite view (Today) with the desk above it — reached from Apps'
    /// "Todos" row and `pai://todos`.
    case todos
    /// Todos' views, lists and tags, the web's sidebar.
    case todosBrowse
    /// One Todos page: a saved view or a list.
    case todosPage(TodoPage)
    /// Todos' one search.
    case todosSearch
    /// Todos' Settings, opened on its Calendar section — reached from a calendar notice.
    case todosCalendarSettings
    /// One page of Settings, beside the list of them in a wide window. A phone's Settings pushes
    /// its pages itself.
    case settingsCategory(SettingsCategory)
    /// The Trainer app: one session shown as an app of its own, reached from Apps' "Trainer" row,
    /// the Control Center control and `pai://trainer`. Carries no session id: which session the
    /// app shows is the server's answer (``Router/appSessionIDs``), and it can be replaced.
    case trainer
    /// The session list as the navigation stack shows it: pushed on the start screen, so Back
    /// from it leads there. It never enters ``Router/path``, where the session list is the empty
    /// path (``StackPath``).
    case sessions

    /// Ignores `session`'s `messageID` and `notePreview`'s `heading` — see those cases. Everything else is a plain
    /// per-case comparison, same as the synthesized version this replaces.
    public static func == (lhs: Route, rhs: Route) -> Bool {
        switch (lhs, rhs) {
        case (.session(let a, _), .session(let b, _)): return a == b
        case (.terminal(let a), .terminal(let b)): return a == b
        case (.settings, .settings): return true
        case (.createSession, .createSession): return true
        case (.subagents(let a), .subagents(let b)): return a == b
        case (.notes, .notes): return true
        case (.note(let a), .note(let b)): return a == b
        case (.noteContainers, .noteContainers): return true
        case (.notePreview(let a, _), .notePreview(let b, _)): return a == b
        case (.notifications, .notifications): return true
        case (.recordings, .recordings): return true
        case (.arcSpec(let a), .arcSpec(let b)): return a == b
        case (.apps, .apps): return true
        case (.arcSpecList, .arcSpecList): return true
        case (.arcReport(let a1, let a2), .arcReport(let b1, let b2)): return a1 == b1 && a2 == b2
        case (.arcOverview(let a), .arcOverview(let b)): return a == b
        case (.schedulerList, .schedulerList): return true
        case (.schedulerTask(let a), .schedulerTask(let b)): return a == b
        case (.reminder(let a), .reminder(let b)): return a == b
        case (.quickActions, .quickActions): return true
        case (.computerCall, .computerCall): return true
        case (.canteen, .canteen): return true
        case (.usage, .usage): return true
        case (.openItems, .openItems): return true
        case (.browserList, .browserList): return true
        case (.browser(let a), .browser(let b)): return a == b
        case (.reports, .reports): return true
        case (.report(let a), .report(let b)): return a == b
        case (.alarm, .alarm): return true
        case (.weather, .weather): return true
        case (.cameraImport, .cameraImport): return true
        case (.me, .me): return true
        case (.todos, .todos): return true
        case (.todosBrowse, .todosBrowse): return true
        case (.todosPage(let a), .todosPage(let b)): return a == b
        case (.todosSearch, .todosSearch): return true
        case (.todosCalendarSettings, .todosCalendarSettings): return true
        case (.settingsCategory(let a), .settingsCategory(let b)): return a == b
        case (.sessions, .sessions): return true
        case (.trainer, .trainer): return true
        default: return false
        }
    }

    /// Kept consistent with the custom `==` above by construction — hashing the same fields it
    /// compares, and nothing else, is what keeps the Hashable contract from breaking silently.
    public func hash(into hasher: inout Hasher) {
        switch self {
        case .session(let id, _):
            hasher.combine(0)
            hasher.combine(id)
        case .terminal(let sessionID):
            hasher.combine(1)
            hasher.combine(sessionID)
        case .settings:
            hasher.combine(2)
        case .createSession:
            hasher.combine(3)
        case .subagents(let parentID):
            hasher.combine(4)
            hasher.combine(parentID)
        case .notes:
            hasher.combine(5)
        case .note(let id):
            hasher.combine(6)
            hasher.combine(id)
        case .noteContainers:
            hasher.combine(7)
        case .notePreview(let id, _):
            hasher.combine(8)
            hasher.combine(id)
        case .notifications:
            hasher.combine(9)
        case .recordings:
            hasher.combine(10)
        case .arcSpec(let specUuid):
            hasher.combine(11)
            hasher.combine(specUuid)
        case .apps:
            hasher.combine(12)
        case .arcSpecList:
            hasher.combine(13)
        case .arcReport(let specUuid, let reportUuid):
            hasher.combine(14)
            hasher.combine(specUuid)
            hasher.combine(reportUuid)
        case .arcOverview(let specUuid):
            hasher.combine(15)
            hasher.combine(specUuid)
        case .schedulerList:
            hasher.combine(16)
        case .schedulerTask(let id):
            hasher.combine(17)
            hasher.combine(id)
        case .quickActions:
            hasher.combine(19)
        case .computerCall:
            hasher.combine(20)
        case .canteen:
            hasher.combine(21)
        case .usage:
            hasher.combine(22)
        case .openItems:
            hasher.combine(23)
        case .browserList:
            hasher.combine(24)
        case .browser(let name):
            hasher.combine(25)
            hasher.combine(name)
        case .reports:
            hasher.combine(35)
        case .report(let id):
            hasher.combine(36)
            hasher.combine(id)
        case .alarm:
            hasher.combine(26)
        case .weather:
            hasher.combine(27)
        case .cameraImport:
            hasher.combine(28)
        case .me:
            hasher.combine(29)
        case .reminder(let id):
            hasher.combine(30)
            hasher.combine(id)
        case .todos:
            hasher.combine(31)
        case .todosBrowse:
            hasher.combine(32)
        case .todosPage(let page):
            hasher.combine(33)
            hasher.combine(page)
        case .todosSearch:
            hasher.combine(34)
        case .sessions:
            hasher.combine(37)
        case .trainer:
            hasher.combine(38)
        case .todosCalendarSettings:
            hasher.combine(39)
        case .settingsCategory(let category):
            hasher.combine(40)
            hasher.combine(category)
        }
    }
}

extension Route {
    /// Whether this screen is about the agents: their sessions, what they say and do, and the
    /// places that report on them. Sleep mode puts exactly these away.
    ///
    /// An exhaustive switch with no default, so a route cannot be added without deciding which
    /// side of the line it is on.
    public var isSessionSurface: Bool {
        switch self {
        case .session, .terminal, .createSession, .subagents, .notifications, .recordings, .arcSpec, .arcSpecList,
            .arcReport, .arcOverview, .schedulerList, .schedulerTask, .reminder, .computerCall, .usage,
            .openItems, .browserList, .browser, .reports, .report, .sessions, .trainer:
            true
        case .settings, .settingsCategory, .notes, .note, .noteContainers, .notePreview, .apps, .quickActions, .canteen,
            .alarm,
            .weather, .cameraImport, .me, .todos, .todosBrowse, .todosPage, .todosSearch, .todosCalendarSettings:
            false
        }
    }
}

extension Route {
    /// Every screen name the fixture screenshot workflow can launch straight into.
    ///
    /// The root session list is not listed here — it needs no route, since it is what
    /// `RootView` shows for an empty navigation path, and the workflow always photographs it
    /// first regardless. Extend this array and `named(_:sessionID:)` together whenever `Route`
    /// gains a case; the workflow itself asks the running app for this list rather than
    /// hardcoding it, so a new screen becomes photographable without a CI file edit.
    public static let namedScreens: [String] = [
        "session", "terminal", "settings", "createSession", "subagents", "notes", "note", "noteUncached", "noteLarge",
        "noteContainers", "notePreview", "notifications", "recordings", "arcSpec", "apps", "arcSpecList", "arcReport",
        "arcOverview",
        "reports", "report", "schedulerList", "schedulerTask", "reminder", "quickActions", "computerCall", "canteen",
        "usage", "decisions",
        "subagentSession", "alarm", "weather", "cameraImport", "me", "todos", "todosBrowse", "todosView", "todosList",
        "todosGroceries", "todosUpcoming", "todosLogbook", "todosSearch", "todosCalendarSettings", "trainer",
    ]

    /// The subagent of the fixture session (`PaiFixtures.sessionSubagent`), what the
    /// `subagentSession` screen opens. Not in the DEBUG-only fixture launch type, because
    /// `named(_:)` is compiled into Release.
    public static let fixtureSubagentSessionID = "eb516249-128b-48cd-894c-7afdacc5643c"

    /// Every spec-scoped fixture route answers under, regardless of which uuid the request
    /// actually named — the same fixed-id pattern `fixtureNoteID` uses, so the screenshot
    /// workflow can ask for the ARC screen without first discovering a real spec exists.
    public static let fixtureArcSpecUuid = "3f1c9d7a-4b8e-4a2f-9c1d-7e5a2b6f0d31"

    /// The report id `arcReport`'s own fixture route answers under — the fixture's
    /// `GET /api/arc/reports/{uuid}` route (`PaiFixtureURLProtocol`) serves the same report
    /// regardless of which uuid is actually asked for, the same way `fixtureArcSpecUuid`'s
    /// route does, so this only needs to be a well-formed uuid, never one looked up anywhere.
    /// The reminder `reminder`'s fixture route opens; the fixture corpus answers under it.
    public static let fixtureReminderId = PaiFixtures.reminderFixtureId

    public static let fixtureArcReportUuid = "9c274e11-9b1d-4d54-9a90-7d5b6a6be5aa"

    /// Parses a launch-argument screen name into a route. `sessionID` fills in every
    /// session-scoped case — the fixture corpus answers identically for any id, so the caller
    /// need not know which one fixture mode picked. `noteID` does the same for the note cases.
    /// The note id every note-scoped fixture route answers under, regardless of which id the
    /// request actually named — fixed for the same reason `PaiFixtureLaunch.sessionID` is, so the
    /// screenshot workflow can ask for a note without first discovering which one exists.
    public static let fixtureNoteID = "6a0b5f2e-9d47-4c1a-8f30-2b7e5c918d64"

    /// A note in the fixture index that nothing seeds into the notes cache: what a note never
    /// opened on this phone looks like when it is opened without a connection.
    public static let fixtureUncachedNoteID = PaiFixtures.wikilinkNoteID

    public static func named(
        _ name: String, sessionID: String, noteID: String = Route.fixtureNoteID, messageID: Int? = nil
    ) -> Route? {
        switch name {
        case "session": return .session(id: sessionID, messageID: messageID)
        case "subagentSession": return .session(id: fixtureSubagentSessionID, messageID: messageID)
        case "terminal": return .terminal(sessionID: sessionID)
        case "settings": return .settings
        case "createSession": return .createSession
        case "subagents": return .subagents(parentID: sessionID)
        case "notes": return .notes
        case "note": return .note(id: noteID)
        case "noteUncached": return .note(id: fixtureUncachedNoteID)
        case "noteLarge": return .note(id: PaiFixtures.largeNoteID)
        case "noteContainers": return .noteContainers
        case "notePreview": return .notePreview(id: noteID)
        case "notifications": return .notifications
        case "recordings": return .recordings
        case "arcSpec": return .arcSpec(specUuid: fixtureArcSpecUuid)
        case "apps": return .apps
        case "arcSpecList": return .arcSpecList
        case "arcReport": return .arcReport(specUuid: fixtureArcSpecUuid, reportUuid: fixtureArcReportUuid)
        case "arcOverview": return .arcOverview(specUuid: fixtureArcSpecUuid)
        case "schedulerList": return .schedulerList
        case "schedulerTask": return .schedulerTask(id: nil)
        case "reminder": return .reminder(id: fixtureReminderId)
        case "quickActions": return .quickActions
        case "computerCall": return .computerCall
        case "canteen": return .canteen
        case "usage": return .usage
        case "decisions", "openItems": return .openItems
        case "reports": return .reports
        case "report": return .report(id: PaiFixtures.reportFixtureID)
        case "alarm": return .alarm
        case "weather": return .weather
        case "cameraImport": return .cameraImport
        case "me": return .me
        case "todos": return .todos
        case "todosBrowse": return .todosBrowse
        case "todosView": return .todosPage(.view(PaiFixtures.todosHomeView))
        case "todosList": return .todosPage(.list(PaiFixtures.todosPersonalList))
        case "todosGroceries": return .todosPage(.list(PaiFixtures.todosGroceriesList))
        case "todosUpcoming": return .todosPage(.view(PaiFixtures.todosUpcomingView))
        case "todosLogbook": return .todosPage(.view(PaiFixtures.todosLogbookView))
        case "todosSearch": return .todosSearch
        case "todosCalendarSettings": return .todosCalendarSettings
        case "trainer": return .trainer
        default: return nil
        }
    }
}

/// What the app shows instead of the navigation stack.
///
/// These are mutually exclusive whole-screen states, so they are one value rather than a set of
/// booleans that can contradict each other. `unreachable` is deliberately absent: a backend that
/// cannot be reached is a banner over whatever is already on screen, not a screen of its own —
/// the sessions loaded a moment ago are still worth reading.
public enum AppGate: Equatable, Sendable {
    /// No backend URL or no token yet — first launch, or after a reset.
    case needsConfiguration
    /// A token exists and the backend rejected it. Distinct from `needsConfiguration` because the
    /// recovery is different: the URL is known and probably right, and only the token needs
    /// replacing. Without the distinction there is no way back from a revoked token.
    case tokenRejected
    case ready
}

extension Route {
    /// What the path should become after an interactive pop (the back gesture, the back button,
    /// or a long-press jump to an ancestor) — corrected so leaving the sub-agent screens always
    /// lands on the parent session's transcript, never on whatever the reader would otherwise
    /// land on.
    ///
    /// `NavigationStack`'s own pop is right on its own for the ordinary case — a sub-agent's own
    /// transcript back to the sub-agent list — but `.subagents(parentID:)` can be reached
    /// directly from the session list (`SessionActionsSheet`, opened from either screen), with no
    /// parent transcript underneath it on the stack. Popping *that* screen then lands on the
    /// session list rather than on the session its sub-agents belong to. Triggers on the
    /// `.subagents` route leaving the path entirely — a single swipe back out of it, or a
    /// long-press jump straight past it to an ancestor — never on navigating merely within it.
    public static func pathAfterLeavingSubagents(from oldPath: [Route], to newPath: [Route]) -> [Route] {
        guard let parentID = oldPath.subagentsParentID, newPath.subagentsParentID == nil else { return newPath }
        guard newPath.last != .session(id: parentID) else { return newPath }
        return newPath + [.session(id: parentID)]
    }
}

extension [Route] {
    fileprivate var subagentsParentID: String? {
        for route in self {
            if case .subagents(let id) = route { return id }
        }
        return nil
    }
}

/// The navigation path, the app it is in, and the gate in front of it.
///
/// Kept as a value-holding observable rather than free functions on the view so that "where is
/// the user" is a question with one answer, and so a deep link and a tap take the same path.
///
/// Which app is open is read from the path (the app of its first screen), so every change of the
/// path is told to ``places`` and nothing else keeps a second record of it. Screens are pushed
/// from inside the open app; an arrival from outside it (a link, a notification, a banner, a
/// launcher tile) goes through ``enter(_:)``, an app picked through ``open(_:start:)``, and a Back
/// the stack made through ``back(to:)``, so the app the person lands in is the one marked open.
@Observable
public final class Router {
    public private(set) var path: [Route] = [] {
        didSet { places.pathChanged(from: oldValue, to: path, asleep: isAsleep) }
    }
    public var gate: AppGate

    /// The session each app that is a session shows, by app id, as the server last answered. Kept
    /// on the phone, so such an app opens on its session before the server has answered again.
    public private(set) var appSessionIDs: [String: String]
    @ObservationIgnored private let storage: UserDefaults?
    static let appSessionIDsKey = "appSessionIDs"

    /// Records the session `appID` shows.
    public func showAppSession(_ sessionID: String, for appID: String) {
        guard appSessionIDs[appID] != sessionID else { return }
        appSessionIDs[appID] = sessionID
        storage?.set(appSessionIDs, forKey: Self.appSessionIDsKey)
    }

    /// Forgets which sessions the apps showed: they were the signed-out person's.
    public func forgetAppSessions() {
        appSessionIDs = [:]
        storage?.removeObject(forKey: Self.appSessionIDsKey)
    }

    /// Which app was open before, where each app was left, and whether the Apps list is open.
    public let places = AppPlaces()

    /// The app the person is in, or `nil` on the start screen, the sleep screen and a screen of
    /// no app.
    public var currentAppID: String? { AppRegistry.appID(of: path, asleep: isAsleep) }

    /// Where sleep time is decided. While it says asleep, a route that is a session surface is
    /// never added to the path: asking for one leaves the app on the root screen, which sleep mode
    /// shows as the sleep screen. Every way in (a tap, a link, a notification, an intent) ends in
    /// `push`, `replace`, `surface` or one of the openers below, so this is the one gate.
    @ObservationIgnored public var sleepMode: SleepModeStore?

    /// Whether sleep mode is putting the session surfaces away right now.
    public var isAsleep: Bool { sleepMode?.isAsleep ?? false }

    public init(gate: AppGate = .needsConfiguration, storage: UserDefaults? = nil) {
        self.gate = gate
        self.storage = storage
        self.appSessionIDs = storage?.dictionary(forKey: Self.appSessionIDsKey) as? [String: String] ?? [:]
        #if DEBUG
            // The one hook the fixture screenshot workflow needs into navigation: seed the
            // initial path from a launch argument, entirely inside the type that already owns
            // `path`, so no caller of `Router.init` has to know fixture mode exists.
            self.path = Router.fixtureInitialPath()
        #endif
    }

    #if DEBUG
        /// Split out of `init` so a test can inject an argument array instead of depending on the
        /// live process's own — the process running the test suite never carries
        /// `-PaiFixtureMode`, so `init` alone would never exercise this branch.
        static func fixtureInitialPath(arguments: [String] = ProcessInfo.processInfo.arguments) -> [Route] {
            guard PaiFixtureLaunch.isEnabled(arguments: arguments),
                let name = PaiFixtureLaunch.requestedRouteName(arguments: arguments),
                let route = Route.named(
                    name, sessionID: PaiFixtureLaunch.sessionID,
                    messageID: PaiFixtureLaunch.requestedJumpMessageID(arguments: arguments))
            else { return [] }
            return [route]
        }
    #endif

    public func push(_ route: Route) {
        guard admits([route]) else { return }
        path.append(route)
    }

    /// Whether `routes` may be added to the path right now. While asleep a session surface is
    /// refused, and the path is emptied so the app lands on the sleep screen rather than staying
    /// wherever it was.
    private func admits(_ routes: [Route]) -> Bool {
        guard isAsleep, routes.contains(where: \.isSessionSurface) else { return true }
        path.removeAll()
        return false
    }

    /// Puts every session surface off the path when sleep time begins. Anything left of the path
    /// would be a screen about the agents still on show; the app lands on the sleep screen instead.
    public func sleepBegan() {
        if path.contains(where: \.isSessionSurface) { path.removeAll() }
    }

    public func pop() {
        guard !path.isEmpty else { return }
        path.removeLast()
    }

    public func popToRoot() {
        path.removeAll()
    }

    /// Leave a session's screens entirely — its transcript and anything pushed on top of it,
    /// such as its own terminal.
    ///
    /// Exists because a plain `pop()` is wrong for the case that needs this: a screen reacting to
    /// its own session ceasing to exist, which can happen while the reader has navigated deeper.
    /// Popping one route would close the terminal and leave the dead transcript underneath — a
    /// screen about a session that is gone, still accepting input.
    ///
    /// Drops from the *first* matching route so a session opened twice in one path is left
    /// nowhere, and does nothing at all when the path does not contain it.
    public func dismissSession(id: String) {
        guard let index = path.firstIndex(of: .session(id: id)) else { return }
        path.removeSubrange(index...)
    }

    /// Removes exactly one route from the path, wherever it sits — never the routes below or
    /// above it. Distinct from `dismissSession`'s remove-to-end: a route that pushed something of
    /// its own before being dismissed (`CreateSessionRouteScreen`, `AppsRouteScreen`) must lose
    /// only itself, not what it just pushed. Removes the first match, matching
    /// `dismissSession`/`dismissNote`'s own choice for a route that could appear twice.
    public func removeRoute(_ route: Route) {
        guard let index = path.firstIndex(of: route) else { return }
        path.remove(at: index)
    }

    /// Leave a note's editor, from the editor itself — after deleting the note it was showing.
    ///
    /// A plain `pop()` is wrong for that: the delete can be confirmed from a sheet presented over
    /// the editor, and by the time it succeeds the reader may have navigated on. Dropping from the
    /// first matching route leaves a note opened twice in one path nowhere, and does nothing when
    /// the path does not contain it.
    public func dismissNote(id: String) {
        guard let index = path.firstIndex(of: .note(id: id)) else { return }
        path.removeSubrange(index...)
    }

    /// Bring `route` to the top of the path: popping back to it when it is already there,
    /// pushing it when it is not.
    ///
    /// What every door onto a single long-lived screen uses. Pushing unconditionally would
    /// stack a second copy of it under the first, so backing out of one would land on the other
    /// — which reads as a back gesture that did nothing.
    public func surface(_ route: Route) {
        guard admits([route]) else { return }
        guard let index = path.firstIndex(of: route) else {
            push(route)
            return
        }
        path.removeSubrange(path.index(after: index)...)
    }

    /// Replace the whole path. Internal: from the app, a whole new path is an arrival
    /// (``enter(_:)``), an app switch (``open(_:start:)``) or a Back (``back(to:)``).
    func replace(with routes: [Route]) {
        guard admits(routes) else { return }
        path = routes
    }

    /// Arrive at `routes` from outside the open app's screens: a link, a tapped notification, the
    /// arrival banner, a launcher tile. The path becomes `routes`, so the app of their first screen
    /// is the one open, the app left keeps its screens, and the Apps list closes.
    public func enter(_ routes: [Route]) {
        places.isShowingApps = false
        replace(with: routes)
    }

    /// Bring up the one screen `route` from outside the open app's screens (the arrival banner's
    /// notification centre): over what is on screen when the open app is the route's own, so Back
    /// returns there, otherwise as the first screen of its app, like ``enter(_:)``.
    public func surfaceInItsApp(_ route: Route) {
        guard AppRegistry.appID(of: [route], asleep: isAsleep) == currentAppID else { return enter([route]) }
        places.isShowingApps = false
        surface(route)
    }

    /// Go to an app, on the screens it was left on; `start` is where it opens when none are kept.
    /// Picking the app already open changes nothing.
    public func open(_ entry: AppEntry, start: Route? = nil) {
        replace(with: places.path(switchingTo: entry, start: start, from: path, asleep: isAsleep))
    }

    /// Show one Todos page from the flyout, the switcher or the search: it takes the place of the
    /// page those were opened from, so Back goes to what was before Todos and never through the
    /// flyout to a page that was only where Todos started.
    public func showTodosPage(_ page: TodoPage) {
        var next = path
        while let last = next.last, last == .todosBrowse || last == .todosSearch { next.removeLast() }
        switch next.last {
        case .todos?, .todosPage?: next.removeLast()
        default: break
        }
        next.append(.todosPage(page))
        replace(with: next)
    }

    /// The start screen, the app left keeping its screens.
    public func openStart() {
        replace(with: [.apps])
    }

    /// The path after a Back the navigation stack made (the back button, the swipe, a long-press
    /// jump). A Back onto the start screen forgets the screens kept for the app left.
    public func back(to newPath: [Route]) {
        let old = path
        replace(with: newPath)
        places.backedOut(from: old, to: newPath, asleep: isAsleep)
    }

    /// The session whose transcript is on screen, if one is.
    ///
    /// Read from the top of the path rather than tracked separately: two records of the same fact
    /// diverge, and the one not driving the screen is the one that goes wrong silently.
    public var openSessionID: String? {
        for route in path.reversed() {
            switch route {
            case .session(let id, _): return id
            case .terminal(let sessionID): return sessionID
            case .trainer:
                if let id = appSessionIDs[AppRegistry.trainerID] { return id }
            case .settings, .settingsCategory, .createSession, .subagents, .notes, .note, .noteContainers, .notePreview,
                .notifications, .recordings, .arcSpec, .apps, .arcSpecList, .arcReport, .arcOverview,
                .schedulerList, .schedulerTask, .reminder, .quickActions, .computerCall, .canteen, .usage,
                .openItems, .browserList, .browser, .reports, .report, .alarm, .weather, .cameraImport, .me, .todos,
                .todosBrowse,
                .todosPage, .todosSearch, .todosCalendarSettings, .sessions:
                continue
            }
        }
        return nil
    }

    /// Open a note from outside the navigation stack — a home-screen shortcut, or a notification.
    ///
    /// Replaces the path rather than pushing onto it: a deep link arrives with no knowledge of
    /// what the app was showing, and pushing would bury the note under whatever the reader had
    /// left open. The note index sits underneath so Back has somewhere to go, which is what
    /// arriving from the app itself would have produced.
    public func openNote(id: String) {
        enter([.notes, .note(id: id)])
    }

    /// Open a session from outside the navigation stack — a tapped notification — and answer
    /// whether its transcript was already mounted and so must be sent `messageID` through
    /// `TranscriptJumpRequests` rather than being built with it.
    ///
    /// The session lands in the Sessions app. One already on the Sessions' path, or the one on
    /// screen in whatever app, is brought back to the top by popping what sits above it — its
    /// terminal, a subagent's transcript — rather than by a replace. `Route.==`
    /// ignores `messageID`, so replacing the path with an equal `.session` route keeps the mounted
    /// transcript, which read its jump target once at construction and would never see this one;
    /// and a replace judged only against the topmost session left a transcript buried under
    /// another screen jumping where nobody could see it. Anything else replaces the stack, the
    /// transcript is built fresh with `messageID`, and nothing needs sending.
    @discardableResult
    public func openSession(id: String, messageID: Int?) -> Bool {
        guard admits([.session(id: id)]) else { return false }
        if currentAppID == AppRegistry.sessionsID || path.last == .session(id: id),
            let index = path.lastIndex(of: .session(id: id))
        {
            places.isShowingApps = false
            path.removeSubrange(path.index(after: index)...)
            return true
        }
        enter([.session(id: id, messageID: messageID)])
        return false
    }

    /// Open a sub-agent's parent conversation from the sub-agent's own screen ("Open parent
    /// conversation"). Whatever sub-agent screens the path holds — the sub-agent list, the
    /// sub-agent's transcript, anything pushed on it — are left, so the parent is not stacked on
    /// top of the screens that belong to its sub-agents, and Back from it goes where the list
    /// the reader started from is. A parent already on the path is brought back to the top.
    public func openParent(id parentID: String, leaving subagentID: String) {
        guard admits([.session(id: parentID)]) else { return }
        if let index = path.lastIndex(of: .session(id: parentID)) {
            path.removeSubrange(path.index(after: index)...)
            return
        }
        if let index = path.firstIndex(where: { $0 == .subagents(parentID: parentID) || $0 == .session(id: subagentID) }
        ) {
            path.removeSubrange(index...)
        }
        path.append(.session(id: parentID))
    }

    /// Send the user back to token entry, keeping the backend URL.
    ///
    /// Clears the path as well as the gate: leaving a transcript underneath means it reappears
    /// showing whatever it held before the token stopped working.
    public func rejectToken() {
        path.removeAll()
        gate = .tokenRejected
    }
}
