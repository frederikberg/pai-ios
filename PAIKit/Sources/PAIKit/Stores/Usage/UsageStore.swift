import Foundation
import Observation

public protocol UsageApiClient: Sendable {
    func getUsage() async throws -> Usage
}

extension PaiApiClient: UsageApiClient {}

/// One plan window as the Usage screen shows it. Everything a view needs is a value here, so the
/// decisions are proven on Linux rather than read out of a view.
public struct UsageRow: Equatable, Sendable, Identifiable {
    public let id: String
    public let label: String
    /// Percent (0-100) of the window consumed — a PERCENT, the same unit as `linePercent`.
    public let utilization: Double
    /// Where the even-pace line sits now, in percent of the window; `nil` when no line is known.
    public let linePercent: Double?
    public let tone: UsagePaceTone
    /// "15 points over a steady pace of 25%"; `nil` when no line is known.
    public let paceDescription: String?
    /// "At this rate it is full Thu 22:40, 20 hours before it resets."; `nil` without a forecast.
    public let forecast: String?
    public let resetsAt: String?
    /// The server's colour for the window.
    public var level: UsagePaceLevel? = nil
    /// The model a scoped weekly cap is for.
    public var model: String? = nil

    /// The window's name as a guest reads it.
    public var guestName: String {
        switch id {
        case "five_hour": "These 5 hours"
        case "seven_day": "This week"
        default: "This week, large model (\(model ?? ""))"
        }
    }

    /// Where a steady pace would have left the window now.
    public var steadyLeft: Double? { linePercent.map { min(max(100 - $0, 0), 100) } }
}

public enum UsageDisplay {
    /// Plan-wide windows first, then each per-model weekly cap (e.g. Fable). A window the agent
    /// did not report has no row.
    public static func rows(_ usage: Usage) -> [UsageRow] {
        var rows: [UsageRow] = []
        if let window = usage.fiveHour { rows.append(row(id: "five_hour", label: "5-hour", window)) }
        if let window = usage.sevenDay { rows.append(row(id: "seven_day", label: "7-day", window)) }
        for scoped in usage.sevenDayModels ?? [] {
            var capped = row(id: "model:\(scoped.model)", label: "7-day \(scoped.model)", scoped)
            capped.model = scoped.model
            rows.append(capped)
        }
        return rows
    }

    private static func row<W: PacedWindow>(id: String, label: String, _ window: W) -> UsageRow {
        return UsageRow(
            id: id, label: label, utilization: window.utilization,
            linePercent: window.pace?.linePercent, tone: window.paceTone,
            paceDescription: window.paceDescription, forecast: window.paceForecast(),
            resetsAt: window.resetsAt, level: window.pace?.level)
    }
}

/// What a guest's usage screens say, in the words of the web's: what is left of the guests' share in
/// the colour of its forecast, a warning sign when the plan itself is nearly full, and the panel's
/// sentences.
public struct GuestUsageDisplay: Equatable, Sendable {
    public let guest: GuestUsage

    public init(_ guest: GuestUsage) { self.guest = guest }

    /// Neither a number nor a warning: the badge draws nothing.
    public var isEmpty: Bool { guest.share == nil && guest.planAlert.isEmpty }

    public var showsPlanAlert: Bool { !guest.planAlert.isEmpty }

    public var allowance: Allowance? { guest.share.map(Allowance.claude) }

    public var tone: UsagePaceTone { guest.share?.level.tone ?? .neutral }

    private var warning: String { guest.planAlert.map(\.words).joined(separator: " and ") }

    /// The badge's spoken form and tooltip.
    public var summary: String {
        var parts: [String] = []
        if let share = guest.share, let allowance {
            parts.append("\(allowance.sentence()), of the part all guests share")
            if let forecast = Allowance.forecastLine(of: share) { parts.append(String(forecast.dropLast())) }
        }
        if showsPlanAlert { parts.append("The plan itself is nearly full: \(warning)") }
        return parts.joined(separator: ". ")
    }

    public static let shareTitle = "Guests’ share of the week"
    /// The same card's title once the Mistral share stands beside it.
    public static let claudeShareTitle = "Claude: guests’ share of the week"
    public static let unknownShare = "The guests’ share is unknown for now."
    public static let underneathTitle = "The plan underneath"
    public static let underneathNote = "Everyone who works on it shares these limits."
    public static let alertHint =
        "A warning sign appears beside the number when the plan itself is nearly full, whatever the guests’ share says."

    public func explanation(of share: GuestShare) -> String {
        "All guests together may use \(Int(share.limitPercent.rounded()))% of the plan’s week. This bar is how much of that is left for every guest together, you included. Nothing stops when it is used up; the bar turns red."
    }

    /// What the colour means; the reset time is put after it by the screen.
    public static let colourLegend =
        "The number’s colour is that forecast: green is on track, yellow and orange are heading for the limit, red is over it."

    public var alertNote: String {
        "The plan itself is nearly full: \(warning). Even if the guests’ share has room left, work may slow down or stop for everybody until it resets."
    }
}

/// The account's plan usage, app-wide: the Usage app, the session header's badge and the
/// new-session screen's badge all read this one store. Swift port of `UsageApp.tsx`.
@MainActor
@Observable
public final class UsageStore {
    public private(set) var usage: Usage?
    public private(set) var isLoading = true
    public private(set) var errorMessage: String?

    public var rows: [UsageRow] { usage.map(UsageDisplay.rows) ?? [] }

    /// Set only while the signed-in person is a guest.
    public var guestDisplay: GuestUsageDisplay? { usage?.guest.map(GuestUsageDisplay.init) }

    /// The owner's Mistral plan; `nil` while Vibe is not installed and from a server that predates it.
    public var mistralDisplay: MistralUsageDisplay? { usage?.mistral.map(MistralUsageDisplay.init) }

    /// A guest's share of the Mistral week; `nil` for the owner and from a server that predates it.
    public var guestMistralDisplay: GuestMistralDisplay? { usage?.guestMistral.map(GuestMistralDisplay.init) }

    private let api: UsageApiClient

    public init(api: UsageApiClient) {
        self.api = api
    }

    /// A quiet re-read for the badge shown beside a session and on the new-session screen: no
    /// loading state, and a failed read keeps the last figures, since stale beats none.
    public func refresh() async {
        guard let fresh = try? await api.getUsage() else { return }
        usage = fresh
    }

    /// Re-reads on a fixed cadence until the calling task is cancelled; a screen showing the
    /// badge runs this from its `.task`.
    public func poll(every interval: Duration = .seconds(30)) async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: interval)
        }
    }

    public func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            usage = try await api.getUsage()
        } catch {
            errorMessage = (error as? PaiError)?.userMessage ?? "Could not load plan usage"
        }
    }
}
