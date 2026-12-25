import Foundation

/// Whether a running session's live model differs from what its name means now: the catalogue's
/// `model_id` against the id the transcript last reported. A live model of another family says a
/// switch is under way, not that this name moved, so it reads as in step.
public struct ModelStaleness: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// The name now means something newer than the session runs.
        case update
        /// The name now means something older.
        case back
    }

    public let kind: Kind
    /// The version the name means now, e.g. `5.6`.
    public let target: String
    /// The model the session actually runs, as a person reads it: `Opus 5.5`.
    public let running: String

    /// The picker row of the session's own name: `Opus · update to 5.6`.
    public func rowLabel(name: String) -> String {
        "\(name) · \(kind == .update ? "update to" : "back to") \(target)"
    }

    /// The line under the picker: a switch re-reads the conversation, which is billed in full.
    public func note(name: String) -> String {
        "This session still runs \(running); \(name) now means \(target). "
            + "Changing it mid-session re-reads the whole conversation at full price."
    }

    public init?(entry: SessionModelInfo?, liveModel: String?) {
        guard let entry, entry.engine == SessionModelInfo.claudeEngine,
            let now = entry.modelId, !now.isEmpty, let liveModel, !liveModel.isEmpty,
            Self.family(liveModel) == Self.family(now), Self.base(liveModel) != Self.base(now)
        else { return nil }
        var kind = Kind.update
        let wanted = Self.wireVersion(now)
        if let live = Self.wireVersion(liveModel), let wanted {
            for i in 0..<max(live.count, wanted.count) {
                let a = i < live.count ? live[i] : 0
                let b = i < wanted.count ? wanted[i] : 0
                if a != b {
                    kind = a > b ? .back : .update
                    break
                }
            }
        }
        self.kind = kind
        if let version = entry.versionLabel, !version.isEmpty {
            target = String(version.split(separator: " ").last ?? Substring(version))
        } else {
            target = wanted.map { $0.map(String.init).joined(separator: ".") } ?? now
        }
        running = ModelDisplay.label(forWireId: liveModel) ?? liveModel
    }

    /// `[5, 6]` for `claude-opus-5-6`, a dated snapshot or a `[1m]` id included; `nil` for an id of
    /// another shape.
    static func wireVersion(_ id: String) -> [Int]? {
        let parts = base(id).split(separator: "-").map(String.init)
        guard parts.count == 3 || parts.count == 4, parts[0] == "claude", isLetters(parts[1]) else { return nil }
        let digits = parts[2...]
        guard digits.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
            digits.dropFirst().allSatisfy({ $0.count <= 2 })
        else { return nil }
        return digits.compactMap { Int($0) }
    }

    private static func isLetters(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isASCII && $0.isLetter }
    }

    private static func family(_ id: String) -> String? {
        let parts = id.split(separator: "-")
        guard parts.count > 2, parts[0] == "claude", isLetters(String(parts[1])) else { return nil }
        return String(parts[1])
    }

    /// The id without a `[1m]` marker or a `-YYYYMMDD` snapshot date.
    private static func base(_ id: String) -> String {
        var text = ModelDisplay.strippingContextSuffix(id)
        if let dash = text.lastIndex(of: "-") {
            let tail = text[text.index(after: dash)...]
            if tail.count == 8, tail.allSatisfy({ $0.isASCII && $0.isNumber }) { text = String(text[..<dash]) }
        }
        return text
    }
}
