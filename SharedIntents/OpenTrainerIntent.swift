import AppIntents
import Foundation
import PAIKit

// Compiled into the app and into the controls extension, for the same reason as
// `OpenQuickActionsIntent`: the control opens the app only when the app holds this very type.

/// Open the Trainer with the keyboard up, ready to paste a screenshot and send it: what the
/// Trainer control opens, and available to Shortcuts and the Action button on its own.
struct OpenTrainerIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Trainer" }
    static var description: IntentDescription {
        IntentDescription("Open the Trainer in PAI, ready to type or paste.")
    }
    static var openAppWhenRun: Bool { true }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        DeepLinkInbox.shared.receive(.trainer(typing: true))
        return .result()
    }
}
