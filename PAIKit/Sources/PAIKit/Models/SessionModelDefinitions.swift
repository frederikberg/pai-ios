import Foundation

/// What one machine's Claude Code answered when asked to run a model id: one entry of a machine's
/// `support` map in `GET /api/session-model-definitions`.
public struct SessionModelSupport: Codable, Sendable, Equatable {
    public let ok: Bool
    public let answeredBy: String?
    public let error: String?
    public let claudeVersion: String?
    public let checkedAt: String?

    enum CodingKeys: String, CodingKey {
        case ok, error
        case answeredBy = "answered_by"
        case claudeVersion = "claude_version"
        case checkedAt = "checked_at"
    }

    public init(
        ok: Bool, answeredBy: String? = nil, error: String? = nil, claudeVersion: String? = nil,
        checkedAt: String? = nil
    ) {
        self.ok = ok
        self.answeredBy = answeredBy
        self.error = error
        self.claudeVersion = claudeVersion
        self.checkedAt = checkedAt
    }
}

/// One machine's standing for a name: whether it is online, which id it launches the name with,
/// and what its Claude Code answered for each id the server asked about.
public struct SessionModelMachine: Codable, Sendable, Equatable, Identifiable {
    public let agent: String
    public let online: Bool
    public let claudeVersion: String?
    /// The id this machine launches the name with; `nil` when it sets none and its own Claude Code
    /// table applies.
    public let effectiveModelId: String?
    public let support: [String: SessionModelSupport]

    public var id: String { agent }

    enum CodingKeys: String, CodingKey {
        case agent, online, support
        case claudeVersion = "claude_version"
        case effectiveModelId = "effective_model_id"
    }

    public init(
        agent: String, online: Bool, claudeVersion: String? = nil, effectiveModelId: String? = nil,
        support: [String: SessionModelSupport] = [:]
    ) {
        self.agent = agent
        self.online = online
        self.claudeVersion = claudeVersion
        self.effectiveModelId = effectiveModelId
        self.support = support
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        agent = try c.decode(String.self, forKey: .agent)
        online = try c.decodeIfPresent(Bool.self, forKey: .online) ?? false
        claudeVersion = try c.decodeIfPresent(String.self, forKey: .claudeVersion)
        effectiveModelId = try c.decodeIfPresent(String.self, forKey: .effectiveModelId)
        support = try c.decodeIfPresent([String: SessionModelSupport].self, forKey: .support) ?? [:]
    }
}

/// What one name (`opus`) means: the id it launches, how a person reads it, the way back and the
/// version skipped on the way back, and each machine's standing.
public struct SessionModelDefinition: Codable, Sendable, Equatable, Identifiable {
    public let family: String
    public let modelId: String
    public let label: String
    public let previousModelId: String?
    public let previousLabel: String?
    public let skippedModelId: String?
    public let skippedAt: String?
    public let skippedNote: String?
    public let movedAt: String?
    public let movedBy: String?
    public let machines: [SessionModelMachine]

    public var id: String { family }

    enum CodingKeys: String, CodingKey {
        case family, label, machines
        case modelId = "model_id"
        case previousModelId = "previous_model_id"
        case previousLabel = "previous_label"
        case skippedModelId = "skipped_model_id"
        case skippedAt = "skipped_at"
        case skippedNote = "skipped_note"
        case movedAt = "moved_at"
        case movedBy = "moved_by"
    }

    public init(
        family: String, modelId: String, label: String, previousModelId: String? = nil,
        previousLabel: String? = nil, skippedModelId: String? = nil, skippedAt: String? = nil,
        skippedNote: String? = nil, movedAt: String? = nil, movedBy: String? = nil,
        machines: [SessionModelMachine] = []
    ) {
        self.family = family
        self.modelId = modelId
        self.label = label
        self.previousModelId = previousModelId
        self.previousLabel = previousLabel
        self.skippedModelId = skippedModelId
        self.skippedAt = skippedAt
        self.skippedNote = skippedNote
        self.movedAt = movedAt
        self.movedBy = movedBy
        self.machines = machines
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        family = try c.decode(String.self, forKey: .family)
        modelId = try c.decode(String.self, forKey: .modelId)
        label = try c.decode(String.self, forKey: .label)
        previousModelId = try c.decodeIfPresent(String.self, forKey: .previousModelId)
        previousLabel = try c.decodeIfPresent(String.self, forKey: .previousLabel)
        skippedModelId = try c.decodeIfPresent(String.self, forKey: .skippedModelId)
        skippedAt = try c.decodeIfPresent(String.self, forKey: .skippedAt)
        skippedNote = try c.decodeIfPresent(String.self, forKey: .skippedNote)
        movedAt = try c.decodeIfPresent(String.self, forKey: .movedAt)
        movedBy = try c.decodeIfPresent(String.self, forKey: .movedBy)
        machines = try c.decodeIfPresent([SessionModelMachine].self, forKey: .machines) ?? []
    }

    /// The version being skipped, as a person reads it (`Opus 5.6`); `nil` while nothing is skipped.
    public var skippedLabel: String? {
        skippedModelId.flatMap { ModelDisplay.label(forWireId: $0) }
    }

    /// The version word of a label: `5.6` of `Opus 5.6`.
    static func versionWord(of label: String) -> String {
        label.split(separator: " ").last.map(String.init) ?? label
    }

    /// Text of the button that goes back: `Back to 5.5`. `nil` when there is nothing to go back to
    /// or a version is already being skipped (the button then is `useAgainTitle`).
    public var backTitle: String? {
        guard skippedModelId == nil, let previousModelId else { return nil }
        let name = previousLabel ?? ModelDisplay.label(forWireId: previousModelId) ?? previousModelId
        return "Back to " + Self.versionWord(of: name)
    }

    /// Text of the button that releases a skip: `Use 5.6 again`. `nil` while nothing is skipped.
    public var useAgainTitle: String? {
        skippedLabel.map { "Use " + Self.versionWord(of: $0) + " again" }
    }

    /// One line for a machine: a tick when it launches the name with the current id, else which
    /// id it stays on and why when its Claude Code refused the current one.
    public func machineLine(_ machine: SessionModelMachine) -> String {
        guard machine.online else { return "\(machine.agent): offline" }
        if machine.effectiveModelId == modelId { return "\(machine.agent) ✓" }
        let staysOn =
            machine.effectiveModelId.flatMap { ModelDisplay.label(forWireId: $0) }
            .map { "still " + Self.versionWord(of: $0) } ?? "on its own Claude Code's table"
        let version = machine.claudeVersion.map { "its Claude Code \($0)" } ?? "its Claude Code"
        if let support = machine.support[modelId], !support.ok {
            return "\(machine.agent): \(staysOn), \(version) is refused \(Self.versionWord(of: label))"
        }
        return "\(machine.agent): \(staysOn)"
    }
}

/// `GET /api/session-model-definitions` (owner only).
public struct SessionModelDefinitions: Codable, Sendable, Equatable {
    public let defaultModel: String?
    public let definitions: [SessionModelDefinition]

    enum CodingKeys: String, CodingKey {
        case defaultModel = "default_model"
        case definitions
    }

    public init(defaultModel: String? = nil, definitions: [SessionModelDefinition]) {
        self.defaultModel = defaultModel
        self.definitions = definitions
    }
}
