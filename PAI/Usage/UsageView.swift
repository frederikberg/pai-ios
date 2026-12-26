import PAIKit
import SwiftUI

extension UsagePaceTone {
    /// Each window is painted by its own distance from its steady-pace line (the server computes
    /// it and picks the steps); a window with no line is neutral rather than a guessed colour.
    /// iOS paints yellow and orange with the system colours because `PaiPalette` has no
    /// asset-catalog colorsets for them.
    var color: Color {
        switch self {
        case .green: return PaiPalette.green500
        case .yellow: return .yellow
        case .orange: return .orange
        case .red: return PaiPalette.red500
        case .neutral: return PaiPalette.surface500
        }
    }
}

/// Plan usage: the 5-hour, 7-day and per-model weekly windows, each against the even pace to its
/// reset. Swift port of `UsageApp.tsx`; the pace itself is the server's.
struct UsageView: View {
    @Environment(UsageStore.self) private var store
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        content(store)
            .navigationTitle("Usage")
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("usage-screen")
            .task { await store.load() }
            .task { await environment.refreshOffer() }
    }

    @ViewBuilder
    private func content(_ store: UsageStore) -> some View {
        if store.isLoading && store.usage == nil {
            ProgressView()
        } else if let error = store.errorMessage, store.usage == nil {
            VStack(spacing: 8) {
                Text(error)
                    .font(PaiTypography.body.font)
                    .foregroundStyle(PaiPalette.Semantic.errorText)
                    .multilineTextAlignment(.center)
                Button("Retry") { Task { await store.load() } }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(32)
        } else if let guest = store.guestDisplay {
            guestList(guest)
        } else if store.rows.isEmpty {
            Text("Plan usage unknown — no agent has reported recently.")
                .font(PaiTypography.body.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(32)
        } else {
            List(store.rows) { row in
                UsageRowView(row: row)
                    .listRowSeparator(.hidden)
                    .padRowGround()
            }
            .listStyle(.plain)
            .refreshable { await store.load() }
        }
    }

    /// A guest's page: their shared part of the week first, the plan's own windows underneath.
    private func guestList(_ guest: GuestUsageDisplay) -> some View {
        List {
            if let credit = environment.offer.creditDisplay {
                Section {
                    GuestCreditCard(display: credit).padRowGround()
                } footer: {
                    Text(GuestCreditDisplay.note)
                }
                .listRowSeparator(.hidden)
            }
            Section { GuestShareCard(display: guest).padRowGround() }
                .listRowSeparator(.hidden)
            if store.rows.isEmpty {
                Text("Plan usage unknown — no agent has reported recently.")
                    .font(PaiTypography.body.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
            } else {
                Section {
                    ForEach(store.rows) { row in
                        UsageRowView(row: row).listRowSeparator(.hidden).padRowGround()
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(GuestUsageDisplay.underneathTitle)
                        Text(GuestUsageDisplay.underneathNote).font(.caption).textCase(nil)
                    }
                }
            }
        }
        .listStyle(.plain)
        .refreshable { await store.load() }
        .fixtureFact("usageGuest", guest.percentText ?? "none")
    }
}

/// A guest's month of ultra-fast: what is left of it, when it refills and what happens when it is
/// used up. Never an amount of money.
private struct GuestCreditCard: View {
    let display: GuestCreditDisplay

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(GuestCreditDisplay.title).font(PaiTypography.bodyEmphasized.font)
                Spacer()
                Text("\(display.percentLeft)% left")
                    .font(PaiTypography.panelTitle.font)
                    .monospacedDigit()
                    .foregroundStyle(display.tone.color)
            }
            bar
            Text(display.sentence()).font(PaiTypography.body.font)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("usage-credit")
    }

    /// The fill is what is left, so it runs out as the month is used.
    private var bar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(PaiPalette.surface500.opacity(0.2))
                Capsule()
                    .fill(display.tone.color)
                    .frame(width: geo.size.width * CGFloat(min(display.percentLeft, 100)) / 100)
            }
        }
        .frame(height: 14)
    }
}

/// A guest's own bar: the guests' common share of the plan's week in plain words, what its colour
/// means and what the warning sign means. Nothing stops when it is full.
private struct GuestShareCard: View {
    let display: GuestUsageDisplay

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let share = display.guest.share {
                HStack(alignment: .firstTextBaseline) {
                    Text(GuestUsageDisplay.shareTitle).font(PaiTypography.bodyEmphasized.font)
                    Spacer()
                    Text(display.percentText ?? "")
                        .font(PaiTypography.panelTitle.font)
                        .monospacedDigit()
                        .foregroundStyle(display.tone.color)
                }
                bar(share)
                Text(display.explanation(of: share)).font(PaiTypography.body.font)
                Text(display.forecastLine(of: share))
                    .font(PaiTypography.body.font)
                    .foregroundStyle(display.tone.color)
                Text("\(GuestUsageDisplay.colourLegend) \(resetLine(share))")
                    .font(.caption)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
            } else {
                Text(GuestUsageDisplay.unknownShare)
                    .font(PaiTypography.body.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
            }
            if display.showsPlanAlert {
                Label(display.alertNote, systemImage: "exclamationmark.triangle.fill")
                    .font(PaiTypography.body.font)
                    .foregroundStyle(PaiPalette.red500)
            } else {
                Text(GuestUsageDisplay.alertHint)
                    .font(.caption)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
            }
        }
        .padding(.vertical, 6)
        .accessibilityIdentifier("usage-guest-share")
    }

    private func bar(_ share: GuestShare) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(PaiPalette.surface500.opacity(0.2))
                Capsule()
                    .fill(display.tone.color)
                    .frame(width: geo.size.width * CGFloat(min(max(share.percent, 0), 100) / 100))
            }
        }
        .frame(height: 14)
        .accessibilityElement()
        .accessibilityLabel("\(Int(share.percent.rounded()))% of the guests' share used")
    }

    private func resetLine(_ share: GuestShare) -> String {
        guard let date = IsoTimestamp.date(from: share.resetsAt) else { return "" }
        return "Resets \(date.formatted(date: .abbreviated, time: .shortened))."
    }
}

private struct UsageRowView: View {
    let row: UsageRow

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.label)
                    .font(PaiTypography.bodyEmphasized.font)
                Spacer()
                Text("\(Int(row.utilization.rounded()))%")
                    .font(PaiTypography.panelTitle.font)
                    .monospacedDigit()
                    .foregroundStyle(row.tone.color)
            }
            bar
            Text(row.paceDescription ?? "No pace available for this window.")
                .font(PaiTypography.body.font)
                .foregroundStyle(row.tone.color)
            if let forecast = row.forecast {
                Text(forecast)
                    .font(PaiTypography.body.font)
                    .foregroundStyle(row.tone.color)
            }
            Text(resetLine)
                .font(PaiTypography.body.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("usage-row-\(row.id)")
    }

    /// The fill is the used share; the tick is the even-pace line.
    private var bar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(PaiPalette.surface500.opacity(0.2))
                Capsule()
                    .fill(PaiPalette.primary500)
                    .frame(width: geo.size.width * clamped(row.utilization))
                if let line = row.linePercent {
                    Rectangle()
                        .fill(PaiPalette.Semantic.textMuted)
                        .frame(width: 2, height: 14)
                        .offset(x: geo.size.width * clamped(line) - 1)
                }
            }
        }
        .frame(height: 14)
    }

    private func clamped(_ percent: Double) -> CGFloat {
        CGFloat(min(max(percent, 0), 100) / 100)
    }

    private var resetLine: String {
        guard let iso = row.resetsAt, let date = IsoTimestamp.date(from: iso) else { return "Not started" }
        return "Resets \(date.formatted(date: .abbreviated, time: .shortened))"
    }
}
