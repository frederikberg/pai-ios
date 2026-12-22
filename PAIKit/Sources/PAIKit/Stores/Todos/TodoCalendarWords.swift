import Foundation

/// The sentences of the Calendar section: wire reasons and refusal codes in words a person reads.
/// A reason this build does not know is shown as the server sent it, never hidden.
public enum TodoCalendarWords {
    public static func held(_ reason: String) -> String {
        switch reason {
        case "repeat": "The event repeats"
        case "guests": "The event has guests"
        case "other_calendar": "The event moved to another calendar"
        case "gone_undecided": "The server would not say whether the event still exists"
        case "flips": "Changed back and forth too often"
        default: reason
        }
    }

    public static func leftAlone(_ reason: String) -> String {
        switch reason {
        case "repeat": "Repeating events"
        case "guests": "Events with guests"
        case "no_title": "Events without a title"
        case "zone": "Events in a time zone that cannot be read"
        case "unreadable": "Events that cannot be read"
        case "existing_at_start": "Already there when you connected"
        case "capture_undone": "Made into todos that you took back"
        case "other_connection": "Belong to another connection"
        case "todo_not_open": "Their todo is done or deleted"
        case "todo_invisible": "Their todo is no longer shown to you"
        case "import_off": "New events are not made into todos"
        default: reason
        }
    }

    public static func hold(_ reason: String) -> String {
        switch reason {
        case "guard": "Stopped by a safety limit"
        case "calendar_taken": "Another connection syncs this calendar"
        case "list_locked": "The list is locked"
        case "principal_changed": "The account behind this sign-in changed"
        default: reason
        }
    }

    public static func broken(_ reason: String) -> String {
        switch reason {
        case "list_gone": "The list is gone"
        case "tag_gone": "The tag is gone"
        case "role": "You can no longer change that list"
        case "calendar_gone": "The calendar is gone"
        case "calendar_too_large": "The calendar holds too many items"
        case "sign_in": "The calendar server refused the sign-in"
        default: reason
        }
    }

    public static func effect(_ kind: String) -> String {
        switch kind {
        case "import": "New todo"
        case "move": "Moved"
        case "rename": "Renamed"
        case "unschedule": "Day taken off"
        case "skip": "Occurrence skipped"
        case "delete": "Deleted"
        case "day_back": "Day given back"
        default: kind
        }
    }

    public static func state(_ state: TodoCalendarLinkState) -> String {
        switch state {
        case .preview: "Not started"
        case .active: "In step"
        case .paused: "Paused"
        case .held: "Stopped"
        case .broken: "Not working"
        case .closing: "Disconnecting"
        case .unrecognized(let raw): raw
        }
    }

    /// "40 s ago", "5 min ago"; "never" for a pass that has not happened.
    public static func ago(_ instant: String?, now: Date = Date()) -> String {
        guard let instant, let date = IsoTimestamp.date(from: instant) else { return "never" }
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        switch seconds {
        case ..<60: return "\(seconds) s ago"
        case ..<3600: return "\(seconds / 60) min ago"
        case ..<86400: return "\(seconds / 3600) h ago"
        default: return "\(seconds / 86400) d ago"
        }
    }

    public static let phoneSyncHelp =
        "Changes reach Todos within about a minute. Your phone shows them when it next syncs its calendars."
}

/// A failed calendar request in a sentence that says what to do. `preview` is the new preview a
/// stale start or resolve answers with.
public struct TodoCalendarProblem: Equatable, Sendable {
    public let code: String?
    public let message: String
    public let preview: TodoCalendarPreview?

    public static func of(_ error: Error) -> TodoCalendarProblem {
        // The server's own refusal is read whatever its status: a 429 here is a limit to tell, not
        // a dropped connection to retry.
        if let api = error as? TodosApiError {
            let refusal = TodosRefusal(body: api.body)
            return TodoCalendarProblem(
                code: refusal.code, message: sentence(code: refusal.code, server: refusal.message),
                preview: api.body.preview)
        }
        switch TodosFailure.of(error) {
        case .signedOut:
            return TodoCalendarProblem(code: nil, message: "You are signed out. Sign in again.", preview: nil)
        case .retry:
            return TodoCalendarProblem(
                code: nil, message: "No connection to the server. Nothing was changed.", preview: nil)
        case .refused(let refusal), .serverError(let refusal):
            return TodoCalendarProblem(code: refusal.code, message: refusal.message, preview: nil)
        }
    }

    static func sentence(code: String?, server: String) -> String {
        switch code {
        case "calendar_address":
            return
                "That address cannot be used. Enter the calendar server's host name (for example cloud.example.com): "
                + "https on the public internet only."
        case "calendar_sign_in":
            return "The server refused the user name or password. Check the user name and use an app password "
                + "made for this."
        case "calendar_unreachable":
            return "The server did not answer. Check the address, or try again in a moment."
        case "calendar_not_caldav":
            return "That address answers, but not as a calendar server (CalDAV). Check the address with your provider."
        case "calendar_taken":
            return "Another connection already syncs todos into this calendar."
        case "calendar_too_large":
            return "That calendar holds more items than the sync takes. Pick another or a new one."
        case "preview_stale":
            return "Things changed while you looked. Read the new preview, then go on."
        case "busy":
            return "A sync is running. Try again in a moment."
        case "too_large":
            return "Too many sign-in attempts. Try again in a few minutes."
        case "not_built":
            return "Calendar sync is not available on this server yet."
        case "role":
            return "You need to be able to change that list."
        default:
            return server
        }
    }
}
