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
        // A Hermes session names its route, not the provider's model id its replies report.
        if let alias = live?.model ?? session.model, isHermesAlias(alias) { return aliasLabel(alias) }
        let wireId = live?.liveModel ?? session.liveModel
        if let label = catalog.versionLabel(forWireId: wireId) ?? ModelDisplay.label(forWireId: wireId) {
            return label
        }
        if let alias = live?.model ?? session.model {
            return catalog.versionLabel(forAlias: alias) ?? aliasLabel(alias)
        }
        return canSwitch(session) ? "Default" : nil
    }

    /// An alias or wire id as a person reads it. A Hermes route the picker's catalogue did not
    /// label (`SessionModelInfo.label`) reads "Hermes · Kimi".
    public static func aliasLabel(_ alias: String) -> String {
        if isHermesAlias(alias) {
            return "Hermes · \(alias.dropFirst(SessionModelInfo.hermesIdPrefix.count).capitalized)"
        }
        return CreateSessionStore.modelDisplayLabels[alias] ?? UltraFastModelInfo.label(for: alias)
    }

    private static func isHermesAlias(_ alias: String) -> Bool {
        SessionModelInfo.engine(forId: alias) == SessionModelInfo.hermesEngine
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
