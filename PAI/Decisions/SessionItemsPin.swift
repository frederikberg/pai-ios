import PAIKit
import SwiftUI

/// A session's open items, pinned above its transcript, or the slot's above the New Session
/// composer. Folded to one row by default: "12 open · 3 decisions · 9 suggestions · 2 picked · 1
/// blocks", Add to message and Show. Open, it lists at most half the container, scrolling, with
/// rows drawn lazily: free items first, then one sub-head per report (a tap opens the report); one
/// line per item (label, title, state), and a tap unfolds its card in place, one at a time. Above
/// ten items a filter row appears. Open or folded is kept per owner on this device. Draws nothing
/// while nothing is open.
struct SessionItemsPin: View {
    enum Owner: Equatable {
        case session(String)
        case slot

        var key: String {
            switch self {
            case .session(let id): id
            case .slot: "slot"
            }
        }
    }

    @Environment(AppEnvironment.self) private var environment
    @AppStorage("itemPinsOpen") private var openPins = ""
    @State private var filter: OpenItemPinFilter = .all
    @State private var expandedID: String?
    @State private var transferring: OpenItem?

    let owner: Owner
    /// Replaces the headline of the folded row (the New Session screen's "Takes over" line).
    var foldedLine: String?

    private var store: OpenItemsStore? { environment.connection?.openItems }

    private var scope: [OpenItem] {
        guard let store else { return [] }
        switch owner {
        case .session(let id): return store.items(ofSession: id)
        case .slot: return store.slotItems
        }
    }

    private var isOpen: Bool { openPins.split(separator: " ").contains(Substring(owner.key)) }

    /// Who the lines go to: the owner the items carry, or the slot.
    private func addTarget(_ items: [OpenItem]) -> OpenItemOwner {
        if let first = items.first { return first.owner }
        switch owner {
        case .session(let id): return OpenItemOwner(kind: .session, sessionId: id)
        case .slot: return OpenItemOwner(kind: .new)
        }
    }

    var body: some View {
        let items = scope
        let summary = OpenItemSummary(items)
        Group {
            if summary.open > 0 {
                VStack(alignment: .leading, spacing: 0) {
                    header(items, summary: summary)
                    if isOpen {
                        Divider()
                        list(items, summary: summary)
                    }
                }
                .background(BannerTone.accent.background, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(BannerTone.accent.border))
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("items-pin")
            } else if let foldedLine {
                Text(foldedLine)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
            }
        }
        .task { await store?.refresh() }
        .sheet(item: $transferring) { TransferSheet(subject: .item($0)) }
    }

    private func toggle() {
        var ids = Set(openPins.split(separator: " ").map(String.init))
        if ids.contains(owner.key) { ids.remove(owner.key) } else { ids.insert(owner.key) }
        openPins = ids.sorted().joined(separator: " ")
    }

    // MARK: Header

    private func header(_ items: [OpenItem], summary: OpenItemSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: toggle) {
                HStack(spacing: 6) {
                    Text(foldedLine ?? summary.headline)
                        .font(PaiTypography.bodyEmphasized.font)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Text(isOpen ? "Hide" : "Show").font(PaiTypography.captionEmphasized.font)
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(.caption)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("items-pin-toggle")
            HStack {
                let target = addTarget(items)
                AddToMessageButton(items: items, owner: target, canWrite: target.hasLiveComposer)
                Spacer()
            }
        }
        .padding(12)
    }

    // MARK: List

    private func list(_ items: [OpenItem], summary: OpenItemSummary) -> some View {
        let rows = OpenItemPinRow.rows(for: items, filter: filter, keeping: expandedID)
        let compact = rows.count <= 6 && expandedID == nil && summary.open <= OpenItemPinFilter.rowThreshold
        return Group {
            if compact {
                rowStack(rows, items: items, summary: summary)
            } else {
                ScrollView { rowStack(rows, items: items, summary: summary) }
                    .containerRelativeFrame(.vertical) { length, _ in length * 0.5 }
            }
        }
    }

    private func rowStack(_ rows: [OpenItemPinRow], items: [OpenItem], summary: OpenItemSummary) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if summary.open > OpenItemPinFilter.rowThreshold { filterRow }
            if summary.decisions > 0 && items.contains(where: { $0.kind == .decision && $0.pick == nil }) {
                Button("All as recommended") { Task { await store?.pickAllRecommended(items) } }
                    .font(PaiTypography.captionEmphasized.font)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("items-all-recommended")
            }
            ForEach(rows) { row in
                rowView(row)
                Divider()
            }
        }
    }

    private var filterRow: some View {
        Picker("Show", selection: $filter) {
            ForEach(OpenItemPinFilter.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder private func rowView(_ row: OpenItemPinRow) -> some View {
        switch row {
        case .reportHead(let report): reportHead(report)
        case .item(let item): itemRow(item)
        }
    }

    private func reportHead(_ report: OpenItemReport) -> some View {
        Button {
            environment.router.push(.report(id: report.id))
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "doc.richtext")
                Text(report.title)
                    .font(PaiTypography.captionEmphasized.font)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.right.square").font(.caption)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("items-pin-report")
    }

    @ViewBuilder private func itemRow(_ item: OpenItem) -> some View {
        let isExpanded = expandedID == item.id
        VStack(alignment: .leading, spacing: 8) {
            Button {
                expandedID = isExpanded ? nil : item.id
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.label ?? "").font(PaiTypography.bodyEmphasized.font)
                    Text(item.title)
                        .font(PaiTypography.body.font)
                        .lineLimit(isExpanded ? nil : 1)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if item.blocks { DecisionStateChip(text: "blocks", tone: .red) }
                    if item.pick != nil { DecisionStateChip(text: "picked", fill: DecisionTone.inMessage) }
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right").font(.caption)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("items-pin-row-\(item.label ?? item.id)")
            if isExpanded {
                OpenItemCard(item: item, onTransfer: { transferring = $0 })
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
