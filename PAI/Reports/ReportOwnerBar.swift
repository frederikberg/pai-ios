import PAIKit
import SwiftUI

/// The bar under a report: one row saying where the report is and what can be done about it, and
/// under it the field its questions are asked in.
///
/// - a live session: its name (opens it) · Add to message · Move to…, its composer below;
/// - a closed session: its name · Resume · New session · … (Move to…), and one muted line instead of
///   a composer; Resume brings the session back in place, New session puts the report and its picked
///   answers on the next new session's message;
/// - nobody: "In no session" · Move to…, the New Session composer below. The report joins that
///   message the moment the person uses the field or presses Add to message;
/// - the slot: "New session with this report" · Options (opens the New Session screen on the same
///   message) · take off, the same composer below.
///
/// A send leaves the reader on the report: "Sent ✓ · open session".
struct ReportOwnerBar: View {
    let store: ReportViewerStore
    @Environment(AppEnvironment.self) private var environment
    @Environment(DraftStore.self) private var drafts
    @State private var resuming = false
    @State private var resumeError: String?
    @State private var sent = false
    /// Taken off here: the text already in the field goes without the report, until it is empty.
    @State private var without = false
    /// A refused join while typing changes nothing on screen: Send asks again, and says so if it must.
    @State private var joinRefused = false
    @State private var transferring = false

    private var ownerSession: Session? {
        store.report?.owner.sessionId.flatMap { environment.connection?.sessions.session(withId: $0) }
    }

    private var state: ReportOwnerState { store.ownerState(session: ownerSession) }

    private var goesAlong: GoesAlongStore? { environment.connection?.goesAlong }

    private var draft: String { drafts.draft(for: DraftKey.newSession).text }

    private var starting: Bool { sent && state == .slot && draft.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            row
                .font(PaiTypography.caption.font)
                .frame(minHeight: 44)
                .padding(.horizontal, 12)
            slotAddRow
            notes
            field
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("report-bar")
        .sheet(isPresented: $transferring) { transferSheet }
        // Toasts stand above the bar, never on its Send.
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
            environment.connection?.toasts.reserveBottom(height, for: "report-bar")
        }
        .onDisappear { environment.connection?.toasts.reserveBottom(0, for: "report-bar") }
        .task { await goesAlong?.refresh() }
        .onChange(of: draft.isEmpty) { _, empty in
            if empty { without = false }
        }
        .onChange(of: state) { old, new in
            if new != .nobody { without = false }
            ReportPagerLog.line("owner-state \(old) -> \(new) report=\(store.reportID)")
        }
    }

    // MARK: The row

    @ViewBuilder
    private var row: some View {
        HStack(spacing: 8) {
            switch state {
            case .nobody:
                Text(without && !draft.isEmpty ? "Your message goes without it" : "In no session")
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                moveButton
            case .slot:
                slotTitle
                if !starting { slotButtons }
            case .live:
                sessionButton
                addButton(quiet: false)
                moveButton
            case .closed:
                sessionButton
                closedButtons
            }
        }
    }

    private var slotTitle: some View {
        let others = (goesAlong?.things ?? []).filter { $0 != .report(store.reportID) }.count
        return HStack(spacing: 6) {
            Image(systemName: Sign.reports.symbol).foregroundStyle(Sign.reports.color)
            VStack(alignment: .leading, spacing: 1) {
                Text(starting ? "Starting the session…" : "New session with this report")
                    .lineLimit(2)
                if !starting && others > 0 {
                    Button("and \(others) more") { environment.router.push(.createSession) }
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var slotButtons: some View {
        Button {
            environment.router.push(.createSession)
        } label: {
            Label(DeviceKind.isPad ? "Folder and model" : "Options", systemImage: Sign.filter.symbol)
                .lineLimit(1)
                .fixedSize()
        }
        .accessibilityLabel("Folder and model")
        .accessibilityIdentifier("report-options")
        Button {
            Task { await takeOff() }
        } label: {
            Image(systemName: Sign.takeOff.symbol)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Sign.takeOff.name)
        .accessibilityIdentifier("report-take-off")
    }

    private var sessionButton: some View {
        Button {
            if let id = store.report?.owner.sessionId { environment.router.surface(.session(id: id)) }
        } label: {
            Label(ownerTitle, systemImage: Sign.session.symbol)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityLabel("Open the session: \(ownerTitle)")
    }

    private var ownerTitle: String {
        let owner = store.report?.owner
        // A session just started has no title yet: its first message names it.
        return owner?.sessionTitle ?? owner?.taskName ?? ownerSession?.initialMessage ?? "Untitled session"
    }

    @ViewBuilder
    private var closedButtons: some View {
        Button(resuming ? "Resuming…" : "Resume") { Task { await resume() } }
            .buttonStyle(.bordered)
            .disabled(resuming)
            .fixedSize()
            .accessibilityIdentifier("report-resume")
        Button("New session") { Task { await newSession() } }
            .buttonStyle(.borderedProminent)
            .fixedSize()
            .accessibilityIdentifier("report-new-session")
        Menu {
            Button(Sign.moveTo.name, systemImage: Sign.moveTo.symbol) { transferring = true }
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 32, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More")
    }

    private var moveButton: some View {
        Button {
            transferring = true
        } label: {
            Label(Sign.moveTo.name, systemImage: Sign.moveTo.symbol)
                .lineLimit(1)
                .fixedSize()
        }
        .accessibilityIdentifier("report-transfer")
    }

    // MARK: Add to message

    @ViewBuilder
    private func addButton(quiet: Bool) -> some View {
        if let owner = store.report?.owner {
            AddToMessageButton(
                items: store.openItems, owner: owner, canWrite: state == .live || state == .slot, quiet: quiet,
                join: joinAction)
        }
    }

    private var joinAction: (@MainActor () async throws -> [OpenItem])? {
        guard state == .nobody else { return nil }
        return { try await join() }
    }

    /// Under the row while there is something to add: a phone's row has no room for it beside the
    /// report's new session.
    @ViewBuilder
    private var slotAddRow: some View {
        if (state == .slot && !starting) || state == .nobody {
            HStack {
                Spacer()
                addButton(quiet: true)
            }
            .padding(.horizontal, 12)
        }
    }

    // MARK: Below

    @ViewBuilder
    private var notes: some View {
        if state == .closed && !sent {
            note(resumeError ?? closedLine, isError: resumeError != nil)
        }
        if sent && state == .nobody && draft.isEmpty {
            note("Sent ✓ · a new session started without this report")
        }
        if sent, let id = store.report?.owner.sessionId {
            Button("Sent ✓ · open session") { environment.router.surface(.session(id: id)) }
                .font(PaiTypography.captionEmphasized.font)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
        }
    }

    private var closedLine: String {
        let picks = store.openItems.filter { $0.pick != nil }.count
        guard picks > 0 else { return "This session is closed. Ask in a new one, or resume it." }
        let answers = picks == 1 ? "answer" : "\(picks) answers"
        return "This session is closed. Send your \(answers) to a new one, or resume it."
    }

    private func note(_ text: String, isError: Bool = false) -> some View {
        Text(text)
            .font(PaiTypography.caption.font)
            .foregroundStyle(isError ? PaiPalette.Semantic.errorText : PaiPalette.Semantic.textMuted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
    }

    /// One composer for no session and the slot, so the keyboard stays up when the report joins
    /// while someone types.
    @ViewBuilder
    private var field: some View {
        if state == .live {
            if let id = store.report?.owner.sessionId, store.ownerLoads {
                ComposerBar(sessionID: id, onSent: { sent = true })
            }
        } else if state == .slot || state == .nobody {
            CreateSessionView(
                onCreated: { _ in Task { await store.refresh() } },
                onQueued: { sent = true },
                onUse: { used() },
                beforeSend: { try await settle() },
                placeholder: "Ask about this report…")
        }
    }

    // MARK: Actions

    /// Puts the report on the next new session's message and answers its items, numbered by it.
    private func join() async throws -> [OpenItem] {
        guard let report = store.report, let goesAlong else { return [] }
        try await goesAlong.join(report).value
        await store.refresh()
        return store.openItems
    }

    /// The person used the field: a report in no session goes along with what they write there.
    private func used() {
        guard state == .nobody, !joinRefused, !(without && !draft.isEmpty), let report = store.report,
            let goesAlong
        else { return }
        let join = goesAlong.join(report)
        Task {
            do {
                try await join.value
                await store.refresh()
            } catch {
                joinRefused = true
            }
        }
    }

    private func settle() async throws {
        guard let goesAlong else { return }
        guard state == .nobody, !without, let report = store.report else {
            try await goesAlong.settled()
            return
        }
        try await goesAlong.settled(requiring: goesAlong.join(report))
        await store.refresh()
    }

    private func takeOff() async {
        await goesAlong?.takeOffWithUndo([.report(store.reportID)])
        await store.refresh()
        without = !draft.isEmpty
    }

    private func newSession() async {
        sent = false
        do {
            let items = try await join()
            drafts.setDraftText(key: DraftKey.newSession, text: AddToMessage.apply(items, to: draft))
            // The composer appears with the report's new place; then it takes the keyboard.
            try? await Task.sleep(for: .milliseconds(400))
            drafts.requestComposerFocus(key: DraftKey.newSession)
        } catch {
            environment.connection?.toasts.show(
                (error as? GoesAlongFailure)?.message ?? "The report could not be added to your message", kind: .error)
        }
    }

    @ViewBuilder
    private var transferSheet: some View {
        if let report = store.report {
            TransferSheet(subject: .report(report))
                .onDisappear { Task { await store.refresh() } }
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
