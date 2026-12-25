import Foundation

/// Formats a raw Claude wire model id — what `Session.liveModel`/`SseStatusEvent.liveModel`
/// actually carries (e.g. `"claude-opus-4-8"`) — for display in the session header's model
/// badge.
///
/// Deliberately a SEPARATE vocabulary from `CreateSessionStore.modelDisplayLabels`: that table
/// maps the small `claude --model` LAUNCH alias set (`sonnet`/`opus`/`haiku`/`fable`) to a label,
/// and never sees a real wire id. Conflating the two would mean every current and future wire id
/// needs its own alias entry there, for a table that exists for an unrelated purpose.
public enum ModelDisplay {
    /// Short labels for the ids of the current models. Not
    /// exhaustive by design — `fallbackLabel` covers everything else — so a newly released model
    /// shows a readable, if slightly rougher, label rather than nothing at all.
    private static let knownLabels: [String: String] = [
        "claude-fable-5-1": "Fable 5.1",
        "claude-mythos-5-1": "Mythos 5.1",
        "claude-fable-5": "Fable 5",
        "claude-opus-5-6": "Opus 5.6",
        "claude-opus-5-5": "Opus 5.5",
        "claude-opus-5": "Opus 5",
        "claude-opus-4-8": "Opus 4.8",
        "claude-opus-4-7": "Opus 4.7",
        "claude-opus-4-6": "Opus 4.6",
        "claude-sonnet-5-6": "Sonnet 5.6",
        "claude-sonnet-5-5": "Sonnet 5.5",
        "claude-sonnet-5": "Sonnet 5",
        "claude-sonnet-4-6": "Sonnet 4.6",
        "claude-haiku-5-5": "Haiku 5.5",
        "claude-haiku-4-5": "Haiku 4.5",
    ]

    /// `nil` for a `nil` or empty wire id — the caller decides what to show before anything has
    /// been reported, which is a different question from "an id arrived that this table
    /// predates."
    public static func label(forWireId wireId: String?) -> String? {
        guard let wireId, !wireId.isEmpty else { return nil }
        let id = strippingContextSuffix(wireId)
        return knownLabels[id] ?? fallbackLabel(for: id)
    }

    /// Strips the `claude-` prefix and title-cases what is left, rather than showing the raw
    /// hyphenated wire string or hiding an id this table has not caught up to yet. The version
    /// digits at the end join with a dot (`claude-opus-5-7` reads `Opus 5.7`).
    private static func fallbackLabel(for wireId: String) -> String {
        let trimmed = strippingContextSuffix(wireId)
        let withoutPrefix = trimmed.hasPrefix("claude-") ? String(trimmed.dropFirst("claude-".count)) : trimmed
        let segments = withoutPrefix.split(separator: "-").map(String.init)
        let numberStart = segments.lastIndex { $0.first?.isNumber != true }.map { $0 + 1 } ?? 0
        let words = segments[..<numberStart].map { $0.capitalized }
        let version = segments[numberStart...].joined(separator: ".")
        return (words + (version.isEmpty ? [] : [version])).joined(separator: " ")
    }

    /// The id without a trailing `[1m]`-style context marker.
    static func strippingContextSuffix(_ wireId: String) -> String {
        guard wireId.hasSuffix("]"), let open = wireId.lastIndex(of: "[") else { return wireId }
        return String(wireId[..<open])
    }
}
