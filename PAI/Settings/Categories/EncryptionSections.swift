import PAIKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings › Encryption: making the key, entering it on this iPhone, taking it off again, and
/// what it covers. The key's text form is shown once, when it is made; after that it lives in the
/// person's password manager, and the entry field is a password field so 1Password offers it.
struct EncryptionSections: View {
    @Environment(EncryptionStore.self) private var encryption
    @Environment(ToastCenter.self) private var toasts

    /// A key made on this phone and shown, not yet stored with the server.
    @State private var made: E2EKey?
    @State private var saved = false
    @State private var entered = ""
    @State private var working = false
    @State private var failure: String?
    @State private var confirmingRemove = false

    var body: some View {
        Group {
            if let key = encryption.key {
                onSection(key)
            } else if let made {
                newKeySection(made)
            } else {
                switch encryption.server {
                case .unknown: checkingSection
                case .none: createSection
                case .exists: enterSection
                }
            }
            coverageSection
        }
        .task { await encryption.refresh() }
        .confirmationDialog(
            "Remove the key from this iPhone?", isPresented: $confirmingRemove, titleVisibility: .visible
        ) {
            Button("Remove key", role: .destructive) { encryption.forget() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Encrypted words show a lock here until you enter the key again. Nothing on PAI Cloud changes.")
        }
    }

    // MARK: States

    private func onSection(_ key: E2EKey) -> some View {
        ScopedSection(title: "Your key", scope: .thisDevice) {
            Label("On for this iPhone", systemImage: "lock.shield.fill")
                .foregroundStyle(PaiPalette.green500)
            Text("Encrypted todos, notes and private entries open here, and what you write in them is encrypted here.")
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
            LabeledContent("Key id", value: key.kid)
                .font(PaiTypography.caption.font)
            if !encryption.keptOnPhone {
                Text("This iPhone could not store the key: enter it again after the app was closed.")
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.errorText)
            }
            Button("Remove key from this iPhone", role: .destructive) { confirmingRemove = true }
                .accessibilityIdentifier("encryption-remove")
        }
    }

    private var checkingSection: some View {
        ScopedSection(title: "Your key") {
            HStack {
                Text("Asking PAI Cloud whether you have a key…")
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
                Spacer()
                Button("Ask again") { Task { await encryption.refresh() } }
            }
        }
    }

    private var createSection: some View {
        ScopedSection(title: "Your key", footer: Self.createFooter) {
            Button {
                made = E2EKey.generate()
                saved = false
                failure = nil
            } label: {
                Label("Create encryption key", systemImage: "key.fill")
            }
            .accessibilityIdentifier("encryption-create")
        }
    }

    private func newKeySection(_ key: E2EKey) -> some View {
        let text = E2EKeyText.text(of: key.secret)
        return ScopedSection(title: "Save your new key", footer: Self.saveFooter) {
            Text(text)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .accessibilityIdentifier("encryption-key-text")
            Button {
                copy(text)
            } label: {
                Label("Copy key", systemImage: "doc.on.doc")
            }
            Toggle("I saved it in my password manager", isOn: $saved)
                .accessibilityIdentifier("encryption-saved")
            Button {
                run { try await encryption.create(key) }
            } label: {
                Label("Turn on encryption", systemImage: "lock.shield")
            }
            .disabled(!saved || working)
            .accessibilityIdentifier("encryption-turn-on")
            Button("Cancel", role: .cancel) {
                made = nil
                failure = nil
            }
            failureLine
        }
    }

    private var enterSection: some View {
        ScopedSection(title: "Enter your key", footer: Self.enterFooter) {
            SecureField("pai-key-v1.…", text: $entered)
                .textContentType(.password)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .font(.system(.body, design: .monospaced))
                .submitLabel(.done)
                .onSubmit(enter)
                .accessibilityIdentifier("encryption-key-field")
            Button("Unlock on this iPhone", action: enter)
                .disabled(entered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || working)
                .accessibilityIdentifier("encryption-enter")
            failureLine
        }
    }

    @ViewBuilder private var failureLine: some View {
        if let failure {
            Text(failure)
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.errorText)
                .accessibilityIdentifier("encryption-failure")
        }
    }

    private var coverageSection: some View {
        ScopedSection(title: "What is encrypted") {
            coverage("checklist", "Todos", "A todo's title and description, from its menu or the lock when adding one.")
            coverage("note.text", "Notes", Self.notesCoverage)
            coverage("face.smiling", "Me", "The words of every private entry.")
            Text(Self.whatStays)
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
        }
    }

    private func coverage(_ symbol: String, _ title: String, _ text: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(PaiTypography.bodyEmphasized.font)
                Text(text)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
            }
        } icon: {
            Image(systemName: symbol)
        }
    }

    private static let createFooter =
        "Encryption is optional. Your key is made on this iPhone and never sent to PAI Cloud; you keep it in "
        + "your password manager and enter it on your other devices."
    private static let saveFooter =
        "There is no recovery: lose this key and what it encrypted cannot be read again. It is shown only now."
    private static let enterFooter =
        "You have a key. Paste it from your password manager to read and write encrypted todos, notes and "
        + "private entries on this iPhone."
    private static let notesCoverage =
        "A note's body, from its actions. The title stays readable, so links to it keep working."
    private static let whatStays =
        "Dates, tags, lists, faces and attachments stay readable, so search and scheduling keep working. Agents, "
        + "search and share links never read encrypted words. Words you speak pass through the speech service "
        + "before they are encrypted."

    // MARK: Actions

    private func enter() {
        run { try await encryption.enter(entered) }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        working = true
        failure = nil
        Task {
            do {
                try await action()
                made = nil
                entered = ""
                toasts.show("Encryption is on for this iPhone", kind: .success)
            } catch let error as EncryptionStore.Failure {
                failure = error.message
            } catch {
                failure = error.localizedDescription
            }
            working = false
        }
    }

    /// On this iPhone's clipboard only, never handed to the Mac or iPad next to it, and gone after
    /// two minutes.
    private func copy(_ text: String) {
        UIPasteboard.general.setItems(
            [[UTType.plainText.identifier: text]],
            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
        toasts.show("Copied. Paste it into your password manager.", kind: .info)
    }
}
