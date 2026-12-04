import PAIKit
import SwiftUI

/// A session's open decisions, pinned above the transcript. Collapsed by default to one row —
/// "8 decisions · 5 open · 3 in your message · 1 blocks", All as recommended, and a chevron —
/// because every decision is drawn as a card in the reply that explains it; the pin only says
/// that something waits, and how much. Open, it lists one line per decision (a report's decisions
/// fold into one line that opens the report). Open or closed is kept per session on this
/// device. Swift port of `DecisionsBanner.tsx`. Draws nothing while nothing is open.
struct SessionDecisionsBanner: View {
    @Environment(AppEnvironment.self) private var environment
    let sessionID: String

    private static let maxHeight: CGFloat = 320
    /// The sessions whose pin is open, kept on this device.
    @AppStorage("decisionPinsOpen") private var openPins = ""

    var body: some View {
        if let store = environment.connection?.decisions, let drafts = environment.connection?.drafts {
            let decisions = store.decisions(forSession: sessionID)
            Group {
                if !decisions.isEmpty {
                    pin(decisions, store: store, drafts: drafts)
                        .background(BannerTone.accent.background, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(BannerTone.accent.border))
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("decisions-banner")
                }
            }
            .task(id: sessionID) { await store.refresh() }
        }
    }

    private var isOpen: Bool { openPins.split(separator: " ").contains(Substring(sessionID)) }

    private func toggle() {
        var ids = Set(openPins.split(separator: " ").map(String.init))
        if ids.contains(sessionID) { ids.remove(sessionID) } else { ids.insert(sessionID) }
        openPins = ids.sorted().joined(separator: " ")
    }

    @ViewBuilder
    private func pin(_ decisions: [Decision], store: DecisionsStore, drafts: DraftStore) -> some View {
        let summary = DecisionPinSummary(
            decisions: decisions,
            answers: AnswerLines.decisionAnswers(in: drafts.draftText(for: sessionID)))
        VStack(alignment: .leading, spacing: 0) {
            header(summary, decisions: decisions, store: store, drafts: drafts)
            if isOpen {
                Divider()
                content(decisions, store: store)
            }
        }
    }

    private func header(
        _ summary: DecisionPinSummary, decisions: [Decision], store: DecisionsStore, drafts: DraftStore
    ) -> some View {
        HStack(spacing: 6) {
            Button(action: toggle) {
                HStack(spacing: 6) {
                    Text(summary.headline).font(PaiTypography.bodyEmphasized.font)
                    if summary.open > 0 && summary.inMessage > 0 {
                        DecisionStateChip(text: "\(summary.open) open", tone: .accent)
                    }
                    if summary.inMessage > 0 {
                        DecisionStateChip(text: "\(summary.inMessage) in your message", tone: .amber)
                    }
                    if summary.blocking > 0 { DecisionStateChip(text: "\(summary.blocking) blocks", tone: .red) }
                    Spacer(minLength: 4)
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(.caption)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isOpen ? "Hide the decisions" : "Show the decisions")
            .accessibilityIdentifier("decisions-pin-toggle")
            if summary.open > 0 {
                Button("All as recommended") { store.writeAllRecommended(decisions, drafts: drafts) }
                    .font(PaiTypography.captionEmphasized.font)
                    .accessibilityIdentifier("decision-all-recommended")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    /// One line per decision; a report's decisions as one line that opens the report.
    @ViewBuilder
    private func content(_ decisions: [Decision], store: DecisionsStore) -> some View {
        let own = decisions.filter { $0.reportId == nil }
        let reports = DecisionsStore.groups(decisions.filter { $0.reportId != nil })
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(reports) { group in
                    reportLine(group, total: store.total(of: group))
                    Divider()
                }
                if !own.isEmpty { DecisionListView(decisions: own, offersAllRecommended: false) }
            }
        }
        .frame(maxHeight: Self.maxHeight)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func reportLine(_ group: DecisionGroup, total: Int?) -> some View {
        Button {
            if let id = group.reportId { environment.router.push(.report(id: id)) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "doc.richtext")
                Text("\(group.title) · \(group.openLine(total: total))")
                    .font(PaiTypography.body.font)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.right.square").font(.caption)
            }
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("decisions-pin-report")
    }
}
