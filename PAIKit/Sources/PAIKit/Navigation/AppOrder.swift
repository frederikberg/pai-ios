import Foundation
import Observation

/// The person's order of apps: one list of app ids with a line in it. The apps before the line are
/// shown directly, the ones after it under "More". The value is the `app_order` person setting,
/// the same on every client; an id a client has no app for is skipped when drawing and kept when
/// the order is written back.
public enum AppOrder {
    /// The entry that ends the apps shown directly.
    public static let line = "---"

    public struct Arranged: Sendable {
        /// Shown directly, in the person's order.
        public let pinned: [AppEntry]
        /// Under "More": the ones named after the line, then whatever the order does not name.
        public let more: [AppEntry]

        public var all: [AppEntry] { pinned + more }
    }

    /// `entries` in the person's order. An order without the line pins everything it names; an
    /// id named on both sides counts as pinned.
    public static func arrange(_ order: [String], _ entries: [AppEntry]) -> Arranged {
        let lineAt = order.firstIndex(of: line)
        let above = unique(lineAt.map { Array(order[..<$0]) } ?? order)
        let below = unique(lineAt.map { Array(order[order.index(after: $0)...]) } ?? [])
        let pinned = above.compactMap { id in entries.first { $0.id == id } }
        let named = below.filter { !above.contains($0) }.compactMap { id in entries.first { $0.id == id } }
        let placed = Set((pinned + named).map(\.id))
        let rest = entries.filter { !placed.contains($0.id) }
        return Arranged(pinned: pinned, more: named + rest)
    }

    /// The setting's value once the person arranged what they see as `sequence` (entry ids with
    /// the line among them). Ids the stored order holds that this client shows nothing for keep
    /// their side of the line, after the ones seen here.
    public static func reordered(stored: [String], sequence: [String]) -> [String] {
        let storedLine = stored.firstIndex(of: line)
        let storedAbove = storedLine.map { Array(stored[..<$0]) } ?? stored
        let storedBelow = storedLine.map { Array(stored[stored.index(after: $0)...]) } ?? []
        let at = sequence.firstIndex(of: line)
        let above = at.map { Array(sequence[..<$0]) } ?? sequence
        let below = at.map { Array(sequence[sequence.index(after: $0)...]) } ?? []
        let unseen: ([String]) -> [String] = { ids in ids.filter { $0 != line && !sequence.contains($0) } }
        return above + unseen(storedAbove) + [line] + below + unseen(storedBelow)
    }

    private static func unique(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { $0 != line && seen.insert($0).inserted }
    }
}

/// Which app the person is in and was in before, where they were in each, and whether the Apps
/// list is open. Held by the ``Router`` and told of every change of its path, so whatever moved
/// the person (a pick in the Apps list, a link, a notification, Back) keeps the screens of the app
/// left for its next visit and remembers it as the app before. Kept for the process only.
@Observable
public final class AppPlaces {
    /// Whether the Apps list is on show. One flag for every top bar's Apps button.
    public var isShowingApps = false

    /// The app the person was in most recently: the one open now, or the one left for the start
    /// screen or a screen of no app.
    public private(set) var lastAppID: String?
    /// The app the person was in before ``lastAppID``.
    public private(set) var previousAppID: String?

    @ObservationIgnored private var stacks: [String: [Route]] = [:]

    public init() {}

    /// The router's path went from `old` to `new`. When that changes the app, the app left keeps
    /// its screens for its next visit, and an app entered other than the last one makes that one
    /// the app before.
    func pathChanged(from old: [Route], to new: [Route], asleep: Bool) {
        let left = AppRegistry.appID(of: old, asleep: asleep)
        let entered = AppRegistry.appID(of: new, asleep: asleep)
        guard left != entered else { return }
        if let left { stacks[left] = Self.kept(old) }
        guard let entered, entered != lastAppID else { return }
        previousAppID = lastAppID
        lastAppID = entered
    }

    /// The app a second tap on the Apps button goes to, among the ones the person can open now:
    /// the app before the open one, or from the start screen or a screen of no app the app last
    /// open. `nil` when there is none.
    public func appBefore(current: String?, in apps: [AppEntry]) -> AppEntry? {
        guard let id = current == lastAppID ? previousAppID : lastAppID else { return nil }
        return apps.first { $0.id == id }
    }

    /// The path once the person picked `entry` while on `path`.
    ///
    /// Every app but the sessions sits on the start screen, so Back from its first screen leads
    /// there; the sessions' path starts empty, which is the session list. `start` is where the app
    /// opens when it has no screens kept, for an app that remembers a place of its own. While
    /// asleep nothing is put back that sleep mode puts away, and the root is the sleep screen.
    func path(switchingTo entry: AppEntry, start: Route?, from path: [Route], asleep: Bool) -> [Route] {
        if AppRegistry.appID(of: path, asleep: asleep) == entry.id { return path }
        var stack = stacks[entry.id] ?? []
        if asleep { stack = Array(stack.prefix { !$0.isSessionSurface }) }
        if entry.id == AppRegistry.sessionsID { return stack }
        if stack.isEmpty {
            guard let first = start ?? entry.route else { return path }
            stack = [first]
        }
        return asleep ? stack : [.apps] + stack
    }

    /// Back out of an app onto the start screen: the app was left on its first screen, so its next
    /// opening starts there and none of the screens kept from an earlier switch come back.
    func backedOut(from path: [Route], to newPath: [Route], asleep: Bool) {
        guard !newPath.isEmpty, newPath.allSatisfy({ $0 == .apps }),
            let left = AppRegistry.appID(of: path, asleep: asleep)
        else { return }
        stacks[left] = nil
    }

    /// The screens worth coming back to: the path without the start screen under it, up to the
    /// first screen that is a moment rather than a place. In the Reports app an open report is not
    /// a place to come back to: the app reopens on its list.
    static func kept(_ path: [Route]) -> [Route] {
        let screens = path.drop { $0 == .apps }
        let inReports = screens.first?.appID == AppRegistry.reportsID
        return Array(
            screens.prefix { route in
                if route.isMomentary { return false }
                if inReports, case .report = route { return false }
                return true
            })
    }
}

/// What the navigation stack shows for a path. The stack's root is the start screen (the sleep
/// screen while asleep), and ``Router/path`` keeps the session list as its empty path, so the
/// two differ by their first entry: the session list and everything opened from it sit on
/// ``Route/sessions``, and an app's screens sit directly on the root.
public enum StackPath {
    /// The stack's entries for `path`.
    public static func shown(for path: [Route], asleep: Bool) -> [Route] {
        if path.first == .apps { return Array(path.dropFirst()) }
        // While asleep the root is the sleep screen and the session list is not shown at all.
        if asleep { return path }
        if let app = path.first?.appID, app != AppRegistry.sessionsID { return path }
        return [.sessions] + path
    }

    /// The path for what the stack shows, after a Back the person made.
    public static func path(from shown: [Route], asleep: Bool) -> [Route] {
        if shown.first == .sessions { return Array(shown.dropFirst()) }
        return asleep ? shown : [.apps] + shown
    }
}

extension Route {
    /// A screen that is over once it is left: a sheet's stand-in or a running call.
    var isMomentary: Bool {
        switch self {
        case .createSession, .recordings, .computerCall, .apps: true
        default: false
        }
    }

    /// The app a screen belongs to when it is the first of a path, or `nil` for a screen of no app.
    ///
    /// An exhaustive switch with no default, so a route cannot be added without deciding.
    public var appID: String? {
        switch self {
        case .session, .terminal, .createSession, .subagents, .recordings, .sessions: AppRegistry.sessionsID
        case .notes, .note, .noteContainers, .notePreview: "notes"
        case .arcSpec, .arcSpecList, .arcReport, .arcOverview: "arc"
        case .schedulerList, .schedulerTask, .reminder: "scheduler"
        case .quickActions: "quick-actions"
        case .canteen: "canteen"
        case .alarm: "alarm"
        case .weather: "weather"
        case .me: "me"
        case .cameraImport: "camera-import"
        case .usage: "usage"
        case .openItems: AppRegistry.reportsID
        case .todos, .todosBrowse, .todosPage, .todosSearch, .todosCalendarSettings: "todos"
        case .reports, .report: "reports"
        case .browserList, .browser: "browser"
        case .notifications: AppRegistry.notificationsID
        case .trainer: AppRegistry.trainerID
        case .settings, .settingsCategory, .apps, .computerCall: nil
        }
    }
}
