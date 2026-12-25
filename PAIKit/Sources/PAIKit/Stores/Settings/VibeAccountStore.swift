import Foundation
import Observation

/// What `VibeAccountStore` needs from the API; `PaiApiClient` conforms structurally.
public protocol VibeAccountApiClient: Sendable {
    func getSessionModels() async throws -> SessionModelsResponse
}

extension PaiApiClient: VibeAccountApiClient {}

/// The VM's Mistral account that Vibe sessions draw on (owner only), read from the same answer
/// as the model catalogue. `account` stays `nil` where Vibe is not installed and from a server
/// that does not send it, and the card then draws nothing.
@MainActor
@Observable
public final class VibeAccountStore {
    public private(set) var account: VibeAccount?

    private let api: any VibeAccountApiClient

    public init(api: any VibeAccountApiClient) {
        self.api = api
    }

    /// A failed read keeps the last answer.
    public func load() async {
        guard let response = try? await api.getSessionModels() else { return }
        account = response.vibeAccount
    }
}

/// The words of the Mistral card, the same as the web's `VibeAccountCard`.
public enum VibeAccountPresenter {
    /// Percent used from which a window reads as nearly spent.
    public static let nearlySpentPct = 85.0

    public static let signedOutNotice = "Not signed in. Run pai-vibe login in a session on the VM."
    public static let paygOnWarning =
        "On: usage past the allowance is billed as money. Switch it off at mistral.ai to stop sessions at the limit instead."
    public static let paygOffNote = "A session stops when the allowance is used up."

    /// "Signed in" with the plan when the plan was read: `Signed in · Pro`.
    public static func signInText(_ account: VibeAccount) -> String {
        guard let plan = account.plan, !plan.isEmpty else { return "Signed in" }
        return "Signed in · \(plan)"
    }

    /// When a session last read the plan, `Plan read 25 Dec, 14:03`; says so when none has.
    public static func planReadNote(_ account: VibeAccount) -> String {
        guard let at = account.reportedAt, let date = IsoTimestamp.date(from: at) else {
            return "No session has read the plan yet"
        }
        return "Plan read \(stamp(date, format: "d MMM, HH:mm"))"
    }

    /// One allowance window: `42% used · resets Mon 09:00`. A window nobody has read says so; it
    /// is never 0%.
    public static func usageText(pct: Double?, resetsAt: String?) -> String {
        guard let pct else { return "Not read yet" }
        let used = "\(Int(pct.rounded()))% used"
        guard let resetsAt, let date = IsoTimestamp.date(from: resetsAt) else { return used }
        return "\(used) · resets \(stamp(date, format: "EEE HH:mm"))"
    }

    public static func isNearlySpent(_ pct: Double?) -> Bool {
        guard let pct else { return false }
        return pct >= nearlySpentPct
    }

    /// `On`, `Off` or `Unknown`.
    public static func paygText(_ payg: Bool?) -> String {
        switch payg {
        case true: "On"
        case false: "Off"
        case nil: "Unknown"
        }
    }

    private static func stamp(_ date: Date, format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}
