import PAIKit
import SwiftUI

extension AppEnvironment {
    /// The person's order of apps as their settings hold it.
    var appOrder: [String] { connection?.settings.registry.appOrder ?? [] }

    /// The apps this person can open right now, in their order.
    var arrangedApps: AppOrder.Arranged {
        AppRegistry.arranged(for: capabilities, order: appOrder, asleep: router.isAsleep)
    }

    /// Every app this person has, in their order, whatever the hour: what settings arranges.
    var arrangeableApps: AppOrder.Arranged {
        AppRegistry.arranged(for: capabilities, order: appOrder, asleep: false)
    }

    /// The app the person is in, or `nil` on the start screen and on a screen of no app.
    var currentAppID: String? { router.currentAppID }

    /// Goes to an app, on the screens it was left on. Todos opens on the page it was on last when
    /// it has no screens kept.
    ///
    /// Without the stack's push animation: another app is no step deeper, and the app should be
    /// in place by the time the Apps list has gone, not slide in behind it.
    func open(_ entry: AppEntry) {
        withTransaction(Transaction(animation: nil)) {
            router.open(entry, start: entry.route == .todos ? TodosEntry.route(self) : nil)
        }
    }

    /// Goes to the app the person was in before this one, and closes the Apps list. With none
    /// that they can open now, the list stays.
    func openAppBefore() {
        guard let entry = appPlaces.appBefore(current: currentAppID, in: arrangedApps.all) else { return }
        open(entry)
        appPlaces.isShowingApps = false
    }
}

/// The top bar's way to every other app: a tap opens the Apps list, a double tap goes to the app
/// the person was in before. The same button on every app's first screen, on the session list and
/// in a session.
///
/// The list opens on the first tap without waiting to see whether a second follows; the second
/// lands on the rising list and is recognised from the window's touches (`AppsButtonTaps`,
/// `RootView`), so a single tap costs no delay.
struct AppsButton: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.isListBeside) private var isListBeside: Bool

    var body: some View {
        // The list column beside this screen carries it.
        if !isListBeside {
            Button {
                environment.appsButtonTaps.buttonTapped(time: ProcessInfo.processInfo.systemUptime)
                environment.appPlaces.isShowingApps = true
            } label: {
                Image(systemName: Sign.apps.symbol)
            }
            .accessibilityLabel("Apps")
            // The double tap's way for VoiceOver, whose own double tap is the activation.
            .accessibilityAction(named: "App before") { environment.openAppBefore() }
            .accessibilityIdentifier("open-apps")
        }
    }
}

/// The numbers an app's tile and row carry: Reports shows unread reports over open decisions,
/// Notifications its unread rows.
@MainActor
enum AppCount {
    private static func reports(in connection: AppEnvironment.Connection) -> (unread: Int, decisions: Int) {
        (connection.reports.facets?.unread ?? 0, connection.openItems.openDecisions)
    }

    /// The tile's badge, `nil` when nothing waits.
    static func badge(_ entry: AppEntry, in connection: AppEnvironment.Connection?) -> String? {
        guard let connection else { return nil }
        switch entry.id {
        case AppRegistry.reportsID:
            let counts = reports(in: connection)
            return ReportsBadge.text(unread: counts.unread, decisions: counts.decisions)
        case AppRegistry.notificationsID:
            return NotificationsBadge.text(unread: connection.notifications.unread)
        default:
            return nil
        }
    }

    /// What stands at the end of the app's row in the Apps sheet; empty when nothing waits.
    static func detail(_ entry: AppEntry, in connection: AppEnvironment.Connection?) -> String {
        guard let connection else { return "" }
        switch entry.id {
        case AppRegistry.reportsID:
            let counts = reports(in: connection)
            return ReportsBadge.detail(unread: counts.unread, decisions: counts.decisions)
        case AppRegistry.notificationsID:
            return NotificationsBadge.detail(unread: connection.notifications.unread)
        default:
            return ""
        }
    }
}

struct AppTile: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var typeSize: DynamicTypeSize
    let entry: AppEntry
    let identifier: String
    /// The start screen of a wide window has room for a tile seen from an arm's length.
    var isLarge = false
    var showsBadge = true
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(spacing: 8) {
                Image(systemName: entry.sign?.filled ?? entry.systemImage)
                    .font(.system(size: isLarge ? 36 : 22, weight: .semibold))
                    .foregroundStyle(entry.hue.color)
                Text(entry.title)
                    .font(PaiTypography.bodyEmphasized.font)
                    .foregroundStyle(PaiPalette.Semantic.textPrimary)
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    .multilineTextAlignment(.center)
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: isLarge ? 148 : 86)
            .overlay(alignment: .topTrailing) { badge }
            .background(PaiPalette.Semantic.raisedSurface)
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(PaiPalette.Semantic.borderDefault, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder private var badge: some View {
        if showsBadge, let text = AppCount.badge(entry, in: environment.connection) {
            Text(text)
                .font(PaiTypography.captionEmphasized.font)
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(PaiPalette.primary500, in: Capsule())
                .padding(8)
        }
    }
}

/// The apps as tiles in the person's order: the ones shown directly, then the rest under "More".
struct AppTileGrid: View {
    let apps: AppOrder.Arranged
    let identifierPrefix: String
    /// An app whose number the screen already says elsewhere.
    var withoutBadge: String?
    let open: (AppEntry) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize: DynamicTypeSize
    @Environment(\.pageWidth) private var pageWidth: CGFloat?
    private var isWide: Bool { (pageWidth ?? 0) >= DeviceKind.wideWindow }

    /// Two columns on a phone, one where the text is too large for two; on an iPad as many as fit.
    private var columns: [GridItem] {
        let isLargeText: Bool = typeSize.isAccessibilitySize
        if DeviceKind.isPad {
            let least: CGFloat = isLargeText ? 320 : (isWide ? 200 : 150)
            return [GridItem(.adaptive(minimum: least), spacing: 12)]
        }
        if isLargeText { return [GridItem(.flexible())] }
        return [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            grid(apps.pinned)
            if !apps.pinned.isEmpty, !apps.more.isEmpty {
                Text("More")
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
                    .padding(.top, 8)
            }
            grid(apps.more)
        }
    }

    private func grid(_ entries: [AppEntry]) -> some View {
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(entries) { entry in
                AppTile(
                    entry: entry, identifier: "\(identifierPrefix)-\(entry.id)", isLarge: isWide,
                    showsBadge: entry.id != withoutBadge
                ) { open(entry) }
            }
        }
    }
}
