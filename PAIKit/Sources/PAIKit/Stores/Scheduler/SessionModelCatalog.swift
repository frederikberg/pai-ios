import Foundation

/// What `GET /api/session-models` says: which `claude --model` aliases exist and the `claude
/// --effort` levels each accepts. The pickers read levels from here and never from a table of
/// their own.
public struct SessionModelCatalog: Sendable, Equatable {
    public var models: [SessionModelInfo]
    /// The name a new session starts on when none is picked; `nil` when the server does not say.
    public var defaultModel: String?

    /// What an ultra-fast session picks from; `nil` when the server does not say.
    public var ultrafast: UltraFastCatalog?

    public init(models: [SessionModelInfo] = [], defaultModel: String? = nil, ultrafast: UltraFastCatalog? = nil) {
        self.models = models
        self.defaultModel = defaultModel
        self.ultrafast = ultrafast
    }

    public init(_ response: SessionModelsResponse) {
        self.init(models: response.models, defaultModel: response.defaultModel, ultrafast: response.ultrafast)
    }

    /// What a new session's "Default" row reads: the default name with its version, as the
    /// server words it (`Opus 5.6`). `nil` without a default name or a version for it.
    public var defaultVersionLabel: String? {
        guard let defaultModel else { return nil }
        return versionLabel(forAlias: defaultModel)
    }

    /// The version label of a name (`opus`), `nil` from a server that sends none.
    public func versionLabel(forAlias alias: String) -> String? {
        models.first { $0.id == alias }?.versionLabel
    }

    /// The version label of the model a reply came from, matched to the id a name means now. `nil`
    /// for an id no name means (an older version, a model typed into the pane).
    public func versionLabel(forWireId wireId: String?) -> String? {
        guard let wireId, !wireId.isEmpty else { return nil }
        let id = ModelDisplay.strippingContextSuffix(wireId)
        return models.first { $0.modelId == id }?.versionLabel
    }

    /// The thinking levels `model` accepts. Empty without a named model (which levels the plan's
    /// own model takes is unknown, and the server refuses a level there) and for a model that
    /// declares none.
    public func levels(for model: String?) -> [String] {
        guard let model else { return [] }
        return models.first { $0.id == model }?.effortLevels ?? []
    }

    /// `thinking` if `model` accepts it, otherwise `nil` — the server refuses a level the model
    /// does not take, and a level carried over from the previous model would otherwise sit in the
    /// form invisibly and fail the save.
    public func retainedThinking(_ thinking: String?, model: String?) -> String? {
        guard let thinking, levels(for: model).contains(thinking) else { return nil }
        return thinking
    }
}
