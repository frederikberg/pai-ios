import PAIKit
import SwiftUI

/// The bar under a subagent's transcript, replacing the composer. A subagent cannot be written to
/// directly, so a message goes through its conversation and shows how far it got; Stop stops this
/// one agent and nothing else (Stop & send when text is typed: the agent resumes with it).
/// Everything offered is what `SubagentControlsStore` read from the backend, never worked out
/// here. Port of `SubagentBar.tsx`.
///
/// The store is re-read when the agent's row or its conversation's row moves (the app-wide session
/// poll keeps both current), because nothing arrives on the agent's own stream when the controls
/// change; `pollWhilePending` covers the seconds in which a message is still on its way.
struct SubagentBar: View {
    let session: Session

    @Environment(AppEnvironment.self) private var environment
    @Environment(SessionListStore.self) private var sessions
    @Environment(ToastCenter.self) private var toasts

    @State private var store: SubagentControlsStore?

    var body: some View {
        // The store is built in `.task`, so the first frame has to render something or the task
        // would hang off an empty view and never run.
        VStack(alignment: .leading, spacing: 8) {
            if let store {
                content(store: store)
            } else {
                Text("This is a subagent's transcript.")
                    .font(PaiTypography.body.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
            }
        }
        .task(id: session.id) {
            guard let client = environment.connection?.apiClient else { return }
            let fresh = SubagentControlsStore(sessionId: session.id, api: client)
            store = fresh
            await fresh.refresh()
        }
        .task(id: store?.hasPending) {
            await store?.pollWhilePending()
        }
        .onChange(of: refreshCue) { _, _ in
            Task { await store?.refresh() }
        }
        .onChange(of: store?.actionError) { _, message in
            guard let message else { return }
            toasts.show(message, kind: .error)
            store?.clearActionError()
        }
        .fixtureFact("composer", "subagent-bar")
        .accessibilityIdentifier("subagent-bar")
    }

    /// Changes whenever the agent's row or its conversation's row does — the cue to ask again.
    private var refreshCue: [String?] {
        let parent = session.parentSessionId.flatMap { sessions.session(withId: $0) }
        let current = sessions.session(withId: session.id)
        return [
            current?.lastActivityAt,
            parent?.activityCounts.map { String($0.agents) },
            parent?.state.map { "\($0)" },
        ]
    }

    private var label: String { SessionListDomain.subagentLabel(for: session) ?? "this agent" }

    @ViewBuilder
    private func content(store: SubagentControlsStore) -> some View {
        let nudges = store.listedNudges
        if !nudges.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(nudges) { nudge in
                    nudgeRow(nudge)
                }
            }
        }

        if let controls = store.controls, controls.canNudge {
            composer(store: store)
            hints(store: store, controls: controls)
        } else {
            Text(store.controls?.reason ?? "This is a subagent's transcript — read-only.")
                .font(PaiTypography.body.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PaiPalette.Semantic.raisedSurface)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityIdentifier("subagent-read-only")
            if store.endsForGood {
                endAgent(store: store)
            }
        }

        if store.controls == nil, let loadError = store.loadError {
            Text(loadError)
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.errorText)
        }

        footer(store: store)
    }

    private func composer(store: SubagentControlsStore) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Message \(label)", text: Bindable(store).text, axis: .vertical)
                .lineLimit(1...5)
                .font(PaiTypography.body.font)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .background(PaiPalette.Semantic.raisedSurface)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel("Message \(label)")
                .accessibilityIdentifier("subagent-message-field")

            Button {
                Task { await store.send() }
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(store.canSend ? PaiPalette.primary500 : PaiPalette.Semantic.textFaint)
                    .frame(width: 44, height: 44)
            }
            .disabled(!store.canSend)
            .accessibilityLabel("Send to agent")
            .accessibilityIdentifier("subagent-send")
        }
    }

    /// One line per button, led by the button's own symbol, so each says what pressing it does.
    private func hints(store: SubagentControlsStore, controls: SubagentControls) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let send = SubagentBarPresenter.sendHint(for: controls.messageLands) {
                hint(send, symbol: "arrow.up.circle.fill", tint: PaiPalette.primary500)
            }
            if controls.canInterrupt {
                hint(
                    SubagentBarPresenter.stopHint(hasText: !store.typedMessage.isEmpty), symbol: "stop.circle.fill",
                    tint: PaiPalette.Semantic.errorText)
            }
        }
        .accessibilityIdentifier("subagent-hints")
    }

    private func hint(_ text: String, symbol: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .font(PaiTypography.caption.font)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func footer(store: SubagentControlsStore) -> some View {
        HStack(alignment: .center, spacing: 8) {
            if let controls = store.controls, controls.canNudge, controls.canInterrupt {
                stopButton(store: store)
            }
            Spacer(minLength: 0)
            if let parentSessionId = session.parentSessionId {
                Button("Open parent conversation") {
                    environment.router.openParent(id: parentSessionId, leaving: session.id)
                }
                .font(PaiTypography.caption.font)
                .frame(minHeight: 36)
                .accessibilityIdentifier("subagent-open-parent")
            }
        }
    }

    /// A foreground agent cannot be continued, so ending it asks first; the first tap arms the
    /// button, the second ends the agent.
    private func endAgent(store: SubagentControlsStore) -> some View {
        let confirming = store.isConfirmingEnd
        return VStack(alignment: .leading, spacing: 8) {
            Text(SubagentBarPresenter.endHint(confirming: confirming, label: label))
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                if confirming {
                    Button("Cancel") { store.isConfirmingEnd = false }
                        .font(PaiTypography.bodyEmphasized.font)
                        .frame(minHeight: 44)
                        .padding(.horizontal, 8)
                        .disabled(store.isBusy)
                        .accessibilityIdentifier("subagent-end-cancel")
                }
                stopLabelButton(
                    title: SubagentBarPresenter.endTitle(confirming: confirming, ending: store.isStopping),
                    store: store
                ) {
                    if confirming {
                        Task { await store.stop() }
                    } else {
                        store.isConfirmingEnd = true
                    }
                }
                .accessibilityIdentifier("subagent-end")
            }
        }
    }

    /// No confirmation: a stop keeps the agent and everything it had, and a message resumes it.
    private func stopButton(store: SubagentControlsStore) -> some View {
        let title =
            store.isStopping ? "Stopping…" : SubagentBarPresenter.stopTitle(hasText: !store.typedMessage.isEmpty)
        return stopLabelButton(title: title, store: store) { Task { await store.stop() } }
            .accessibilityIdentifier("subagent-stop")
    }

    /// The red-outlined button Stop and End agent share.
    private func stopLabelButton(
        title: String, store: SubagentControlsStore, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: "stop.fill")
                .font(PaiTypography.bodyEmphasized.font)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(PaiPalette.Semantic.errorText.opacity(0.45), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .foregroundStyle(PaiPalette.Semantic.errorText)
        .opacity(store.isBusy ? 0.5 : 1)
        .disabled(store.isBusy)
    }

    private func nudgeRow(_ nudge: SubagentNudge) -> some View {
        let isInterrupt = nudge.kind == .interrupt
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: isInterrupt ? "stop.fill" : "paperplane.fill")
                .font(PaiTypography.caption.font)
                .foregroundStyle(isInterrupt ? PaiPalette.Semantic.errorText : PaiPalette.Semantic.textFaint)
                .accessibilityLabel(isInterrupt ? "Stop" : "Message")
            Text(SubagentBarPresenter.stateLabel(nudge.state))
                .font(PaiTypography.captionEmphasized.font)
                .foregroundStyle(stateForeground(nudge))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(stateBackground(nudge))
                .clipShape(RoundedRectangle(cornerRadius: 4))
            Text(SubagentBarPresenter.detail(for: nudge))
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("subagent-nudge")
    }

    private func stateForeground(_ nudge: SubagentNudge) -> Color {
        if nudge.state == .failed { return PaiPalette.Semantic.errorText }
        return SubagentBarPresenter.isDone(nudge) ? PaiPalette.green700 : PaiPalette.Semantic.textSecondary
    }

    private func stateBackground(_ nudge: SubagentNudge) -> Color {
        if nudge.state == .failed { return PaiPalette.Semantic.errorBackground }
        return SubagentBarPresenter.isDone(nudge) ? PaiPalette.green100 : PaiPalette.Semantic.raisedSurface
    }
}
