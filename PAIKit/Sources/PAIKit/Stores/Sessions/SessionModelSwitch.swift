import Foundation

/// What the session header's model badge shows and whether it opens the picker, ported from the
/// web's `ModelBadge.tsx`.
@MainActor
public enum SessionModelSwitch {
    /// Whether the session has a model that can be switched: a Claude process's, or the one an
    /// ultra-fast session's next reply reads.
    public static func canSwitch(_ session: Session) -> Bool {
        guard let kind = session.kind else { return true }
        if kind == .ultrafast { return true }
        return !sessionKindsWithoutProcess.contains(kind) && !sessionKindsPodResident.contains(kind)
    }

    /// The alias the next request (or launch) runs on: a switch nothing has answered from yet,
    /// else the stored alias. The live stream's answer wins as a unit once it has reported, since
    /// its `nil` pending is "nothing waiting", not "unknown".
    public static func currentAlias(_ session: Session, live: TranscriptStore.LiveSessionStatus?) -> String? {
        pendingAlias(session, live: live) ?? live?.model ?? session.model
    }

    /// Whether a send into `session` is a guest's on a Mistral route, which a guest only ever holds on
    /// the plan: the server refuses it once the guests' share is used up, so the words go back to the
    /// composer. Read off the id, since the composer holds no catalogue.
    public static func isGuestMistralChat(
        _ session: Session?, live: TranscriptStore.LiveSessionStatus?, isGuest: Bool
    ) -> Bool {
        guard isGuest, let session, let alias = currentAlias(session, live: live) else { return false }
        return SessionModelInfo.engine(forId: alias) == SessionModelInfo.vibeEngine
    }

    /// The session's own name and how it compares with the model the session runs. A switch in
    /// flight has nothing to catch up to yet; the name is the stored one, else the catalogue's
    /// default.
    public static func staleness(
        _ session: Session, live: TranscriptStore.LiveSessionStatus?, catalog: SessionModelCatalog
    ) -> (name: String, staleness: ModelStaleness)? {
        guard pendingAlias(session, live: live) == nil,
            let name = live?.model ?? session.model ?? catalog.defaultModel,
            let staleness = ModelStaleness(
                entry: catalog.models.first { $0.id == name }, liveModel: live?.liveModel ?? session.liveModel)
        else { return nil }
        return (name, staleness)
    }

    /// The badge text: a pending switch, else the exact model the last reply came from, else the
    /// launch alias. `nil` when there is nothing to say and the badge is not a button; a button
    /// reads "Default" so the picker stays reachable. The server's version label (`catalog`) words
    /// a name and the id it means now; an id it does not know reads from `ModelDisplay`.
    public static func badgeLabel(
        _ session: Session, live: TranscriptStore.LiveSessionStatus?,
        catalog: SessionModelCatalog = SessionModelCatalog()
    ) -> String? {
        if let pending = pendingAlias(session, live: live) {
            return catalog.versionLabel(forAlias: pending) ?? aliasLabel(pending)
        }
        // A session on another engine names its route, not the provider's model id its replies
        // report: the entry's own label, else the route read off the id.
        if let alias = live?.model ?? session.model, isOtherEngineAlias(alias) {
            let entry = catalog.models.first { $0.id == alias }
            return entry?.badgeLabel ?? entry?.label ?? aliasLabel(alias)
        }
        // An ultra-fast session names its model by the id the last reply came from.
        if session.kind == .ultrafast,
            let name = live?.model ?? session.model ?? session.ultrafastModel ?? catalog.ultrafast?.defaultModel,
            let entry = catalog.ultrafast?.model(named: name)
        {
            return entry.displayName
        }
        let wireId = live?.liveModel ?? session.liveModel
        if let label = catalog.versionLabel(forWireId: wireId) ?? ModelDisplay.label(forWireId: wireId) {
            return label
        }
        if let alias = live?.model ?? session.model {
            return catalog.versionLabel(forAlias: alias) ?? aliasLabel(alias)
        }
        return canSwitch(session) ? "Default" : nil
    }

    /// An alias or wire id as a person reads it. A route of another engine the picker's catalogue
    /// did not label (`SessionModelInfo.label`) reads "Hermes · Kimi" or "Vibe · Large".
    public static func aliasLabel(_ alias: String) -> String {
        for (prefix, engineName) in [
            (SessionModelInfo.hermesIdPrefix, "Hermes"), (SessionModelInfo.vibeIdPrefix, "Vibe"),
        ] where alias.hasPrefix(prefix) {
            return "\(engineName) · \(alias.dropFirst(prefix.count).capitalized)"
        }
        return CreateSessionStore.modelDisplayLabels[alias] ?? UltraFastModelInfo.label(for: alias)
    }

    private static func isOtherEngineAlias(_ alias: String) -> Bool {
        SessionModelInfo.engine(forId: alias) != SessionModelInfo.claudeEngine
    }

    /// Whose allowance the session draws on, from the entry of the model it answers from next (a
    /// switch in flight first, then the live model, then the launch name). `claude_plan` for a name
    /// the catalogue has no entry for (a Claude alias, Default, an older server).
    public static func billing(
        _ session: Session, live: TranscriptStore.LiveSessionStatus?, catalog: SessionModelCatalog
    ) -> String {
        catalog.entry(currentAlias(session, live: live))?.billing ?? "claude_plan"
    }

    /// The entries a running session's picker lists: every Claude alias, and a route of another
    /// engine where it names the session's type (the session may move either way). Another
    /// machine's session offers the Claude aliases alone.
    public static func switchableModels(_ models: [SessionModelInfo], for session: Session) -> [SessionModelInfo] {
        let onDefaultMachine = (session.agent ?? MachineStore.defaultMachineSlug) == MachineStore.defaultMachineSlug
        return models.filter {
            !$0.restrictsSessionTypes || (onDefaultMachine && $0.fits(sessionType: session.sessionType))
        }
    }

    private static func pendingAlias(_ session: Session, live: TranscriptStore.LiveSessionStatus?) -> String? {
        if let live { return live.pendingModel }
        return session.pendingModel
    }
}

/// The folder a session works in, as the header names it.
public enum WorkingFolder {
    /// The last path segment: `/home/me/code/app/` is `app`. A path with no segment (`/`) names
    /// itself.
    public static func name(of path: String) -> String {
        var trimmed = Substring(path)
        while trimmed.last == "/" { trimmed = trimmed.dropLast() }
        guard let slash = trimmed.lastIndex(of: "/") else { return trimmed.isEmpty ? path : String(trimmed) }
        let last = trimmed[trimmed.index(after: slash)...]
        return last.isEmpty ? (trimmed.isEmpty ? path : String(trimmed)) : String(last)
    }
}
