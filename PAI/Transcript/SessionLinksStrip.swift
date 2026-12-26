import PAIKit
import SwiftUI

/// The line under a session's header strip that says how it relates to other sessions: who started
/// it ("Started by …", which opens that session), that it is hidden from the list (a tap shows it
/// there again), and the workers it started (a chip that opens their list). Draws nothing for an
/// ordinary session. Workers belong to the owner: a guest has none.
struct SessionLinksStrip: View {
    let session: Session
    let catalog: SessionModelCatalog

    @Environment(AppEnvironment.self) private var environment
    @Environment(SessionListStore.self) private var sessions
    @Environment(ToastCenter.self) private var toasts
    @State private var workers: SessionWorkersStore?
    @State private var isShowingWorkers = false

    private var isGuest: Bool { environment.capabilities.isGuest }

    private var workerRows: [Session] { workers?.workers(in: sessions.syncedSessions) ?? [] }

    var body: some View {
        content
            // Hung here, not on the chip: the chip comes and goes with the workers, and a sheet
            // presented from a view that leaves is taken down with it.
            .sheet(isPresented: $isShowingWorkers) {
                WorkersSheet(workers: workerRows, catalog: catalog)
                    .sheetHeights([.medium, .large])
            }
            .task(id: session.id) { await loadWorkers() }
            .task(id: session.startedBySessionId) {
                // The starter may be older than the pages the list holds.
                if let starter = session.startedBySessionId { await sessions.ensureSessionLoaded(id: starter) }
            }
    }

    @ViewBuilder
    private var content: some View {
        let rows = workerRows
        if session.startedBySessionId != nil || session.isHidden || !rows.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if let starter = session.startedBySessionId { startedBy(starter) }
                    if session.isHidden { hiddenChip }
                    if !rows.isEmpty { workersChip(rows) }
                }
                .padding(.horizontal, 14)
            }
            .padding(.vertical, 6)
            .background(PaiPalette.Semantic.panelBackground)
            .accessibilityIdentifier("session-links-strip")
        }
    }

    private func startedBy(_ starterId: String) -> some View {
        let title: String? = sessions.session(withId: starterId).map { SessionListFormat.displayTitle(for: $0) }
        return Button {
            environment.router.openSession(id: starterId, messageID: nil)
        } label: {
            Text(WorkersPresenter.startedByLine(starterTitle: title))
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
                .lineLimit(1)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the session that started this one")
        .accessibilityIdentifier("session-started-by")
    }

    private var hiddenChip: some View {
        Button {
            sessions.unhide(id: session.id, toasts: toasts)
        } label: {
            chipLabel(WorkersPresenter.hiddenChipLabel, systemImage: Sign.hideSession.symbol, waiting: false)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(WorkersPresenter.hiddenChipHint)
        .accessibilityIdentifier("session-hidden-chip")
    }

    private func workersChip(_ rows: [Session]) -> some View {
        let waiting: Bool = rows.contains { WorkersPresenter.wantsYou($0) }
        return Button {
            isShowingWorkers = true
        } label: {
            chipLabel(WorkersPresenter.label(count: rows.count), systemImage: Sign.subagents.symbol, waiting: waiting)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(WorkersPresenter.chipDescription(count: rows.count, waiting: waiting))
        .accessibilityIdentifier("session-workers-chip")
    }

    private func chipLabel(_ text: String, systemImage: String, waiting: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage).font(.system(size: 11))
            Text(text).font(PaiTypography.caption.font).lineLimit(1)
            if waiting {
                Circle().fill(PaiPalette.red500).frame(width: 6, height: 6)
            }
        }
        .foregroundStyle(PaiPalette.Semantic.textMuted)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .overlay(Capsule().strokeBorder(PaiPalette.Semantic.borderDefault, lineWidth: 1))
        .fixedSize(horizontal: true, vertical: false)
    }

    private func loadWorkers() async {
        guard !isGuest, let api = environment.connection?.apiClient else {
            workers = nil
            return
        }
        let store = SessionWorkersStore(starterId: session.id, api: api)
        workers = store
        await store.load()
    }
}

/// The workers a session started, newest first: name, model and state, and "Waits on you" for one
/// that needs the person. A tap opens the worker.
private struct WorkersSheet: View {
    let workers: [Session]
    let catalog: SessionModelCatalog

    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(workers) { worker in row(worker) }
                } header: {
                    Text(WorkersPresenter.listHeader)
                }
            }
            .navigationTitle("Workers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .accessibilityIdentifier("workers-sheet")
    }

    private func row(_ worker: Session) -> some View {
        let model: String? = WorkersPresenter.modelName(of: worker, catalog: catalog)
        let wants = WorkersPresenter.wantsYou(worker)
        return Button {
            // Pushed before the sheet leaves: a push made while one is dismissing is dropped.
            environment.router.openSession(id: worker.id, messageID: nil)
            dismiss()
        } label: {
            HStack(spacing: 10) {
                SessionStateIndicator(
                    dotState: SessionListDomain.dotState(for: worker), isWorking: SessionListDomain.isWorking(worker))
                VStack(alignment: .leading, spacing: 2) {
                    Text(SessionListFormat.displayTitle(for: worker))
                        .foregroundStyle(PaiPalette.Semantic.textPrimary)
                        .lineLimit(1)
                    if model != nil || wants {
                        HStack(spacing: 4) {
                            if let model { Text(model) }
                            if model != nil && wants { Text("·") }
                            if wants {
                                Text(WorkersPresenter.waitsOnYou).foregroundStyle(PaiPalette.Semantic.errorText)
                            }
                        }
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.textMuted)
                    }
                }
                Spacer()
            }
        }
        .accessibilityIdentifier("worker-row-\(worker.id)")
    }
}
