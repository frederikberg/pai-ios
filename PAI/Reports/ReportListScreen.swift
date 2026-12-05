import PAIKit
import SwiftUI

/// The Reports app, in two tabs. Reports: the caller's reports in one view (Inbox, Unread,
/// Archive) under the type filter and search, newest first; view and filter are kept on this
/// iPhone. Open items: everything that waits on the reader across reports and sessions. Swift port of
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
                ForEach(Tab.allCases) { Text(title(of: $0)).tag($0) }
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

    /// "Reports · 7" (unread, not archived) and "Open items · 4 + 96"; a zero count is left out.
    private func title(of tab: Tab) -> String {
        switch tab {
        case .reports:
            let unread = environment.connection?.reports.facets?.unread ?? 0
            return unread > 0 ? "Reports · \(unread)" : "Reports"
        case .openItems:
            return environment.connection?.openItems.tabTitle ?? "Open items"
        }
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

/// The Reports tab: the view (Inbox, Unread, Archive), the type filter, search, and the rows.
private struct ReportListContent: View {
    @Environment(AppEnvironment.self) private var environment
    let store: ReportListStore
    @Binding var searchText: String
    @Binding var confirmingDelete: DynamicReport?
    @State private var showingFilter = false

    var body: some View {
        List {
            Section {
                controls
                    .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                if !store.query.types.isEmpty {
                    activeFilter
                        .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 4, trailing: 12))
                }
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
        .sheet(isPresented: $showingFilter) {
            ReportFilterSheet(store: store)
                .presentationDetents([.medium, .large])
        }
        .fixtureFact("reportsShown", String(store.shown.count))
    }

    private func search() {
        var next = store.query
        next.text = searchText
        Task { await store.setQuery(next) }
    }

    private var viewBinding: Binding<ReportListView> {
        Binding(
            get: { store.query.view },
            set: { view in
                var next = store.query
                next.view = view
                Task { await store.setQuery(next) }
            })
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Picker("View", selection: viewBinding) {
                ForEach(ReportListView.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("report-view")
            Button {
                showingFilter = true
            } label: {
                Label(filterLabel, systemImage: "line.3.horizontal.decrease")
                    .font(PaiTypography.captionEmphasized.font)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("report-filter")
        }
    }

    private var filterLabel: String {
        store.query.types.isEmpty ? "Filter" : "Filter · \(store.query.types.count)"
    }

    /// "Showing: PAI reports, ai" and the way to clear it.
    private var activeFilter: some View {
        HStack(spacing: 6) {
            Text("Showing: " + store.query.types.map(ReportTypeName.of).joined(separator: ", "))
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.textSecondary)
                .lineLimit(1)
            Button {
                var next = store.query
                next.types = []
                Task { await store.setQuery(next) }
            } label: {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain)
            .foregroundStyle(PaiPalette.Semantic.textMuted)
            .accessibilityLabel("Clear the filter")
        }
    }

    @ViewBuilder
    private var rows: some View {
        ForEach(store.shown) { report in
            Button {
                open(report)
            } label: {
                ReportRow(row: ReportListRow(report), createdAt: report.createdAt)
            }
            .accessibilityIdentifier("report-row-\(report.id)")
            .swipeActions(edge: .leading, allowsFullSwipe: true) { readAction(report) }
            .swipeActions(edge: .trailing, allowsFullSwipe: true) { archiveAction(report) }
            .contextMenu {
                readAction(report)
                archiveAction(report)
                Button("Delete", systemImage: "trash", role: .destructive) { confirmingDelete = report }
            }
        }
        if store.hasMore {
            Button("Older reports") { Task { await store.loadMore() } }
                .frame(maxWidth: .infinity)
        }
    }

    /// Opens the report with the list as shown as the path the reader swipes along.
    private func open(_ report: DynamicReport) {
        ReportPathRequest.shared.arm(
            openedId: report.id, path: ReportPath(rows: store.shown.map(\.id), view: store.query.view))
        environment.router.push(.report(id: report.id))
    }

    private func readAction(_ report: DynamicReport) -> some View {
        Button {
            Task {
                if report.unread { await store.markRead(id: report.id) } else { await store.markUnread(id: report.id) }
            }
        } label: {
            Label(
                report.unread ? "Mark read" : "Mark unread",
                systemImage: report.unread ? "envelope.open" : "envelope.badge")
        }
        .tint(PaiPalette.primary500)
    }

    private func archiveAction(_ report: DynamicReport) -> some View {
        Button {
            Task { await store.setArchived(id: report.id, !report.archived) }
        } label: {
            Label(
                report.archived ? "Unarchive" : "Archive",
                systemImage: report.archived ? "tray.and.arrow.up" : "archivebox")
        }
        .tint(.orange)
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
        let query = store.query
        if !query.types.isEmpty || !query.text.isEmpty { return "No report matches these filters." }
        switch query.view {
        case .inbox: return "No reports yet. When a session or a scheduled run publishes one, it shows up here."
        case .unread: return "Nothing unread."
        case .archive: return "Nothing archived."
        }
    }
}

/// The type filter: Session reports, PAI reports, then every family with its count, ticked to
/// show; a report of any ticked type is shown. Search narrows the rows; the ticks apply when the
/// sheet closes, by Done or by a swipe down.
private struct ReportFilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    let store: ReportListStore
    @State private var chosen: [String] = []
    @State private var search = ""
    @FocusState private var searchFocused: Bool

    private struct Row: Identifiable {
        let type: String
        let count: Int?
        var id: String { type }
    }

    private var rows: [Row] {
        let kinds = store.facets?.kinds
        let families: [Row] = (store.facets?.families ?? []).map { family in
            Row(type: family.family, count: family.total)
        }
        let all: [Row] = [Row(type: "session", count: kinds?.session), Row(type: "pai", count: kinds?.pai)] + families
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return all }
        return all.filter { ReportTypeName.of($0.type).lowercased().contains(needle) }
    }

    var body: some View {
        NavigationStack {
            List {
                TextField("Search types", text: $search)
                    .focused($searchFocused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                ForEach(rows) { row in
                    Button {
                        toggle(row.type)
                    } label: {
                        HStack {
                            Text(ReportTypeName.of(row.type))
                                .foregroundStyle(PaiPalette.Semantic.textPrimary)
                            Spacer()
                            if let count = row.count {
                                Text(String(count))
                                    .font(PaiTypography.caption.font)
                                    .foregroundStyle(PaiPalette.Semantic.textMuted)
                            }
                            Image(systemName: "checkmark")
                                .opacity(chosen.contains(row.type) ? 1 : 0)
                                .foregroundStyle(PaiPalette.primary500)
                        }
                    }
                    .accessibilityAddTraits(chosen.contains(row.type) ? .isSelected : [])
                }
            }
            .listStyle(.plain)
            .navigationTitle("Show types")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Clear") { chosen = [] }
                        .disabled(chosen.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear {
            chosen = store.query.types
            searchFocused = true
        }
        .onDisappear { apply() }
        .accessibilityIdentifier("report-filter-sheet")
    }

    private func toggle(_ type: String) {
        if let index = chosen.firstIndex(of: type) {
            chosen.remove(at: index)
        } else {
            chosen.append(type)
        }
    }

    private func apply() {
        var next = store.query
        next.types = chosen
        Task { await store.setQuery(next) }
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
