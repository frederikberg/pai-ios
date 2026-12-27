import Foundation

/// How a wide window shows a path: a list on the left and the screens opened from it on the right.
///
/// Derived from ``Router/path`` alone, so a window made narrower or wider shows the same place in
/// the other layout and nothing else keeps a record of it. An app with a list of its own shows that
/// list; every other app shows the Apps list beside its page. The start screen and the sleep
/// screen are not split.
public struct WideSplit: Equatable, Sendable {
    /// The screen in the list column. ``Route/apps`` stands for the Apps list.
    public let list: Route
    /// The screens of the detail column, the first one its root. Empty while nothing is picked.
    /// ``Route/createSession`` is left out: a wide window presents it as a sheet over both columns.
    public let detail: [Route]
    /// The stack's entries under the detail column, the list among them where the path holds it.
    private let under: [Route]
    /// The stack's entries before the list: where its Back button leads.
    private let before: [Route]

    /// `nil` where the path shows the start screen or the sleep screen.
    public init?(path: [Route], asleep: Bool) {
        let shown = StackPath.shown(for: path, asleep: asleep)
        guard let first = shown.first else { return nil }
        let listIndex = shown.lastIndex(where: \.isListScreen)
        let opened: [Route]
        if let todos = shown[(listIndex.map { $0 + 1 } ?? 0)...].firstIndex(where: { $0.appID == Self.todosID }) {
            // Todos opens on a page, so its views and lists are not on the path unless asked for.
            list = .todosBrowse
            under = Array(shown[..<todos])
            before = under
            let pages = shown[todos...].filter { $0 != .todosBrowse }
            opened = pages.isEmpty ? [.todos] : pages
        } else if let listIndex {
            list = shown[listIndex]
            under = Array(shown[...listIndex])
            before = Array(shown[..<listIndex])
            opened = Array(shown[(listIndex + 1)...])
        } else {
            // A link leads straight to one screen of an app, or the app is a single page.
            list = first.appID.flatMap(Self.list(ofApp:)) ?? .apps
            under = []
            before = []
            opened = shown
        }
        detail = opened.filter { $0 != .createSession }
    }

    /// The path once the detail column shows `detail` instead.
    public func path(showing detail: [Route], asleep: Bool) -> [Route] {
        StackPath.path(from: under + detail, asleep: asleep)
    }

    /// The path once the list itself is left.
    public func pathBeforeList(asleep: Bool) -> [Route] {
        StackPath.path(from: before, asleep: asleep)
    }

    static let todosID = "todos"

    private static func list(ofApp id: String) -> Route? {
        switch id {
        case AppRegistry.sessionsID: .sessions
        case "notes": .notes
        case AppRegistry.reportsID: .reports
        case "arc": .arcSpecList
        case "scheduler": .schedulerList
        case "browser": .browserList
        default: nil
        }
    }
}

extension Route {
    /// A screen whose rows open other screens beside it in a wide window. Todos' views and lists
    /// are one too, placed by ``WideSplit`` itself.
    var isListScreen: Bool {
        switch self {
        case .sessions, .notes, .reports, .notifications, .schedulerList, .arcSpecList, .browserList, .settings: true
        default: false
        }
    }
}

extension Router {
    /// Opens `route` from a screen. With no `list` it is pushed on what is open. From the list
    /// column of a wide window (`list` is what that column shows) it takes the place of whatever
    /// was open beside the list.
    ///
    /// Answers whether `route` was already open there: such a screen stays as it is, so a new
    /// place in a transcript has to be sent to it (``TranscriptJumpRequests``).
    @discardableResult
    public func show(_ route: Route, from list: Route?) -> Bool {
        guard let list else {
            push(route)
            return false
        }
        let next: [Route]
        switch list {
        case .sessions: next = [route]
        case .todosBrowse: next = path.prefix { $0.appID != WideSplit.todosID } + [route]
        default:
            if let index = path.lastIndex(of: list) {
                next = path[...index] + [route]
            } else {
                next = [.apps, list, route]
            }
        }
        // `==` ignores the message a session route names, so the open transcript is kept.
        if path.starts(with: next) {
            if path.count > next.count { replace(with: Array(path.prefix(next.count))) }
            return true
        }
        replace(with: next)
        return false
    }
}
