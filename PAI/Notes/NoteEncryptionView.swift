import PAIKit
import SwiftUI

/// Encrypting a note, and taking it back into the clear: what each means, said before it happens.
/// Reached from the note's actions. The body is saved like any edit, so it works offline too and
/// waits on the phone until it can go.
struct NoteEncryptionView: View {
    let noteId: String
    let notes: NotesStore

    @Environment(EncryptionStore.self) private var encryption
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var working = false
    @State private var confirmingDecrypt = false

    var body: some View {
        Form {
            switch notes.body(for: noteId) == nil ? nil : notes.lock(for: noteId) {
            case nil:
                Section { ProgressView() }
            case .clear?:
                clearSections
            case .open?:
                openSections
            case .locked?:
                Section {
                    Label("Encrypted", systemImage: "lock.fill")
                } footer: {
                    Text(EncryptionWords.lockedHint(hasKey: encryption.key != nil))
                }
            }
        }
        .navigationTitle("Encryption")
        .navigationBarTitleDisplayMode(.inline)
        .task { await notes.loadNote(id: noteId) }
        .confirmationDialog("Decrypt this note?", isPresented: $confirmingDecrypt, titleVisibility: .visible) {
            Button("Decrypt", role: .destructive) { run { await notes.decrypt(id: noteId) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its words are saved in the clear again: on PAI Cloud, in Obsidian and for agents.")
        }
    }

    @ViewBuilder private var clearSections: some View {
        Section {
            Button {
                run { await notes.encrypt(id: noteId) }
            } label: {
                Label("Encrypt this note", systemImage: "lock")
            }
            .disabled(encryption.key == nil || working)
            .accessibilityIdentifier("note-encrypt")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if encryption.key == nil {
                    Text("Create or enter your encryption key in Settings › Encryption first.")
                }
                Text(EncryptionWords.firstThenWrite)
                Text(
                    "The title stays readable, so links to this note keep working. The body becomes ciphertext "
                        + "that only your devices with the key open; agents, search and share links no longer read "
                        + "it, and its summary is cleared.")
            }
        }
    }

    @ViewBuilder private var openSections: some View {
        Section {
            Label("Encrypted", systemImage: "lock.fill")
            Button(role: .destructive) {
                confirmingDecrypt = true
            } label: {
                Label("Decrypt this note", systemImage: "lock.open")
            }
            .disabled(working)
            .accessibilityIdentifier("note-decrypt")
        } footer: {
            Text(
                "Only your devices with the key read the body. The title, the attachments and the note's "
                    + "history from before it was encrypted are not encrypted.")
        }
    }

    private func run(_ action: @escaping @MainActor () async -> Bool) {
        working = true
        Task {
            let done = await action()
            working = false
            if done {
                dismiss()
            } else {
                toasts.show("Could not change the note's encryption", kind: .error)
            }
        }
    }
}
