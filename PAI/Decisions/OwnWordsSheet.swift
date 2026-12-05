import PAIKit
import SwiftUI
import UIKit

/// Other… on an open item card: the reader's own words in a sheet with a multi-line field, stored
/// as the item's pick once saved. A sheet rather than a field inside the card, so typing never
/// changes the height of a card, which inside a reply is a transcript row measured in advance.
/// Presented from the topmost controller of the key window and hosted in UIKit, because the card
/// may sit in a collection-view cell that has no SwiftUI presentation context of its own and is
/// rebuilt while the reader types.
@MainActor
enum OwnWordsSheet {
    /// `current` is the pick when it is own words: the field starts from it and offers Remove.
    /// `store` receives the words (`nil` takes the pick away).
    static func present(for item: OpenItem, current: String?, store: @escaping @MainActor (String?) -> Void) {
        guard let presenter = topmostController() else { return }
        let hosting = UIHostingController(rootView: AnyView(EmptyView()))
        let close: @MainActor () -> Void = { [weak hosting] in hosting?.dismiss(animated: true) }
        hosting.rootView = AnyView(
            OwnWordsEditor(
                heading: "Your answer to \(item.label ?? "this")", subject: item.title, current: current,
                onSave: { (words: String) in
                    store(words)
                    close()
                },
                onRemove: {
                    store(nil)
                    close()
                },
                onCancel: close))
        hosting.modalPresentationStyle = .pageSheet
        if let sheet = hosting.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        presenter.present(hosting, animated: true)
    }

    /// The controller a sheet goes on: the key window's root, or whatever it presents on top (a
    /// sheet, the pin's own sheet).
    private static func topmostController() -> UIViewController? {
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        var presenter = windows.first?.rootViewController
        while let next = presenter?.presentedViewController { presenter = next }
        return presenter
    }
}

/// The sheet's content: what the answer is for, the field with the normal keyboard (autocorrect,
/// spell check, sentence capitals), Cancel and Save, and Remove while an own-words pick exists.
private struct OwnWordsEditor: View {
    let heading: String
    let subject: String
    let current: String?
    let onSave: (String) -> Void
    let onRemove: () -> Void
    let onCancel: () -> Void

    @State private var text: String
    @FocusState private var focused: Bool

    init(
        heading: String, subject: String, current: String?, onSave: @escaping (String) -> Void,
        onRemove: @escaping () -> Void, onCancel: @escaping () -> Void
    ) {
        self.heading = heading
        self.subject = subject
        self.current = current
        self.onSave = onSave
        self.onRemove = onRemove
        self.onCancel = onCancel
        _text = State(initialValue: current ?? "")
    }

    /// Empty words take out an own-words pick and leave an option's pick alone, so a blank field
    /// saves only when there is an own-words pick to take out.
    private var canSave: Bool {
        current != nil || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                Text(subject)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
                    .lineLimit(3)
                    .padding(.horizontal, 16)
                TextEditor(text: $text)
                    .font(.system(size: 17))
                    .foregroundStyle(PaiPalette.Semantic.textPrimary)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .autocorrectionDisabled(false)
                    .textInputAutocapitalization(.sentences)
                    .padding(.horizontal, 12)
                    .accessibilityIdentifier("own-words-field")
                if current != nil {
                    Button("Remove", role: .destructive, action: onRemove)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                        .accessibilityIdentifier("own-words-remove")
                }
            }
            .navigationTitle(heading)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel).accessibilityIdentifier("own-words-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(text) }
                        .disabled(!canSave)
                        .accessibilityIdentifier("own-words-save")
                }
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
        .interactiveDismissDisabled(text != (current ?? ""))
        .task { focused = true }
    }
}
