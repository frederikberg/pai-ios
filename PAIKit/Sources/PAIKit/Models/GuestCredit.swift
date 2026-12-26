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

    /// Rounded up, so "0% left" only ever means nothing is left.
    public var percentLeft: Int { max(0, Int((100 - share.percent).rounded(.up))) }

    public var tone: UsagePaceTone { share.state == "ok" ? .green : share.level.tone }

    /// "1 January": the day it refills.
    public func refillDay(timeZone: TimeZone = .current) -> String {
        guard let date = IsoTimestamp.date(from: share.resetsAt) else { return "the next month" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = timeZone
        formatter.dateFormat = "d MMMM"
        return formatter.string(from: date)
    }

    /// The few words that fit a header.
    public func label(timeZone: TimeZone = .current) -> String {
        switch share.state {
        case "paused": "Paused until \(refillDay(timeZone: timeZone))"
        case "economy": "Simpler model"
        default: "\(percentLeft)% left"
        }
    }

    /// The whole sentence, with what happens next.
    public func sentence(timeZone: TimeZone = .current) -> String {
        let day = refillDay(timeZone: timeZone)
        return switch share.state {
        case "paused": "Ultra-fast is paused until \(day). Your other chats work as usual."
        case "economy": "This month's Ultra-fast is used up. A simpler model answers until \(day)."
        default: "\(percentLeft)% of this month's Ultra-fast is left. It refills on \(day)."
        }
    }

    public static let title = "Ultra-fast this month"
    public static let note = "Ultra-fast is the quick chat with web search. Your other chats do not count against it."
}
