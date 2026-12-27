import PAIKit
import SwiftUI

/// Every action the web's `SessionActionsMenu` offers, in one sheet — reached from the session
/// list row (long-press) and from the chat header ("…"), matching the web's own claim that a
/// session behaves the same however the menu was reached. Opened from a session's own screen it
/// starts with that screen's two: Search this session and Terminal.
///
/// SwiftUI's `.sheet` already gives the bottom-sheet-on-phone shape the web builds by hand
/// (`isCompact` + a portalled `fixed inset-x-0 bottom-0` panel); a `NavigationStack` inside it is
/// what the web's `view`/`setView` state machine becomes natively, push-based rather than a
/// hand-rolled back button.
struct SessionActionsSheet: View {
    let sessionId: String
    /// Asked to search the transcript, once this sheet has left. Nil where no transcript is on
    /// screen.
    var onSearch: (() -> Void)?
    /// Whether the transcript shows the conversation only, and the switch for it. Nil where no
    /// transcript is on screen.
    var conversationOnly: (isOn: Bool, toggle: () -> Void)?
    /// Opens the session's terminal. Nil where the sheet is not over the session's screen.
    var onOpenTerminal: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.listColumn) private var listColumn: Route?
    @Environment(SessionListStore.self) private var sessionList
    @Environment(MeStore.self) private var me
    @Environment(MachineStore.self) private var machines
    @Environment(ToastCenter.self) private var toasts

    @State private var actions: SessionActionsStore?
    @State private var path: [ActionsRoute] = []
    @State private var arcSpecTarget: ArcSpecResolution?
    /// The model catalogue, which says what the session's model can do; empty until it is read,
    /// when the model's id prefix answers.
    @State private var models: [SessionModelInfo] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let actions {
                    RootActionsList(
                        actions: actions, capabilities: me.capabilities, machines: machines.machines, toasts: toasts,
                        models: models, path: $path, onSearch: searchAction, conversationOnly: conversationOnly,
                        onOpenTerminal: terminalAction
                    ) {
                        actions.deleteNow()
                        // This is the one moment a deleted session's staged attachments can be
                        // told apart from one merely not yet loaded — `deleteSession` is the
                        // app's single delete entry point (`SessionListStore.deleteSession`'s own
                        // doc comment), so nothing else needs to guess at whether a session is
                        // truly gone. `set([], for:)` both clears the in-memory list and removes
                        // the disk mirror, the same as the composer's own send-clears-it path.
                        environment.connection?.staging.set([], for: sessionId)
                        dismiss()
                        // Leaves a dead transcript screen behind otherwise: the row is gone from
                        // the list the moment `deleteNow` runs, but nothing pops the screen that
                        // was *about* that row unless this sheet was reached from the list itself,
                        // where the path never held it to begin with — a no-op there.
                        environment.router.dismissSession(id: sessionId)
                        toasts.show("Session deleted")
                    } onClose: {
                        dismiss()
                        environment.router.dismissSession(id: sessionId)
                    } onOpenSubagents: {
                        dismiss()
                        environment.router.show(.subagents(parentID: sessionId), from: listColumn)
                    } onOpenSpec: {
                        Task {
                            // A single bound spec is already pushed by the time this returns
                            // `nil` — matching every other entry point's own "push before
                            // dismissing" rule (`CreateSessionView`'s doc comment on the same
                            // trap). Only the ambiguous/empty/failed cases need this sheet to
                            // stay open a moment longer, for the picker below.
                            if let resolution = await resolveArcSpec(
                                claudeSessionID: actions.session?.claudeSessionId,
                                api: environment.connection?.apiClient, router: environment.router)
                            {
                                arcSpecTarget = resolution
                            } else {
                                dismiss()
                            }
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationDestination(for: ActionsRoute.self) { route in
                if let actions {
                    destination(for: route, actions: actions)
                }
            }
            .navigationTitle(actions?.session.map { SessionListDomain.sessionHeaderTitle(for: $0) } ?? "Session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .task {
            guard actions == nil, let client = environment.connection?.apiClient else { return }
            actions = SessionActionsStore(sessionId: sessionId, sessionList: sessionList, api: client)
        }
        // The transfer entry and its picker read the machine list, and an online flag older than
        // the sheet would offer a machine that has since gone away.
        .task { await machines.refresh() }
        .task {
            guard let client = environment.connection?.apiClient,
                let response = try? await client.getSessionModels()
            else { return }
            models = response.models
        }
        .sheetHeights([.medium, .large])
        // A picker chosen here also closes THIS sheet — the web's own menu closes itself before
        // routing to the spec (`SessionActionsMenu.tsx`'s `openArcForSession` call), and leaving
        // it open would strand it on top of wherever the push just landed. Built inline rather
        // than through the shared `arcSpecPicker(_:router:)` helper the list and transcript swipe
        // actions use, since only this entry point also needs to dismiss its own sheet.
        .sheet(item: $arcSpecTarget) { resolution in
            ArcSpecPickerSheet(resolution: resolution) { specUuid in
                environment.router.show(.arcSpec(specUuid: specUuid), from: listColumn)
                dismiss()
            }
        }
    }

    private var searchAction: (() -> Void)? {
        guard let onSearch else { return nil }
        return {
            onSearch()
            dismiss()
        }
    }

    /// Pushed before this sheet dismisses: a push made while a sheet is dismissing is dropped.
    private var terminalAction: (() -> Void)? {
        guard let onOpenTerminal else { return nil }
        return {
            onOpenTerminal()
            dismiss()
        }
    }

    @ViewBuilder
    private func destination(for route: ActionsRoute, actions: SessionActionsStore) -> some View {
        switch route {
        case .rename:
            RenameActionView(actions: actions, toasts: toasts, onDone: { dismiss() })
        case .timeout:
            IdleTimeoutActionView(
                actions: actions, toasts: toasts, offersNeverClose: me.capabilities.canKeepSessionsOpen)
        case .export:
            ExportActionView(actions: actions)
        case .supervision:
            SupervisionView(sessionId: sessionId)
        case .transfer:
            TransferActionView(actions: actions, machines: machines.machines, toasts: toasts) { newSessionId in
                // Pushed BEFORE this sheet dismisses: a push made while a sheet is dismissing is
                // dropped silently (`CreateSessionView` has the same ordering and the reason).
                withTransaction(Transaction(animation: nil)) {
                    environment.router.show(.session(id: newSessionId), from: listColumn)
                }
                dismiss()
            }
        }
    }
}

private enum ActionsRoute: Hashable {
    case rename, timeout, export, supervision, transfer
}

// MARK: - Root list

private struct RootActionsList: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(SessionListStore.self) private var sessionList
    @Environment(\.dismiss) private var dismiss

    let actions: SessionActionsStore
    let capabilities: Capabilities
    let machines: [Machine]
    let toasts: ToastCenter
    let models: [SessionModelInfo]
    @Binding var path: [ActionsRoute]
    let onSearch: (() -> Void)?
    let conversationOnly: (isOn: Bool, toggle: () -> Void)?
    let onOpenTerminal: (() -> Void)?
    let onDelete: () -> Void
    let onClose: () -> Void
    let onOpenSubagents: () -> Void
    let onOpenSpec: () -> Void

    @State private var copiedConversationId = false
    @State private var copiedLink = false
    @State private var confirmingDelete = false
    @State private var confirmingCloseAndDelete = false

    /// One setting for every session on this device. The sheet leaves with it, so the change is seen.
    private func conversationOnlySwitch(_ setting: (isOn: Bool, toggle: () -> Void)) -> some View {
        Button {
            setting.toggle()
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Sign.conversationOnly.name)
                        Text("The steps between messages fold into one line. Kept for every session on this device.")
                            .font(PaiTypography.caption.font)
                            .foregroundStyle(PaiPalette.Semantic.textMuted)
                    }
                } icon: {
                    Image(systemName: Sign.conversationOnly.symbol)
                }
                Spacer(minLength: 0)
                Image(systemName: "checkmark")
                    .foregroundStyle(PaiPalette.Hue.green)
                    .opacity(setting.isOn ? 1 : 0)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityAddTraits(setting.isOn ? .isSelected : [])
        .accessibilityIdentifier("conversation-only-toggle")
    }

    var body: some View {
        List {
            if let session = actions.session {
                if let onSearch {
                    Button(action: onSearch) {
                        Label("Search this session", systemImage: "magnifyingglass")
                    }
                    .accessibilityIdentifier("open-transcript-search")
                }
                if let conversationOnly { conversationOnlySwitch(conversationOnly) }
                if let onOpenTerminal {
                    Button(action: onOpenTerminal) {
                        Label(Sign.terminal.name, systemImage: Sign.terminal.symbol)
                    }
                    .accessibilityIdentifier("open-terminal")
                }

                if capabilities.canManageSessions {
                    Button {
                        path.append(.rename)
                    } label: {
                        Label("Rename", systemImage: "pencil")
                    }

                    // An app's own session is no row of the list, so there is no top to pin it to.
                    if session.app == nil {
                        Button {
                            actions.togglePinned()
                        } label: {
                            Label(
                                session.pinnedAt == nil ? "Pin" : "Unpin",
                                systemImage: session.pinnedAt == nil ? Sign.pin.symbol : "pin.slash")
                        }
                        // Hidden takes a session out of the list, never out of reach: search, links
                        // and notifications still open it.
                        Button {
                            if session.isHidden {
                                sessionList.unhide(id: session.id, toasts: toasts)
                            } else {
                                sessionList.hide(id: session.id, toasts: toasts)
                            }
                            // The toast is under a sheet, so the sheet leaves first.
                            dismiss()
                        } label: {
                            Label(
                                session.isHidden ? "Unhide" : "Hide from list",
                                systemImage: Sign.hideSession.symbol)
                        }
                        .accessibilityIdentifier("session-hide-toggle")
                    }
                }

                if capabilities.canOpenTrainer, session.app == AppRegistry.trainerID {
                    Button(action: startFreshTrainerSession) {
                        Label("Start a fresh Trainer session", systemImage: Sign.trainer.symbol)
                    }
                    .accessibilityIdentifier("fresh-trainer-session")
                }

                // A subagent's own children, if any, are flattened into its top-level parent's
                // list — this view has nothing of its own to show for one.
                if session.kind != .subagent {
                    Button(action: onOpenSubagents) {
                        Label(Sign.subagents.name, systemImage: Sign.subagents.symbol)
                    }
                }

                // Attaching a supervisor to itself makes no sense, and nothing without a
                // process of its own can be supervised — there is no run to watch. A
                // pod-resident session (ultra-fast) has a real process but no tmux pane for a
                // supervisor to watch either. Matches the web's identical guard. Open,
                // read-only, whether or not one is attached yet — `SupervisionView` itself
                // decides between an attach offer and a read-only view once it has asked.
                // A supervisor's own transcript would carry a no-memory session's content into memory.
                if capabilities.canSuperviseSessions,
                    !(session.kind.map(sessionKindsWithoutProcess.contains) ?? false),
                    !(session.kind.map(sessionKindsPodResident.contains) ?? false),
                    !session.isNoMemory
                {
                    Button {
                        path.append(.supervision)
                    } label: {
                        Label(Sign.supervisor.name, systemImage: Sign.supervisor.symbol)
                    }
                }

                // Unlike the web, which hides this until a fetch confirms a bound spec exists,
                // this always shows and resolves on tap — the same "just ask, then say so if
                // there is nothing" shape the list's own swipe action and the transcript's edge
                // swipe both already use for this exact question.
                // Binding a no-memory session to a spec would carry its content somewhere that
                // outlives it.
                if capabilities.canOpenArc, !session.isNoMemory {
                    Button(action: onOpenSpec) {
                        Label("Spec", systemImage: Sign.arc.symbol)
                    }
                }

                if let conversationId = session.claudeSessionId {
                    Button {
                        UIPasteboard.general.string = conversationId
                        copiedConversationId = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            copiedConversationId = false
                        }
                    } label: {
                        Label(
                            "Copy conversation id", systemImage: copiedConversationId ? "checkmark" : "doc.on.doc")
                    }
                }

                Button {
                    UIPasteboard.general.string = "\(environment.backendURL)/session/\(actions.sessionId)"
                    copiedLink = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copiedLink = false
                    }
                } label: {
                    Label("Copy link to this session", systemImage: copiedLink ? "checkmark" : "link")
                }

                Button {
                    path.append(.export)
                } label: {
                    Label("Export transcript…", systemImage: Sign.exportTranscript.symbol)
                }

                if SessionTransfer.isAvailable(
                    for: session, isOwner: capabilities.canTransferSessions, machines: machines)
                {
                    Button {
                        path.append(.transfer)
                    } label: {
                        Label("Transfer to another machine…", systemImage: Sign.transfer.symbol)
                    }
                }

                if capabilities.canManageSessions {
                    Button {
                        Task {
                            let on = !session.sendsPicturesAsText
                            if !(await actions.setImagesAsText(on)) {
                                toasts.show(
                                    actions.errorMessage ?? "Could not change how pictures are sent", kind: .error)
                            }
                        }
                    } label: {
                        HStack {
                            Label(Sign.picturesAsText.name, systemImage: Sign.picturesAsText.symbol)
                            Spacer()
                            Text(session.sendsPicturesAsText ? "on" : "off")
                                .font(PaiTypography.caption.font)
                                .foregroundStyle(PaiPalette.Semantic.textFaint)
                        }
                    }
                    .accessibilityIdentifier("session-actions-pictures-as-text")

                    Button {
                        path.append(.timeout)
                    } label: {
                        HStack {
                            Label("Close when idle…", systemImage: "timer")
                            Spacer()
                            Text(Self.formatIdleWindow(session.effectiveIdleTimeoutMinutes))
                                .font(PaiTypography.caption.font)
                                .foregroundStyle(PaiPalette.Semantic.textFaint)
                        }
                    }

                    if SessionCompactAndClose.isAvailable(for: session, models: models) {
                        Button {
                            // Fires and dismisses at once, like Close: the compaction runs on the
                            // backend and the row reads closed when it is done.
                            actions.compactAndCloseInBackground(toasts: toasts)
                            onClose()
                        } label: {
                            Label(Sign.summariseAndClose.name, systemImage: Sign.summariseAndClose.symbol)
                        }
                        .accessibilityIdentifier("session-actions-compact-and-close")
                    }

                    if session.state != nil, session.state != .closed, session.isNoMemory {
                        Button(role: .destructive) {
                            confirmingCloseAndDelete = true
                        } label: {
                            Label("Close & delete", systemImage: Sign.closeSession.symbol)
                        }
                        .accessibilityIdentifier("session-actions-close-and-delete")
                    } else if session.state != nil, session.state != .closed {
                        Button {
                            // Fires and dismisses at once — the round trip to the agent can take
                            // several seconds, and waiting for it here would hold the sheet open
                            // that whole time. A failure still reaches the reader as a toast with
                            // Retry (`SessionActionsStore.closeInBackground`'s doc comment),
                            // wherever the app is by the time the request answers.
                            actions.closeInBackground(toasts: toasts)
                            onClose()
                        } label: {
                            Label("Close session", systemImage: Sign.closeSession.symbol)
                        }
                    }

                    // An open no-memory session is ended through Close & delete only.
                    if !(session.isNoMemory && session.state != nil && session.state != .closed) {
                        Button(role: .destructive) {
                            confirmingDelete = true
                        } label: {
                            Label("Delete session", systemImage: "trash")
                        }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .accessibilityIdentifier("session-actions-list")
        .fixtureFact("sessionActionsFirst", onSearch == nil ? "rename" : "search")
        .confirmationDialog(
            SessionCompactAndClose.closeAndDeleteTitle, isPresented: $confirmingCloseAndDelete,
            titleVisibility: .visible
        ) {
            Button("Close & delete", role: .destructive) {
                actions.closeInBackground(toasts: toasts)
                onClose()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(SessionCompactAndClose.closeAndDeleteMessage)
        }
        // No undo past this point — the confirm step is the only safety net there is, matching
        // the web's `DeleteConfirmDialog` wording exactly.
        .confirmationDialog(
            "Delete session?", isPresented: $confirmingDelete, titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive, action: onDelete)
            Button("Cancel", role: .cancel) {}
        } message: {
            if let session = actions.session {
                Text(
                    "\"\(SessionListDomain.sessionHeaderTitle(for: session))\" and everything derived from it — turns, summaries — will be deleted immediately and cannot be undone. Extracted memories are kept."
                )
            }
        }
    }

    /// The Trainer shows a new session from here on; the one it showed returns to the session
    /// list. The sheet closes at once and a toast says how it went.
    private func startFreshTrainerSession() {
        guard let api = environment.connection?.apiClient else { return }
        dismiss()
        Task {
            let problem: String? = await AppSessionOpening.startFresh(
                appID: AppRegistry.trainerID, api: api, sessions: sessionList, router: environment.router)
            if let problem {
                toasts.show(problem, kind: .error)
            } else {
                toasts.show("Fresh Trainer session. The previous one is in Sessions.")
            }
        }
    }

    private static func formatIdleWindow(_ minutes: Int?) -> String {
        guard let minutes else { return "" }
        if minutes == 0 { return "never" }
        if minutes % 60 == 0 { return "\(minutes / 60) h" }
        return "\(minutes) min"
    }
}

// MARK: - Rename

private struct RenameActionView: View {
    let actions: SessionActionsStore
    let toasts: ToastCenter
    let onDone: () -> Void

    @State private var text: String
    // Every visit starts unticked, since opening rename means naming it; nothing is sent until
    // Save, which applies the name and this choice together (`SessionActionsStore.saveRename`).
    @State private var followsPhaseName = false
    @State private var isSaving = false
    @FocusState private var fieldFocused: Bool

    init(actions: SessionActionsStore, toasts: ToastCenter, onDone: @escaping () -> Void) {
        self.actions = actions
        self.toasts = toasts
        self.onDone = onDone
        _text = State(initialValue: actions.session?.title ?? "")
    }

    private var currentlyFollowing: Bool { !(actions.session?.titleLocked ?? false) }

    private var canSave: Bool {
        !isSaving && (followsPhaseName || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        Form {
            Section {
                TextField("Session name", text: $text)
                    .accessibilityIdentifier("session-rename-field")
                    .focused($fieldFocused)
                    .disabled(followsPhaseName)
                    .submitLabel(.done)
                    .onSubmit { if canSave { Task { await save() } } }
            }
            Section {
                Toggle("Follow the phase name from the VM", isOn: $followsPhaseName)
            } footer: {
                Text(footerText)
            }
        }
        .onAppear { fieldFocused = true }
        .navigationTitle("Rename session")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }
                    .disabled(!canSave)
            }
        }
    }

    private var footerText: String {
        let now = currentlyFollowing ? "Follows the phase now." : "Named by hand now."
        return "\(now) Save applies the name and this choice."
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        if await actions.saveRename(title: text, followPhase: followsPhaseName) {
            onDone()
        } else {
            toasts.show(actions.errorMessage ?? "Rename failed", kind: .error)
        }
    }
}

// MARK: - Idle timeout

private struct IdleTimeoutActionView: View {
    let actions: SessionActionsStore
    let toasts: ToastCenter
    let offersNeverClose: Bool

    /// `nil` follows the deployment default and `0` never closes — the two values the API takes
    /// for those, so nothing here has to know what the default currently is.
    private static let choices: [(label: String, minutes: Int?)] = [
        ("Default", nil), ("1 hour", 60), ("3 hours", 180), ("12 hours", 720), ("24 hours", 1440),
        ("Never close", 0),
    ]

    private var offeredChoices: [(label: String, minutes: Int?)] {
        offersNeverClose ? Self.choices : Self.choices.filter { $0.minutes != 0 }
    }

    var body: some View {
        List {
            Section {
                ForEach(offeredChoices, id: \.label) { choice in
                    Button {
                        Task {
                            if !(await actions.setIdleTimeout(minutes: choice.minutes)) {
                                toasts.show(actions.errorMessage ?? "Could not change the idle timeout", kind: .error)
                            }
                        }
                    } label: {
                        HStack {
                            Text(choice.label)
                                .foregroundStyle(PaiPalette.Semantic.textPrimary)
                            Spacer()
                            if choice.minutes == actions.session?.idleTimeoutMinutes {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(PaiPalette.green500)
                            }
                        }
                    }
                }
            } footer: {
                Text(
                    "The process is stopped after this long with nothing sent. The conversation is kept either way, and sending again resumes it."
                )
            }
        }
        .navigationTitle("Close when idle for")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Transfer

/// The picker behind "Transfer to another machine…": every other machine, the offline ones shown
/// but disabled, the wording and the running-session warning from `SessionTransfer`. The relay can
/// run for minutes, so the row of the machine being sent to shows a spinner and the rest are inert.
private struct TransferActionView: View {
    let actions: SessionActionsStore
    let machines: [Machine]
    let toasts: ToastCenter
    let onTransferred: (String) -> Void

    @State private var sendingTo: String?

    var body: some View {
        if let session = actions.session {
            let live = SessionTransfer.isLive(session)
            List {
                if live {
                    Section {
                        Text(SessionTransfer.liveWarning)
                            .font(PaiTypography.caption.font)
                            .foregroundStyle(PaiPalette.Semantic.textPrimary)
                    }
                }
                Section {
                    ForEach(SessionTransfer.targets(for: session, machines: machines)) { machine in
                        Button {
                            Task { await send(to: machine) }
                        } label: {
                            HStack {
                                Text(SessionTransfer.rowTitle(for: machine, live: live))
                                Spacer()
                                if sendingTo == machine.slug {
                                    ProgressView()
                                } else if !machine.online {
                                    Text("offline")
                                        .font(PaiTypography.caption.font)
                                        .foregroundStyle(PaiPalette.Semantic.textFaint)
                                }
                            }
                        }
                        .disabled(!SessionTransfer.canChoose(machine, busy: sendingTo != nil))
                    }
                } footer: {
                    Text(SessionTransfer.footer(live: live))
                }
            }
            .navigationTitle("Transfer session")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func send(to machine: Machine) async {
        sendingTo = machine.slug
        defer { sendingTo = nil }
        guard let result = await actions.transfer(toAgent: machine.slug) else {
            toasts.show(actions.errorMessage ?? "Transfer failed", kind: .error)
            return
        }
        for warning in result.warnings { toasts.show(warning) }
        onTransferred(result.session.id)
    }
}

// MARK: - Export

private struct ExportActionView: View {
    let actions: SessionActionsStore

    @State private var customDate = Date()
    @State private var isExporting = false
    @State private var errorMessage: String?
    @State private var exportedFile: URL?

    var body: some View {
        List {
            Section {
                ForEach(Array(ExportPreset.allCases.enumerated()), id: \.offset) { _, preset in
                    Button {
                        Task { await export(since: preset.sinceIso()) }
                    } label: {
                        Text(preset.label)
                            .foregroundStyle(PaiPalette.Semantic.textPrimary)
                    }
                    .disabled(isExporting)
                }
            }
            Section {
                DatePicker("Custom start time", selection: $customDate)
                    .datePickerStyle(.compact)
                Button("Export from this time") {
                    Task { await export(since: ISO8601DateFormatter().string(from: customDate)) }
                }
                .disabled(isExporting)
            }
            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .foregroundStyle(PaiPalette.Semantic.errorText)
                }
            }
        }
        .navigationTitle("Export transcript")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if isExporting { ProgressView() }
        }
        .sheet(item: Binding(get: { exportedFile.map(ShareItem.init) }, set: { exportedFile = $0?.url })) { item in
            ShareSheet(activityItems: [item.url])
        }
    }

    private func export(since: String?) async {
        isExporting = true
        errorMessage = nil
        defer { isExporting = false }
        guard let result = await actions.exportTranscript(since: since) else {
            errorMessage = actions.errorMessage ?? "Export failed"
            return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(result.filename)
        do {
            try result.data.write(to: url, options: .atomic)
            exportedFile = url
        } catch {
            errorMessage = "Could not save the export"
        }
    }
}

private struct ShareItem: Identifiable {
    let url: URL
    var id: String { url.path }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
