import PAIKit
import SwiftUI

/// One report: its page, and under it the composer of the session it came from. A tap on an
/// answer in the page writes its line into that session's draft, which the composer here shows
/// and sends; the session screen shows the same draft. Swift port of `ReportViewer.tsx`. Back is
/// the navigation stack's own: a report opened from a session's reply sits on top of that session.
struct ReportViewerScreen: View {
    let reportID: String
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @State private var store: ReportViewerStore?
    @State private var pendingLink: URL?
    @State private var confirmingDelete = false
    @State private var failure: String?
    @State private var continuing = false

    var body: some View {
        VStack(spacing: 0) {
            if let store {
                content(store)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(store?.report?.title ?? "Report")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .accessibilityIdentifier("report-viewer-screen")
        .fixtureFact("reportBar", barFact)
        // Again on every return to this screen (from the session or the new-session screen
        // pushed over it): the report's session is watched only while it is on screen.
        .task {
            guard let connection = environment.connection else { return }
            let current = store ?? makeStore(connection)
            if store == nil {
                store = current
                await current.load()
            }
            if let sessionId = current.report?.sessionId { await connection.decisions.watch(sessionId: sessionId) }
            current.appeared()
        }
        .onDisappear {
            guard let store else { return }
            if let sessionId = store.report?.sessionId {
                environment.connection?.decisions.unwatch(sessionId: sessionId)
            }
            Task {
                await store.leave()
                if let report = store.report { environment.connection?.reports.replace(report) }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { store?.appeared() } else { Task { await store?.leave() } }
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
            Button("Delete", role: .destructive) {
                Task {
                    if await store?.delete() == true {
                        environment.connection?.reports.remove(id: reportID)
                        environment.router.pop()
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func makeStore(_ connection: AppEnvironment.Connection) -> ReportViewerStore {
        let sessions = connection.sessions
        return ReportViewerStore(
            reportID: reportID, api: connection.apiClient, drafts: connection.drafts, decisions: connection.decisions,
            sessionLoads: { id in
                await sessions.ensureSessionLoaded(id: id)
                return sessions.session(withId: id) != nil
            })
    }

    /// Whether the composer is shown, and how many answer lines its draft carries.
    private var barFact: String {
        guard let store, store.hasComposer, let sessionId = store.report?.sessionId,
            let drafts = environment.connection?.drafts
        else { return "none" }
        return "bar,\(AnswerLines.count(in: drafts.draftText(for: sessionId)))"
    }

    @ViewBuilder
    private func content(_ store: ReportViewerStore) -> some View {
        if let error = failure ?? store.errorMessage {
            Text(error)
                .font(PaiTypography.body.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(32)
        } else if let html = store.pageHTML {
            ReportWebView(
                html: html,
                onMessage: { store.receive(json: $0) },
                onConnect: { store.deliver = $0 },
                onOpenLink: { pendingLink = $0 },
                onFailure: { failure = $0 }
            )
            .accessibilityIdentifier("report-page")
            // Every change of an item's state, whoever caused it (a tap here, a line deleted in the
            // composer, an answer from another device), reaches the page.
            .onChange(of: store.itemsMessage) { _, message in store.deliver?(message) }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        if let notice = store.notice {
            noticeBar(notice) { store.dismissNotice() }
        }
        if store.hasComposer, let sessionID = store.report?.sessionId, store.errorMessage == nil {
            Divider()
            sessionLine(store, sessionID: sessionID)
            ComposerBar(sessionID: sessionID) {
                Task { await store.refresh() }
            }
        }
    }

    /// The session the composer writes to, and the way to take the report elsewhere instead.
    private func sessionLine(_ store: ReportViewerStore, sessionID: String) -> some View {
        HStack(spacing: 8) {
            Button {
                environment.router.surface(.session(id: sessionID))
            } label: {
                Label(store.report?.sessionTitle ?? "The session", systemImage: "bubble.left")
                    .lineLimit(1)
            }
            .accessibilityLabel("Open the session")
            Spacer(minLength: 8)
            Button {
                continueInNewSession(store)
            } label: {
                Label("Continue in a new session", systemImage: "arrow.turn.up.right")
                    .lineLimit(1)
            }
            .disabled(continuing)
            .accessibilityIdentifier("report-continue")
        }
        .font(PaiTypography.caption.font)
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    /// Opens the new-session screen on top of this report with the writer's folder and a first
    /// line naming the report; Back on that screen returns here.
    private func continueInNewSession(_ store: ReportViewerStore) {
        guard let drafts = environment.connection?.drafts, let report = store.report else { return }
        continuing = true
        Task {
            defer { continuing = false }
            guard let prefill = await store.continuation() else { return }
            drafts.selectWorkingDir(prefill.workingDir)
            drafts.setDraftText(key: DraftKey.newSession, text: prefill.text)
            ReportContinuationRequest.shared.arm(.init(id: report.id, title: report.title))
            environment.router.push(.createSession)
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

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if store?.report != nil {
                Menu {
                    Button("Mark unread", systemImage: "circle.fill") {
                        Task {
                            if await store?.markUnread() == true { await environment.connection?.reports.load() }
                        }
                    }
                    Button("Delete", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Report actions")
            }
        }
    }
}
