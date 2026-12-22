import Foundation

/// The sentences of the Calendar section: wire reasons and refusal codes in words a person reads.
/// A reason this build does not know is shown as the server sent it, never hidden.
public enum TodoCalendarWords {
    /// Who an account is: the user name and the server it signs in to, so two accounts on one host
    /// read apart.
    public static func accountName(_ account: TodoCalendarAccount) -> String {
        "\(account.username) at \(account.hosts.first ?? account.serverUrl)"
    }

    /// A calendar's name as a heading says it, so one named like the app or the list ("Todos",
    /// "Personal") still reads as a calendar.
    public static func calendarTitle(_ name: String) -> String { "Calendar “\(name)”" }

    /// A calendar's name inside a sentence.
    public static func calendarNamed(_ name: String) -> String { "the calendar “\(name)”" }

    /// The title of the question asked before a calendar is disconnected.
    public static func disconnectTitle(calendarName: String?) -> String {
        guard let calendarName else { return "Disconnect this calendar?" }
        return "Disconnect \(calendarNamed(calendarName))?"
    }

    /// Step 2's line under a calendar that still holds events of the person's todos from an earlier
    /// connection: connecting it again pairs them instead of adding every todo a second time.
    public static func earlierWords(_ events: Int) -> String {
        "Holds \(events) \(events == 1 ? "event" : "events") of your todos from an earlier connection. Connecting it again pairs them with their todos, so none appears twice."
    }

    /// Step 2's warning about a calendar that holds more than the events of the person's own
    /// todos; nil when it holds nothing else.
    public static func alreadyHolds(_ calendar: TodoCalendarChoice) -> (title: String, body: String)? {
        guard let items = calendar.items, items > calendar.todoEvents else { return nil }
        let title = "The calendar “\(calendar.name)” already holds \(items) \(items == 1 ? "item" : "items")"
        let rest =
            calendar.todoEvents > 0
            ? "Events of your todos are paired with their todos again; the other events are left alone unless you choose otherwise."
            : "Its events are left alone unless you choose otherwise."
        return (title, "Nothing is changed until you have read the preview. \(rest)")
    }

    /// The name a new calendar gets: "Todos", or "Todos 2" and on when the account has one by that
    /// name already.
    public static func newCalendarName(taken: [String]) -> String {
        let names = Set(taken.map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        var name = "Todos"
        var number = 2
        while names.contains(name.lowercased()) {
            name = "Todos \(number)"
            number += 1
        }
        return name
    }

    public static func held(_ reason: String) -> String {
        switch reason {
        case "repeat": "The event repeats in the calendar."
        case "guests": "The event has guests or an organiser."
        case "other_calendar": "The event was found in another calendar of yours."
        case "gone_undecided": "The server could not confirm whether the event is gone."
        case "flips": "Both sides kept overwriting each other."
        default: reason
        }
    }

    public static func leftAlone(_ reason: String) -> String {
        switch reason {
        case "repeat": "Repeating events"
        case "guests": "Events with guests"
        case "no_title": "Events without a title"
        case "zone": "Events in an unreadable time zone"
        case "unreadable": "Unreadable events"
        case "existing_at_start": "In the calendar before syncing started"
        case "capture_undone": "Events whose todo you took back"
        case "other_connection": "Belonging to another connection"
        case "todo_not_open": "Events of todos that are done or deleted"
        case "todo_invisible": "Events of todos you can no longer see"
        case "import_off": "New events (not turned into todos)"
        default: reason
        }
    }

    /// Why a group of events is left alone, in one sentence.
    public static func leftAloneWhy(_ reason: String) -> String? {
        switch reason {
        case "repeat": "Events that repeat are never changed or turned into todos."
        case "guests": "Events with guests or an organiser are never changed or turned into todos."
        case "no_title": "There is nothing to name a todo after."
        case "zone": "The time cannot be read safely, so the event stays as it is."
        case "unreadable": "The sync could not make sense of these events."
        case "existing_at_start":
            "These events were there before the sync started, so they were not made into todos. Make a todo from one if you want it."
        case "capture_undone":
            "You undid the todo made from these events. They stay in the calendar and are not turned into todos again by themselves; make a todo from one if the Undo was a mistake."
        case "other_connection": "Another connection of todos writes these; they are not touched."
        case "todo_not_open": "Their todo is closed, so the event stays as it is."
        case "todo_invisible": "The todo left your view, so the event stays as it is."
        case "import_off":
            "This connection does not turn new events into todos. Make a todo from one if you want it."
        default: nil
        }
    }

    public static func hold(_ reason: String) -> String {
        switch reason {
        case "guard": "Stopped by a safety limit"
        case "calendar_taken": "Stopped: another connection syncs this calendar"
        case "list_locked": "Stopped: the list is locked"
        case "principal_changed": "Stopped: the account behind this sign-in changed"
        default: reason
        }
    }

    /// What a stopped link needs from the person, by why it stopped.
    public static func holdNext(_ reason: String) -> String? {
        switch reason {
        case "guard":
            "The sync stopped before writing anything because the change below is unusually large. Nothing was written on either side."
        case "calendar_taken":
            "Another connection now writes todo events into this calendar. Nothing is written until you decide. Applying or keeping starts beside it and turns off making todos from new events."
        case "list_locked":
            "The list is locked. The sync continues by itself when the list is unlocked (Settings, Lists)."
        case "principal_changed":
            "After the new password the account turned out to be another one than before. Nothing is written. It continues by itself once a password of the original account is saved."
        default: nil
        }
    }

    /// Apply or keep: both are the person's to choose only where the server can run them.
    public static func canResolve(holdReason: String) -> Bool {
        holdReason == "guard" || holdReason == "calendar_taken"
    }

    /// What "Apply it" does to the person's todos, in the words of its effect and with the count
    /// where the button is.
    public static func applyLabel(_ preview: TodoCalendarPreview?) -> String {
        guard let preview, preview.effectsTotal > 0 else { return "Apply the stopped changes" }
        let kinds = Set(preview.effects.map(\.kind))
        let total = preview.effectsTotal
        let todos = "\(total) \(total == 1 ? "todo" : "todos")"
        let whole = preview.effects.count == total
        if kinds == ["unschedule"], whole { return "Remove the day from \(todos)" }
        if kinds == ["delete"], whole { return "Delete \(todos)" }
        return "Change \(todos) as the calendar says"
    }

    /// Said at the start button once the preview it would start is not the one the person read.
    public static func staleAtStart(_ stale: TodoCalendarStore.Stale) -> String {
        switch stale {
        case .moved: "The preview changed. Read it above, then start."
        case .chosen: "Read the list above, then start."
        }
    }

    /// The alert on a link whose sync has stopped without a guard.
    public static let stalledTitle = "This calendar has stopped syncing"

    /// The state word of a running link that has stalled, in place of "Up to date".
    public static let stalledWord = "Not syncing"

    /// What happened and what to do, by whether the last try failed (`lastError`) or none ran.
    public static func stalledNext(lastError: String?) -> String {
        if let lastError, !lastError.isEmpty {
            return
                "Every try since then failed; the last one said: \(lastError) The sync tries again every hour by itself, and nothing is lost meanwhile. Check that your calendar server is up, then press Sync now."
        }
        return
            "No sync has finished for hours, and none failed: the sync itself is not running. Nothing is lost. Press Sync now; if it stays like this, PAI’s server needs a look."
    }

    /// What the apply button asks before it runs: the count it names, and whether it deletes.
    public struct ApplyQuestion: Equatable, Sendable {
        public let title: String
        public let message: String
        /// Some todo is deleted by it.
        public let deletes: Bool
    }

    /// The question asked before "apply the stopped changes" changes the person's todos.
    public static func applyQuestion(_ preview: TodoCalendarPreview?) -> ApplyQuestion {
        let label = applyLabel(preview)
        guard let preview, preview.effectsTotal > 0 else {
            return ApplyQuestion(
                title: "Apply the stopped changes?", message: "Your todos change as the calendar says.",
                deletes: false)
        }
        // The server lists the first changes only: a deletion in the part not listed counts too.
        let listed = preview.effects.filter { $0.kind == "delete" }.count
        let cutShort = preview.effects.count < preview.effectsTotal
        let message: String
        if listed == preview.effectsTotal {
            message = preview.effectsTotal == 1 ? "This todo is deleted." : "These todos are deleted."
        } else if listed > 0 {
            let some = listed == 1 ? "1 of them is deleted" : "\(listed) of them are deleted"
            message =
                cutShort ? "At least \(some), and more may be." : "\(some); the others change as the calendar says."
        } else if cutShort {
            message = "Some of them may be deleted; the others change as the calendar says."
        } else {
            message = "Your todos change as the calendar says."
        }
        return ApplyQuestion(title: "\(label)?", message: message, deletes: listed > 0 || cutShort)
    }

    public static func broken(_ reason: String) -> String {
        switch reason {
        case "list_gone": "The list this calendar syncs was archived or deleted."
        case "tag_gone": "The tag this calendar syncs no longer exists."
        case "role": "You can no longer change the list this calendar syncs."
        case "calendar_gone": "The calendar is gone at the server, or it was recreated."
        case "calendar_too_large": "The calendar grew past what the sync takes."
        default: reason
        }
    }

    public static func brokenNext(_ reason: String) -> String? {
        switch reason {
        case "list_gone": "Disconnect and connect again with another list."
        case "tag_gone": "Bring the tag back and the sync continues by itself, or disconnect and connect again."
        case "role": "The sync continues by itself once you may change the list again."
        case "calendar_gone": "Disconnect and connect again with the calendar as it is now."
        case "calendar_too_large": "Disconnect and pick a smaller calendar."
        default: nil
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
        case .active: "Up to date"
        case .paused: "Paused"
        case .held: "Stopped"
        case .broken: "Not working"
        case .closing: "Disconnecting"
        case .unrecognized(let raw): raw
        }
    }

    /// "just now", "40 s ago", "5 min ago"; "not yet" for a pass that has not happened.
    public static func ago(_ instant: String?, now: Date = Date()) -> String {
        guard let instant, let date = IsoTimestamp.date(from: instant) else { return "not yet" }
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        switch seconds {
        case ..<5: return "just now"
        case ..<60: return "\(seconds) s ago"
        case ..<3600: return "\(seconds / 60) min ago"
        case ..<86400: return "\(seconds / 3600) h ago"
        default: return "\(seconds / 86400) d ago"
        }
    }

    /// The line under a running link: when it last looked, and what it still has to write.
    public static func checked(_ link: TodoCalendarLink, now: Date = Date()) -> String {
        if link.stalledSince != nil { return "\(stalledWord). Last successful check \(ago(link.lastOkAt, now: now))" }
        if link.lastError != nil { return "Last successful check \(ago(link.lastOkAt, now: now))" }
        let waiting = link.counts.waiting
        let lead =
            waiting > 0 ? "\(waiting) \(waiting == 1 ? "change" : "changes") waiting for the calendar" : "Up to date"
        return "\(lead), checked \(ago(link.lastOkAt, now: now))"
    }

    /// What a pass would do to the calendar, one sentence per kind that happens. In a stopped link's
    /// banner (`held`) the line about todos that will appear is left out: the pass is not starting.
    public static func previewLines(_ preview: TodoCalendarPreview, held: Bool) -> [String] {
        func count(_ number: Int, _ one: String, _ many: String) -> String { "\(number) \(number == 1 ? one : many)" }
        var lines: [String] = []
        if preview.creates > 0 {
            lines.append("\(count(preview.creates, "todo", "todos")) will appear in the calendar.")
        } else if !held {
            lines.append("No todo will appear in the calendar yet: none has a day.")
        }
        let imports = preview.effects.filter { $0.kind == "import" }.count
        if imports > 0 {
            lines.append("\(count(imports, "todo", "todos")) will be made from events already in the calendar.")
        }
        if preview.updates > 0 {
            lines.append("\(count(preview.updates, "event", "events")) will be updated to match their todo.")
        }
        if preview.removes > 0 {
            lines.append(
                "\(count(preview.removes, "event", "events")) will be removed, because their todo left this connection."
            )
        }
        if preview.paired > 0 {
            lines.append(
                "\(count(preview.paired, "event", "events")) already in the calendar belong to a todo of yours. They are paired with it, and where they differ Todos’ values win."
            )
        }
        return lines
    }

    /// The guard's own words as a sentence.
    public static func guardLine(_ text: String) -> String {
        let bare = text.trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespacesAndNewlines))
        return "\(bare)."
    }

    /// A left-alone event's day in words: "Thu 17 Dec", with the year when it is not this one.
    /// The wire gives `yyyy-MM-dd`; anything else is shown as sent.
    public static func dayWords(_ day: String, now: Date = Date()) -> String {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return day }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? calendar.timeZone
        guard let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else {
            return day
        }
        let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let weekday = weekdays[calendar.component(.weekday, from: date) - 1]
        let year = calendar.component(.year, from: now) == parts[0] ? "" : " \(parts[0])"
        return "\(weekday) \(parts[2]) \(months[parts[1] - 1])\(year)"
    }

    /// What "Undo since…" is about to take back, counted before it does.
    public static func undoMessage(changes: Int, todos: Int, removesTodos: Int) -> String {
        let changeWord = changes == 1 ? "change" : "changes"
        let todoWord = todos == 1 ? "todo" : "todos"
        let head = "This takes back \(changes) \(changeWord) to \(todos) \(todoWord)."
        guard removesTodos > 0 else { return "\(head) No todo is removed." }
        return "\(head) \(removesTodos) \(removesTodos == 1 ? "todo" : "todos") the calendar created will be removed."
    }

    public static let phoneSyncHelp =
        "Changes reach Todos within about a minute. Your phone shows them when it next syncs its calendars."
}

/// A tag typed in step 3: the server matches it without a leading # or @ and in any case, and
/// stores the list's own spelling.
public enum TodoCalendarTag {
    public static func key(_ text: String) -> String {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = trimmed.first, first == "#" || first == "@" {
            trimmed = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        return trimmed.lowercased()
    }

    /// The list's spelling of the typed tag; nil when it names none of them.
    public static func match(_ text: String, in names: [String]) -> String? {
        let wanted = key(text)
        guard !wanted.isEmpty else { return nil }
        return names.first { $0.lowercased() == wanted }
    }

    /// Typed text that names no tag of the list.
    public static func isUnknown(_ text: String, in names: [String]) -> Bool {
        !key(text).isEmpty && match(text, in: names) == nil
    }

    /// What the tag field says about text that names no tag: tags to tap while some still fit, else
    /// the way out.
    public static func unknownNote(_ typed: String, suggestions: [String]) -> String {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if suggestions.isEmpty {
            return "This list has no tag “\(name)”. Empty the field to take every todo of the list that has a day."
        }
        return "“\(name)” is not a tag of this list yet. Tap one below, or keep typing."
    }

    /// The list's tags that contain what is typed, other than the one already typed.
    public static func suggestions(for text: String, in names: [String], limit: Int = 8) -> [String] {
        let wanted = key(text)
        let fitting = names.filter { wanted.isEmpty || ($0.lowercased().contains(wanted) && $0.lowercased() != wanted) }
        return Array(fitting.prefix(limit))
    }
}

/// A failed calendar request in a sentence that says what to do. `preview` is the new preview a
/// stale start or resolve answers with.
public struct TodoCalendarProblem: Equatable, Sendable {
    public let code: String?
    public let message: String
    public let preview: TodoCalendarPreview?

    /// The server refused the password that was typed or stored.
    public var isRefusedSignIn: Bool { code == "calendar_sign_in" }

    public static func of(_ error: Error) -> TodoCalendarProblem {
        // The server's own refusal is read whatever its status: a 429 here is a limit to tell, not
        // a dropped connection to retry.
        if let api = error as? TodosApiError {
            let refusal = TodosRefusal(body: api.body)
            return TodoCalendarProblem(
                code: refusal.code,
                message: sentence(code: refusal.code, field: api.body.field, server: refusal.message),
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

    /// A stopped link's buttons named a pass that moved; the list now shown is the new one.
    public static let heldStale = "The stopped changes moved while you were reading. Read the list again, then choose."

    /// A refused password in a form that has no user name field.
    public static let passwordRefused =
        "The server refused that password. Use an app password if the account has two-step sign-in."

    public static func sentence(code: String?, field: String? = nil, server: String) -> String {
        switch (code, field) {
        case ("bad_request", "tag"?):
            return "This list has no such tag. Pick one of its tags, or empty the field."
        case ("bad_request", "pairs"?):
            return "That event cannot become a todo."
        default: break
        }
        switch code {
        case "calendar_address":
            return
                "That address cannot be used. Enter the calendar server's host name (for example cloud.example.com): "
                + "https on the public internet only."
        case "calendar_sign_in":
            return "The server refused that user name or password. Check the user name, and use an app password "
                + "if the account has two-step sign-in."
        case "calendar_unreachable":
            return "The server did not answer. Check the address, then try again in a moment."
        case "calendar_not_caldav":
            return "That address answers, but not as a calendar server (CalDAV). Check the address with your provider."
        case "calendar_taken":
            return "Another connection already syncs todos into this calendar."
        case "calendar_too_large":
            return "That calendar holds more items than the sync takes. Pick another or a new one."
        case "preview_stale":
            return "The calendar or your todos changed since you looked. Read the new preview and start again."
        case "busy":
            return "A sync is running. Try again in a moment."
        case "too_large":
            return "Too many sign-in attempts. Try again in a few minutes."
        case "not_built":
            return "Calendar sync is not available on this server yet."
        case "role":
            return "You need to be able to change that list."
        case "conflict":
            return "That account is connected already. Choose it from the accounts above."
        case "not_found":
            return "That list or tag does not exist in your todos, or is not shared with you. Nothing was changed."
        default:
            return server
        }
    }
}
