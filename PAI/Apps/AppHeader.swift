import PAIKit
import SwiftUI

/// The bell in every app's top bar: the way to the Notifications app, opened as picking it in the
/// Apps list does, with the unread count told in its icon and its spoken label.
struct NotificationsButton: View {
    /// The number itself as a badge, where the bar has room for it, instead of the icon's dot.
    var showsCount = false

    @Environment(AppEnvironment.self) private var environment
    @Environment(NotificationCenterStore.self) private var notifications
    @Environment(\.isListBeside) private var isListBeside: Bool
    @Environment(\.dynamicTypeSize) private var typeSize: DynamicTypeSize

    private var unread: Int { notifications.unread }

    /// The number is drawn only below the accessibility sizes: there the system's badge grows with
    /// the text until it covers the bell and nothing caps it, so the icon's dot takes its place.
    private var drawsNumber: Bool { showsCount && !typeSize.isAccessibilitySize }

    private var iconName: String { unread > 0 && !drawsNumber ? "bell.badge" : "bell" }

    private var count: Text? {
        drawsNumber ? NotificationsBadge.text(unread: unread).map { Text($0) } : nil
    }

    private var spokenLabel: String { unread > 0 ? "Notifications, \(unread) unread" : "Notifications" }

    var body: some View {
        // The list column beside this screen carries it.
        if !isListBeside {
            Button {
                openNotifications()
            } label: {
                Image(systemName: iconName)
            }
            .badge(count)
            // A bar item already drawn does not take a changed badge; a new item does.
            .id(showsCount ? unread : 0)
            .accessibilityLabel(spokenLabel)
            .accessibilityIdentifier("open-notifications")
        }
    }

    private func openNotifications() {
        guard let entry = AppRegistry.all.first(where: { $0.id == AppRegistry.notificationsID }) else { return }
        environment.open(entry)
    }
}

/// The one top bar every app's first screen wears, left to right: what the app puts `before` (its
/// plus), the Apps button, the Notifications bell, then what the app puts `after` (its settings,
/// search or "…" menu). The Apps button and the bell sit in the same place on every app, so the
/// order is declared here and nowhere else.
///
/// An app that has nothing before or after uses the form without that slot, so no empty item is
/// added to the bar.
extension View {
    func appHeader() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                AppsButton()
                NotificationsButton()
            }
        }
    }

    func appHeader<Before: View>(@ViewBuilder before: () -> Before) -> some View {
        let leading = before()
        return toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                leading
                AppsButton()
                NotificationsButton()
            }
        }
    }

    func appHeader<After: View>(@ViewBuilder after: () -> After) -> some View {
        let trailing = after()
        return toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                AppsButton()
                NotificationsButton()
                trailing
            }
        }
    }

    func appHeader<Before: View, After: View>(
        @ViewBuilder before: () -> Before, @ViewBuilder after: () -> After
    ) -> some View {
        let leading = before()
        let trailing = after()
        return toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                leading
                AppsButton()
                NotificationsButton()
                trailing
            }
        }
    }
}
