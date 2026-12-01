import Foundation

/// What the backend says a viewer may do with one subagent, and what became of the messages sent
/// to it (`GET /api/session/{id}/subagent-controls`). Everything offered comes from here and is
/// never worked out on the client.
public struct SubagentControlsResponse: Decodable, Sendable, Equatable {
    public let controls: SubagentControls
    /// Oldest first.
    public let nudges: [SubagentNudge]

    public init(controls: SubagentControls, nudges: [SubagentNudge]) {
        self.controls = controls
        self.nudges = nudges
    }
}

public struct SubagentControls: Decodable, Sendable, Equatable {
    public let canNudge: Bool
    public let canInterrupt: Bool
    /// False only for a foreground agent, which an interrupt ends for good.
    public let canResumeAfterInterrupt: Bool
    public let agentState: AgentState
    /// When a message sent now reaches the agent; `nil` when none can be sent.
    public let messageLands: SubagentMessageLands?
    /// Why the composer is not offered, when it is not.
    public let reason: String?

    public init(
        canNudge: Bool, canInterrupt: Bool, canResumeAfterInterrupt: Bool, agentState: AgentState,
        messageLands: SubagentMessageLands?, reason: String?
    ) {
        self.canNudge = canNudge
        self.canInterrupt = canInterrupt
        self.canResumeAfterInterrupt = canResumeAfterInterrupt
        self.agentState = agentState
        self.messageLands = messageLands
        self.reason = reason
    }

    /// A state this client does not know decodes to `.unrecognized` rather than failing the read.
    public enum AgentState: Sendable, Equatable {
        case running, idle, stopped, cancelled, unknown
        case unrecognized(String)
    }

    private enum CodingKeys: String, CodingKey {
        case canNudge = "can_nudge"
        case canInterrupt = "can_interrupt"
        case canResumeAfterInterrupt = "can_resume_after_interrupt"
        case agentState = "agent_state"
        case messageLands = "message_lands"
        case reason
    }
}

/// When a message reaches a subagent, as Claude Code delivers it.
public enum SubagentMessageLands: Sendable, Equatable {
    /// A running background agent reads it at its next tool round, mid-turn.
    case nextToolRound
    /// A running teammate reads it only when its turn ends.
    case endOfTurn
    /// An agent that is not working: the message wakes it.
    case now
    case unrecognized(String)
}

extension SubagentMessageLands: Decodable {
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "next_tool_round": self = .nextToolRound
        case "end_of_turn": self = .endOfTurn
        case "now": self = .now
        default: self = .unrecognized(raw)
        }
    }
}

extension SubagentControls.AgentState: Decodable {
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "running": self = .running
        case "idle": self = .idle
        case "stopped": self = .stopped
        case "cancelled": self = .cancelled
        case "unknown": self = .unknown
        default: self = .unrecognized(raw)
        }
    }
}

/// One message or interrupt sent to a subagent through its conversation, and how far it got.
public struct SubagentNudge: Decodable, Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        case message, interrupt
        case unrecognized(String)
    }

    public enum Delivery: Sendable, Equatable {
        case queued, stopped, relayed, delivered, failed, withdrawn
        case unrecognized(String)
    }

    public let id: String
    public let kind: Kind
    /// Empty for an interrupt that carried no message.
    public let text: String
    public let state: Delivery
    /// When the message was promised to reach the agent, as `messageLands` said when it was sent.
    public let lands: SubagentMessageLands?
    public let error: String?
    /// The conversation passed it on in other words.
    public let reworded: Bool
    public let createdAt: String

    public init(
        id: String, kind: Kind = .message, text: String, state: Delivery, lands: SubagentMessageLands? = nil,
        error: String?, reworded: Bool, createdAt: String
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.state = state
        self.lands = lands
        self.error = error
        self.reworded = reworded
        self.createdAt = createdAt
    }

    /// Still on its way, so the controls are worth re-reading: in the outbox or relayed, or an
    /// interrupt that stopped the agent and has a message left to pass on.
    public var isInFlight: Bool {
        state == .queued || state == .relayed || (state == .stopped && !text.isEmpty)
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, text, state, lands, error, reworded
        case createdAt = "created_at"
    }
}

extension SubagentNudge.Kind: Decodable {
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "message": self = .message
        case "interrupt": self = .interrupt
        default: self = .unrecognized(raw)
        }
    }
}

extension SubagentNudge.Delivery: Decodable {
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "queued": self = .queued
        case "stopped": self = .stopped
        case "relayed": self = .relayed
        case "delivered": self = .delivered
        case "failed": self = .failed
        case "withdrawn": self = .withdrawn
        default: self = .unrecognized(raw)
        }
    }
}

/// `POST /api/session/{id}/subagent-nudge`'s answer: the row the message added to the list.
public struct SubagentNudgeResponse: Decodable, Sendable, Equatable {
    public let nudge: SubagentNudge

    public init(nudge: SubagentNudge) { self.nudge = nudge }
}

/// `POST /api/session/{id}/subagent-interrupt`'s answer. `nudge` is the relayed interrupt as a
/// listed row, or `nil` when a foreground agent was ended directly (`stopped` is still true).
public struct SubagentInterruptResponse: Decodable, Sendable, Equatable {
    public let stopped: Bool
    public let named: Bool
    public let nudge: SubagentNudge?

    public init(stopped: Bool, named: Bool, nudge: SubagentNudge?) {
        self.stopped = stopped
        self.named = named
        self.nudge = nudge
    }
}
