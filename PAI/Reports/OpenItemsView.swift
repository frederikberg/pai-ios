import PAIKit
import SwiftUI

/// Open items: everything that waits on the reader or is offered to him, across reports and
/// sessions, as the Reports app's second tab. "Needs you" holds the decisions and "You could" the
/// suggestions; in each, groups newest first and never folded: a report group for a report's
/// items, a session group for a session's free items, the new session's for the slot's. A group's
/// head names its owner and links to the report and the session; every item is an
/// ``OpenItemCard``. There is no composer here: picks are sent from the report or the session.
struct OpenItemsView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.listColumn) private var listColumn: Route?
    @State private var transferring: TransferSubject?
    @State private var dismissingAll: OpenItemGroup?

    var body: some View {
        Group {
            if let connection = environment.connection {
                content(connection.openItems)
                    .task { await connection.openItems.refresh() }
                    .refreshable { await connection.openItems.refresh() }
                    .onDisappear { connection.openItems.clearClosed() }
            } else {
                ProgressView()
            }
        }
        .sheet(item: $transferring) { TransferSheet(subject: $0) }
        .confirmationDialog(
            "Dismiss all?", isPresented: dismissAllBinding, titleVisibility: .visible, presenting: dismissingAll
        ) { group in
            Button("Dismiss \(group.items.count)", role: .destructive) {
                guard let store = environment.connection?.openItems else { return }
                Task { await store.dismissAll(in: group) }
            }
        } message: { group in
            Text(group.title)
        }
        .accessibilityIdentifier("open-items-screen")
    }

    private var dismissAllBinding: Binding<Bool> {
        Binding(get: { dismissingAll != nil }, set: { if !$0 { dismissingAll = nil } })
    }

    @ViewBuilder
    private func content(_ store: OpenItemsStore) -> some View {
        let sections = store.sections
        if sections.needsYou.isEmpty && sections.youCould.isEmpty {
            ScrollView {
                Text("Nothing is waiting on you.")
                    .font(PaiTypography.body.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
                    .frame(maxWidth: .infinity)
                    .padding(32)
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    section("Needs you", count: store.openDecisions, groups: sections.needsYou)
                    section("You could", count: store.openSuggestions, groups: sections.youCould)
                    footer(store)
                }
                .padding(12)
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, count: Int, groups: [OpenItemGroup]) -> some View {
        if !groups.isEmpty {
            Text("\(title.uppercased()) · \(count)")
                .font(PaiTypography.captionEmphasized.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
                .padding(.top, 4)
            ForEach(groups) { group in groupCard(group) }
        }
    }

    @ViewBuilder
    private func footer(_ store: OpenItemsStore) -> some View {
        let picked = OpenItemSummary(store.items).picked
        if picked > 0 {
            Text("\(picked) picked · sent from the report or the session")
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
        }
        if let error = store.errorMessage {
            Text(error)
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.errorText)
        }
    }

    // MARK: Groups

    private func groupCard(_ group: OpenItemGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            groupHead(group)
            ForEach(group.items) { item in
                OpenItemCard(item: item, onTransfer: { transferring = .item($0) })
            }
        }
        .padding(12)
        .background(BannerTone.accent.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(BannerTone.accent.border))
        .accessibilityIdentifier("open-items-group-\(group.id)")
    }

    private func groupHead(_ group: OpenItemGroup) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                Text(headTitle(group))
                    .font(PaiTypography.bodyEmphasized.font)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if group.blocks { DecisionStateChip(text: "blocks", tone: .red) }
            }
            Text(subtitle(group))
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
            groupLinks(group)
        }
    }

    private func headTitle(_ group: OpenItemGroup) -> String {
        switch group.kind {
        case .report: "Report: \(group.title)"
        case .session: "Session: \(group.title)"
        case .slot: group.title
        }
    }

    private func subtitle(_ group: OpenItemGroup) -> String {
        var parts: [String] = []
        switch group.kind {
        case .report:
            if let date = group.date { parts.append(Self.dayText(date)) }
            parts.append("owner \(ownerName(group.owner))")
        case .session(let owner):
            if owner.taskName != nil { parts.append("scheduled") }
            if let date = group.date { parts.append("last active \(Self.dayText(date))") }
        case .slot:
            parts.append("the next session you start")
        }
        return parts.joined(separator: " · ")
    }

    private func ownerName(_ owner: OpenItemOwner) -> String {
        switch owner.kind {
        case .session: owner.taskName ?? owner.sessionTitle ?? "a session"
        case .new: "New session"
        case .nobody, .unrecognized: "nobody"
        }
    }

    private static func dayText(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    private func groupLinks(_ group: OpenItemGroup) -> some View {
        HStack(spacing: 16) {
            if let reportId = group.reportId {
                Button("Open report") { environment.router.show(.report(id: reportId), from: listColumn) }
            }
            if let sessionId = group.owner.sessionId {
                Button("Open session") { environment.router.show(.session(id: sessionId), from: listColumn) }
            } else if group.owner.kind == .new {
                Button("New session") { environment.router.push(.createSession) }
            }
            Spacer()
            if group.items.contains(where: { $0.kind == .act }) {
                Button("Dismiss all") { dismissingAll = group }
                    .foregroundStyle(PaiPalette.Semantic.textSecondary)
            }
        }
        .font(PaiTypography.captionEmphasized.font)
    }
}

/// `.openItems`: Open items as a screen of its own, for the quick action.
struct OpenItemsScreen: View {
    var body: some View {
        OpenItemsView()
            .paiScreenBackground()
            .navigationTitle("Open items")
            .navigationBarTitleDisplayMode(.inline)
    }
}
