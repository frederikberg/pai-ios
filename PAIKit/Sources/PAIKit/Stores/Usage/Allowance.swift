import Foundation

/// What a guest may still use, computed once: every place that speaks of a guest's budget says it
/// with ``sentence(now:timeZone:locale:)``, always by what is used of it, as the owner reads his
/// plan windows. The web and Android clients say the same.
public struct Allowance: Equatable, Sendable {
    /// In the order in which the first of two equally full budgets is named.
    public enum Budget: Int, Sendable, Comparable {
        case ultrafast, mistral, claude, fiveHours, week, modelWeek

        public static func < (lhs: Budget, rhs: Budget) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// What happens now that the month of ultra-fast is used up.
    public enum Spent: Equatable, Sendable { case economy, paused }

    /// From this share used, in percent, on much of a budget is used.
    public static let muchUsed = 80

    public let budget: Budget
    public let percentUsed: Int
    public let resetsAt: String?
    public let level: UsagePaceLevel?
    /// The model a scoped weekly cap is for.
    public let model: String?
    public let spent: Spent?
    /// The server's own word that the month of ultra-fast is running out.
    public let warned: Bool

    public init(
        budget: Budget, percentUsed: Int, resetsAt: String? = nil, level: UsagePaceLevel? = nil,
        model: String? = nil, spent: Spent? = nil, warned: Bool = false
    ) {
        self.budget = budget
        self.percentUsed = percentUsed
        self.resetsAt = resetsAt
        self.level = level
        self.model = model
        self.spent = spent
        self.warned = warned
    }

    /// A whole percent whose ends are honest: 0 only when nothing was used, 100 only when it is
    /// used up.
    public static func percentUsed(of used: Double) -> Int {
        if used <= 0 { return 0 }
        if used >= 100 { return 100 }
        return min(max(Int(used.rounded()), 1), 99)
    }

    public var isUsedUp: Bool { percentUsed >= 100 || spent != nil }

    /// Whether a place that is quiet otherwise speaks of this budget, and in a warm colour. The
    /// month of ultra-fast has the server's own verdict; the others go by the share and the pace.
    public var isMuchUsed: Bool {
        if isUsedUp { return true }
        if budget == .ultrafast { return warned }
        return percentUsed >= Self.muchUsed || level == .over || level == .farOver
    }

    // MARK: The budgets

    /// The month of ultra-fast.
    public static func ultrafast(_ share: GuestCreditShare) -> Allowance {
        let spent: Spent? =
            switch share.state {
            case "economy": .economy
            case "paused": .paused
            default: nil
            }
        return Allowance(
            budget: .ultrafast, percentUsed: spent == nil ? percentUsed(of: share.percent) : 100,
            resetsAt: share.resetsAt, level: share.level, spent: spent, warned: share.state != "ok")
    }

    public static func claude(_ share: GuestShare) -> Allowance {
        Allowance(
            budget: .claude, percentUsed: percentUsed(of: share.percent), resetsAt: share.resetsAt,
            level: share.level)
    }

    /// `nil` while there is neither a share to read nor a stop to tell.
    public static func mistral(_ guest: GuestMistralUsage) -> Allowance? {
        let open = guest.available != false
        if guest.share == nil && open { return nil }
        return Allowance(
            budget: .mistral, percentUsed: open ? percentUsed(of: guest.share?.percent ?? 0) : 100,
            resetsAt: guest.until ?? guest.share?.resetsAt, level: guest.share?.level ?? .farOver)
    }

    /// One of the plan's own windows.
    public static func window(_ row: UsageRow) -> Allowance {
        let budget: Budget =
            switch row.id {
            case "five_hour": .fiveHours
            case "seven_day": .week
            default: .modelWeek
            }
        return Allowance(
            budget: budget, percentUsed: percentUsed(of: row.utilization), resetsAt: row.resetsAt,
            level: row.level, model: row.model)
    }

    /// What limits a guest: the month of ultra-fast and the shares of the week, and the plan's own
    /// windows for one with no share of Claude's.
    public static func ofGuest(usage: Usage?, credit: GuestCreditShare?) -> [Allowance] {
        let claude = usage?.guest?.share.map(Allowance.claude)
        let windows = claude == nil ? (usage.map(UsageDisplay.rows) ?? []).map(Allowance.window) : []
        let shares = [credit.map(Allowance.ultrafast), usage?.guestMistral.flatMap(Allowance.mistral), claude]
        return shares.compactMap { $0 } + windows
    }

    /// The one a single line names: the most used, the hard stops first among equals.
    public static func tightest(_ allowances: [Allowance]) -> Allowance? {
        allowances.min { (-$0.percentUsed, $0.budget) < (-$1.percentUsed, $1.budget) }
    }

    // MARK: The words

    /// "1 January": the day the month of ultra-fast refills. The server's month turns over in UTC.
    public static func refillDay(_ resetsAt: String, timeZone: TimeZone = .gmt) -> String {
        guard let date = IsoTimestamp.date(from: resetsAt) else { return "the next month" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = timeZone
        formatter.dateFormat = "d MMMM"
        return formatter.string(from: date)
    }

    /// The one sentence about a budget: what is used, and what happens once all of it is.
    public func sentence(now: Date = Date(), timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        if budget == .ultrafast && isUsedUp {
            let day = resetsAt.map { Self.refillDay($0) } ?? "the next month"
            return spent == .paused
                ? "Ultra-fast: paused until \(day)" : "Ultra-fast: used up, a simpler model until \(day)"
        }
        // The guests' Claude share stops nothing when it is full, so it only ever says what is used.
        if isUsedUp && budget != .claude {
            let name =
                switch budget {
                case .mistral: "Mistral"
                case .fiveHours: "These 5 hours"
                case .modelWeek: model ?? ""
                default: "This week"
                }
            guard let date = resetsAt.flatMap(IsoTimestamp.date(from:)) else { return "\(name): used up" }
            return "\(name): used up until "
                + UsageMoment.text(date, now: now, timeZone: timeZone, locale: locale)
        }
        return switch budget {
        case .ultrafast: "Ultra-fast: \(percentUsed)% used this month"
        case .claude: "Claude: \(percentUsed)% used this week"
        case .mistral: "Mistral: \(percentUsed)% used this week"
        case .fiveHours: "\(percentUsed)% used in these 5 hours"
        case .week: "\(percentUsed)% used this week"
        case .modelWeek: "\(model ?? ""): \(percentUsed)% used this week"
        }
    }

    /// Where a share of the week is heading; `nil` once it is used up.
    public static func forecastLine(of share: GuestShare) -> String? {
        if share.percent >= 100 { return nil }
        guard let forecast = share.forecastPercent else { return "Too early in the week to say where it is heading." }
        return forecast <= 100
            ? "At this pace it lasts until the reset." : "At this pace it is used up before the reset."
    }
}
