import PAIKit
import SwiftUI

/// The message the "From this message" dialog was opened for.
struct MessageForkTarget: Identifiable {
    let messageId: Int
    var id: Int { messageId }
}

/// "From this message": clone the conversation up to it into a new session, or reset this session
/// to it. One dialog with both choices and nothing else to ask; a refusal is shown inside it and
/// it stays open. After a clone the new session opens; after a reset the transcript reloads.
struct MessageForkSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment
    @Environment(SessionListStore.self) private var sessions
    @Environment(ToastCenter.self) private var toasts
    let sessionId: String
    let messageId: Int
    @State private var store: MessageForkStore?

    private var running: Bool {
        guard let state = sessions.session(withId: sessionId)?.state else { return false }
        return state != .closed
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(MessageFork.cloneText).font(PaiTypography.body.font)
                    Button(store?.busy == .clone ? "Cloning…" : MessageFork.cloneTitle) { run(.clone) }
                        .accessibilityIdentifier("message-fork-clone")
                }
                Section {
                    Text(MessageFork.resetText(running: running)).font(PaiTypography.body.font)
                    Button(store?.busy == .reset ? "Resetting…" : MessageFork.resetTitle, role: .destructive) {
                        run(.reset)
                    }
                    .accessibilityIdentifier("message-fork-reset")
                }
                if let error = store?.errorMessage {
                    Text(error)
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.errorText)
                        .accessibilityIdentifier("message-fork-error")
                }
            }
            .disabled(store?.busy != nil)
            .navigationTitle(MessageFork.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(store?.busy != nil)
                }
            }
        }
        .interactiveDismissDisabled(store?.busy != nil)
        .presentationDetents([.medium, .large])
        .task {
            guard store == nil, let connection = environment.connection else { return }
            store = MessageForkStore(
                sessionId: sessionId, messageId: messageId, sessionList: sessions, api: connection.apiClient)
        }
    }

    private func run(_ action: ForkAction) {
        guard let store else { return }
        Task {
            guard let response = await store.run(action) else { return }
            toasts.show(
                MessageFork.toastText(for: response, action: action),
                kind: response.launchError == nil ? .success : .info)
            // The clone opens after the sheet has left: a push made while a sheet is dismissing
            // is dropped.
            dismiss()
            if action == .clone {
                try? await Task.sleep(for: .milliseconds(400))
                _ = environment.router.openSession(id: response.session.id, messageID: nil)
            }
        }
    }
}
