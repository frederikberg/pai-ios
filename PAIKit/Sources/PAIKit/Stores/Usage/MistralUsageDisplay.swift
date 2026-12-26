import Foundation

/// Which plan figures a session's header (and the new-session screen) shows, by whose allowance the
/// session's model draws on.
public enum PlanBadgeKind: Equatable, Sendable {
    /// The Claude plan's 5-hour and 7-day windows, or a guest's share of them.
    case claude
    /// The Mistral plan's week and month, or a guest's share of them.
    case mistral
    /// A model paid per use: no plan figure, its own spend counter instead.
    case none

    /// `billing` is a model entry's own (`claude_plan`, `mistral_plan`, `api`); one this build does
    /// not know reads as the Claude plan, as a name the catalogue lacks does.
    public init(billing: String?) {
        switch billing {
        case "mistral_plan": self = .mistral
        case "api": self = .none
        default: self = .claude
        }
    }
}

extension PlanBadgeKind {
    /// Whether this plan has anything to show in `usage`, so a caller leaves out the button around
    /// an empty badge: a model paid per use has no plan figure, and a Mistral session shows nothing
    /// while the server sent no Mistral figures.
    public func shows(_ usage: Usage) -> Bool {
        switch self {
        case .none: false
        case .claude: true
        case .mistral: usage.mistral != nil || usage.guestMistral.map { !GuestMistralDisplay($0).isEmpty } == true
        }
    }
}

/// The Mistral plan as the Usage screen and the session header say it. Everything is the server's
/// figure in the web's words; a figure not read yet is a dash or "Not read yet", never 0.
public struct MistralUsageDisplay: Equatable, Sendable {
    public let mistral: MistralUsage

    public init(_ mistral: MistralUsage) { self.mistral = mistral }

    /// A plan percentage as a person reads it: whole numbers from 1 up, one decimal under 1,
    /// `<0.1%` below 0.05, because the plan reports many decimals and its week is small. `nil` is a
    /// dash.
    public static func percentText(_ percent: Double?) -> String {
        guard let percent else { return "–" }
        if percent >= 1 { return "\(Int(percent.rounded()))%" }
        if percent < 0.05 { return percent > 0 ? "<0.1%" : "0%" }
        return String(format: "%.1f%%", percent)
    }

    public var weekText: String { Self.percentText(mistral.week?.utilization) }
    public var monthText: String { Self.percentText(mistral.month?.utilization) }
    public var weekTone: UsagePaceTone { mistral.week?.paced?.paceTone ?? .neutral }
    public var monthTone: UsagePaceTone { mistral.month?.paced?.paceTone ?? .neutral }

    /// When the week resets (`Fri 08:21`), in the phone's own zone; `nil` while none is known.
    public func resetText(now: Date = Date(), timeZone: TimeZone = .current, locale: Locale = .current) -> String? {
        guard let date = mistral.week?.resetsAt.flatMap(IsoTimestamp.date(from:)) else { return nil }
        return UsageMoment.text(date, now: now, timeZone: timeZone, locale: locale)
    }

    /// The badge's spoken form and what a long press says.
    public func summary(now: Date = Date(), timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        let plan = mistral.plan.map { " (\($0))" } ?? ""
        let weekPace = mistral.week?.paced?.paceDescription.map { " (\($0))" } ?? ""
        let monthPace = mistral.month?.paced?.paceDescription.map { " (\($0))" } ?? ""
        var text = "Mistral plan\(plan): \(weekText) of the week\(weekPace), \(monthText) of the month\(monthPace)"
        if let reset = resetText(now: now, timeZone: timeZone, locale: locale) {
            text += " — the week resets \(reset)"
        }
        return text + ". " + readSentence(now: now, timeZone: timeZone, locale: locale)
    }

    /// `Read 08:22.` / `Read 08:22, may be out of date.` / `Not read yet.`
    public func readSentence(now: Date = Date(), timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        guard let date = mistral.reportedAt.flatMap(IsoTimestamp.date(from:)) else { return "Not read yet." }
        let stale = mistral.stale == true ? ", may be out of date" : ""
        return "Read " + UsageMoment.text(date, now: now, timeZone: timeZone, locale: locale) + stale + "."
    }

    /// The Usage screen's Mistral heading: `Mistral · Pro`.
    public var title: String { mistral.plan.map { "Mistral · \($0)" } ?? "Mistral" }

    /// One window of the plan as a card: its figure, the pace line and where it heads, or why there
    /// is no figure.
    public struct Row: Equatable, Sendable, Identifiable {
        public let id: String
        public let label: String
        public let percentText: String
        /// 0-100 for the bar; `nil` when the window was not read.
        public let fraction: Double?
        public let linePercent: Double?
        public let tone: UsagePaceTone
        public let paceDescription: String?
        public let forecast: String?
        public let resetsAt: String?
        /// There is no figure: the card says "Not read yet", never 0%.
        public let isNotRead: Bool
        /// What the missing figure needs, where that is known.
        public let why: String?
    }

    /// The Vibe allowance's week and month, then the plan's separate API allowance.
    public var rows: [Row] {
        [
            row("mistral-week", "Week", mistral.week, why: nil),
            row("mistral-month", "Month", mistral.month, why: nil),
            row(
                "mistral-api", "API allowance this month", mistral.apiMonth,
                why:
                    "Needs the Mistral API key (Settings → Providers & keys); until then only sessions’ own reports feed the plan figures."
            ),
        ]
    }

    private func row(_ id: String, _ label: String, _ window: MistralUsageWindow?, why: String?) -> Row {
        guard let paced = window?.paced else {
            return Row(
                id: id, label: label, percentText: "–", fraction: nil, linePercent: nil, tone: .neutral,
                paceDescription: nil, forecast: nil, resetsAt: window?.resetsAt, isNotRead: true, why: why)
        }
        return Row(
            id: id, label: label, percentText: Self.percentText(paced.utilization), fraction: paced.utilization,
            linePercent: paced.pace?.linePercent, tone: paced.paceTone, paceDescription: paced.paceDescription,
            forecast: paced.paceForecast(), resetsAt: paced.resetsAt, isNotRead: false, why: nil)
    }

    /// What happens when the allowance is used up.
    public var paygSentence: String {
        switch mistral.payg {
        case true: "Pay-as-you-go is on: usage past the allowance is billed as money."
        case false: "Pay-as-you-go is off: usage stops when the allowance is used up."
        case nil: "Pay-as-you-go: not known yet."
        }
    }

    /// How much of their part of the week the guests used, in a sentence.
    public var guestsSentence: String {
        guard let share = mistral.guestShare else { return "The guests’ Mistral share is unknown for now." }
        return
            "Guests used \(Int(share.percent.rounded()))% of their \(Int(share.limitPercent.rounded()))% of the Mistral week."
    }

    /// `Mistral read Fri 08:22, older than 15 minutes`; `nil` before any reading.
    public func readLine(now: Date = Date(), timeZone: TimeZone = .current, locale: Locale = .current) -> String? {
        guard let date = mistral.reportedAt.flatMap(IsoTimestamp.date(from:)) else { return nil }
        let stale = mistral.stale == true ? ", older than 15 minutes" : ""
        return "Mistral read " + UsageMoment.text(date, now: now, timeZone: timeZone, locale: locale) + stale
    }
}

/// What a guest's screens say of the guests' share of the Mistral week: one number in the colour of
/// its forecast, a warning sign when the plan itself is nearly full, and the panel's sentences. Unlike
/// Claude's, Mistral stops at the limit.
public struct GuestMistralDisplay: Equatable, Sendable {
    public let guest: GuestMistralUsage

    public init(_ guest: GuestMistralUsage) { self.guest = guest }

    /// The guests' Mistral chats are stopped until the week resets.
    public var isStopped: Bool { guest.available == false }

    public var showsPlanAlert: Bool { !guest.planAlert.isEmpty }

    /// Neither a number, a warning nor a stop: the badge draws nothing.
    public var isEmpty: Bool { guest.share == nil && !showsPlanAlert && !isStopped }

    public var percentText: String? { guest.share.map { "\(Int($0.percent.rounded()))%" } }

    public var tone: UsagePaceTone { guest.share?.level.tone ?? .neutral }

    private static func word(_ key: String) -> String {
        switch key {
        case "week": "its week"
        case "month": "its month"
        default: "one of its limits"
        }
    }

    private var alertWords: String { guest.planAlert.map(Self.word).joined(separator: " and ") }

    /// `The guests’ Mistral share is used up until Fri 08:21`, the one wording of the picker and the
    /// usage screen; `nil` while Mistral is on offer.
    public func stoppedSentence(now: Date = Date(), timeZone: TimeZone = .current, locale: Locale = .current)
        -> String?
    {
        guard isStopped else { return nil }
        let until = guest.until.flatMap(IsoTimestamp.date(from:)).map {
            " until " + UsageMoment.text($0, now: now, timeZone: timeZone, locale: locale)
        }
        return "The guests’ Mistral share is used up" + (until ?? "")
    }

    /// The badge's spoken form and what a long press says.
    public func summary(now: Date = Date(), timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        var parts: [String] = []
        if let stopped = stoppedSentence(now: now, timeZone: timeZone, locale: locale) { parts.append(stopped) }
        if let share = guest.share {
            parts.append("Guests have used \(Int(share.percent.rounded()))% of their shared part of the Mistral week")
        }
        if showsPlanAlert { parts.append("The Mistral plan itself is nearly full: \(alertWords)") }
        return parts.joined(separator: ". ")
    }

    public static let shareTitle = "Mistral: guests’ share of the week"
    public static let unknownShare = "The guests’ Mistral share is unknown for now."
    public static let alertHint =
        "A warning sign appears beside the number when the Mistral plan itself is nearly full, whatever the guests’ share says."
    public static let colourLegend =
        "The number’s colour is that forecast: green is on track, yellow and orange are heading for the limit, red is over it."

    public func explanation(of share: GuestShare) -> String {
        "All guests together may use \(Int(share.limitPercent.rounded()))% of the Mistral plan’s week. This bar is how much of that is used, by every guest together, you included. When it is full, Mistral chats stop for the guests until it refills; Claude chats are not affected."
    }

    public func forecastLine(of share: GuestShare) -> String {
        guard let forecast = share.forecastPercent else { return "Too early in the week to say where it is heading." }
        return "At this pace the guests will have used about \(Int(forecast.rounded()))% of it by the reset."
    }

    public var alertNote: String {
        "The Mistral plan itself is nearly full: \(alertWords). Even if the guests’ share has room left, work may slow down or stop for everybody until it resets."
    }
}
