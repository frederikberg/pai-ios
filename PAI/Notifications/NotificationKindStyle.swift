import PAIKit
import SwiftUI

/// The icon and colour of a notification kind, shared by the filter chips and the rows: a row's icon
/// is the icon of the app a tap opens, so the chip and the row read as one thing.
enum NotificationKindStyle {
    /// A kind id (`NotificationKindInfo.id`, a row's `channel`); a kind this build has no mark for
    /// gets the generic bell.
    static func icon(forChannel id: String) -> String {
        switch id {
        case "sessions": "bubble.left"
        case "alerts": "exclamationmark.triangle.fill"
        case "todos": "checklist"
        case "reports": "doc.text"
        case "reminders": "bell.badge"
        default: "bell"
        }
    }

    static func color(forChannel id: String) -> Color {
        switch id {
        case "alerts": PaiPalette.amber500
        case "todos": PaiPalette.green500
        case "reports": .purple
        case "reminders": PaiPalette.blue500
        default: PaiPalette.Semantic.textMuted
        }
    }
}
