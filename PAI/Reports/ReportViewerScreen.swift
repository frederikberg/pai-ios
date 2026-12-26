import PAIKit
import SwiftUI

/// The reader: one report's page, the reports either side of it on the list it was opened from a
/// swipe away, and under the page the bar of the session that owns the report. Swift port of
/// `ReportViewer.tsx`. Back is the navigation stack's own: a report opened from a session's reply
/// sits on top of that session, with nothing to page through.
struct ReportViewerScreen: View {
    let reportID: String
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isListBeside) private var isListBeside: Bool
    @State private var reader: ReportViewerModel?
    @State private var handle = ReportPagerHandle()
    @State private var pendingLink: URL?
    @State private var confirmingDelete = false

    var body: some View {
        VStack(spacing: 0) {
            if let reader {
                content(reader.reader)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(reader?.reader.current.report?.title ?? "Report")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .accessibilityIdentifier("report-viewer-screen")
        .fixtureFact("reportBar", barFact)
        .task {
            guard reader == nil, let connection = environment.connection else { return }
            let model = ReportViewerModel(openedId: reportID, connection: connection)
            reader = model
            await model.reader.prepare(reportID)
            model.reader.current.appeared()
        }
        .onDisappear {
            guard let reader else { return }
            let current = reader.reader.current
            Task {
                await current.leave()
                for report in reader.reader.reports { environment.connection?.reports.replace(report) }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard let current = reader?.reader.current else { return }
            if phase == .active { current.appeared() } else { Task { await current.leave() } }
        }
        // A list beside this page shows what happens to the report here, read first of all.
        .onChange(of: reader?.reader.current.report) { (_: DynamicReport?, report: DynamicReport?) in
            if isListBeside, let report { environment.connection?.reports.replace(report) }
        }
        // The stream's `reports` event: an item picked on another device, an owner that changed.
        .onChange(of: environment.connection?.reports.changes) { _, _ in
            Task { await reader?.reader.current.refresh() }
        }
        .confirmationDialog(
            "Open this link?", isPresented: Binding(get: { pendingLink != nil }, set: { if !$0 { pendingLink = nil } }),
            titleVisibility: .visible
        ) {
            Button("Open") {
                if let url = pendingLink { UIApplication.shared.open(url) }
                pendingLink = nil
            }
            Button("Cancel", role: .cancel) { pendingLink = nil }
        }
        .confirmationDialog("Delete this report for good?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await delete() } }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// Whether a live composer is shown, and how many answer lines its draft carries.
    private var barFact: String {
        guard let store = reader?.reader.current, let sessionId = store.report?.owner.sessionId,
            let connection = environment.connection,
            store.ownerState(session: connection.sessions.session(withId: sessionId)) == .live
        else { return "none" }
        let drafts = connection.drafts
        return "bar,\(AnswerLines.count(in: drafts.draftText(for: sessionId)))"
    }

    @ViewBuilder
    private func content(_ reader: ReportReader) -> some View {
        ReportPagerView(reader: reader, handle: handle, onOpenLink: { pendingLink = $0 })
            .accessibilityIdentifier("report-page")
            .overlay(alignment: .bottomTrailing) { archiveButton(reader.current) }
        let store = reader.current
        if let notice = store.notice {
            noticeBar(notice) { store.dismissNotice() }
        }
        if store.report != nil, !store.isForeign {
            ReportOwnerBar(store: store)
                .id(store.reportID)
        }
    }

    /// Archive, or Unarchive in the Archive view: the one action a reader takes on report after
    /// report, so it sits under the thumb.
    @ViewBuilder
    private func archiveButton(_ store: ReportViewerStore) -> some View {
        if let report = store.report {
            Button {
                Task { await setArchived(!report.archived) }
            } label: {
                Image(systemName: report.archived ? Sign.unarchive.symbol : "archivebox")
                    .font(.title3)
                    .frame(width: 52, height: 52)
                    .background(.regularMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(PaiPalette.Semantic.borderStrong))
            }
            .buttonStyle(.plain)
            .padding(16)
            .accessibilityLabel(report.archived ? "Unarchive" : "Archive")
            .accessibilityIdentifier("report-archive")
        }
    }

    private func noticeBar(_ text: String, dismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(text)
                .font(PaiTypography.body.font)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) {
                Image(systemName: "xmark")
            }
            .accessibilityLabel("Dismiss")
        }
        .padding(12)
        .background(.bar)
        .accessibilityIdentifier("report-notice")
    }

    /// The title with the report's type small and muted above it; both truncate, so a long title
    /// never pushes the type out or crowds the buttons.
    private var titleView: some View {
        let report = reader?.reader.current.report
        return VStack(spacing: 0) {
            if let report {
                Text(report.typeChip)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
                    .lineLimit(1)
                    .accessibilityIdentifier("report-type")
            }
            Text(report?.title ?? "Report")
                .font(.headline)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            titleView
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            AppsButton()
            if let report = reader?.reader.current.report {
                Menu {
                    menuItems(report)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("Report actions")
                .accessibilityIdentifier("report-actions")
            }
        }
    }

    @ViewBuilder
    private func menuItems(_ report: DynamicReport) -> some View {
        if report.unread {
            Button("Mark read", systemImage: Sign.read.symbol) { Task { await markRead() } }
        } else {
            Button("Mark unread", systemImage: Sign.unread.symbol) { Task { await markUnread() } }
        }
        if report.archived {
            Button("Unarchive", systemImage: Sign.unarchive.symbol) { Task { await setArchived(false) } }
        } else {
            Button("Archive", systemImage: "archivebox") { Task { await setArchived(true) } }
        }
        Button("Delete", systemImage: "trash", role: .destructive) { confirmingDelete = true }
    }

    // MARK: Actions

    private func markRead() async {
        guard let store = reader?.reader.current else { return }
        await store.markReadNow()
        await environment.connection?.reports.load()
    }

    private func markUnread() async {
        guard let store = reader?.reader.current else { return }
        if await store.markUnread() { await environment.connection?.reports.load() }
    }

    /// Archive or unarchive the report on screen. In a view it no longer belongs to, it leaves the
    /// path and the neighbour in the direction last moved slides in; with none, back to the list.
    private func setArchived(_ archived: Bool) async {
        guard let model = reader, let connection = environment.connection else { return }
        let store = model.reader.current
        let id = store.reportID
        // An archived report goes along with no message; Undo puts it back into the one it was in.
        let inSlot = archived && store.report?.owner.kind == .new
        var removal: GoesAlongStore.TakenOff?
        if inSlot { removal = await connection.goesAlong.takeOff([.report(id)]) }
        let taken = removal
        guard await store.setArchived(archived) else {
            await taken?.undo()
            return
        }
        let leavesView = model.reader.paging.view.map { $0 == .archive ? !archived : archived } ?? archived
        let list = connection.reports
        connection.toasts.show(
            archived ? "Archived" : "Moved to the inbox",
            action: ToastMessage.Action(label: "Undo") {
                Task {
                    guard await store.setArchived(!archived) else { return }
                    await taken?.undo()
                    await store.refresh()
                    model.reader.paging.restore(id)
                    await list.load()
                }
            })
        await connection.reports.load()
        if leavesView { leave() }
    }

    private func delete() async {
        guard let model = reader, let connection = environment.connection else { return }
        let store = model.reader.current
        guard await store.delete() else { return }
        connection.reports.remove(id: store.reportID)
        leave()
    }

    /// The report on screen left the path: on to its neighbour, or back to the list.
    private func leave() {
        guard let model = reader else { return }
        switch model.reader.removeCurrent() {
        case .advance(_, let direction):
            handle.controller?.slideToCurrent(from: direction)
        case .exhausted:
            environment.router.pop()
        }
    }
}

/// The reader as the screen holds it: made once per screen, from the path the list armed for the
/// report it opened.
@MainActor
final class ReportViewerModel {
    let reader: ReportReader

    init(openedId: String, connection: AppEnvironment.Connection) {
        let sessions = connection.sessions
        let api = connection.apiClient
        let drafts = connection.drafts
        reader = ReportReader(
            openedId: openedId, path: ReportPathRequest.shared.take(openedId: openedId),
            makeStore: { id in
                ReportViewerStore(
                    reportID: id, api: api, drafts: drafts,
                    sessionLoads: { sessionId in
                        await sessions.ensureSessionLoaded(id: sessionId)
                        return sessions.session(withId: sessionId) != nil
                    },
                    viewerIsGuest: connection.me.isGuest, pickSaver: connection.openItems.pickSaver)
            },
            log: { ReportPagerLog.line($0) })
    }
}
