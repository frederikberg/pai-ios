import PAIKit
import SwiftUI

/// The one button that writes the picks of `items` into the owner's message: `Add 3 to message`,
/// `Update message`, `In your message ✓`, or greyed `Add to message` while nothing is picked or no
/// composer is live. It is always drawn, so nothing around it jumps. `owner` is the composer the
/// lines go to (a session, or the slot for the New Session screen).
struct AddToMessageButton: View {
    @Environment(AppEnvironment.self) private var environment

    let items: [OpenItem]
    let owner: OpenItemOwner

    private var draft: String {
        guard let key = owner.draftKey, let drafts = environment.connection?.drafts else { return "" }
        return drafts.draftText(for: key)
    }

    var body: some View {
        let add = AddToMessage.of(items, draft: draft, canWrite: owner.hasLiveComposer)
        Button(add.label) { write() }
            .font(PaiTypography.captionEmphasized.font)
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(!add.isEnabled)
            .accessibilityIdentifier("add-to-message")
    }

    private func write() {
        guard let key = owner.draftKey, let drafts = environment.connection?.drafts else { return }
        drafts.setDraftText(key: key, text: AddToMessage.apply(items, to: drafts.draftText(for: key)))
    }
}
