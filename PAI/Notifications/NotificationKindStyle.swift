import PAIKit
import SwiftUI

/// The icon and colour of a notification kind, shared by the filter chips and the rows: a row's icon
/// is the icon of the app a tap opens, so the chip and the row read as one thing.
enum NotificationKindStyle {
    /// A kind id (`NotificationKindInfo.id`, a row's `channel`); a kind this build has no mark for
    /// gets the generic bell.
    static func sign(forChannel id: String) -> Sign {
        switch id {
        case "sessions": .session
        case "alerts": .warning
        case "todos": .todos
        case "reports": .reports
        case "reminders": .reminder
        default: .bell
        }
    }

    static func icon(forChannel id: String) -> String { sign(forChannel: id).symbol }

    /// The alerts kind is a warning to read, not a failure: amber, not the warning's own red.
    static func color(forChannel id: String) -> Color {
        id == "alerts" ? SignHue.amber.color : sign(forChannel: id).color
    }
}
