import PAIKit
import SwiftUI

/// The voice screen: one screen with two faces, and the call decides which one shows.
///
/// The Computer face is a conversation with the switchboard. The call face is what a bus looks
/// like once Computer has connected it into a PAI session — the session's name, what the call is
/// doing, the draft filling in as it is dictated, and a control for each of the things that can
/// otherwise only be said out loud. Moving between them is not navigation: it is the backend
/// re-attaching the bus, reported on `state.bus_owner`, so there is nothing here to tap and no
/// intermediate state to render.
///
/// 🚨 **This screen does not own the call.** `ComputerCallController` lives on the connection for
/// the app's lifetime, so backing out to read a session, find a note or scroll the list leaves
/// the microphone exactly where it was — which is the point, and why this is an ordinary pushed
/// destination rather than a cover with its dismissal disabled. `ComputerCallBar` is what says a
/// call is up once this screen is gone; nothing else would, because nothing ends a call on its
/// own any more.
struct ComputerCallView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(SessionListStore.self) private var sessions
    @Environment(DraftStore.self) private var drafts

    var body: some View {
        Group {
            if let controller = environment.connection?.computerCall {
                content(controller: controller)
            } else {
                // Unreachable in practice — every door onto this screen exists only once signed
                // in — but a blank screen with a back button is better than an empty one.
                Text("Not signed in.")
                    .font(PaiTypography.body.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
            }
        }
        .paiScreenBackground()
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("computer-call-screen")
    }

    @ViewBuilder
    private func content(controller: ComputerCallController) -> some View {
        let presentation = presentation(controller: controller)
        VStack(spacing: 14) {
            header(presentation: presentation, controller: controller)

            if let failure = controller.setupFailure {
                Text(failure)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.errorText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }

            switch presentation.face {
            case .computer:
                ComputerTurnListView(rows: controller.session.turns.rows)
                if controller.isTurnMode {
                    ComputerTurnComposer(controller: controller, onEnd: { endCall(controller) })
                } else {
                    endButton(controller: controller)
                }
            case .call(let sessionId, _):
                DictatedDraftView(text: drafts.draft(for: sessionId).text)
                    // The words a call dictates arrive only through the draft — the backend
                    // writes them into the session's own draft region, never over the voice
                    // socket (`docs/VOICE_PROTOCOL.md`, "Composer text sync … is REST + SSE, not
                    // this socket") — so this screen polls for them at the same one-second
                    // cadence a composer does while its own take is running. Anything slower
                    // reads as a microphone that has stopped working.
                    .task(id: sessionId) {
                        await sessions.ensureSessionLoaded(id: sessionId)
                        while !Task.isCancelled {
                            await drafts.syncFromServer()
                            try? await Task.sleep(for: .seconds(1))
                        }
                    }
                callControls(presentation: presentation, controller: controller)
                endButton(controller: controller)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, 16)
        .padding(.bottom, 24)
    }

    // MARK: - Header

    @ViewBuilder
    private func header(presentation: ComputerCallPresentation, controller: ComputerCallController) -> some View {
        let isSessionFace = presentation.face != .computer
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: icon(for: presentation.face))
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(PaiPalette.primary500)
                    .accessibilityHidden(true)
                Text(title(for: presentation.face))
                    .font(PaiTypography.screenTitle.font)
                    .foregroundStyle(PaiPalette.Semantic.textPrimary)
                    .lineLimit(2)
                Spacer(minLength: 8)
                ComputerModeSwitch(controller: controller, isSessionFace: isSessionFace)
            }
            .padding(.horizontal, 20)
            if isSessionFace {
                Text(ComputerTurnRules.sessionFaceCaption)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textFaint)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 20)
            }
            Text(statusLine(presentation: presentation, controller: controller))
                .font(PaiTypography.body.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
                .accessibilityIdentifier("computer-call-status")
            if let notice = controller.turnNotice {
                Text(notice)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                    .accessibilityIdentifier("computer-turn-notice")
            }
        }
    }

    private func statusLine(presentation: ComputerCallPresentation, controller: ComputerCallController) -> String {
        guard presentation.face == .computer, controller.isTurnMode else { return presentation.status }
        return controller.turnScreen.status
    }

    private func endCall(_ controller: ComputerCallController) {
        Task {
            await controller.end()
            environment.router.pop()
        }
    }

    private func icon(for face: ComputerCallFace) -> String {
        switch face {
        case .computer: "waveform.circle.fill"
        case .call: "bubble.left.and.text.bubble.right.fill"
        }
    }

    private func title(for face: ComputerCallFace) -> String {
        switch face {
        case .computer: "Computer"
        case .call(_, let name): name ?? "A PAI session"
        }
    }

    // MARK: - Call controls

    /// The two spoken commands, the wake word and skipping the reply, as buttons — the same row
    /// the browser's call panel shows. Each keeps its position whatever the phase; a control that does nothing right
    /// now is drawn disabled rather than moved, so the row is learnt by position.
    @ViewBuilder
    private func callControls(presentation: ComputerCallPresentation, controller: ComputerCallController)
        -> some View
    {
        HStack(spacing: 20) {
            commandButton(
                .wake, systemImage: "mic.fill", title: "Talk", label: "Start dictating",
                identifier: "computer-call-wake", presentation: presentation, controller: controller
            )
            commandButton(
                .start, systemImage: "arrow.up.circle.fill", title: "Send", label: "Send and pause",
                identifier: "computer-call-send", presentation: presentation, controller: controller
            )
            commandButton(
                .stop, systemImage: "arrow.uturn.backward", title: "Computer",
                label: presentation.enabledCommands.contains(.start)
                    ? "Send and go back to Computer" : "Go back to Computer",
                identifier: "computer-call-stop",
                presentation: presentation, controller: controller
            )
            commandButton(
                .skip, systemImage: "forward.end.fill", title: "Skip", label: "Skip this reply",
                identifier: "computer-call-skip", presentation: presentation, controller: controller
            )
        }
    }

    @ViewBuilder
    private func commandButton(
        _ command: VoiceCallCommand, systemImage: String, title: String, label: String, identifier: String,
        presentation: ComputerCallPresentation, controller: ComputerCallController
    ) -> some View {
        let enabled = presentation.enabledCommands.contains(command)
        Button {
            Task { await controller.send(command: command) }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 26, weight: .semibold))
                    .frame(width: 56, height: 56)
                Text(title)
                    .font(PaiTypography.caption.font)
            }
            .foregroundStyle(enabled ? PaiPalette.primary500 : PaiPalette.Semantic.textFaint)
        }
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    /// Ends the call from this side rather than asking the backend to — see `VoiceCallCommand`'s
    /// own note. That is why it is outside `enabledCommands` and stays tappable in every state,
    /// including the one where the socket is down and nothing else is.
    ///
    /// Becomes a way back in once there is no call: reaching this screen after Computer hung up,
    /// or after a failed connect, would otherwise be a dead end with a red button that does
    /// nothing — and the way back in is the same door every other entry point uses.
    @ViewBuilder
    private func endButton(controller: ComputerCallController) -> some View {
        if controller.isLive {
            Button {
                endCall(controller)
            } label: {
                Image(systemName: "phone.down.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 64, height: 64)
                    .background(PaiPalette.red500, in: Circle())
            }
            .accessibilityLabel("End call with Computer")
            .accessibilityIdentifier("computer-call-end")
        } else {
            Button {
                ComputerCallEntry.open(environment)
            } label: {
                Image(systemName: "phone.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 64, height: 64)
                    .background(PaiPalette.primary500, in: Circle())
            }
            .accessibilityLabel("Call Computer")
            .accessibilityIdentifier("computer-call-start")
        }
    }

    // MARK: - Derived state

    private func presentation(controller: ComputerCallController) -> ComputerCallPresentation {
        ComputerCallPresentation.make(
            connectionState: controller.session.connectionState,
            busOwner: controller.session.busOwner,
            phase: controller.session.phase,
            sessionId: controller.session.sessionId,
            sessionName: controller.session.sessionId
                .flatMap { sessions.session(withId: $0) }
                .map { SessionListFormat.displayTitle(for: $0) },
            isSpeaking: controller.isSpeaking,
            hasEnded: controller.session.lastEndReason != nil
        )
    }
}

/// The session's draft, read-only, as it fills in.
///
/// Read-only on purpose: this is the one surface where the user watches words land rather than
/// types them, and an editable field here would race the region the backend is still writing
/// into. Attachments are deliberately absent; this is about seeing the
/// words.
private struct DictatedDraftView: View {
    let text: String

    private static let tailAnchor = "draft-tail"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(text.isEmpty ? "Nothing dictated yet." : text)
                        .font(PaiTypography.body.font)
                        .foregroundStyle(
                            text.isEmpty ? PaiPalette.Semantic.textFaint : PaiPalette.Semantic.textPrimary
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                    Color.clear.frame(height: 1).id(Self.tailAnchor)
                }
                .padding(14)
            }
            .background(PaiPalette.Semantic.raisedSurface)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .padding(.horizontal, 16)
            // Follows the tail as dictation arrives. Unconditional rather than latched, because
            // there is no reader scrolling away from it to protect: this field exists to be
            // watched filling in, and it is short-lived — a take, not a transcript.
            .onChange(of: text) { _, _ in
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(Self.tailAnchor, anchor: .bottom)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("computer-call-draft")
    }
}

// MARK: - Turn mode

/// `Auto | Turn`: how Computer takes his turns. Writes the person's setting, and a running call
/// follows at once once the server took it. Disabled on a session's face, whose call stays
/// hands-free.
private struct ComputerModeSwitch: View {
    let controller: ComputerCallController
    let isSessionFace: Bool

    private var selection: Binding<ComputerCallMode> {
        Binding(
            get: { controller.mode },
            set: { target in Task { await controller.setMode(target) } })
    }

    var body: some View {
        Picker("Turn taking", selection: selection) {
            Text("Auto").tag(ComputerCallMode.auto)
            Text("Turn").tag(ComputerCallMode.turn)
        }
        .pickerStyle(.segmented)
        .fixedSize()
        .disabled(isSessionFace || controller.isSwitchingMode)
        .accessibilityIdentifier("computer-mode-switch")
    }
}

/// His and Computer's turns, newest at the bottom. Follows the newest row until the reader
/// scrolls away by hand, and again once his own scroll brings it back to the end; a scroll this
/// view makes never re-arms it.
private struct ComputerTurnListView: View {
    let rows: [ComputerTurnRow]

    @State private var following = true
    @State private var readerScrolling = false
    @State private var expanded: Set<String> = []

    private static let tailId = "computer-turn-tail"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if rows.isEmpty {
                        Text("Your turns and Computer's answers show here.")
                            .font(PaiTypography.caption.font)
                            .foregroundStyle(PaiPalette.Semantic.textFaint)
                            .frame(maxWidth: .infinity)
                    }
                    ForEach(rows) { row in
                        ComputerTurnRowView(
                            row: row, isExpanded: expanded.contains(row.id), onToggle: { toggle(row.id) }
                        )
                        .id(row.id)
                    }
                    Color.clear.frame(height: 1).id(Self.tailId)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .onScrollPhaseChange { _, phase in
                readerScrolling = phase == .tracking || phase == .interacting || phase == .decelerating
            }
            .onScrollGeometryChange(
                for: Bool.self, of: { (geometry: ScrollGeometry) -> Bool in Self.isAtEnd(geometry) }
            ) {
                (_: Bool, atEnd: Bool) in
                if readerScrolling { following = atEnd }
            }
            .onChange(of: rows) { _, _ in
                guard following else { return }
                proxy.scrollTo(Self.tailId, anchor: .bottom)
            }
            .onAppear { proxy.scrollTo(Self.tailId, anchor: .bottom) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("computer-turn-list")
    }

    private static func isAtEnd(_ geometry: ScrollGeometry) -> Bool {
        geometry.visibleRect.maxY >= geometry.contentSize.height - 24
    }

    private func toggle(_ id: String) {
        if expanded.contains(id) {
            expanded.remove(id)
        } else {
            expanded.insert(id)
        }
    }
}

/// One row: his turn cut to three lines until tapped, Computer's answer in full, a note centred.
private struct ComputerTurnRowView: View {
    let row: ComputerTurnRow
    let isExpanded: Bool
    let onToggle: () -> Void

    var body: some View {
        switch row.who {
        case .note:
            Text(row.text)
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        case .you:
            yours
        case .computer:
            computers
        }
    }

    private var yours: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(row.text)
                .font(PaiTypography.body.font)
                .foregroundStyle(PaiPalette.Semantic.textPrimary)
                .lineLimit(isExpanded ? nil : 3)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(PaiPalette.Semantic.raisedSurface, in: RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
                .onTapGesture(perform: onToggle)
            if row.state == .sending {
                Text("Sending…")
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textFaint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 40)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(row.state == .sending ? "You, sending: \(row.text)" : "You: \(row.text)")
    }

    private var computers: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(row.text)
                .font(PaiTypography.body.font)
                .foregroundStyle(PaiPalette.Semantic.textPrimary)
                .textSelection(.enabled)
            if row.state == .stopped {
                Text("Stopped")
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textFaint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, 24)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Computer: \(row.text)")
    }
}

/// The field his turn is dictated or typed into, and the controls under it. Positions never move:
/// a control with nothing to do is disabled.
private struct ComputerTurnComposer: View {
    let controller: ComputerCallController
    let onEnd: () -> Void

    @FocusState private var focused: Bool
    /// Type was tapped while the live take still owned the field; the keyboard comes up once the
    /// field turns editable.
    @State private var focusWhenEditable = false

    private var screen: ComputerTurnScreen { controller.turnScreen }

    private var fieldBinding: Binding<String> {
        Binding(get: { controller.fieldText }, set: { text in controller.editField(text) })
    }

    var body: some View {
        VStack(spacing: 10) {
            fieldRow
            if let warning = screen.fieldWarning {
                Text(warning)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.errorText)
            }
            controls
        }
        .padding(.horizontal, 16)
        .onChange(of: screen.fieldEditable) { (_: Bool, editable: Bool) in
            guard editable, focusWhenEditable else { return }
            focusWhenEditable = false
            focused = true
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button {
                    focused = false
                } label: {
                    Image(systemName: "keyboard.chevron.compact.down")
                }
                .accessibilityLabel("Hide keyboard")
            }
        }
    }

    private var fieldRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            field
            Button {
                Task { await controller.sendTurn() }
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(PaiPalette.primary500)
            }
            .opacity(screen.sendBesideStop ? 1 : 0)
            .disabled(!screen.sendBesideStop)
            .accessibilityHidden(!screen.sendBesideStop)
            .accessibilityLabel("Send this turn")
            .accessibilityIdentifier("computer-turn-send-beside-stop")
        }
    }

    @ViewBuilder
    private var field: some View {
        if screen.fieldEditable {
            TextField("Type your turn", text: fieldBinding, axis: .vertical)
                .font(PaiTypography.body.font)
                .lineLimit(1...6)
                .focused($focused)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(PaiPalette.Semantic.raisedSurface, in: RoundedRectangle(cornerRadius: 16))
                .accessibilityIdentifier("computer-turn-field")
        } else {
            // A live take rewrites the words as they arrive, so the field is read-only meanwhile.
            ScrollView {
                Text(liveText)
                    .font(PaiTypography.body.font)
                    .foregroundStyle(
                        liveText.isEmpty ? PaiPalette.Semantic.textFaint : PaiPalette.Semantic.textPrimary
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
            }
            .defaultScrollAnchor(.bottom)
            .frame(minHeight: 44, maxHeight: 140)
            .fixedSize(horizontal: false, vertical: true)
            .background(PaiPalette.Semantic.raisedSurface, in: RoundedRectangle(cornerRadius: 16))
            .accessibilityIdentifier("computer-turn-live-text")
        }
    }

    private var liveText: String {
        let text = VoiceRecordingResult.withoutSttMarkers(controller.fieldText)
        return text.isEmpty ? "Listening…" : text
    }

    private var controls: some View {
        HStack(spacing: 12) {
            leftButton
            primaryButton
            endButton
        }
    }

    private var leftButton: some View {
        let isType = screen.left == .type
        return Button {
            if isType {
                if screen.fieldEditable {
                    focused = true
                } else {
                    focusWhenEditable = true
                }
                Task { await controller.switchToTyping() }
            } else {
                focusWhenEditable = false
                focused = false
                controller.switchToSpeaking()
            }
        } label: {
            Label(isType ? "Type" : "Speak", systemImage: isType ? "keyboard" : "mic.fill")
                .font(PaiTypography.bodyEmphasized.font)
                .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.bordered)
        .disabled(!screen.leftEnabled)
        .accessibilityIdentifier("computer-turn-left")
    }

    private var primaryTitle: String {
        switch screen.primary {
        case .send: "Send"
        case .sendingWhenWordsArrive: "Cancel send"
        case .stop: "Stop"
        }
    }

    private var primaryImage: String {
        switch screen.primary {
        case .send: "arrow.up"
        case .sendingWhenWordsArrive: "xmark"
        case .stop: "stop.fill"
        }
    }

    private var primaryButton: some View {
        Button {
            Task { await primaryAction() }
        } label: {
            Label(primaryTitle, systemImage: primaryImage)
                .font(PaiTypography.bodyEmphasized.font)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.borderedProminent)
        .disabled(!screen.primaryEnabled)
        .accessibilityHint(screen.primary == .sendingWhenWordsArrive ? "Your words stay in the field" : "")
        .accessibilityIdentifier("computer-turn-primary")
    }

    private func primaryAction() async {
        switch screen.primary {
        case .send, .sendingWhenWordsArrive: await controller.sendTurn()
        case .stop: await controller.stopComputer()
        }
    }

    private var endButton: some View {
        Button(action: onEnd) {
            Image(systemName: "phone.down.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(PaiPalette.red500, in: Circle())
        }
        .accessibilityLabel("End call with Computer")
        .accessibilityIdentifier("computer-call-end")
    }
}
