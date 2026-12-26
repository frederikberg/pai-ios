import PAIKit
import SwiftUI

/// What goes along with the first message sent from the New Session screen: the reports and
/// questions the person put there, one row each with its button to take it off, and nothing at all
/// while there is none. A report's row opens the report, a question's its card in place.
struct GoesAlongBlock: View {
    /// Opens a report; the screen leaves first, being a sheet.
    let openReport: (String) -> Void

    @Environment(AppEnvironment.self) private var environment
    @Environment(DraftStore.self) private var drafts
    @State private var unfolded: String?
    @State private var transferring: OpenItem?
    @State private var rowsHeight: CGFloat = 0

    /// Above this the rows scroll, so the composer stays on screen.
    private static let maxRowsHeight: CGFloat = 220

    private var store: GoesAlongStore? { environment.connection?.goesAlong }

    private var draft: String { drafts.draft(for: DraftKey.newSession).text }

    var body: some View {
        VStack(spacing: 0) {
            if let store, !store.things.isEmpty {
                block(store)
            }
        }
        .task {
            await store?.refresh()
            await environment.connection?.openItems.refresh()
        }
        .sheet(item: $transferring) { TransferSheet(subject: .item($0)) }
    }

    private func block(_ store: GoesAlongStore) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(store)
            ScrollView {
                rows(store)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { rowsHeight = $0 }
            }
            .frame(height: min(rowsHeight, Self.maxRowsHeight))
            .scrollBounceBehavior(.basedOnSize)
            addToMessage(store)
        }
        .background(PaiPalette.Semantic.raisedSurface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(PaiPalette.Semantic.borderDefault))
        .readableColumn()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("goes-along")
    }

    private func header(_ store: GoesAlongStore) -> some View {
        HStack(spacing: 8) {
            Text("Goes along with your message")
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
            if store.things.count > 1 {
                Button("Take all off") {
                    let things = store.things
                    Task { await store.takeOffWithUndo(things) }
                }
                .font(PaiTypography.captionEmphasized.font)
                .accessibilityIdentifier("goes-along-take-all-off")
            }
        }
        .frame(minHeight: 36)
        .padding(.horizontal, 12)
    }

    private func rows(_ store: GoesAlongStore) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(store.reports) { report in
                row(
                    sign: .reports, title: report.title,
                    line: GoesAlongStore.reportLine(store.items(inReport: report.id), draft: draft),
                    thing: .report(report.id), open: { openReport(report.id) })
            }
            ForEach(store.items) { item in
                row(
                    sign: .question, title: item.title,
                    line: GoesAlongStore.questionLine(item, draft: draft),
                    thing: .item(item.id), open: { unfolded = unfolded == item.id ? nil : item.id })
                if unfolded == item.id {
                    OpenItemCard(item: item, onTransfer: { transferring = $0 })
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                }
            }
        }
    }

    private func row(sign: Sign, title: String, line: String, thing: GoesAlongThing, open: @escaping () -> Void)
        -> some View
    {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(spacing: 10) {
                    Image(systemName: sign.symbol).foregroundStyle(sign.color)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(PaiTypography.body.font)
                            .foregroundStyle(PaiPalette.Semantic.textPrimary)
                            .lineLimit(1)
                        Text(line)
                            .font(PaiTypography.caption.font)
                            .foregroundStyle(PaiPalette.Semantic.textMuted)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                Task { await store?.takeOffWithUndo([thing]) }
            } label: {
                Image(systemName: Sign.takeOff.symbol)
                    .foregroundStyle(PaiPalette.Semantic.textSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(Sign.takeOff.name): \(title)")
            .accessibilityIdentifier("goes-along-take-off")
        }
    }

    private func addToMessage(_ store: GoesAlongStore) -> some View {
        let shown = store.reports.flatMap { store.items(inReport: $0.id) } + store.items
        return HStack {
            Spacer()
            AddToMessageButton(items: shown, owner: OpenItemOwner(kind: .new), canWrite: true, quiet: true)
        }
        .padding(.horizontal, 12)
    }
}
