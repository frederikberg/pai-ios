import AppIntents
import Foundation
import PAIKit

// Compiled into the app and into the controls extension, for the same reason as
// `OpenQuickActionsIntent`: the control opens the app only when the app holds this very type.

/// Open a new ultra-fast chat with the keyboard up: what the Ultra-fast control opens, and
/// available to Shortcuts (and so to a Home Screen icon) and the Action button on its own.
struct OpenUltrafastIntent: AppIntent {
    static var title: LocalizedStringResource { "New Ultra-fast Chat" }
    static var description: IntentDescription {
        IntentDescription("Open PAI on a new ultra-fast chat, ready to type.")
    }
    static var openAppWhenRun: Bool { true }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        DeepLinkInbox.shared.receive(.ultrafast)
        return .result()
    }
}
