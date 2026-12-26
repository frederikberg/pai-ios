import Foundation

// Mirrors `Decision` and friends in pai-cloud's web/src/api/types.ts (`DecisionWire` in wire.py).

/// Where a decision stands. An unknown value decodes, so a build older than the backend survives
/// a state added later (it is just not open).
public enum DecisionState: Sendable, Hashable {
    case open, answered, withdrawn
    /// The reader dismissed it, or made a todo of it (``OpenItemState`` says the same of an item).
    case dismissed, todo
    /// Taken over by another session, which asks it again under its own number
    /// (``Decision/movedTo``).
    case moved
    case unrecognized(String)
}

extension DecisionState: Codable {
    private static let knownValues: [String: DecisionState] = [
        "open": .open, "answered": .answered, "withdrawn": .withdrawn, "moved": .moved,
        "dismissed": .dismissed, "todo": .todo,
    ]

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self.knownValues[raw] ?? .unrecognized(raw)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .open: try container.encode("open")
        case .answered: try container.encode("answered")
        case .withdrawn: try container.encode("withdrawn")
        case .moved: try container.encode("moved")
        case .dismissed: try container.encode("dismissed")
        case .todo: try container.encode("todo")
        case let .unrecognized(raw): try container.encode(raw)
        }
    }
}

/// A question an agent put to the owner: numbered `D<n>` per session, open until answered or
/// withdrawn.
public struct Decision: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let sessionId: String
    /// The session's title when the cross-session listing joined it.
    public let sessionTitle: String?
    /// The scheduled task the session belongs to, when the cross-session listing joined it.
    public let taskId: String?
    public let taskName: String?
    public let number: Int
    /// What a yes sets in motion.
    public let title: String
    /// Short markdown: what it is and what each answer changes.
    public let context: String
    public let recommendation: String
    /// The answers offered as buttons; a free-text answer is always possible.
    public let options: [String]
    /// The agent's work waits for the answer.
    public let blocks: Bool
    public let state: DecisionState
    public let answer: String?
    public let createdAt: String
    /// Kept as received: an answer names it back so the server can refuse one given to a
    /// decision that changed since it was shown.
    public let updatedAt: String
    public let resolvedAt: String?
    /// The report whose page holds this decision, and its title; `nil` for one no report holds.
    public let reportId: String?
    public let reportTitle: String?
    /// Where a decision another session took over went; `nil` unless ``state`` is `moved`.
    public let movedTo: DecisionMovedTo?
    /// The reply a decision block of that reply made this card, and the block's place among the
    /// reply's blocks; `nil` for a decision no reply block wrote.
    public let messageId: Int?
    public let messagePosition: Int?

    enum CodingKeys: String, CodingKey {
        case id, number, title, context, recommendation, options, blocks, state, answer
        case reportId = "report_id"
        case reportTitle = "report_title"
        case movedTo = "moved_to"
        case messageId = "message_id"
        case messagePosition = "message_position"
        case sessionId = "session_id"
        case sessionTitle = "session_title"
        case taskId = "task_id"
        case taskName = "task_name"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case resolvedAt = "resolved_at"
    }

    public init(
        id: String, sessionId: String, sessionTitle: String? = nil, taskId: String? = nil, taskName: String? = nil,
        number: Int, title: String,
        context: String = "", recommendation: String, options: [String] = ["yes", "no"], blocks: Bool = false,
        state: DecisionState = .open, answer: String? = nil, createdAt: String = "", updatedAt: String = "",
        resolvedAt: String? = nil, reportId: String? = nil, reportTitle: String? = nil,
        movedTo: DecisionMovedTo? = nil, messageId: Int? = nil, messagePosition: Int? = nil
    ) {
        self.id = id
        self.sessionId = sessionId
        self.sessionTitle = sessionTitle
        self.taskId = taskId
        self.taskName = taskName
        self.number = number
        self.title = title
        self.context = context
        self.recommendation = recommendation
        self.options = options
        self.blocks = blocks
        self.state = state
        self.answer = answer
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.resolvedAt = resolvedAt
        self.reportId = reportId
        self.reportTitle = reportTitle
        self.movedTo = movedTo
        self.messageId = messageId
        self.messagePosition = messagePosition
    }

    /// Whether `option` is the recommendation, ignoring case and surrounding space.
    public func isRecommended(_ option: String) -> Bool {
        option.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            == recommendation.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// The owner that took an item over, and the number it asks it under there. Both are `nil` while
/// the slot or nobody holds it.
public struct DecisionMovedTo: Codable, Sendable, Hashable {
    public let sessionId: String?
    public let sessionTitle: String?
    public let number: Int?

    enum CodingKeys: String, CodingKey {
        case number
        case sessionId = "session_id"
        case sessionTitle = "session_title"
    }

    public init(sessionId: String?, sessionTitle: String? = nil, number: Int?) {
        self.sessionId = sessionId
        self.sessionTitle = sessionTitle
        self.number = number
    }
}

// MARK: - Open items

/// `decision` (`D7`, the agent needs an answer) or `act` (a suggestion, `S7`, nobody waits).
public enum OpenItemKind: LenientWireEnum, Encodable {
    case decision, act
    case unrecognized(String)

    public static let knownValues: [String: OpenItemKind] = ["decision": .decision, "act": .act]

    public var rawValue: String {
        switch self {
        case .decision: "decision"
        case .act: "act"
        case .unrecognized(let raw): raw
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// `expired`: a suggestion nobody picked, 30 days after its report was filed. Every state but
/// `open` is final except `dismissed` and `todo`, which the reader can reopen.
public enum OpenItemState: LenientWireEnum, Encodable {
    case open, answered, withdrawn, moved, dismissed, todo, expired
    case unrecognized(String)

    public static let knownValues: [String: OpenItemState] = [
        "open": .open, "answered": .answered, "withdrawn": .withdrawn, "moved": .moved,
        "dismissed": .dismissed, "todo": .todo, "expired": .expired,
    ]

    public var rawValue: String {
        switch self {
        case .open: "open"
        case .answered: "answered"
        case .withdrawn: "withdrawn"
        case .moved: "moved"
        case .dismissed: "dismissed"
        case .todo: "todo"
        case .expired: "expired"
        case .unrecognized(let raw): raw
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Who owns an open item or a report: a session, the slot (the next session started from the New
/// Session screen) or nobody.
public struct OpenItemOwner: Codable, Sendable, Hashable {
    public enum Kind: LenientWireEnum, Encodable {
        case session, new, nobody
        case unrecognized(String)

        public static let knownValues: [String: Kind] = ["session": .session, "new": .new, "none": .nobody]

        public var rawValue: String {
            switch self {
            case .session: "session"
            case .new: "new"
            case .nobody: "none"
            case .unrecognized(let raw): raw
            }
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }
    }

    public let kind: Kind
    /// The rest is the owning session's; all `nil` for the slot and for nobody.
    public let sessionId: String?
    public let sessionTitle: String?
    /// `starting`, `ready`, `blocked`, `attention` or `closed`.
    public let sessionState: String?
    /// The scheduled task the session runs for.
    public let taskName: String?
    public let lastActivityAt: String?

    enum CodingKeys: String, CodingKey {
        case kind
        case sessionId = "session_id"
        case sessionTitle = "session_title"
        case sessionState = "session_state"
        case taskName = "task_name"
        case lastActivityAt = "last_activity_at"
    }

    public init(
        kind: Kind = .nobody, sessionId: String? = nil, sessionTitle: String? = nil, sessionState: String? = nil,
        taskName: String? = nil, lastActivityAt: String? = nil
    ) {
        self.kind = kind
        self.sessionId = sessionId
        self.sessionTitle = sessionTitle
        self.sessionState = sessionState
        self.taskName = taskName
        self.lastActivityAt = lastActivityAt
    }

    /// A session that is not running: the report's bar offers Resume instead of a composer.
    public var isClosed: Bool { sessionState == "closed" }
}

/// The report an open item belongs to.
public struct OpenItemReport: Codable, Sendable, Hashable {
    public let id: String
    public let title: String
    public let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, title
        case createdAt = "created_at"
    }

    public init(id: String, title: String, createdAt: String = "") {
        self.id = id
        self.title = title
        self.createdAt = createdAt
    }
}

/// One decision or suggestion (`GET /api/open-items`, `OpenItemWire` in wire.py): the same object
/// for both kinds, owned by a session, the slot or nobody; an item of a report has its report's
/// owner. A pick is the answer the reader chose and has not sent: it lives on the server, and
/// Add to message writes it as a line into the owner's draft.
public struct OpenItem: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let kind: OpenItemKind
    /// `D7` or `S7`; `nil` while nobody owns it.
    public let label: String?
    public let number: Int?
    public let title: String
    /// Short markdown: what it is and what each answer changes.
    public let context: String
    public let recommendation: String
    /// The answers offered as buttons; a free-text answer is always possible. A suggestion's is
    /// `Do it`.
    public let options: [String]
    /// The agent's work waits for the answer.
    public let blocks: Bool
    public let state: OpenItemState
    /// The reader's words once answered, dismissed with a note or made a todo.
    public let answer: String?
    public let pick: String?
    public let pickedAt: String?
    public let todoId: String?
    public let owner: OpenItemOwner
    /// The namespace it is read in; `nil` is the user's own, and from a server that predates the field.
    public let namespace: String?
    /// For a question on the New Session screen, the session it goes back to when it is taken off;
    /// `nil` for every other item, where that session is gone and from a server that predates it.
    public let cameFrom: CameFrom?
    public let report: OpenItemReport?
    /// Its element's `id` in the report's page.
    public let reportKey: String?
    /// Where a `moved` marker's item went.
    public let movedTo: DecisionMovedTo?
    public let messageId: Int?
    public let messagePosition: Int?
    public let createdAt: String
    public let updatedAt: String
    public let resolvedAt: String?

    /// The one answer of an open item that has no other to choose and that a session takes, which
    /// therefore can be sent as it is tapped.
    public var singleAnswer: String? {
        guard state == .open, options.count == 1, number != nil, owner.sessionId != nil,
            owner.kind == .session, owner.sessionState != "closed", ownWords == nil
        else { return nil }
        return options.first
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, label, number, title, context, recommendation, options, blocks, state, answer, pick, owner
        case report, namespace
        case cameFrom = "came_from"
        case pickedAt = "picked_at"
        case todoId = "todo_id"
        case reportKey = "report_key"
        case movedTo = "moved_to"
        case messageId = "message_id"
        case messagePosition = "message_position"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case resolvedAt = "resolved_at"
    }

    public init(
        id: String, kind: OpenItemKind = .decision, label: String? = nil, number: Int? = nil, title: String,
        context: String = "", recommendation: String = "", options: [String] = [], blocks: Bool = false,
        state: OpenItemState = .open, answer: String? = nil, pick: String? = nil, pickedAt: String? = nil,
        todoId: String? = nil, owner: OpenItemOwner = OpenItemOwner(), report: OpenItemReport? = nil,
        reportKey: String? = nil, movedTo: DecisionMovedTo? = nil, messageId: Int? = nil,
        messagePosition: Int? = nil, createdAt: String = "", updatedAt: String = "", resolvedAt: String? = nil,
        namespace: String? = nil, cameFrom: CameFrom? = nil
    ) {
        self.namespace = namespace
        self.cameFrom = cameFrom
        self.id = id
        self.kind = kind
        self.label = label
        self.number = number
        self.title = title
        self.context = context
        self.recommendation = recommendation
        self.options = options
        self.blocks = blocks
        self.state = state
        self.answer = answer
        self.pick = pick
        self.pickedAt = pickedAt
        self.todoId = todoId
        self.owner = owner
        self.report = report
        self.reportKey = reportKey
        self.movedTo = movedTo
        self.messageId = messageId
        self.messagePosition = messagePosition
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.resolvedAt = resolvedAt
    }

    /// Whether `option` is the recommendation, ignoring case and surrounding space.
    public func isRecommended(_ option: String) -> Bool {
        let wanted = recommendation.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !wanted.isEmpty && option.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == wanted
    }

    /// Whether the pick says `option`, ignoring case and surrounding space: a report page sends a
    /// suggestion's answer as it wrote it ("do it"), the item offers "Do it".
    public func isPicked(_ option: String) -> Bool {
        guard let pick else { return false }
        return Self.normalised(pick) == Self.normalised(option)
    }

    /// The pick when it is the reader's own words, `nil` when it is none or one of the options.
    public var ownWords: String? {
        guard let pick, !options.contains(where: isPicked) else { return nil }
        return pick
    }

    private static func normalised(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// This item with a different pick, nothing else changed.
    public func picking(_ pick: String?) -> OpenItem {
        OpenItem(
            id: id, kind: kind, label: label, number: number, title: title, context: context,
            recommendation: recommendation, options: options, blocks: blocks, state: state, answer: answer,
            pick: pick, pickedAt: pickedAt, todoId: todoId, owner: owner, report: report, reportKey: reportKey,
            movedTo: movedTo, messageId: messageId, messagePosition: messagePosition, createdAt: createdAt,
            updatedAt: updatedAt, resolvedAt: resolvedAt, namespace: namespace, cameFrom: cameFrom)
    }
}

/// The session a question on the New Session screen came from.
public struct CameFrom: Codable, Sendable, Hashable {
    public let sessionId: String
    public let sessionTitle: String?

    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id"
        case sessionTitle = "session_title"
    }

    public init(sessionId: String, sessionTitle: String? = nil) {
        self.sessionId = sessionId
        self.sessionTitle = sessionTitle
    }
}

/// How many items of each kind are open across the caller's namespaces.
public struct OpenItemCounts: Codable, Sendable, Hashable {
    public let decisions: Int
    public let acts: Int

    public init(decisions: Int = 0, acts: Int = 0) {
        self.decisions = decisions
        self.acts = acts
    }
}

/// `GET /api/open-items`
public struct OpenItemsResponse: Codable, Sendable, Equatable {
    public let items: [OpenItem]
    public let counts: OpenItemCounts

    public init(items: [OpenItem], counts: OpenItemCounts = OpenItemCounts()) {
        self.items = items
        self.counts = counts
    }
}

/// The answer of a write on one item: `{item}`.
public struct OpenItemResponse: Codable, Sendable, Equatable {
    public let item: OpenItem
}

/// Where a report or a free item moves: a session, the slot, or (a report only) nobody.
public enum TransferTarget: Sendable, Hashable, Encodable {
    case session(String)
    case newSession
    case nobody

    private enum CodingKeys: String, CodingKey {
        case sessionId = "session_id"
        case new, none
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .session(let id): try container.encode(id, forKey: .sessionId)
        case .newSession: try container.encode(true, forKey: .new)
        case .nobody: try container.encode(true, forKey: .none)
        }
    }
}
