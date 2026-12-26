import PAIKit
import SwiftUI

/// The account's plan usage: `⏳ 55%/26% 18:20` — the five-hour window, the seven-day window, and
/// when the five-hour one resets, each window coloured by its own pace. Swift port of
/// `UsageBadge.tsx`, and the same three figures the statusline shows; renders nothing until the agent has reported (the caller already guards on
/// `usage` being non-nil, so this only ever formats real data).
///
/// All three earn their place for different reasons. The five-hour figure is the one that moves
/// while the user works. The reset time is what decides whether to start something now or wait —
/// the web keeps it even on its narrowest layout for that reason. The seven-day figure moves
/// slowly but is the one that ends a week early when it runs out, and a percentage with no window
/// named beside it is ambiguous about which of the two it is.
///
/// Which plan it shows follows the model the session answers from (`kind`): the Claude plan's two
/// windows, the Mistral plan's week and month, or none for a model paid per use.
struct PlanUsageBadge: View {
    let usage: Usage
    var kind: PlanBadgeKind = .claude

    var body: some View {
        switch kind {
        case .none:
            EmptyView()
        case .mistral:
            mistralBadge
        case .claude:
            claudeBadge
        }
    }

    @ViewBuilder
    private var mistralBadge: some View {
        if let guest = usage.guestMistral {
            GuestMistralUsageBadge(display: GuestMistralDisplay(guest))
        } else if let mistral = usage.mistral {
            MistralUsageBadge(display: MistralUsageDisplay(mistral))
        }
    }

    @ViewBuilder
    private var claudeBadge: some View {
        if let guest = usage.guest {
            GuestUsageBadge(display: GuestUsageDisplay(guest))
        } else if usage.fiveHour != nil || usage.sevenDay != nil {
            HStack(spacing: 4) {
                Image(systemName: "hourglass")
                    .foregroundStyle(PaiPalette.surface500)
                HStack(spacing: 0) {
                    Text(percent(usage.fiveHour)).foregroundStyle(color(usage.fiveHour))
                    Text("/").foregroundStyle(color(usage.sevenDay))
                    Text(percent(usage.sevenDay)).foregroundStyle(color(usage.sevenDay))
                }
                if let resetsAt {
                    Text(resetsAt).foregroundStyle(PaiPalette.surface500)
                }
            }
            .monospacedDigit()
            .accessibilityLabel(accessibilityLabel)
            .accessibilityIdentifier("plan-usage-badge")
        }
    }

    private func percent(_ window: UsageWindow?) -> String {
        guard let window else { return "–" }
        return "\(Int(window.utilization.rounded()))%"
    }

    /// 🚨 Through `IsoTimestamp`, never a bare `ISO8601DateFormatter` — this field arrives with
    /// six fractional digits and a numeric offset, which the default parser rejects outright.
    /// That rejection is a `nil`, indistinguishable here from the server never having sent a
    /// reset time, which is exactly why nothing reported it while the time was simply missing.
    private var resetsAt: String? {
        guard let iso = usage.fiveHour?.resetsAt, let date = IsoTimestamp.date(from: iso) else { return nil }
        return date.formatted(date: .omitted, time: .shortened)
    }

    private var accessibilityLabel: String {
        var parts = [
            "\(percent(usage.fiveHour)) of the 5-hour window\(paceSuffix(usage.fiveHour))",
            "\(percent(usage.sevenDay)) of the 7-day window\(paceSuffix(usage.sevenDay))",
        ]
        if let resetsAt { parts.append("5-hour window resets at \(resetsAt)") }
        return parts.joined(separator: ", ")
    }

    private func paceSuffix(_ window: UsageWindow?) -> String {
        window?.paceDescription.map { " (\($0))" } ?? ""
    }

    private func color(_ window: UsageWindow?) -> Color {
        (window?.paceTone ?? .neutral).color
    }
}

/// A guest's badge: what is used of the guests' share of the week, in the colour of its forecast,
/// and a red triangle beside it when the plan itself is nearly full. Draws nothing when it has
/// neither.
struct GuestUsageBadge: View {
    let display: GuestUsageDisplay

    var body: some View {
        if !display.isEmpty {
            HStack(spacing: 4) {
                Image(systemName: "hourglass")
                    .foregroundStyle(PaiPalette.surface500)
                if let allowance = display.allowance {
                    Text(allowance.sentence()).foregroundStyle(display.tone.color)
                }
                if display.showsPlanAlert {
                    Image(systemName: Sign.warning.symbol)
                        .foregroundStyle(PaiPalette.red500)
                }
            }
            .monospacedDigit()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(display.summary)
            .accessibilityIdentifier("plan-usage-badge")
        }
    }
}

/// The mark that says a figure is the Mistral plan's, not Claude's.
struct MistralMark: View {
    var body: some View {
        Text("M")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.orange)
            .frame(width: 16, height: 16)
            .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
            .accessibilityHidden(true)
    }
}

/// The Mistral plan for a session that runs on it: `M 1%/0.3% Fri 08:21` — the week, the month and
/// when the week resets, each figure in the colour of its own pace. A figure not read yet is a dash.
struct MistralUsageBadge: View {
    let display: MistralUsageDisplay

    var body: some View {
        HStack(spacing: 4) {
            MistralMark()
            HStack(spacing: 0) {
                Text(display.weekText).foregroundStyle(display.weekTone.color)
                Text("/").foregroundStyle(display.monthTone.color)
                Text(display.monthText).foregroundStyle(display.monthTone.color)
            }
            if let reset = display.resetText() {
                Text(reset).foregroundStyle(PaiPalette.surface500)
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(display.summary())
        .accessibilityIdentifier("plan-usage-badge")
    }
}

/// A guest's badge on a Mistral session: what is used of the guests' share of the Mistral week, and a
/// red triangle when the plan itself is nearly full. Mistral stops at the limit, and the sentence
/// then says until when.
struct GuestMistralUsageBadge: View {
    let display: GuestMistralDisplay

    var body: some View {
        if !display.isEmpty {
            HStack(spacing: 4) {
                Image(systemName: "hourglass")
                    .foregroundStyle(PaiPalette.surface500)
                if let allowance = display.allowance {
                    Text(allowance.sentence()).foregroundStyle(display.tone.color)
                }
                if display.showsPlanAlert {
                    Image(systemName: Sign.warning.symbol)
                        .foregroundStyle(PaiPalette.red500)
                }
            }
            .monospacedDigit()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(display.summary())
            .accessibilityIdentifier("plan-usage-badge")
        }
    }
}
