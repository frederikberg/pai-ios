import PAIKit
import SwiftUI

/// The Reports app, in two tabs. Reports: the caller's reports under the filters (unread only,
/// kind, family, search), unread first, then newest; the filters are kept on this iPhone. Open
/// items: everything that waits on the reader across reports and sessions. Swift port of
/// `ReportList.tsx`; a tap opens the report on top of this list.
struct ReportListScreen: View {
    enum Tab: String, CaseIterable, Identifiable {
        case reports = "Reports"
        case openItems = "Open items"
        var id: String { rawValue }
    }

    @Environment(AppEnvironment.self) private var environment
    @State private var tab: Tab = .reports
    @State private var searchText = ""
    @State private var confirmingDelete: DynamicReport?

    var body: some View {
        VStack(spacing: 0) {
            Picker("Show", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            if tab == .reports {
                reports
            } else {
                OpenItemsView()
            }
        }
        .paiScreenBackground()
        .navigationTitle("Reports")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .accessibilityIdentifier("reports-list-screen")
    }

    @ViewBuilder
    private var reports: some View {
        if let store = environment.connection?.reports {
            ReportListContent(store: store, searchText: $searchText, confirmingDelete: $confirmingDelete)
                // Again on every return from a report: it may have been read or deleted meanwhile.
                .task {
                    searchText = store.query.text
                    await store.load()
                }
                .confirmationDialog(
                    "Delete this report for good?",
                    isPresented: Binding(get: { confirmingDelete != nil }, set: { if !$0 { confirmingDelete = nil } }),
                    titleVisibility: .visible, presenting: confirmingDelete
                ) { report in
                    Button("Delete", role: .destructive) { Task { await store.delete(id: report.id) } }
                    Button("Cancel", role: .cancel) {}
                }
        } else {
            ProgressView().frame(maxHeight: .infinity)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if tab == .reports, let store = environment.connection?.reports {
                Menu {
                    Button("Mark all read", systemImage: "checkmark.circle") { Task { await store.markAllRead() } }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("List actions")
            }
        }
    }
}

/// The Reports tab: search, filter chips, and the rows.
private struct ReportListContent: View {
    @Environment(AppEnvironment.self) private var environment
    let store: ReportListStore
    @Binding var searchText: String
    @Binding var confirmingDelete: DynamicReport?

    var body: some View {
        List {
            Section {
                ReportFilterChips(store: store)
                    .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
            }
            rows
        }
        .listStyle(.plain)
        .searchable(text: $searchText, prompt: "Search reports")
        .onSubmit(of: .search) { search() }
        .onChange(of: searchText) { _, text in
            if text.isEmpty { search() }
        }
        .refreshable { await store.load() }
        .overlay { emptyState }
        .fixtureFact("reportsShown", String(store.shown.count))
    }

    private func search() {
        var next = store.query
        next.text = searchText
        Task { await store.setQuery(next) }
    }

    @ViewBuilder
    private var rows: some View {
        ForEach(store.shown) { report in
            Button {
                environment.router.push(.report(id: report.id))
            } label: {
                ReportRow(row: ReportListRow(report), createdAt: report.createdAt)
            }
            .accessibilityIdentifier("report-row-\(report.id)")
            .contextMenu {
                if !report.unread {
                    Button("Mark unread", systemImage: "circle.fill") { Task { await store.markUnread(id: report.id) } }
                }
                Button("Delete", systemImage: "trash", role: .destructive) { confirmingDelete = report }
            }
        }
        if store.hasMore {
            Button("Older reports") { Task { await store.loadMore() } }
                .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if store.isLoading && store.reports.isEmpty {
            ProgressView()
        } else if let error = store.errorMessage, store.reports.isEmpty {
            VStack(spacing: 8) {
                Text(error)
                    .font(PaiTypography.body.font)
                    .foregroundStyle(PaiPalette.Semantic.errorText)
                    .multilineTextAlignment(.center)
                Button("Retry") { Task { await store.load() } }
            }
            .padding(32)
        } else if store.hasLoaded && store.reports.isEmpty {
            Text(emptyText)
                .font(PaiTypography.body.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
                .multilineTextAlignment(.center)
                .padding(32)
        }
    }

    private var emptyText: String {
        store.query == ReportListQuery()
            ? "No reports yet. When a session or a scheduled run publishes one, it shows up here."
            : "No report matches these filters."
    }
}

/// Unread only, the two kinds and the families, as chips; a chosen chip is filled.
private struct ReportFilterChips: View {
    let store: ReportListStore

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip(unreadLabel, on: store.query.unreadOnly) { $0.unreadOnly.toggle() }
                chip("Session reports", on: store.query.kind == .session) { query in
                    query.kind = query.kind == .session ? nil : .session
                }
                chip("PAI reports", on: store.query.kind == .pai) { query in
                    query.kind = query.kind == .pai ? nil : .pai
                    if query.kind == nil { query.family = nil }
                }
                ForEach(store.facets?.families ?? []) { family in
                    chip(family.family, on: store.query.family == family.family) { query in
                        query.family = query.family == family.family ? nil : family.family
                    }
                }
            }
        }
        .accessibilityIdentifier("report-filters")
    }

    private var unreadLabel: String {
        guard let unread = store.facets?.unread, unread > 0 else { return "Unread" }
        return "Unread \(unread)"
    }

    private func chip(_ label: String, on: Bool, change: @escaping (inout ReportListQuery) -> Void) -> some View {
        Button {
            var next = store.query
            change(&next)
            Task { await store.setQuery(next) }
        } label: {
            Text(label)
                .font(PaiTypography.captionEmphasized.font)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .foregroundStyle(on ? Color.white : PaiPalette.Semantic.textPrimary)
                .background(on ? PaiPalette.primary500 : Color.clear, in: Capsule())
                .overlay(Capsule().strokeBorder(on ? PaiPalette.primary500 : PaiPalette.Semantic.borderStrong))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct ReportRow: View {
    let row: ReportListRow
    let createdAt: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(row.unread ? PaiPalette.primary500 : Color.clear)
                .frame(width: 8, height: 8)
                .padding(.top, 6)
                .accessibilityLabel(row.unread ? "Unread" : "")
            VStack(alignment: .leading, spacing: 3) {
                header
                Text(row.title)
                    .font(row.unread ? PaiTypography.bodyEmphasized.font : PaiTypography.body.font)
                    .foregroundStyle(PaiPalette.Semantic.textPrimary)
                    .lineLimit(2)
                if let lead = row.lead {
                    Text(lead)
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.textSecondary)
                        .lineLimit(1)
                }
                Text(factsLine)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text(row.chip)
                .font(PaiTypography.caption.font)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .foregroundStyle(PaiPalette.Semantic.accentText)
                .background(PaiPalette.Semantic.accentBackground, in: RoundedRectangle(cornerRadius: 4))
            if let source = row.source {
                Text(source)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
                    .lineLimit(1)
            }
        }
    }

    private var factsLine: String {
        guard let date = IsoTimestamp.date(from: createdAt) else { return row.facts }
        let day = date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
        return "\(day) · \(row.facts)"
    }
}
