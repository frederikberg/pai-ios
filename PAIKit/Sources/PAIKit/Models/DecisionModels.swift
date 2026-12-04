import Foundation

// Mirrors `Decision` and friends in pai-cloud's web/src/api/types.ts (`DecisionWire` in wire.py).

/// Where a decision stands. An unknown value decodes, so a build older than the backend survives
/// a state added later (it is just not open).
public enum DecisionState: Sendable, Hashable {
    case open, answered, withdrawn
    /// Taken over by another session, which asks it again under its own number
    /// (``Decision/movedTo``).
    case moved
    case unrecognized(String)
}

extension DecisionState: Codable {
    private static let knownValues: [String: DecisionState] = [
        "open": .open, "answered": .answered, "withdrawn": .withdrawn, "moved": .moved,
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

/// `GET /api/decisions`
public struct OpenDecisionsResponse: Codable, Sendable, Equatable {
    public let decisions: [Decision]

    public init(decisions: [Decision]) {
        self.decisions = decisions
    }
}

/// `GET /api/session/{id}/decisions?state=`: one session's decisions by number.
public struct SessionDecisionsResponse: Codable, Sendable, Equatable {
    public let decisions: [Decision]
    /// The line a hook shows the session's agent each turn; `nil` when none is open.
    public let reminder: String?

    public init(decisions: [Decision], reminder: String? = nil) {
        self.decisions = decisions
        self.reminder = reminder
    }
}

/// The session that took a decision over, and the number it asks it under there.
public struct DecisionMovedTo: Codable, Sendable, Hashable {
    public let sessionId: String
    public let sessionTitle: String?
    public let number: Int

    enum CodingKeys: String, CodingKey {
        case number
        case sessionId = "session_id"
        case sessionTitle = "session_title"
    }

    public init(sessionId: String, sessionTitle: String? = nil, number: Int) {
        self.sessionId = sessionId
        self.sessionTitle = sessionTitle
        self.number = number
    }
}

/// `POST /api/session/{id}/decisions/{n}/take`: the original, now `moved`, and the open copy under
/// the taking session's next number.
public struct TakenDecision: Codable, Sendable, Equatable {
    public let decision: Decision
    public let copy: Decision
}
