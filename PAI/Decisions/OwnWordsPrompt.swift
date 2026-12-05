import PAIKit
import UIKit

/// Other… on an open item card: the reader's own words in a prompt, stored as the item's pick once
/// confirmed. A prompt rather than a field inside the card, so typing never changes the height of a
/// card, which inside a reply is a transcript row measured in advance. Presented from the topmost
/// controller of the key window, because the card may sit in a collection-view cell that has no
/// SwiftUI presentation context of its own.
@MainActor
enum OwnWordsPrompt {
    /// `current` is the pick when it is own words: the prompt starts from it and offers Remove.
    /// `store` receives the words (`nil` takes the pick away).
    static func present(for item: OpenItem, current: String?, store: @escaping @MainActor (String?) -> Void) {
        guard let presenter = topmostController() else { return }
        let alert = UIAlertController(
            title: "Your answer to \(item.label ?? "this")", message: item.title, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = current
            field.autocapitalizationType = .sentences
            field.clearButtonMode = .whileEditing
        }
        let done = UIAlertAction(title: "Done", style: .default) { [weak alert] _ in
            let words = alert?.textFields?.first?.text ?? ""
            // Empty words take out an own-words pick and leave an option's pick alone.
            if words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && current == nil { return }
            store(words)
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if current != nil {
            alert.addAction(UIAlertAction(title: "Remove", style: .destructive) { _ in store(nil) })
        }
        alert.addAction(done)
        alert.preferredAction = done
        presenter.present(alert, animated: true)
    }

    /// The controller a prompt goes on: the key window's root, or whatever it presents on top (a
    /// sheet, the pin's own sheet).
    private static func topmostController() -> UIViewController? {
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        var presenter = windows.first?.rootViewController
        while let next = presenter?.presentedViewController { presenter = next }
        return presenter
    }
}
