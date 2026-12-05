import PAIKit
import SwiftUI

/// The bar under a report: who owns it, Add to message, Transfer, and under it the owner's
/// composer while the owner session runs. One row of fixed height whatever the owner, so nothing
/// jumps when the owner changes:
///
/// - a live session: its name (opens it) · Add to message · Transfer, its composer below;
/// - a closed session: its name · Resume · Transfer, and one muted line instead of a composer;
///   Resume brings the session back in place and its composer appears, the report stays;
/// - the slot: New session (opens the New Session screen) · Add to message · Transfer;
/// - nobody: "No session" · Add to message, greyed · Assign.
struct ReportOwnerBar: View {
    let store: ReportViewerStore
    @Environment(AppEnvironment.self) private var environment
    @State private var resuming = false
    @State private var resumeError: String?
    @State private var sentAt: Date?
    @State private var transferring = false

    private var ownerSession: Session? {
        store.report?.owner.sessionId.flatMap { environment.connection?.sessions.session(withId: $0) }
    }

    private var state: ReportOwnerState { store.ownerState(session: ownerSession) }

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                owner
                    .frame(maxWidth: .infinity, alignment: .leading)
                middle
                transferButton
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(PaiTypography.caption.font)
            .frame(height: 40)
            .padding(.horizontal, 12)
            below
        }
        .accessibilityIdentifier("report-bar")
        .sheet(isPresented: $transferring) { transferSheet }
        .onChange(of: state) { old, new in
            ReportPagerLog.line("owner-state \(old) -> \(new) report=\(store.reportID)")
        }
    }

    // MARK: Left

    @ViewBuilder
    private var owner: some View {
        let owner = store.report?.owner
        switch state {
        case .live, .closed:
            Button {
                if let id = owner?.sessionId { environment.router.surface(.session(id: id)) }
            } label: {
                Label(sentAt != nil ? "Sent ✓ · open session" : ownerTitle, systemImage: "bubble.left")
                    .lineLimit(1)
            }
            .accessibilityLabel("Open the session")
        case .slot:
            Button {
                environment.router.push(.createSession)
            } label: {
                Label("New session", systemImage: "plus")
                    .lineLimit(1)
            }
        case .nobody:
            Text("No session")
                .foregroundStyle(PaiPalette.Semantic.textMuted)
        }
    }

    private var ownerTitle: String {
        let owner = store.report?.owner
        return owner?.sessionTitle ?? owner?.taskName ?? "The session"
    }

    // MARK: Middle

    @ViewBuilder
    private var middle: some View {
        if state == .closed {
            Button(resuming ? "Resuming…" : "Resume") { Task { await resume() } }
                .buttonStyle(.borderedProminent)
                .disabled(resuming)
                .accessibilityIdentifier("report-resume")
        } else {
            addButton
        }
    }

    private var addButton: some View {
        let action = store.addToMessage
        let composerLive = state == .live || state == .slot
        return Button {
            store.addPicksToMessage()
        } label: {
            Text(addLabel(action))
                .lineLimit(1)
        }
        .buttonStyle(.borderedProminent)
        .disabled(!composerLive || action == .nothing || action == .done)
        .accessibilityIdentifier("report-add-to-message")
    }

    private func addLabel(_ action: ReportViewerStore.AddToMessage) -> String {
        switch action {
        case .nothing: "Add to message"
        case .add(let count): "Add \(count) to message"
        case .update: "Update message"
        case .done: "In your message ✓"
        }
    }

    // MARK: Right

    private var transferButton: some View {
        Button {
            transferring = true
        } label: {
            Label(state == .nobody ? "Assign" : "Transfer", systemImage: "arrow.left.arrow.right")
                .lineLimit(1)
        }
        .accessibilityIdentifier("report-transfer")
    }

    @ViewBuilder
    private var transferSheet: some View {
        if let report = store.report {
            ReportTransferSheet(report: report) {
                Task { await store.refresh() }
            }
        }
    }

    // MARK: Below

    @ViewBuilder
    private var below: some View {
        switch state {
        case .live:
            if let id = store.report?.owner.sessionId, store.ownerLoads {
                ComposerBar(sessionID: id) {
                    sentAt = Date()
                    Task {
                        await store.refresh()
                        try? await Task.sleep(for: .seconds(4))
                        sentAt = nil
                    }
                }
            }
        case .closed:
            Text(resumeError ?? "The session is closed. Resume it to write to it here; picks are kept meanwhile.")
                .font(PaiTypography.caption.font)
                .foregroundStyle(resumeError == nil ? PaiPalette.Semantic.textMuted : PaiPalette.Semantic.errorText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
        case .slot:
            Text("Picks you add go to the New Session screen's message.")
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
        case .nobody:
            EmptyView()
        }
    }

    /// Resumes the owner session where it is; the session list follows its state, and the bar
    /// turns live with it.
    private func resume() async {
        guard let id = store.report?.owner.sessionId, let connection = environment.connection else { return }
        resuming = true
        resumeError = nil
        defer { resuming = false }
        do {
            let result = try await connection.apiClient.resumeSession(sessionId: id)
            ReportPagerLog.line("resume session=\(id) status=\(result.status.rawValue)")
            await connection.sessions.ensureSessionLoaded(id: id)
            await store.refresh()
        } catch {
            ReportPagerLog.line("resume session=\(id) failed: \(error)")
            resumeError = (error as? PaiError)?.userMessage ?? "Could not resume this session."
        }
    }
}
