import Foundation

/// How far a guest is through the month's ultra-fast allowance. `economy`: the allowance is used
/// and a simpler model answers; `paused`: no replies until `resetsAt`. No amount of money is in
/// it.
public struct GuestCreditShare: Codable, Sendable, Equatable {
    public let state: String
    /// Percent of the allowance used; may pass 100.
    public let percent: Double
    public let level: UsagePaceLevel
    public let resetsAt: String

    enum CodingKeys: String, CodingKey {
        case state, percent, level
        case resetsAt = "resets_at"
    }

    public init(state: String, percent: Double, level: UsagePaceLevel, resetsAt: String) {
        self.state = state
        self.percent = percent
        self.level = level
        self.resetsAt = resetsAt
    }
}

/// `GET /api/usage/credit` for a guest: their own share.
public struct GuestCredit: Codable, Sendable, Equatable {
    public let enabled: Bool
    public let share: GuestCreditShare?

    public init(enabled: Bool, share: GuestCreditShare?) {
        self.enabled = enabled
        self.share = share
    }
}

/// A guest's allowance in words: how much of the month is left.
public struct GuestCreditDisplay: Equatable, Sendable {
    public let share: GuestCreditShare

    public init(_ share: GuestCreditShare) { self.share = share }

    public var allowance: Allowance { .ultrafast(share) }

    public var percentLeft: Int { Allowance.percentLeft(of: share.percent) }

    public var tone: UsagePaceTone { share.state == "ok" ? .green : share.level.tone }

    /// The few words of the header and of the new-session screen.
    public var label: String { allowance.sentence() }

    /// What the month's card says below its bar: when it refills, or what happens now.
    public var cardNote: String {
        allowance.isUsedUp ? sentence() : "It refills on \(Allowance.refillDay(share.resetsAt))."
    }

    /// The whole sentence, with what happens next.
    public func sentence(timeZone: TimeZone = .gmt) -> String {
        let day = Allowance.refillDay(share.resetsAt, timeZone: timeZone)
        return switch share.state {
        case "paused": "Ultra-fast is paused until \(day). Your other chats work as usual."
        case "economy": "This month's Ultra-fast is used up. A simpler model answers until \(day)."
        default: "\(percentLeft)% of this month's Ultra-fast is left. It refills on \(day)."
        }
    }

    public static let title = "Ultra-fast this month"
    public static let note = "Ultra-fast is the quick chat with web search. Your other chats do not count against it."
}
