import Foundation

/// The words the Notifications app's tile and Apps row carry: how many unread rows the inbox holds.
public enum NotificationsBadge {
    /// The tile's badge, `nil` when nothing waits.
    public static func text(unread: Int) -> String? {
        guard unread > 0 else { return nil }
        return unread > 99 ? "99+" : "\(unread)"
    }

    /// The Apps row's detail: "6 unread"; empty when nothing waits.
    public static func detail(unread: Int) -> String {
        unread > 0 ? "\(unread) unread" : ""
    }
}
