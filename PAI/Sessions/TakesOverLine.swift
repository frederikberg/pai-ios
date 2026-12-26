import PAIKit
import SwiftUI

/// The one muted line on the New Session screen while the slot holds something: "Takes over: 2
/// reports · 3 items". A tap opens the list of what the next session takes over, each with its own
/// Transfer.
struct TakesOverLine: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var listing = false

    private var line: String? {
        guard let connection = environment.connection else { return nil }
        return SlotTakeover.line(items: connection.openItems.items, reports: connection.slotReports.reports)
    }

    var body: some View {
        Group { button }
            .task { await environment.connection?.slotReports.refresh() }
    }

    @ViewBuilder
    private var button: some View {
        if let line {
            Button {
                listing = true
            } label: {
                HStack(spacing: 4) {
                    Text(line)
                    Image(systemName: "chevron.right").font(.caption2)
                    Spacer(minLength: 0)
                }
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Lists what the next session takes over")
            .accessibilityIdentifier("takes-over-line")
            .sheet(isPresented: $listing) { SlotContentsSheet() }
        }
    }
}

/// What the slot holds, one row per parked report and per free item, each with Transfer (the shared
/// sheet) to move it to a session, to nobody (reports) or leave it where it is.
struct SlotContentsSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var transferring: TransferSubject?

    private var contents: SlotContents {
        guard let connection = environment.connection else { return SlotContents(items: [], reports: []) }
        return SlotContents(items: connection.openItems.items, reports: connection.slotReports.reports)
    }

    var body: some View {
        let slot = contents
        NavigationStack {
            List {
                if slot.isEmpty {
                    Text("Nothing is parked for the next session.")
                        .foregroundStyle(PaiPalette.Semantic.textMuted)
                }
                ForEach(slot.reports) { report in reportRow(report) }
                ForEach(slot.freeItems) { item in itemRow(item) }
            }
            .navigationTitle("Takes over")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(
                item: $transferring,
                onDismiss: { Task { await environment.connection?.slotReports.refresh() } }
            ) { TransferSheet(subject: $0) }
        }
        .accessibilityIdentifier("takes-over-list")
    }

    private func reportRow(_ report: SlotContents.ReportEntry) -> some View {
        row(
            icon: Sign.reports.symbol, title: report.title,
            detail: report.openItems == 1 ? "1 open item" : "\(report.openItems) open items",
            subject: .report(id: report.id, title: report.title, owner: OpenItemOwner(kind: .new)))
    }

    private func itemRow(_ item: OpenItem) -> some View {
        row(icon: Sign.question.symbol, title: "\(item.label ?? "") \(item.title)", detail: nil, subject: .item(item))
    }

    private func row(icon: String, title: String, detail: String?, subject: TransferSubject) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(PaiPalette.Semantic.textMuted)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(2)
                if let detail {
                    Text(detail).font(PaiTypography.caption.font).foregroundStyle(PaiPalette.Semantic.textMuted)
                }
            }
            Spacer(minLength: 8)
            Button("Transfer") { transferring = subject }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("takes-over-transfer")
        }
    }
}
