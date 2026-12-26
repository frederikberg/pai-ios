import PAIKit
import SwiftUI

/// The one button that writes the picks of `items` into the owner's message: `Add 3 to message`,
/// `Update message`, `In your message ✓`, or greyed `Add to message` while nothing is picked or no
/// composer is live (`canWrite`). It is drawn whatever it says, so nothing around it jumps, unless
/// `quiet`. `owner` is the composer the lines go to (a session, or the slot for the New Session
/// screen). `join` is given for a report in no session: the press first puts it on the next new
/// session's message, which numbers its items, and answers them.
struct AddToMessageButton: View {
    @Environment(AppEnvironment.self) private var environment

    let items: [OpenItem]
    let owner: OpenItemOwner
    /// Whether a composer is live for `owner`: decided by whoever draws the button, so it agrees
    /// with what that screen shows.
    let canWrite: Bool
    /// Nothing is drawn while there is nothing to add.
    var quiet = false
    var join: (@MainActor () async throws -> [OpenItem])?

    private var draftKey: String? { join == nil ? owner.draftKey : DraftKey.newSession }

    private var draft: String {
        guard let key = draftKey, let drafts = environment.connection?.drafts else { return "" }
        return drafts.draftText(for: key)
    }

    var body: some View {
        let add = AddToMessage.of(items, draft: draft, canWrite: canWrite || join != nil, joins: join != nil)
        if !quiet || add.isEnabled {
            Button(add.label) { press() }
                .font(PaiTypography.captionEmphasized.font)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!add.isEnabled)
                .accessibilityIdentifier("add-to-message")
        }
    }

    private func press() {
        guard let key = draftKey else { return }
        guard let join else {
            write(items, to: key)
            return
        }
        Task {
            do {
                write(try await join(), to: key)
            } catch {
                environment.connection?.toasts.show(
                    (error as? GoesAlongFailure)?.message ?? "The report could not be added to your message",
                    kind: .error)
            }
        }
    }

    private func write(_ picked: [OpenItem], to key: String) {
        guard let drafts = environment.connection?.drafts else { return }
        drafts.setDraftText(key: key, text: AddToMessage.apply(picked, to: drafts.draftText(for: key)))
        // Typing goes on after the lines, in the owner's composer when it is on screen.
        drafts.requestComposerFocus(key: key)
    }
}
