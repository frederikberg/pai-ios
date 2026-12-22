import Foundation

/// The calendar sync's wire, as `/api/todos/calendar` answers it (pai-cloud `docs/api/todos.openapi.json`,
/// generated from `todos/caldav/wire.py`). Ids, dates and instants stay strings, like the rest of the
/// Todos wire. Reasons (why a pair is held, why an event is left alone, why a link is held or broken)
/// stay strings: a screen words the ones it knows (`TodoCalendarWords`) and shows an unknown one as
/// the server sent it.

// MARK: - Closed sets

public enum TodoCalendarAccountState: TodosWireEnum {
    case ok, signInRefused, unreachable, refused
    case unrecognized(String)

    public static let knownValues: [String: TodoCalendarAccountState] = [
        "ok": .ok, "sign_in_refused": .signInRefused, "unreachable": .unreachable, "refused": .refused,
    ]

    public var rawValue: String {
        switch self {
        case .ok: "ok"
        case .signInRefused: "sign_in_refused"
        case .unreachable: "unreachable"
        case .refused: "refused"
        case .unrecognized(let raw): raw
        }
    }
}

public enum TodoCalendarLinkState: TodosWireEnum {
    case preview, active, paused, held, broken, closing
    case unrecognized(String)

    public static let knownValues: [String: TodoCalendarLinkState] = [
        "preview": .preview, "active": .active, "paused": .paused, "held": .held, "broken": .broken,
        "closing": .closing,
    ]

    public var rawValue: String {
        switch self {
        case .preview: "preview"
        case .active: "active"
        case .paused: "paused"
        case .held: "held"
        case .broken: "broken"
        case .closing: "closing"
        case .unrecognized(let raw): raw
        }
    }
}

/// What deleting an event in the calendar does to its todo.
public enum TodoCalendarOnDeleted: TodosWireEnum, Hashable {
    case unschedule, delete
    case unrecognized(String)

    public static let knownValues: [String: TodoCalendarOnDeleted] = ["unschedule": .unschedule, "delete": .delete]

    public var rawValue: String {
        switch self {
        case .unschedule: "unschedule"
        case .delete: "delete"
        case .unrecognized(let raw): raw
        }
    }
}

public enum TodoCalendarSyncStatus: TodosWireEnum {
    case ran, busy, failed
    case unrecognized(String)

    public static let knownValues: [String: TodoCalendarSyncStatus] = ["ran": .ran, "busy": .busy, "failed": .failed]

    public var rawValue: String {
        switch self {
        case .ran: "ran"
        case .busy: "busy"
        case .failed: "failed"
        case .unrecognized(let raw): raw
        }
    }
}

// MARK: - Accounts and calendars

public struct TodoCalendarAccount: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let serverUrl: String
    public let username: String
    public let state: TodoCalendarAccountState
    public let lastError: String?
    /// Every host the password is sent to, the entered one first.
    public let hosts: [String]
    public let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, label, username, state, hosts
        case serverUrl = "server_url"
        case lastError = "last_error"
        case createdAt = "created_at"
    }
}

/// One calendar of an account, as step 2 lists it.
public struct TodoCalendarChoice: Codable, Equatable, Sendable, Identifiable {
    public let url: String
    public let name: String
    public let color: String?
    /// Nil when it could not be counted.
    public let items: Int?
    /// How many people it is shared with; they see every title in it.
    public let sharedWith: Int
    public let writable: Bool
    public let holdsEvents: Bool
    /// A link of this person already syncs it.
    public let linked: Bool
    public let tooLarge: Bool
    /// Events of the person's own todos that an earlier connection left in it: connecting it again
    /// pairs them with their todos. A floor, and 0 from a server that does not say.
    public let todoEvents: Int

    public var id: String { url }

    enum CodingKeys: String, CodingKey {
        case url, name, color, items, writable, linked
        case sharedWith = "shared_with"
        case holdsEvents = "holds_events"
        case tooLarge = "too_large"
        case todoEvents = "todo_events"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        url = try values.decode(String.self, forKey: .url)
        name = try values.decode(String.self, forKey: .name)
        color = try values.decodeIfPresent(String.self, forKey: .color)
        items = try values.decodeIfPresent(Int.self, forKey: .items)
        sharedWith = try values.decode(Int.self, forKey: .sharedWith)
        writable = try values.decode(Bool.self, forKey: .writable)
        holdsEvents = try values.decode(Bool.self, forKey: .holdsEvents)
        linked = try values.decode(Bool.self, forKey: .linked)
        tooLarge = try values.decode(Bool.self, forKey: .tooLarge)
        todoEvents = try values.decodeIfPresent(Int.self, forKey: .todoEvents) ?? 0
    }
}

public struct TodoCalendarsAnswer: Codable, Equatable, Sendable {
    public let calendars: [TodoCalendarChoice]
}

// MARK: - Links

public struct TodoCalendarOptions: Codable, Equatable, Sendable {
    /// Done todos stay in the calendar as a tick before their title.
    public var keepDone: Bool
    public var onDeleted: TodoCalendarOnDeleted
    /// A new event in the calendar becomes a todo.
    public var importNew: Bool

    public init(keepDone: Bool = true, onDeleted: TodoCalendarOnDeleted = .unschedule, importNew: Bool = true) {
        self.keepDone = keepDone
        self.onDeleted = onDeleted
        self.importNew = importNew
    }

    enum CodingKeys: String, CodingKey {
        case keepDone = "keep_done"
        case onDeleted = "on_deleted"
        case importNew = "import_new"
    }
}

/// A pair the sync leaves alone until what holds it is gone.
public struct TodoCalendarHeldPair: Codable, Equatable, Sendable, Identifiable {
    public let uid: String
    public let todoId: String?
    public let todoNumber: Int?
    public let title: String
    public let reason: String
    /// What lifts it, in one sentence.
    public let lift: String
    public let since: String

    public var id: String { uid }

    enum CodingKeys: String, CodingKey {
        case uid, title, reason, lift, since
        case todoId = "todo_id"
        case todoNumber = "todo_number"
    }
}

public struct TodoCalendarLeftAloneItem: Codable, Equatable, Sendable, Identifiable {
    public let uid: String
    public let title: String
    public let day: String?
    /// "Make a todo" works on it. False for an event the sync never reads (guests, a repeat, no
    /// title, an unreadable time zone, another connection's) and for one whose todo exists.
    public let importable: Bool

    public var id: String { uid }
}

/// Events the sync leaves alone for one reason; `items` holds the first ones.
public struct TodoCalendarLeftAloneGroup: Codable, Equatable, Sendable, Identifiable {
    public let reason: String
    public let count: Int
    public let items: [TodoCalendarLeftAloneItem]

    public var id: String { reason }
}

public struct TodoCalendarCounts: Codable, Equatable, Sendable {
    public let synced: Int
    public let held: Int
    public let leftAlone: Int
    public let frozen: Int
    /// Writes the calendar still has to take.
    public let waiting: Int

    enum CodingKeys: String, CodingKey {
        case synced, held, frozen, waiting
        case leftAlone = "left_alone"
    }
}

/// Why a link stopped and, for a guard, the pass it stopped.
public struct TodoCalendarHold: Codable, Equatable, Sendable {
    public let reason: String
    public let message: String
    public let since: String
    public let preview: TodoCalendarPreview?
}

public struct TodoCalendarLink: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let accountId: String
    public let calendarUrl: String
    public let calendarName: String
    public let listId: String
    public let tag: String?
    public let options: TodoCalendarOptions
    public let state: TodoCalendarLinkState
    public let hold: TodoCalendarHold?
    /// Why a `broken` link runs no pass.
    public let broken: String?
    public let counts: TodoCalendarCounts
    public let heldPairs: [TodoCalendarHeldPair]
    public let leftAlone: [TodoCalendarLeftAloneGroup]
    /// Events a disconnect with "remove" still has to delete.
    public let closingLeft: Int?
    public let sessionId: String
    public let lastPassAt: String?
    public let lastOkAt: String?
    public let lastError: String?
    /// Since when no pass has finished, or only failed ones: the sync is not syncing, though no
    /// guard stopped it. Absent while it works.
    public let stalledSince: String?
    public let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, tag, options, state, hold, broken, counts
        case stalledSince = "stalled_since"
        case accountId = "account_id"
        case calendarUrl = "calendar_url"
        case calendarName = "calendar_name"
        case listId = "list_id"
        case heldPairs = "held_pairs"
        case leftAlone = "left_alone"
        case closingLeft = "closing_left"
        case sessionId = "session_id"
        case lastPassAt = "last_pass_at"
        case lastOkAt = "last_ok_at"
        case lastError = "last_error"
        case createdAt = "created_at"
    }
}

public struct TodoCalendarLimits: Codable, Equatable, Sendable {
    public let accounts: Int
    public let links: Int
    public let calendarItems: Int

    enum CodingKeys: String, CodingKey {
        case accounts, links
        case calendarItems = "calendar_items"
    }
}

/// `GET /calendar`: everything the Calendar section draws.
public struct TodoCalendarAnswer: Codable, Equatable, Sendable {
    public let accounts: [TodoCalendarAccount]
    public let links: [TodoCalendarLink]
    public let limits: TodoCalendarLimits
    /// Hosts the instance's owner allowed, offered in step 1.
    public let suggestedHosts: [String]
    /// The person's zone: times are read and written in it.
    public let timezone: String

    enum CodingKeys: String, CodingKey {
        case accounts, links, limits, timezone
        case suggestedHosts = "suggested_hosts"
    }
}

// MARK: - Preview

/// One thing a pass would do to a todo. `kind` is one of import, move, rename, unschedule, skip,
/// delete, day_back.
public struct TodoCalendarEffect: Codable, Equatable, Sendable, Identifiable {
    public let kind: String
    public let todoId: String
    /// Nil for a todo the pass would create.
    public let todoNumber: Int?
    public let title: String
    public let text: String

    public var id: String { kind + todoId + text }

    enum CodingKeys: String, CodingKey {
        case kind, title, text
        case todoId = "todo_id"
        case todoNumber = "todo_number"
    }
}

/// Events of another connection's todos found in the calendar.
public struct TodoCalendarOtherConnection: Codable, Equatable, Sendable {
    public let count: Int
    public let newest: String?
}

/// What a pass would do; nothing written. Its `id` stands for its effects on todos.
public struct TodoCalendarPreview: Codable, Equatable, Sendable {
    public let id: String
    public let linkId: String
    public let creates: Int
    public let updates: Int
    public let removes: Int
    /// Events already there that belong to a todo; Todos' values win.
    public let paired: Int
    public let effects: [TodoCalendarEffect]
    public let effectsTotal: Int
    /// Events already there that would become todos with "from today on".
    public let importable: Int
    public let leftAlone: [TodoCalendarLeftAloneGroup]
    public let otherConnection: TodoCalendarOtherConnection?
    public let timezone: String
    public let zoneWarning: String?
    public let sharedWith: Int
    /// Over a guard's limit: what start or resolve would stop on.
    public let guardText: String?

    enum CodingKeys: String, CodingKey {
        case id, creates, updates, removes, paired, effects, importable, timezone
        case linkId = "link_id"
        case effectsTotal = "effects_total"
        case leftAlone = "left_alone"
        case otherConnection = "other_connection"
        case zoneWarning = "zone_warning"
        case sharedWith = "shared_with"
        case guardText = "guard"
    }
}

public struct TodoCalendarSyncAnswer: Codable, Equatable, Sendable {
    public let status: TodoCalendarSyncStatus
    public let link: TodoCalendarLink
}

// MARK: - Activity, undo, disconnect

public struct TodoCalendarActivityLine: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let at: String
    public let kind: String
    public let todoNumber: Int?
    public let text: String
    /// The change Undo on this line takes back; nil for a calendar-only line.
    public let changeId: String?
    /// The log's seq before that change: "Undo since" this line starts here.
    public let seqBefore: Int?
    /// That change was taken back, by this line's Undo or by "Undo since".
    public let undone: Bool

    enum CodingKeys: String, CodingKey {
        case id, at, kind, text, undone
        case todoNumber = "todo_number"
        case changeId = "change_id"
        case seqBefore = "seq_before"
    }
}

public struct TodoCalendarActivityAnswer: Codable, Equatable, Sendable {
    public let lines: [TodoCalendarActivityLine]
}

public struct TodoCalendarUndoAnswer: Codable, Equatable, Sendable {
    public let changes: Int
    public let todos: Int
    /// Todos the calendar created that the undo removes.
    public let removesTodos: Int
    /// Nil for a dry run.
    public let result: TodosApplyResult?

    enum CodingKeys: String, CodingKey {
        case changes, todos, result
        case removesTodos = "removes_todos"
    }
}

public struct TodoCalendarDisconnectAnswer: Codable, Equatable, Sendable {
    public let removed: Bool
    /// The events this link made, which "remove" deletes.
    public let events: Int
    public let link: TodoCalendarLink?
}

// MARK: - Requests

/// `POST /calendar/accounts`. The password is written to the request and nowhere else: it has no
/// description of its own, so a log line or an error that prints the request cannot show it.
public struct TodoCalendarAccountRequest: Encodable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let url: String
    public let username: String
    private let password: String
    public let label: String?

    public init(url: String, username: String, password: String, label: String? = nil) {
        self.url = url
        self.username = username
        self.password = password
        self.label = label
    }

    public var description: String { "TodoCalendarAccountRequest(\(url), \(username))" }
    public var debugDescription: String { description }

    enum CodingKeys: String, CodingKey { case url, username, password, label }
}

/// `PATCH /calendar/accounts/{id}`: a new password.
public struct TodoCalendarPasswordRequest: Encodable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    private let password: String

    public init(password: String) { self.password = password }

    public var description: String { "TodoCalendarPasswordRequest" }
    public var debugDescription: String { description }
}

public struct TodoCalendarCreateRequest: Encodable, Sendable {
    public let name: String
}

public struct TodoCalendarLinkRequest: Encodable, Sendable {
    public let accountId: String
    public let calendarUrl: String
    public let list: String
    public let tag: String?
    public let options: TodoCalendarOptions

    public init(accountId: String, calendarUrl: String, list: String, tag: String?, options: TodoCalendarOptions) {
        self.accountId = accountId
        self.calendarUrl = calendarUrl
        self.list = list
        self.tag = tag
        self.options = options
    }

    enum CodingKeys: String, CodingKey {
        case list, tag, options
        case accountId = "account_id"
        case calendarUrl = "calendar_url"
    }
}

/// `PATCH /calendar/links/{id}`: options, or pause and resume; what is left out stays as it is.
public struct TodoCalendarLinkPatch: Encodable, Sendable {
    public let paused: Bool?
    public let options: TodoCalendarOptions?

    public init(paused: Bool? = nil, options: TodoCalendarOptions? = nil) {
        self.paused = paused
        self.options = options
    }
}

/// `POST /calendar/links/{id}/preview`'s optional body: the held or released pairs a resolve would
/// lift, so the preview's id is the one that resolve accepts.
public struct TodoCalendarPreviewRequest: Encodable, Sendable {
    public let pairs: [String]
}

/// What to do with events already in the calendar when a link starts.
public enum TodoCalendarExisting: String, Codable, Sendable {
    case leave
    case fromToday = "from_today"
}

public struct TodoCalendarStartRequest: Encodable, Sendable {
    public let previewId: String
    public let existing: TodoCalendarExisting
    public let besideOther: Bool

    enum CodingKeys: String, CodingKey {
        case existing
        case previewId = "preview_id"
        case besideOther = "beside_other"
    }
}

public enum TodoCalendarResolveAction: String, Encodable, Sendable {
    case apply
    case keepTodos = "keep_todos"
}

public struct TodoCalendarResolveRequest: Encodable, Sendable {
    public let previewId: String
    public let action: TodoCalendarResolveAction
    public let pairs: [String]?

    enum CodingKeys: String, CodingKey {
        case action, pairs
        case previewId = "preview_id"
    }
}

public struct TodoCalendarUndoRequest: Encodable, Sendable {
    public let sinceSeq: Int
    public let dryRun: Bool
    public let changeId: String?

    enum CodingKeys: String, CodingKey {
        case sinceSeq = "since_seq"
        case dryRun = "dry_run"
        case changeId = "change_id"
    }
}
