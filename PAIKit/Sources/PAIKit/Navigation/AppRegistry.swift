import Foundation

/// One app in the Apps list: what it is called, where it leads, who may open it, and whether sleep
/// mode puts it away.
public struct AppEntry: Sendable, Identifiable {
    public let id: String
    public let title: String
    public let systemImage: String
    /// The vocabulary's entry for the app; `nil` for one it does not name.
    public let sign: Sign?
    /// The hue the app wears on the Apps list and the start screen.
    public var hue: SignHue { sign?.hue ?? .neutral }
    /// The app's first screen; `nil` for the sessions, whose first screen is the empty path.
    public let route: Route?
    /// Whether this person may open it.
    public let isAvailable: @Sendable (Capabilities) -> Bool
    /// Whether sleep mode puts it away. A session surface unless an entry says otherwise, so a new
    /// app is classified by the one decision its route already needs (``Route/isSessionSurface``).
    public let isNightBlocked: Bool

    public init(
        id: String, title: String, systemImage: String, sign: Sign? = nil, route: Route?,
        isAvailable: @escaping @Sendable (Capabilities) -> Bool = { _ in true }, isNightBlocked: Bool? = nil
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.sign = sign
        self.route = route
        self.isAvailable = isAvailable
        self.isNightBlocked = isNightBlocked ?? route?.isSessionSurface ?? true
    }

    /// An app drawn and named as the vocabulary has it; `title` where the app is called something
    /// else than the thing.
    public init(
        id: String, title: String? = nil, sign: Sign, route: Route?,
        isAvailable: @escaping @Sendable (Capabilities) -> Bool = { _ in true }
    ) {
        self.init(
            id: id, title: title ?? sign.name, systemImage: sign.symbol, sign: sign, route: route,
            isAvailable: isAvailable)
    }
}

/// Every app the app offers, in the order a person who arranged nothing gets. The Apps list, the
/// start screen and the sleep screen are all drawn from it in the person's order (``AppOrder``),
/// so an app added here appears on each with no further edit, and sleep mode keeps it off its
/// screen only when its route is one of the agents' surfaces.
public enum AppRegistry {
    /// The id the Decisions app had. It is no longer an app of its own (Open items is a tab of
    /// Reports), so no entry in ``all`` carries it; a saved app order that names it is dropped.
    public static let openItemsID = "decisions"
    public static let reportsID = "reports"
    public static let sessionsID = "sessions"
    public static let notificationsID = "notifications"
    /// The Trainer: the id the server knows the app's session by (`/api/apps/trainer/session`).
    public static let trainerID = "trainer"

    public static let all: [AppEntry] = [
        AppEntry(id: sessionsID, title: "Sessions", sign: .session, route: nil),
        AppEntry(id: "quick-actions", sign: .quickActions, route: .quickActions),
        AppEntry(id: "me", sign: .me, route: .me, isAvailable: { $0.canOpenMe }),
        AppEntry(id: "todos", sign: .todos, route: .todos, isAvailable: { $0.canOpenTodos }),
        AppEntry(id: "arc", sign: .arc, route: .arcSpecList, isAvailable: { $0.canOpenArc }),
        AppEntry(id: "notes", sign: .notes, route: .notes, isAvailable: { $0.canOpenNotes }),
        // Open to everyone: a guest's inbox holds their namespaces' session and report rows and their
        // own todo nudges, and the screen draws only the kinds the server serves them.
        AppEntry(
            id: notificationsID, sign: .notificationsApp, route: .notifications,
            isAvailable: { $0.canOpenNotifications }),
        AppEntry(
            id: "scheduler", title: "Scheduler", sign: .scheduled, route: .schedulerList,
            isAvailable: { $0.canOpenScheduler }),
        AppEntry(id: "alarm", sign: .alarm, route: .alarm, isAvailable: { $0.canOpenAlarm }),
        AppEntry(id: "weather", sign: .weather, route: .weather, isAvailable: { $0.canOpenWeather }),
        AppEntry(id: "canteen", sign: .canteen, route: .canteen, isAvailable: { $0.canOpenCanteen }),
        // No capability: it reads the phone's own files and writes its own photo library, so the
        // server has nothing to admit or refuse.
        AppEntry(id: "camera-import", title: "Camera Import", systemImage: "camera.on.rectangle", route: .cameraImport),
        AppEntry(id: "usage", sign: .usage, route: .usage),
        AppEntry(id: reportsID, sign: .reports, route: .reports, isAvailable: { $0.canOpenReports }),
        AppEntry(id: "browser", sign: .browser, route: .browserList, isAvailable: { $0.canOpenBrowser }),
        AppEntry(id: trainerID, sign: .trainer, route: .trainer, isAvailable: { $0.canOpenTrainer }),
    ]

    /// What the Open items quick action opens: a screen of the Reports app, with no tile of its own.
    public static let openItemsEntry = AppEntry(
        id: openItemsID, sign: .openItems, route: .openItems, isAvailable: { $0.canOpenDecisions })

    /// What the Apps list shows this person.
    public static func listed(for capabilities: Capabilities, in entries: [AppEntry] = all) -> [AppEntry] {
        entries.filter { $0.isAvailable(capabilities) }
    }

    /// What the Apps sheet shows: the whole list, or the night's while sleep mode is on.
    public static func visible(for capabilities: Capabilities, asleep: Bool, in entries: [AppEntry] = all)
        -> [AppEntry]
    {
        asleep ? listedAtNight(for: capabilities, in: entries) : listed(for: capabilities, in: entries)
    }

    /// What the sleep screen shows this person: the Apps list without the apps sleep mode puts away.
    public static func listedAtNight(for capabilities: Capabilities, in entries: [AppEntry] = all) -> [AppEntry] {
        listed(for: capabilities, in: entries).filter { !$0.isNightBlocked }
    }

    /// The apps this person can open right now, in their order: the ones shown directly and the
    /// ones under "More". While asleep, without the apps sleep mode puts away.
    public static func arranged(
        for capabilities: Capabilities, order: [String], asleep: Bool, in entries: [AppEntry] = all
    ) -> AppOrder.Arranged {
        AppOrder.arrange(order, visible(for: capabilities, asleep: asleep, in: entries))
    }

    /// The app the person is in on `path`, as the stack draws it (``StackPath``): above the start
    /// screen, the app of its first screen; without it, a screen of no app sits on the session
    /// list, and the empty path is the session list. While asleep the sleep screen is the root
    /// and no app. The start screen alone, or a screen of no app above it, is `nil`.
    public static func appID(of path: [Route], asleep: Bool) -> String? {
        if path.first == .apps { return path.first { $0 != .apps }?.appID }
        if let app = path.first?.appID { return app }
        return asleep ? nil : sessionsID
    }
}
