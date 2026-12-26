import Foundation
import Observation

/// Somewhere in the app that something outside the app asked for: a tapped notification, a
/// home-screen shortcut, a URL.
///
/// Carries an id and nothing else, for the same reason ``Route`` does — a shortcut is configured
/// once and opened months later, so anything richer would be describing a note that has since
/// been renamed, moved or deleted. `notesList` and `createSession` carry nothing at all, for the
/// same reason: there is nothing about either destination a shortcut could still be describing
/// months later.
public enum DeepLink: Equatable, Sendable, Hashable {
    /// `messageID` is where to jump once the transcript is open — see ``Route/session(id:messageID:)``.
    case session(id: String, messageID: Int? = nil)
    case note(id: String)
    case notesList
    case createSession
    /// The new-session screen with ultra-fast chosen: its control, its shortcut and its Home Screen
    /// item. Where the person is not offered it, the screen opens on their own choice.
    case ultrafast
    /// The Action Button's landing screen — see ``Route/quickActions``.
    case quickActions
    /// The Sessions app, on the screens it was left on, as picking it in the Apps list opens it:
    /// what the Open Sessions action opens. ``routes`` (the session list) is never applied for it;
    /// `RootView` switches to the app instead.
    case sessions
    /// A tapped push notification, named only by its own id — at send time the backend
    /// does not yet know which transcript message it will resolve to (`notifications.py`'s anchor
    /// is filled in lazily), so the payload can only ever carry the notification's own id. Unlike
    /// every other case, ``routes`` cannot answer this one without a network round trip: resolving
    /// it is `RootView`'s job (`resolveAndOpenNotification`), which fetches
    /// `GET /api/notifications/{id}` and routes on what comes back — a session with its anchor if
    /// one resolved, the centre for an alert, or the centre as the graceful fallback for anything
    /// that failed to resolve. ``routes`` still answers something for this case (the centre) so
    /// the type stays total, but nothing in the app is expected to call it for `.notification`.
    case notification(id: String)
    /// The agent's browser sessions; `name` is one session's live view, `nil` the list.
    case browser(name: String?)
    /// The Reports app; `id` is one report's page, `nil` the list.
    case reports(id: String?)
    /// The Alarm app. A tapped alarm push names its alarm (`id`), which opening the link also
    /// dismisses; the Control Center control and a universal link name none.
    case alarm(id: String?)
    /// The Weather app.
    case weather
    /// The add sheet for one todo, keyboard up: what the New todo control and the Home Screen
    /// quick action open. It is presented over whatever the app shows, so ``routes`` (empty) is
    /// never applied for it; `RootView` presents the sheet instead.
    case newTodo
    /// The add sheet in its plain-words mode: what the Describe todo quick action opens. Presented
    /// like ``newTodo``.
    case describeTodo
    /// Todos: its home (`page` nil) or one view or list, with the todo numbered `todo` opened
    /// over it. `RootView` opens the todo once the page is shown.
    case todos(page: TodoPage?, todo: Int?)
    /// Todos' Settings on its Calendar section: where a calendar notice (a sync that stopped)
    /// leads. Todos' home sits underneath, so Back has somewhere to go.
    case todosCalendarSettings
    /// The Trainer app. `typing` asks for its composer with the keyboard up, which is what the
    /// Control Center control and the Open Trainer action open; a URL never carries it.
    case trainer(typing: Bool = false)
    /// A page outside the app that a tapped push asks for in place of the app's own screen: the
    /// Google Maps link of an answer the person waited for (pai-cloud `notifications.map_link`).
    /// `notificationID` is the push's own notification, read once the page is open, since the
    /// session that would have read it is never shown. Opened by `RootView`, so ``routes`` is
    /// empty.
    case external(url: URL, notificationID: String?)

    /// Todos' home.
    public static let todosHome = DeepLink.todos(page: nil, todo: nil)

    /// The routes this link lands on. Whole paths rather than single routes: a deep link arrives
    /// knowing nothing about what the app was showing, so it replaces the stack, and a note with
    /// no index underneath it would have nowhere for Back to go.
    public var routes: [Route] {
        switch self {
        case .session(let id, let messageID): return [.session(id: id, messageID: messageID)]
        case .note(let id): return [.notes, .note(id: id)]
        case .notesList: return [.notes]
        case .createSession, .ultrafast: return [.createSession]
        case .quickActions: return [.quickActions]
        case .sessions: return []
        case .notification: return [.notifications]
        case .browser(let name?): return [.browserList, .browser(name: name)]
        case .browser(nil): return [.browserList]
        case .reports(let id?): return [.reports, .report(id: id)]
        case .reports(nil): return [.reports]
        case .alarm: return [.alarm]
        case .weather: return [.weather]
        case .newTodo, .describeTodo: return []
        case .todos(let page?, _): return [.todosPage(page)]
        case .todos(nil, _): return [.todos]
        case .todosCalendarSettings: return [.todos, .todosCalendarSettings]
        case .trainer: return [.trainer]
        case .external: return []
        }
    }

    /// Whether whatever the app is presenting (a sheet, a cover) must be closed before the routes
    /// apply. A presented screen sits on top of the navigation stack, so replacing the path
    /// underneath it leaves it covering the destination.
    ///
    /// The launcher, the alarm and the add sheets ask for it: each is a fresh start from outside
    /// the app (a hardware button; a control or a ringing push) that must not land behind a sheet. `createSession`
    /// is itself a presented sheet, so closing the overlays first would tear down the very screen
    /// the link is opening.
    public var dismissesOverlays: Bool {
        switch self {
        case .quickActions, .sessions, .alarm, .newTodo, .describeTodo, .trainer: return true
        // The todo opens as a sheet of its own, which another one presented would hide.
        case .todos(_, .some): return true
        case .session, .note, .notesList, .createSession, .ultrafast, .notification, .browser, .reports, .weather,
            .todos,
            .todosCalendarSettings, .external:
            return false
        }
    }
}

extension DeepLink {

    /// The app a link leads into that this person does not have, by name; `nil` where they have it.
    public func missingApp(for capabilities: Capabilities) -> String? {
        guard capabilities.isGuest else { return nil }
        return switch self {
        case .note, .notesList: "Notes"
        case .trainer: "The Trainer"
        case .browser: "The browser"
        default: nil
        }
    }

    /// A link to Todos that names no page (`pai://todos`, a todo's number, a nudge's push) opens
    /// on the page Todos was on last, as the Shortcuts actions do; one that names a page keeps it.
    public func resolvingTodosHome(lastPage: TodoPage?) -> DeepLink {
        guard case .todos(nil, let number) = self, let lastPage else { return self }
        return .todos(page: lastPage, todo: number)
    }
}

extension DeepLink {

    /// The APNs payload keys the backend sends alongside the alert.
    ///
    /// Prefixed because the payload is a flat dictionary shared with Apple's own reserved keys,
    /// and an unprefixed `session_id` is exactly the sort of name a future addition collides
    /// with.
    public static let sessionIDKey = "pai_session_id"
    public static let noteIDKey = "pai_note_id"
    /// Present alongside `sessionIDKey` only if a sender ever resolves the jump target itself
    /// before the push goes out — `push.py`'s own notification link never does this today (see
    /// `.notification`'s doc comment), so this key is read defensively rather than relied on.
    public static let messageIDKey = "pai_message_id"
    /// What `mcp_server.notify` and `alerting._send_push` both actually put in `link` — see
    /// `notifications`'s doc comment for why this, not a resolved session/message pair, is what
    /// arrives on the wire.
    public static let notificationIDKey = "pai_notification_id"
    /// An alarm push's own key; the alarm it names is dismissed when the push is tapped.
    public static let alarmIDKey = "pai_alarm_id"
    /// A nudge's push: the number of the todo it is about (the first one when several nudges are
    /// due in the same minute and arrive as one push).
    public static let todoNumberKey = "pai_todo_number"
    /// An https page the push opens instead of a screen of the app (``external(url:notificationID:)``).
    public static let openURLKey = "pai_open_url"
    /// A web path of the backend the push opens (`/apps/todos/settings/calendar`), read like a
    /// notification row's `url` (``from(path:)``).
    public static let pathKey = "pai_path"

    /// Reads a link out of a notification's `userInfo`.
    ///
    /// Takes `[String: String]` rather than the `[AnyHashable: Any]` the system hands over, so
    /// the parsing is a pure function that is tested on Linux for nothing; flattening the
    /// system's dictionary is one line at the call site and is the part that genuinely cannot be
    /// tested.
    ///
    /// Checked in a fixed order for a payload naming more than one: the alarm id first, since an
    /// alarm push exists only to be stopped; then an https page to open, which the backend names
    /// only where it is what the reader came for; then the notification id,
    /// since that is what every push this app currently sends for an agent or alert notification
    /// actually carries; then session, then note — a push about a session that also mentions a
    /// note is still about the session, and silently picking the other one would send the reader
    /// somewhere they did not ask to go.
    public static func from(payload: [String: String]) -> DeepLink? {
        if let id = payload[alarmIDKey], !id.isEmpty { return .alarm(id: id) }
        if let raw = payload[openURLKey], let url = URL(string: raw), url.scheme?.lowercased() == "https",
            url.host?.isEmpty == false
        {
            return .external(url: url, notificationID: payload[notificationIDKey].flatMap { $0.isEmpty ? nil : $0 })
        }
        if let number = payload[todoNumberKey].flatMap(Int.init), number > 0 {
            return .todos(page: nil, todo: number)
        }
        if let path = payload[pathKey], let link = from(path: path) { return link }
        if let id = payload[notificationIDKey], !id.isEmpty { return .notification(id: id) }
        if let id = payload[sessionIDKey], !id.isEmpty {
            let messageID = payload[messageIDKey].flatMap(Int.init)
            return .session(id: id, messageID: messageID)
        }
        if let id = payload[noteIDKey], !id.isEmpty { return .note(id: id) }
        return nil
    }

    /// The custom URL scheme, for a shortcut or a widget that opens the app by URL rather than
    /// through an App Intent.
    ///
    /// `pai://session/<id>`, `pai://note/<id>`, `pai://notes`, `pai://createsession`,
    /// `pai://quickactions`, `pai://sessions`, `pai://alarm`, `pai://weather`, `pai://trainer`, `pai://browser`, `pai://browser/<name>`, `pai://reports` and `pai://reports/<id>`. Rejects
    /// anything else rather than guessing, including a well-formed URL with an unknown host — a
    /// link the app does not understand must not silently open some other screen.
    public static func from(url: URL) -> DeepLink? {
        guard url.scheme?.lowercased() == "pai",
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        // Split the *encoded* path. `URL.path` decodes first, which turns an id's escaped slash
        // back into a separator and splits one segment into two — so an id containing a slash
        // would parse as a malformed link rather than as itself.
        //
        // A URL's host is its authority, so `pai://note/<id>` puts "note" in the host and the id
        // in the first path component; reading the path alone as well covers `pai:///note/<id>`,
        // which is what a caller building the URL from components produces.
        var segments = components.percentEncodedPath.split(separator: "/").map(String.init)
        if let host = components.percentEncodedHost, !host.isEmpty { segments.insert(host, at: 0) }
        guard let kind = segments.first else { return nil }
        switch kind.lowercased() {
        case "session", "note", "notification":
            guard segments.count == 2 else { return nil }
            let id = segments[1].removingPercentEncoding ?? segments[1]
            guard !id.isEmpty else { return nil }
            switch kind.lowercased() {
            case "session": return .session(id: id)
            case "notification": return .notification(id: id)
            default: return .note(id: id)
            }
        case "notes":
            guard segments.count == 1 else { return nil }
            return .notesList
        case "createsession":
            // The second segment is a closed set.
            if segments.count == 2, segments[1] == "ultrafast" { return .ultrafast }
            guard segments.count == 1 else { return nil }
            return .createSession
        case "quickactions":
            guard segments.count == 1 else { return nil }
            return .quickActions
        case "sessions":
            guard segments.count == 1 else { return nil }
            return .sessions
        case "alarm":
            guard segments.count == 1 else { return nil }
            return .alarm(id: nil)
        case "weather":
            guard segments.count == 1 else { return nil }
            return .weather
        case "trainer":
            guard segments.count == 1 else { return nil }
            return .trainer()
        case "newtodo":
            guard segments.count == 1 else { return nil }
            return .newTodo
        case "describetodo":
            guard segments.count == 1 else { return nil }
            return .describeTodo
        case "todos":
            guard segments.count == 1 else { return nil }
            return .todosHome
        case "reports":
            guard segments.count <= 2 else { return nil }
            guard segments.count == 2 else { return .reports(id: nil) }
            let id = segments[1].removingPercentEncoding ?? segments[1]
            return ReportLink.isValidID(id) ? .reports(id: id) : nil
        case "browser":
            guard segments.count <= 2 else { return nil }
            guard segments.count == 2 else { return .browser(name: nil) }
            let name = segments[1].removingPercentEncoding ?? segments[1]
            return BrowserLink.isValidName(name) ? .browser(name: name) : nil
        default:
            return nil
        }
    }

    /// A link tapped inside the app that points at the app's own backend. iOS never hands a
    /// universal link back to the app that opened it, so without this a session or note link in
    /// a transcript or a note leaves for Safari while the same link from another app lands here.
    /// Unlike ``from(webURL:)`` the host is checked: here no entitlement has decided the domain.
    public static func from(inAppURL url: URL, backendHost: String?) -> DeepLink? {
        guard let backendHost, url.host?.lowercased() == backendHost.lowercased() else { return nil }
        return from(webURL: url)
    }

    /// A universal link: a web UI page tapped in another app, which iOS hands over instead of
    /// opening Safari.
    ///
    /// `/session/<id>` (with the web's `?m=<message id>` jump, or `?n=<notification id>` for a
    /// notification whose anchor resolves on read), `/apps/notes` (the list), `/apps/notes/<id>`, including the
    /// note's `/preview` subpaths, `/apps/alarm`, `/apps/weather`, `/apps/trainer`, `/apps/browser[/<name>]` and `/apps/reports[/<id>]`. Anything else is no link: the domain's association file claims
    /// paths this parser does not know, and those open the app where it already is.
    ///
    /// The host is not checked. iOS delivers a browsing activity only for a domain the app's
    /// entitlement names and the server's association file confirms, so the entitlement is the
    /// one place the domain is decided.
    public static func from(webURL url: URL) -> DeepLink? {
        guard url.scheme?.lowercased() == "https",
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        return from(components: components)
    }

    /// A web path as the backend names one (a notification row's `url`: `/apps/todos/t/<number>`,
    /// `/apps/reports/<id>`), read like the same path of a universal link.
    public static func from(path: String) -> DeepLink? {
        guard path.hasPrefix("/"), let components = URLComponents(string: path) else { return nil }
        return from(components: components)
    }

    private static func from(components: URLComponents) -> DeepLink? {
        let segments = components.percentEncodedPath.split(separator: "/").map(String.init)
        let query = components.queryItems ?? []
        func value(_ name: String) -> String? {
            query.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 }
        }
        func id(at index: Int) -> String? {
            let raw = segments[index]
            let id = raw.removingPercentEncoding ?? raw
            return id.isEmpty ? nil : id
        }
        switch segments.first {
        case "session":
            guard segments.count == 2, let sessionID = id(at: 1) else { return nil }
            if let notificationID = value("n") { return .notification(id: notificationID) }
            // Message ids are positive integers; anything else drops the jump, not the session.
            let messageID = value("m").flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
            return .session(id: sessionID, messageID: messageID)
        case "apps":
            if segments.count >= 2, segments[1] == "browser" {
                switch BrowserLink.parse(percentEncodedPath: components.percentEncodedPath) {
                case .list?: return .browser(name: nil)
                case .session(let name)?: return .browser(name: name)
                case nil: return nil
                }
            }
            if segments.count >= 2, segments[1] == "reports" {
                switch ReportLink.parse(percentEncodedPath: components.percentEncodedPath) {
                case .list?: return .reports(id: nil)
                case .report(let id)?: return .reports(id: id)
                case nil: return nil
                }
            }
            if segments.count == 2, segments[1] == "alarm" { return .alarm(id: nil) }
            if segments.count == 2, segments[1] == "weather" { return .weather }
            if segments.count == 2, segments[1] == "trainer" { return .trainer() }
            if segments.count >= 2, segments[1] == "todos" {
                return todos(segments: Array(segments.dropFirst(2)), todo: value("t"))
            }
            if segments.count == 2, segments[1] == "notes" { return .notesList }
            guard segments.count >= 3, segments[1] == "notes", let noteID = id(at: 2) else { return nil }
            guard segments.count == 3 || segments[3] == "preview" else { return nil }
            return .note(id: noteID)
        default:
            return nil
        }
    }

    /// A path under `/apps/todos`, the web's route shapes (`shell/route.ts`): `v/<view id>`,
    /// `l/<list id>`, `t/<number>` (a todo's permanent link), and `?t=<number>` on any of them for
    /// the todo opened over the page, and `settings/calendar` for the Calendar section of Settings.
    /// A page the phone has no screen for (search, changes, the other settings, an unknown one)
    /// opens the home, still with its todo.
    static func todos(segments: [String], todo: String?) -> DeepLink {
        func positive(_ text: String?) -> Int? {
            guard let text, !text.isEmpty, text.allSatisfy(\.isASCII), text.allSatisfy(\.isNumber),
                let value = Int(text), value > 0
            else { return nil }
            return value
        }
        let number = positive(todo)
        let arg = segments.count > 1 ? (segments[1].removingPercentEncoding ?? segments[1]) : ""
        switch segments.first {
        case "v" where !arg.isEmpty: return .todos(page: .view(arg), todo: number)
        case "l" where !arg.isEmpty: return .todos(page: .list(arg), todo: number)
        case "t": return .todos(page: nil, todo: positive(arg) ?? number)
        case "settings" where arg == "calendar": return .todosCalendarSettings
        default: return .todos(page: nil, todo: number)
        }
    }

    /// `alarm`'s id never appears either: a stored URL that dismissed an alarm months later would
    /// dismiss nothing, and an opened Alarm screen is all it is for.
    ///
    /// `session`'s `messageID` never appears here — a URL is what a shortcut or widget persists
    /// and reopens months later, exactly the staleness this type's own doc comment already rules
    /// out for everything else. `messageID` only ever travels fresh, over an APNs payload this
    /// process just received or an in-app push while the notification centre is still on screen.
    public var url: URL? {
        switch self {
        case .session(let id, _): return URL(string: "pai://session/\(Self.escape(id))")
        case .note(let id): return URL(string: "pai://note/\(Self.escape(id))")
        case .notesList: return URL(string: "pai://notes")
        case .createSession: return URL(string: "pai://createsession")
        case .ultrafast: return URL(string: "pai://createsession/ultrafast")
        case .quickActions: return URL(string: "pai://quickactions")
        case .sessions: return URL(string: "pai://sessions")
        case .notification(let id): return URL(string: "pai://notification/\(Self.escape(id))")
        case .browser(let name?): return URL(string: "pai://browser/\(Self.escape(name))")
        case .browser(nil): return URL(string: "pai://browser")
        case .reports(let id?): return URL(string: "pai://reports/\(Self.escape(id))")
        case .reports(nil): return URL(string: "pai://reports")
        case .alarm: return URL(string: "pai://alarm")
        case .weather: return URL(string: "pai://weather")
        case .newTodo: return URL(string: "pai://newtodo")
        case .describeTodo: return URL(string: "pai://describetodo")
        case .todos: return URL(string: "pai://todos")
        // Reached from a notice, never kept as a shortcut.
        case .todosCalendarSettings: return nil
        case .trainer: return URL(string: "pai://trainer")
        // Someone else's page is no place in this app: nothing to keep as a shortcut.
        case .external: return nil
        }
    }

    /// `.urlPathAllowed` permits `/`, which is the one character that must not survive: an id
    /// containing one would split into a third path segment and fail to parse back.
    private static let idAllowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))

    private static func escape(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: Self.idAllowed) ?? id
    }
}

/// Where a deep link waits until the app is in a state that can act on it.
///
/// A process-wide inbox rather than a value passed in, because the things that produce a link —
/// an app-delegate callback, an App Intent, a URL open — all run before or outside anything that
/// holds the app's own state, and none of them is handed a reference to it. Parking is not an
/// optimisation: a notification that launches the app from cold delivers its tap *before* there
/// is a router, a connection or a signed-in user, and a link acted on immediately would be acted
/// on against a sign-in screen and lost.
///
/// Holds one link, not a queue. Two taps before the app is ready means the person tapped twice
/// and wants the second one.
@MainActor
@Observable
public final class DeepLinkInbox {

    public static let shared = DeepLinkInbox()

    public private(set) var pending: DeepLink?
    /// Whether a link has arrived in this run, consumed or not: what the app opened on is then the
    /// link's target, and nothing that offers itself unasked (the welcome guide) stands over it.
    public private(set) var hasReceived = false

    public init() {}

    public func receive(_ link: DeepLink) {
        pending = link
        hasReceived = true
    }

    /// Take the pending link, if there is one, clearing it.
    ///
    /// Clearing on read rather than after the navigation lands is deliberate: a link that stayed
    /// pending would be re-consumed by the next thing that observes the inbox, which is how a
    /// deep link becomes a screen the reader cannot navigate away from.
    public func consume() -> DeepLink? {
        defer { pending = nil }
        return pending
    }
}
