import Foundation

/// What one machine's Claude Code answered when asked to run a model id: one entry of a machine's
/// `support` map in `GET /api/session-model-definitions`.
public struct SessionModelSupport: Codable, Sendable, Equatable {
    public let ok: Bool
    /// Whether the API refused the model. Not ok and not refused means the check could not be made
    /// yet (usage limit, signed out, timeout); an entry without the field counts as refused.
    public let refused: Bool
    public let answeredBy: String?
    public let error: String?
    public let claudeVersion: String?
    public let checkedAt: String?

    enum CodingKeys: String, CodingKey {
        case ok, error, refused
        case answeredBy = "answered_by"
        case claudeVersion = "claude_version"
        case checkedAt = "checked_at"
    }

    public init(
        ok: Bool, refused: Bool = true, answeredBy: String? = nil, error: String? = nil,
        claudeVersion: String? = nil, checkedAt: String? = nil
    ) {
        self.ok = ok
        self.refused = refused
        self.answeredBy = answeredBy
        self.error = error
        self.claudeVersion = claudeVersion
        self.checkedAt = checkedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decode(Bool.self, forKey: .ok)
        refused = try c.decodeIfPresent(Bool.self, forKey: .refused) ?? true
        answeredBy = try c.decodeIfPresent(String.self, forKey: .answeredBy)
        error = try c.decodeIfPresent(String.self, forKey: .error)
        claudeVersion = try c.decodeIfPresent(String.self, forKey: .claudeVersion)
        checkedAt = try c.decodeIfPresent(String.self, forKey: .checkedAt)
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
    /// `nil` for an agent that predates the checks: it does not say what its Claude Code accepts.
    public let support: [String: SessionModelSupport]?

    public var id: String { agent }

    enum CodingKeys: String, CodingKey {
        case agent, online, support
        case claudeVersion = "claude_version"
        case effectiveModelId = "effective_model_id"
    }

    public init(
        agent: String, online: Bool, claudeVersion: String? = nil, effectiveModelId: String? = nil,
        support: [String: SessionModelSupport]? = [:]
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
        support = try c.decodeIfPresent([String: SessionModelSupport].self, forKey: .support)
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
    /// Prices by model id as the server reports them, `nil` where one is unknown; not drawn.
    public let prices: [String: Double?]?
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
        case prices
        case movedAt = "moved_at"
        case movedBy = "moved_by"
    }

    public init(
        family: String, modelId: String, label: String, previousModelId: String? = nil,
        previousLabel: String? = nil, skippedModelId: String? = nil, skippedAt: String? = nil,
        skippedNote: String? = nil, prices: [String: Double?]? = nil, movedAt: String? = nil,
        movedBy: String? = nil, machines: [SessionModelMachine] = []
    ) {
        self.family = family
        self.modelId = modelId
        self.label = label
        self.previousModelId = previousModelId
        self.previousLabel = previousLabel
        self.skippedModelId = skippedModelId
        self.skippedAt = skippedAt
        self.skippedNote = skippedNote
        self.prices = prices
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
        prices = try? c.decodeIfPresent([String: Double?].self, forKey: .prices)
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

    /// The version of an id as a person reads it (`5.5` of `claude-opus-5-5`); the id itself when
    /// it has no known shape.
    private static func versionOfId(_ id: String) -> String {
        ModelDisplay.label(forWireId: id).map(versionWord(of:)) ?? id
    }

    /// One line for a machine: in step, behind (with the reason its Claude Code gave), an agent too
    /// old to check models, or on Claude Code's own table. Worded as the web's Settings page does.
    public func machineLine(_ machine: SessionModelMachine) -> String {
        let agent = machine.agent
        guard let support = machine.support else {
            return "\(agent): its PAI agent is older and does not check models yet, so its Claude Code picks "
                + "\(family) itself\(machine.online ? "" : ", offline")"
        }
        if machine.effectiveModelId == modelId { return "\(agent) ✓\(machine.online ? "" : " (offline)")" }
        let staysOn = machine.effectiveModelId.map { "still " + Self.versionOfId($0) } ?? "on Claude Code's own table"
        guard machine.online else { return "\(agent): \(staysOn), offline" }
        let wanted = Self.versionOfId(modelId)
        let version = machine.claudeVersion.map { "its Claude Code \($0)" } ?? "its Claude Code"
        if let entry = support[modelId], !entry.ok {
            return entry.refused
                ? "\(agent): \(staysOn), \(version) is refused \(wanted)"
                : "\(agent): \(staysOn), \(wanted) could not be checked yet, trying again"
        }
        return "\(agent): \(staysOn), \(wanted) not checked yet"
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
