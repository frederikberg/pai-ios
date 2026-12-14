import Foundation

/// Swift port of the notification contract — `pai-cloud/web/src/api/types.ts`'s `PaiNotification`,
/// `NotificationKind`, `NotificationsResponse` and `NotificationSummary` — read against what
/// `backend/src/pai_cloud/api.py`'s `_notification_to_dict` actually serialises, per this repo's
/// own rule that the backend, not `types.ts`, is the ground truth for a shape.
///
/// One log unifying two very different kinds of event: an agent calling
/// `notify`, and an alert transition. `alert` is non-nil only for `kind == .alert`; `sessionId`/
/// `sessionTitle`/`anchor` only ever populate for `kind == .agent`.

/// `"agent"`, `"alert"`, `"reminder"`, `"todo"` or `"report"` on the wire. A kind this build does not
/// know decodes as `agent` (a message that may have no session), so one new kind never fails a whole
/// page.
public enum PaiNotificationKind: String, Codable, Sendable, Equatable, CaseIterable {
    case agent
    case alert
    case reminder
    case todo
    case report

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? .agent
    }

    /// The kinds beyond `agent` and `alert` this build decodes, sent as `accept_kinds` on every
    /// read of the feed: the server serves any other kind as a plain `agent` row, so a client adds
    /// a kind to this list in the same build that decodes it.
    public static let acceptedBeyondDefault = [PaiNotificationKind.reminder, .todo, .report]

    /// The kind id (`NotificationKindInfo.id`, a row's `channel`) a row of this kind rides when the
    /// server names none.
    public var defaultChannel: String {
        switch self {
        case .agent: "sessions"
        case .alert: "alerts"
        case .reminder: "reminders"
        case .todo: "todos"
        case .report: "reports"
        }
    }

    /// The `accept_kinds` query value (a comma list).
    public static var acceptKindsQueryValue: String {
        acceptedBeyondDefault.map(\.rawValue).joined(separator: ",")
    }
}

/// Where in the transcript an agent notification came from, once resolved.
///
/// A bare struct rather than folding `messageId` into `PaiNotification` directly: `nil` here
/// means "not resolvable, for any reason" (never resolved by the anchor window, the session or
/// the message since deleted, or simply not an agent notification) — every one of those reasons
/// collapses to the same client behaviour, opening the session at its normal restored position
/// with no jump and no highlight. There is deliberately no separate pending/resolved/unresolvable
/// state to read here: the backend never exposes one either, for the reason
/// `pai_cloud.notifications`'s module doc explains — a conclusion re-derived beside the fact it
/// describes drifts from it the moment the fact changes.
public struct PaiNotificationAnchor: Codable, Sendable, Equatable {
    public let messageId: Int

    enum CodingKeys: String, CodingKey {
        case messageId = "message_id"
    }

    public init(messageId: Int) {
        self.messageId = messageId
    }
}

/// The alert half of a notification row — present only for `kind == .alert`.
public struct PaiNotificationAlert: Codable, Sendable, Equatable {
    /// `nil` once the alert row itself is gone (cleared and later purged) — the notification
    /// stays as a historical record regardless, per this feature's whole reason for existing.
    public let id: String?
    public let key: String
    public let severity: String
    public let source: String
    /// `"raised"` or `"cleared"`.
    public let transition: String
    /// Derived by the backend from whether the alert row still exists uncleared — never computed
    /// client-side, since "active" is exactly the kind of fact two independent readers can drift
    /// apart on.
    public let active: Bool

    public init(id: String?, key: String, severity: String, source: String, transition: String, active: Bool) {
        self.id = id
        self.key = key
        self.severity = severity
        self.source = source
        self.transition = transition
        self.active = active
    }
}

/// One row in the feed — every alert transition and every agent-raised push, as a persistent log.
public struct PaiNotification: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let kind: PaiNotificationKind
    public let title: String
    public let body: String
    public let createdAt: String
    public let readAt: String?
    /// Present for `kind == .agent` when the session that raised it still exists.
    public let sessionId: String?
    /// The session's title at read time, so a row needs no second fetch to show it.
    public let sessionTitle: String?
    public let anchor: PaiNotificationAnchor?
    public let alert: PaiNotificationAlert?
    /// The scheduled task whose run raised this. `nil` once that task is deleted (the name stays),
    /// and for alerts and ordinary sessions.
    public let taskId: String?
    public let taskName: String?
    /// The run's short name a list leads the title with (`slug · title`), the one the push title
    /// carries. The backend decides it (`nil` where the push adds nothing, and for every alert);
    /// the app never derives it from the task or session name.
    public let runSlug: String?
    /// The reminder that fired (`kind == .reminder`). `reminderId` goes null once the reminder is
    /// deleted; the name stays.
    public let reminderId: String?
    public let reminderName: String?
    /// The one person a row is for inside its feed (a todo nudge); `nil` is everyone the feed is for.
    public let userId: String?
    /// The report a `report` row announces; `nil` once it is deleted.
    public let reportId: String?
    /// The todo a `todo` row nudged about; `nil` once it is deleted.
    public let todoId: String?
    /// The kind id the row's push rides, true even where `kind` is served as `agent` to a client that
    /// cannot decode it. The filter chips match on it.
    public let channel: String?
    /// The path a tap on a `todo` or `report` row opens (`/apps/todos/t/<number>`,
    /// `/apps/reports/<id>`); `nil` for every other row and once the target is deleted.
    public let url: String?

    enum CodingKeys: String, CodingKey {
        case id, kind, title, body, anchor, alert
        case createdAt = "created_at"
        case readAt = "read_at"
        case sessionId = "session_id"
        case sessionTitle = "session_title"
        case taskId = "task_id"
        case taskName = "task_name"
        case runSlug = "run_slug"
        case reminderId = "reminder_id"
        case reminderName = "reminder_name"
        case userId = "user_id"
        case reportId = "report_id"
        case todoId = "todo_id"
        case channel, url
    }

    public init(
        id: String, kind: PaiNotificationKind, title: String, body: String, createdAt: String, readAt: String?,
        sessionId: String?, sessionTitle: String?, anchor: PaiNotificationAnchor?, alert: PaiNotificationAlert?,
        taskId: String?, taskName: String?, runSlug: String? = nil, reminderId: String? = nil,
        reminderName: String? = nil, userId: String? = nil, reportId: String? = nil, todoId: String? = nil,
        channel: String? = nil, url: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.body = body
        self.createdAt = createdAt
        self.readAt = readAt
        self.sessionId = sessionId
        self.sessionTitle = sessionTitle
        self.anchor = anchor
        self.alert = alert
        self.taskId = taskId
        self.taskName = taskName
        self.runSlug = runSlug
        self.reminderId = reminderId
        self.reminderName = reminderName
        self.userId = userId
        self.reportId = reportId
        self.todoId = todoId
        self.channel = channel
        self.url = url
    }

    /// The same row with a different read state or alert — the one place a row is rebuilt from
    /// itself, so a field added to the row cannot be dropped by a copy site.
    func with(readAt: String?, alert: PaiNotificationAlert?) -> PaiNotification {
        PaiNotification(
            id: id, kind: kind, title: title, body: body, createdAt: createdAt, readAt: readAt,
            sessionId: sessionId, sessionTitle: sessionTitle, anchor: anchor, alert: alert, taskId: taskId,
            taskName: taskName, runSlug: runSlug, reminderId: reminderId, reminderName: reminderName,
            userId: userId, reportId: reportId, todoId: todoId, channel: channel, url: url)
    }

    public var isUnread: Bool { readAt == nil }

    /// The kind id the filter chips match: the served `channel`, else the one the row's kind rides.
    public var channelID: String { channel ?? kind.defaultChannel }

    /// The title as a list shows it: led by the run's slug when the backend named one.
    public var listTitle: String {
        guard let runSlug else { return title }
        return "\(runSlug) · \(title)"
    }

    /// The body as a list shows it: an agent's without its `{{D<n>}}` card lines (the open
    /// decisions already lead it), an alert's as it is.
    public var listBody: String {
        kind == .agent ? DecisionMarkers.withoutMarkers(body) : body
    }
}

/// Which of the Sessions notifications the feed keeps by origin: every one, only those a scheduled task's run
/// raised, or only the rest. `queryValue` is the `scheduled` query parameter, absent for `.any`.
public enum NotificationSource: String, CaseIterable, Sendable, Equatable {
    case any
    case scheduled
    case notScheduled

    public var title: String {
        switch self {
        case .any: "All"
        case .scheduled: "Scheduled runs"
        case .notScheduled: "Not scheduled"
        }
    }

    /// `nil` for `.any` — the backend's filter is "absent means all", not a third value to send.
    public var queryValue: String? {
        switch self {
        case .any: nil
        case .scheduled: "only"
        case .notScheduled: "exclude"
        }
    }

    /// The case a `scheduled` query value names; anything else is no filter.
    public init(queryValue: String?) {
        switch queryValue {
        case "only": self = .scheduled
        case "exclude": self = .notScheduled
        default: self = .any
        }
    }
}

/// `GET /api/notifications`.
public struct NotificationsResponse: Codable, Sendable, Equatable {
    public let unread: Int
    /// Unread rows per kind id, zeros included; `unread` is their sum. `nil` from a server that
    /// predates it.
    public let unreadByChannel: UnreadByChannel?
    public let hasMore: Bool
    public let notifications: [PaiNotification]

    enum CodingKeys: String, CodingKey {
        case unread, notifications
        case unreadByChannel = "unread_by_channel"
        case hasMore = "has_more"
    }

    public init(
        unread: Int, hasMore: Bool, notifications: [PaiNotification], unreadByChannel: UnreadByChannel? = nil
    ) {
        self.unread = unread
        self.unreadByChannel = unreadByChannel
        self.hasMore = hasMore
        self.notifications = notifications
    }
}

/// Unread rows per kind id (`NotificationKindInfo.id`).
public typealias UnreadByChannel = [String: Int]

/// What `POST /api/notifications/read` answers in every form: how many rows changed and which, the
/// ids `POST /api/notifications/unread` reverses.
public struct NotificationsReadResult: Codable, Sendable, Equatable {
    public let marked: Int
    /// `nil` from a server that predates it.
    public let ids: [String]?

    public init(marked: Int, ids: [String]? = nil) {
        self.marked = marked
        self.ids = ids
    }
}

/// `GET /api/notifications/summary` — the cheap reconciliation fetch a badge renders from
/// without opening the centre.
public struct NotificationSummary: Codable, Sendable, Equatable {
    public let unread: Int
    public let unreadByChannel: UnreadByChannel?
    public let latestId: String?

    enum CodingKeys: String, CodingKey {
        case unread
        case unreadByChannel = "unread_by_channel"
        case latestId = "latest_id"
    }

    public init(unread: Int, latestId: String?, unreadByChannel: UnreadByChannel? = nil) {
        self.unread = unread
        self.unreadByChannel = unreadByChannel
        self.latestId = latestId
    }
}
