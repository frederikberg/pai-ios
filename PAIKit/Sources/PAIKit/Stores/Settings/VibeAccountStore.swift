import Foundation
import Observation

/// What `VibeAccountStore` needs from the API; `PaiApiClient` conforms structurally.
public protocol VibeAccountApiClient: Sendable {
    func getSessionModels() async throws -> SessionModelsResponse
    func getVibeAuth() async throws -> VibeAuth
    func startVibeLogin() async throws -> VibeAuth
    func cancelVibeLogin() async throws -> VibeAuth
    func vibeLogout() async throws -> VibeAuth
}

extension PaiApiClient: VibeAccountApiClient {}

/// What a `VibeAccount` snapshot means for the sign-in block and its four places. The agent
/// decides every verdict (`signedIn`, `signInLost`); nothing here re-derives one.
public enum VibeSignInPredicates {
    /// Poll cadence while an attempt runs; otherwise the account is read at the idle cadence.
    public static let activePollNanos: UInt64 = 3_000_000_000
    public static let idlePollNanos: UInt64 = 60_000_000_000

    /// Vibe is installed and no Mistral route can open now.
    public static func needsSignIn(_ account: VibeAccount?) -> Bool {
        guard let account else { return false }
        return !account.signedIn
    }

    /// A sign-in that once worked is gone: the app-wide prompt shows exactly while this holds.
    public static func isLost(_ account: VibeAccount?) -> Bool {
        account?.signInLost == true
    }

    /// The agent has not judged the sign-in yet (`health` absent or null, no attempt running):
    /// nothing may claim the VM is signed out, and nothing may offer to start a sign-in.
    public static func isChecking(_ account: VibeAccount?) -> Bool {
        guard let account else { return false }
        return account.health == nil && !account.signedIn && account.login == nil
    }

    public static func pollInterval(_ account: VibeAccount?) -> UInt64 {
        account?.login != nil ? activePollNanos : idlePollNanos
    }

    /// The app-wide prompt shows while the sign-in is lost, except where the session's own banner
    /// is already on screen: one block at a time.
    public static func promptShows(account: VibeAccount?, sessionBannerShown: Bool) -> Bool {
        isLost(account) && !sessionBannerShown
    }

    /// Whether a session on `model` is blocked by the Mistral sign-in: its model is one of the
    /// Mistral plan routes the agent names (`planModels`, offered or not). An agent that names
    /// none: a Vibe route on the Mistral plan, or one the catalogue no longer lists (Mistral
    /// routes leave it while the sign-in is not ok).
    public static func sessionNeedsSignIn(model: String?, models: [SessionModelInfo], account: VibeAccount?) -> Bool {
        guard needsSignIn(account), let model,
            SessionModelInfo.engine(forId: model) == SessionModelInfo.vibeEngine
        else { return false }
        if let planModels = account?.planModels { return planModels.contains(model) }
        guard let entry = models.first(where: { $0.id == model }) else { return true }
        return entry.billing == "mistral_plan"
    }

    /// What the sign-in block offers right now.
    public enum ActionState: Equatable {
        case signIn
        case starting
        /// The agent has not judged the sign-in yet: a line, no button.
        case checking
        /// An attempt was approved and the agent is finishing the sign-in: no controls.
        case finishing
        /// An attempt is in flight: its link, code and Cancel.
        case waiting(VibeLogin)
        case signedIn
    }

    public static func actionState(account: VibeAccount, busy: Bool) -> ActionState {
        if let login = account.login { return login.finishing == true ? .finishing : .waiting(login) }
        if account.signedIn { return .signedIn }
        if isChecking(account) { return .checking }
        return busy ? .starting : .signIn
    }

    /// How long the code stays valid: `Valid for 9 min`, `Valid for under a minute`, `Expired`.
    public static func validityText(_ login: VibeLogin, now: Date) -> String {
        guard let expires = IsoTimestamp.date(from: login.expiresAt) else { return "" }
        let seconds = expires.timeIntervalSince(now)
        if seconds <= 0 { return "Expired" }
        if seconds < 60 { return "Valid for under a minute" }
        return "Valid for \(Int((seconds / 60).rounded(.up))) min"
    }
}

/// The VM's Mistral account that Vibe sessions draw on (owner only): its sign-in, the plan and its
/// quota. One instance serves the Settings card, the Vibe-session banner, the picker row and the
/// app-wide prompt. `account` stays `nil` where Vibe is not installed and from a server that does
/// not send it, and every surface then draws nothing.
@MainActor
@Observable
public final class VibeAccountStore {
    public private(set) var account: VibeAccount?
    /// A start, cancel or sign-out is in flight from this device.
    public private(set) var busy = false
    /// The last refusal of one of those, cleared when the next begins.
    public private(set) var actionError: String?
    /// Counts the times the sign-in flipped between signed in and not: what the model catalogue
    /// depends on, so every screen holding one reloads it when this changes.
    public private(set) var signInRevision = 0
    /// A Vibe session's own sign-in banner is on screen, so the app-wide prompt stays down. Set
    /// by the screen that shows the banner.
    public var sessionBannerShown = false

    private let api: any VibeAccountApiClient
    private var pollTask: Task<Void, Never>?

    public init(api: any VibeAccountApiClient) {
        self.api = api
    }

    /// Reads the account with the model catalogue (the plan card). A failed read keeps the last
    /// answer.
    public func load() async {
        guard let response = try? await api.getSessionModels() else { return }
        adopt(response.vibeAccount)
    }

    private func adopt(_ fresh: VibeAccount?) {
        if let old = account, let fresh, old.signedIn != fresh.signedIn { signInRevision += 1 }
        account = fresh
    }

    /// Reads the sign-in state alone. A failed read keeps the last answer: a pod that cannot answer
    /// is no evidence about the sign-in.
    public func refresh() async {
        guard let fetched = try? await api.getVibeAuth() else { return }
        adopt(fetched.account)
    }

    /// Idempotent. The cadence follows the last answer, so a link appearing mid-poll is picked up
    /// within seconds.
    public func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                guard !Task.isCancelled else { return }
                try? await Task.sleep(nanoseconds: VibeSignInPredicates.pollInterval(self.account))
            }
        }
    }

    public func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    /// An account still unjudged is read again first: starting a code on a machine that is signed
    /// in would leave a stray attempt behind.
    public func startLogin() async {
        if VibeSignInPredicates.isChecking(account) {
            await refresh()
            if VibeSignInPredicates.isChecking(account) { return }
        }
        await act("Could not start the sign-in") { try await $0.startVibeLogin() }
    }

    public func cancelLogin() async { await act("Could not cancel the sign-in") { try await $0.cancelVibeLogin() } }

    public func logout() async { await act("Could not sign out") { try await $0.vibeLogout() } }

    private func act(_ failure: String, _ call: (any VibeAccountApiClient) async throws -> VibeAuth) async {
        busy = true
        actionError = nil
        defer { busy = false }
        do {
            adopt(try await call(api).account)
        } catch {
            actionError = (error as? PaiError)?.userMessage ?? failure
        }
    }
}

/// The words of the Mistral card, the same as the web's `VibeAccountCard`.
public enum VibeAccountPresenter {
    /// Percent used from which a window reads as nearly spent.
    public static let nearlySpentPct = 85.0

    /// The status line of the card while no Mistral route can open.
    public static func signedOutText(_ account: VibeAccount) -> String {
        if VibeSignInPredicates.isChecking(account) { return checkingText }
        return account.health == .rejected ? "Mistral is rejecting this VM's sign-in" : "Not signed in to Mistral"
    }

    /// The headline of the app-wide prompt: a sign-in that worked is gone.
    public static func lostHeadline(_ account: VibeAccount) -> String {
        account.health == .rejected ? "Mistral is rejecting this VM's sign-in" : "Mistral is signed out on the VM"
    }
    public static let finishingText = "Finishing the sign-in…"
    public static let lostDetail = "Vibe sessions cannot run until you sign in again."
    public static let checkingText = "Checking the Mistral sign-in…"

    public static func sessionHeadline(_ account: VibeAccount) -> String {
        VibeSignInPredicates.isChecking(account) ? "Mistral sign-in" : "Mistral sign-in needed"
    }

    public static func sessionDetail(_ account: VibeAccount) -> String {
        VibeSignInPredicates.isChecking(account)
            ? "This session runs on your Mistral plan."
            : "This session runs on your Mistral plan. Sign in, then send the message again."
    }
    public static let paygOnWarning =
        "On: usage past the allowance is billed as money. Switch it off at mistral.ai to stop sessions at the limit instead."
    public static let paygOffNote = "A session stops when the allowance is used up."

    /// "Signed in" with the plan when the plan was read: `Signed in · Pro`.
    public static func signInText(_ account: VibeAccount) -> String {
        guard let plan = account.plan, !plan.isEmpty else { return "Signed in" }
        return "Signed in · \(plan)"
    }

    /// When the sign-in first worked, `26 Dec`; `nil` while there is none and from an agent that does
    /// not say.
    public static func signedInSinceText(_ account: VibeAccount) -> String? {
        guard let at = account.signedInAt, let date = IsoTimestamp.date(from: at) else { return nil }
        return stamp(date, format: "d MMM")
    }

    /// Whether the server holds a key for Mistral's API (ultra-fast sessions and the plan's API
    /// allowance use it), read from the connections; `nil` while they are unread or list no Mistral key.
    public static func apiKeyText(_ connections: [ServiceConnection]?) -> String? {
        guard let credential = connections?.first(where: { $0.id == "mistral" })?.credential else { return nil }
        return credential.set ? "Set" : "Not set"
    }

    public static let apiKeyNote =
        "Ultra-fast sessions on Mistral and the plan's API allowance use it; the Mistral service card holds it."

    /// Under the sign-in's age: why an age is all there is to show.
    public static let signedInSinceNote =
        "Mistral does not say when a sign-in ends; PAI checks it daily and asks you to sign in again when it lapses."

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
        let used = "\(MistralUsageDisplay.percentText(pct)) used"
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
