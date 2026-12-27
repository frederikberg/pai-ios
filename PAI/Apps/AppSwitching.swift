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

    /// The line under an app's tile name, from what the connection's stores already hold.
    /// Nil when the app has nothing to say or its store has not loaded yet — never a wrong line.
    func statusLine(for entry: AppEntry) -> AppStatusLine? {
        guard let connection else { return nil }
        switch entry.id {
        case AppRegistry.sessionsID:
            let sessions = connection.sessions.syncedSessions
            let waiting = sessions.filter { $0.displayState == .blocked }.count
            let latestOpen =
                sessions
                .filter { $0.displayState != .closed }
                .sorted { ($0.lastActivityAt ?? "") > ($1.lastActivityAt ?? "") }
                .first?.title
            return AppStatusLines.sessions(
                waitingCount: waiting,
                latestOpenTitle: latestOpen,
                hasLoaded: connection.sessions.hasLoadedSessions
            )
        case "todos":
            return todosStatusLine
        case "alarm":
            let next = connection.alarm.alarms
                .compactMap { $0.fireDate }
                .filter { $0 > Date() }
                .min()
            return AppStatusLines.alarm(nextFireDate: next, now: Date())
        case "weather":
            return weatherStatusLine(connection: connection)
        case AppRegistry.reportsID:
            return AppStatusLines.reports(
                unread: connection.reports.facets?.unread,
                decisions: connection.openItems.openDecisions,
                hasLoaded: connection.reports.facets != nil
            )
        case "usage":
            return AppStatusLines.usage(allowance: usageAllowance(connection: connection))
        default:
            return nil
        }
    }

    /// Todos: the Today view's own rows, so the line says what opening the app shows. Nil while
    /// that page has not loaded.
    private var todosStatusLine: AppStatusLine? {
        guard let page = todos.todayPage, let result = todos.results[page.key] else { return nil }
        return AppStatusLines.todos(
            page: result,
            pending: todos.pendingRows(on: page),
            todos: todos.todos,
            tickedIds: Set<String>(todos.ticked.keys),
            day: todos.personsToday
        )
    }

    /// Weather: the temperature now and the sky, from the answer the store holds.
    private func weatherStatusLine(connection: AppEnvironment.Connection) -> AppStatusLine? {
        guard let weather = connection.weather.weather else { return nil }
        let hasLocation = weather.location != nil
        guard let conditions = weather.conditions else {
            return AppStatusLines.weather(tempNow: nil, sky: nil, hasLocation: hasLocation, hasLoaded: true)
        }
        let presenter = WeatherPresenter(now: Date(), calendar: .current)
        let summary = presenter.summary(conditions)
        return AppStatusLines.weather(
            tempNow: conditions.tempNow,
            sky: summary?.sky,
            hasLocation: hasLocation,
            hasLoaded: true
        )
    }

    /// The allowance the Usage line names: the tightest of what the plan and a guest's shares hold.
    private func usageAllowance(connection: AppEnvironment.Connection) -> Allowance? {
        let usage = connection.usage.usage
        if capabilities.isGuest {
            let allowances = Allowance.ofGuest(usage: usage, credit: offer.credit?.share)
            return Allowance.tightest(allowances)
        }
        let rows = usage.map(UsageDisplay.rows) ?? []
        let allowances = rows.map(Allowance.window)
        return Allowance.tightest(allowances)
    }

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

/// The numbers an app's tile and row carry: Notifications shows its unread rows. Reports'
/// status line carries its unread and decisions; the Apps sheet's row keeps its detail.
@MainActor
enum AppCount {
    /// The tile's badge, `nil` when nothing waits.
    static func badge(_ entry: AppEntry, in connection: AppEnvironment.Connection?) -> String? {
        guard let connection else { return nil }
        switch entry.id {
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
            let unread = connection.reports.facets?.unread ?? 0
            return ReportsBadge.detail(unread: unread, decisions: connection.openItems.openDecisions)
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

    /// The line under the name; nil when the app has nothing to say.
    private var statusLine: AppStatusLine? {
        environment.statusLine(for: entry)
    }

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
                if let line = statusLine {
                    statusLineView(line)
                }
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: isLarge ? 148 : 86, maxHeight: .infinity)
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

    /// The status line: parts set apart by a dot, each in its own colour. At the largest text
    /// sizes the line wraps to two; a non-breaking space keeps every number with its word.
    private func statusLineView(_ line: AppStatusLine) -> some View {
        var attributed = AttributedString()
        for (index, part) in line.parts.enumerated() {
            if index > 0 {
                attributed.append(AttributedString(" · "))
            }
            var partString = AttributedString(part.text)
            partString.foregroundColor = color(for: part.tone)
            attributed.append(partString)
        }
        return Text(attributed)
            .font(PaiTypography.caption.font)
            .multilineTextAlignment(.center)
            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
    }

    private func color(for tone: AppStatusTone) -> Color {
        switch tone {
        case .plain: PaiPalette.Semantic.textMuted
        case .accent: PaiPalette.Semantic.accentText
        case .warn: PaiPalette.Semantic.warningText
        case .late: PaiPalette.Semantic.errorText
        }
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
