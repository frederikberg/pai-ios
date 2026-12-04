import PAIKit
import SwiftUI

/// Open items: "Needs you" — every open decision, grouped by session or by the report that holds
/// it, blocking groups first — above "You could" — every open could-act item of a report. A tap
/// on an answer writes the same line a card writes into that session's draft; a group's Send
/// them sends that session's draft as it stands. Reached from Apps' Open items row, its quick
/// action and route, and as the Reports app's second tab.
struct OpenItemsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var expanded: Set<String> = []
    @State private var otherFor: OpenReportItem?
    @State private var otherText = ""

    var body: some View {
        Group {
            if let connection = environment.connection {
                content(connection)
                    .task { await refresh(connection) }
                    .refreshable { await refresh(connection) }
            } else {
                ProgressView()
            }
        }
        .alert(
            "Do it, with a note", isPresented: Binding(get: { otherFor != nil }, set: { if !$0 { otherFor = nil } }),
            presenting: otherFor
        ) { row in
            TextField("What to do", text: $otherText)
            Button("Add to message") { write(otherText, for: row) }
            Button("Cancel", role: .cancel) {}
        } message: { row in
            Text(row.item.title)
        }
        .accessibilityIdentifier("open-items-screen")
    }

    private func refresh(_ connection: AppEnvironment.Connection) async {
        await connection.decisions.refresh()
        await connection.decisions.loadTotals(for: connection.decisions.groups)
        await connection.openItems.refresh()
    }

    @ViewBuilder
    private func content(_ connection: AppEnvironment.Connection) -> some View {
        let groups = connection.decisions.groups
        let acts = connection.openItems.acts
        if groups.isEmpty && acts.isEmpty {
            ScrollView {
                Text("Nothing is waiting on you.")
                    .font(PaiTypography.body.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
                    .frame(maxWidth: .infinity)
                    .padding(32)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !groups.isEmpty {
                        heading("Needs you")
                        ForEach(groups) { group in groupCard(group, connection: connection) }
                    }
                    if !acts.isEmpty {
                        heading("You could")
                        ForEach(acts) { row in actCard(row, connection: connection) }
                    }
                    if let error = connection.openItems.errorMessage {
                        Text(error)
                            .font(PaiTypography.caption.font)
                            .foregroundStyle(PaiPalette.Semantic.errorText)
                    }
                }
                .padding(12)
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text.uppercased())
            .font(PaiTypography.captionEmphasized.font)
            .foregroundStyle(PaiPalette.Semantic.textMuted)
            .padding(.top, 4)
    }

    // MARK: - Needs you

    private func groupCard(_ group: DecisionGroup, connection: AppEnvironment.Connection) -> some View {
        let isOpen = expanded.contains(group.id)
        let inMessage = OpenItemsStore.linesInDraft(sessionId: group.sessionId, drafts: connection.drafts)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if isOpen { expanded.remove(group.id) } else { expanded.insert(group.id) }
            } label: {
                groupHead(group, total: connection.decisions.total(of: group), inMessage: inMessage, isOpen: isOpen)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("open-items-group-\(group.id)")
            groupActions(group, inMessage: inMessage, connection: connection)
            if isOpen {
                Divider()
                DecisionListView(decisions: group.decisions)
            }
        }
        .background(BannerTone.accent.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(BannerTone.accent.border))
    }

    private func groupHead(_ group: DecisionGroup, total: Int?, inMessage: Int, isOpen: Bool) -> some View {
        let count = group.decisions.count
        let size =
            group.reportId != nil ? group.openLine(total: total) : (count == 1 ? "1 decision" : "\(count) decisions")
        let kind = group.reportId != nil ? "report" : group.taskName != nil ? "scheduled" : "session"
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(group.title) · \(size)")
                    .font(PaiTypography.bodyEmphasized.font)
                    .multilineTextAlignment(.leading)
                Text(inMessage > 0 ? "\(kind) · \(inMessage) in your message" : kind)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(inMessage > 0 ? PaiPalette.amber500 : PaiPalette.Semantic.textMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if group.blocks { DecisionStateChip(text: "blocks", tone: .red) }
            Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(.caption)
        }
        .padding(12)
        .contentShape(Rectangle())
    }

    private func groupActions(
        _ group: DecisionGroup, inMessage: Int, connection: AppEnvironment.Connection
    ) -> some View {
        HStack(spacing: 14) {
            if inMessage > 0 {
                Button("Send them") {
                    OpenItemsStore.sendDraft(
                        sessionId: group.sessionId, drafts: connection.drafts, outbox: connection.outbox)
                }
                .accessibilityIdentifier("open-items-send-\(group.id)")
            }
            if let reportId = group.reportId {
                Button("Open the report") { environment.router.push(.report(id: reportId)) }
            } else {
                Button("Open the session") { environment.router.push(.session(id: group.sessionId)) }
                Button("Continue in a new session") { continueInNewSession(group, connection: connection) }
                    .accessibilityIdentifier("open-items-continue-\(group.id)")
            }
        }
        .font(PaiTypography.captionEmphasized.font)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    /// Opens the new-session screen on the session's folder with a first line naming it; its
    /// open decisions move into the new session once the send has created it.
    private func continueInNewSession(_ group: DecisionGroup, connection: AppEnvironment.Connection) {
        if let folder = connection.sessions.session(withId: group.sessionId)?.workingDir {
            connection.drafts.selectWorkingDir(folder)
        }
        connection.drafts.setDraftText(key: DraftKey.newSession, text: "Continuing \u{201C}\(group.title)\u{201D}.")
        SessionContinuationRequest.shared.arm(.init(id: group.sessionId, title: group.title))
        environment.router.push(.createSession)
    }

    // MARK: - You could

    private func actCard(_ row: OpenReportItem, connection: AppEnvironment.Connection) -> some View {
        let drafted = connection.openItems.answerInDraft(row, drafts: connection.drafts)
        let busy = connection.openItems.busy.contains(row.id)
        return VStack(alignment: .leading, spacing: 8) {
            Text(row.item.title)
                .font(PaiTypography.bodyEmphasized.font)
            Button {
                environment.router.push(.report(id: row.report.id))
            } label: {
                Text(actSource(row))
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.accentText)
            }
            .buttonStyle(.plain)
            if let drafted {
                Text("In your message: \(drafted)")
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.amber500)
            }
            NoteInlineFlowLayout {
                DecisionOptionButton(label: "Do it", selected: drafted == "do it") {
                    write(drafted == "do it" ? nil : "do it", for: row)
                }
                DecisionOptionButton(label: "Todo", selected: false) {
                    Task { await connection.openItems.act(.todo, on: row) }
                }
                DecisionOptionButton(label: "Not for me", selected: false, muted: true) {
                    Task { await connection.openItems.act(.dismiss, on: row) }
                }
                DecisionOptionButton(label: "Other…", selected: drafted != nil && drafted != "do it", dashed: true) {
                    otherText = drafted == "do it" ? "" : drafted ?? ""
                    otherFor = row
                }
            }
            .disabled(busy)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PaiPalette.Semantic.raisedSurface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(drafted == nil ? PaiPalette.Semantic.borderDefault : DecisionTone.inMessage)
        )
        .accessibilityIdentifier("open-items-act-\(row.item.key)")
    }

    private func actSource(_ row: OpenReportItem) -> String {
        guard let date = IsoTimestamp.date(from: row.report.createdAt) else { return row.report.title }
        return "\(row.report.title) · \(date.formatted(.dateTime.day().month(.abbreviated)))"
    }

    private func write(_ answer: String?, for row: OpenReportItem) {
        guard let connection = environment.connection else { return }
        connection.openItems.write(answer, for: row, drafts: connection.drafts)
    }
}

/// `.openItems`: Open items as a screen of its own.
struct OpenItemsScreen: View {
    var body: some View {
        OpenItemsView()
            .paiScreenBackground()
            .navigationTitle("Open items")
            .navigationBarTitleDisplayMode(.inline)
    }
}
