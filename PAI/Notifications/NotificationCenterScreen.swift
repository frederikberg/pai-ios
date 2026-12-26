import PAIKit
import SwiftUI

/// The notification centre: the person's inbox, newest first — session messages, alerts, todo nudges,
/// reports and reminders — filtered by one kind at a time plus an Unread toggle (kept on this
/// device), with read and unread per row and "mark these read" for what the filter shows. A plain `List` rather than the
/// transcript's `UICollectionView` — rows here are clamped to a few lines of body text and open
/// only when the reader taps Show more on the row in front of them, so per the scroll-stability
/// checklist this needs no virtualization or measurement machinery, and `List` gives swipe
/// actions for free besides.
struct NotificationCenterScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.listColumn) private var listColumn: Route?
    @Environment(NotificationCenterStore.self) private var store
    @Environment(SettingsStore.self) private var settings

    /// Guards against a second `loadInitialNotifications()` on return from a pushed session —
    /// that call replaces `rows` wholesale, which would silently discard the scroll position
    /// `NavigationStack` would otherwise restore for free. Mirrors `SessionListView`'s own guard
    /// verbatim.
    @State private var hasLoadedInitialNotifications = false
    /// Which alert row, if any, is expanded in place. A tap on a session row navigates instead —
    /// see `open(_:)` — so only one of these can ever be non-nil-equivalent per screen.
    @State private var expandedAlertID: String?
    @State private var showsNotificationSettings = false

    var body: some View {
        list
            .paiScreenBackground()
            .navigationTitle("Notifications")
            // Beside the bar's buttons the list column has no room for the word.
            .navigationBarTitleDisplayMode(listColumn == nil ? .automatic : .large)
            .accessibilityIdentifier("notification-center")
            .fixtureFact("notificationKinds", store.rows.map(\.kind.rawValue).joined(separator: ","))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { AppsButton() }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await markShownRead() }
                    } label: {
                        Label("Mark these read", systemImage: Sign.read.symbol)
                    }
                    .disabled(store.shownUnread == 0)
                    .accessibilityIdentifier("notifications-mark-all-read")
                }
                if SettingsCategory.notifications.isAvailable(to: capabilities) {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button("Notification settings", systemImage: Sign.settings.symbol) {
                                if let listColumn {
                                    environment.router.show(.settingsCategory(.notifications), from: listColumn)
                                } else {
                                    showsNotificationSettings = true
                                }
                            }
                        } label: {
                            Label("More", systemImage: "ellipsis.circle")
                        }
                        .accessibilityIdentifier("notifications-more")
                    }
                }
            }
            .navigationDestination(isPresented: $showsNotificationSettings) {
                SettingsCategoryScreen(category: .notifications)
            }
            .task {
                guard !hasLoadedInitialNotifications else { return }
                // The chips come from the served kinds, so they are read before the first page: a
                // remembered kind this person is not served must not reach the server.
                if !settings.registry.isLoaded { await settings.registry.load() }
                configureStore()
                #if DEBUG
                    if let source = PaiFixtureLaunch.requestedNotificationSource() {
                        await store.setSource(source)
                    }
                #endif
                await store.loadInitialNotifications()
                hasLoadedInitialNotifications = true
                await expandPendingFocusIfAny()
            }
            .onAppear {
                store.setAttached(true)
                // Back from a pushed screen: what was read or arrived meanwhile is taken over without
                // reloading, which would discard the scroll position.
                if hasLoadedInitialNotifications { Task { await store.refreshLoadedRows() } }
            }
            .onDisappear { store.setAttached(false) }
            .onChange(of: settings.registry.notificationKinds) { _, _ in
                if configureStore() { Task { await store.loadInitialNotifications() } }
            }
            // A push tapped while the centre is already on top never runs the `.task` above
            // again — that only fires once, on first mount — so without this the new
            // `pendingFocusID` sits unconsumed until the screen is torn down and rebuilt, and
            // then expands whatever was still pending rather than nothing.
            .onChange(of: store.pendingFocusID) { _, focusID in
                guard focusID != nil else { return }
                Task { await expandPendingFocusIfAny() }
            }
    }

    /// Hands the store the served kinds and whether this person has scheduled tasks; answers whether
    /// that changed what the list asks for.
    @discardableResult
    private func configureStore() -> Bool {
        store.configure(kinds: settings.registry.notificationKinds, hasScheduledSource: capabilities.canOpenScheduler)
    }

    // MARK: - List

    private var list: some View {
        List {
            filterBar
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            if store.offersSourceChoice {
                sourceRow
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            if store.hiddenUnread > 0 {
                hintRow
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16))
                    .listRowBackground(Color.clear)
            }
            content
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable { await store.loadInitialNotifications() }
    }

    private var capabilities: Capabilities { environment.connection?.me.capabilities ?? .unknown }

    /// Unread, then All and one chip per served kind that has rows in the inbox, scrolling sideways.
    /// Each kind shows its unread count.
    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(
                    title: "Unread", systemImage: store.unreadOnly ? "checkmark.circle.fill" : "circle", count: nil,
                    isSelected: store.unreadOnly, identifier: "notifications-unread-only",
                    color: PaiPalette.primary500
                ) {
                    Task { await store.setUnreadOnly(!store.unreadOnly) }
                }
                Divider().frame(height: 20)
                chip(
                    title: "All", systemImage: "tray.2", count: store.unread,
                    isSelected: store.kindID == NotificationCenterStore.allKindID,
                    identifier: "notification-filter-all", color: PaiPalette.Semantic.textMuted
                ) {
                    Task { await store.setKind(NotificationCenterStore.allKindID) }
                }
                ForEach(store.feedKinds) { kind in
                    chip(
                        title: kind.label, systemImage: NotificationKindStyle.icon(forChannel: kind.id),
                        count: store.unreadByChannel[kind.id], isSelected: store.kindID == kind.id,
                        identifier: "notification-filter-\(kind.id)",
                        color: NotificationKindStyle.color(forChannel: kind.id)
                    ) {
                        Task { await store.setKind(kind.id) }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .accessibilityIdentifier("notification-filter")
    }

    private func chip(
        title: String, systemImage: String, count: Int?, isSelected: Bool, identifier: String, color: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage).foregroundStyle(color)
                Text(title)
                if let count, count > 0 {
                    Text("\(count)").monospacedDigit().foregroundStyle(PaiPalette.Semantic.textMuted)
                }
            }
            .font(PaiTypography.captionEmphasized.font)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(isSelected ? PaiPalette.Semantic.raisedSurface : Color.clear, in: Capsule())
            .overlay(
                Capsule().strokeBorder(isSelected ? PaiPalette.primary500 : PaiPalette.Semantic.textFaint, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    /// Scheduled runs or not, under Sessions, for the owner.
    private var sourceRow: some View {
        Picker("Sessions from", selection: sourceBinding) {
            ForEach(NotificationSource.allCases, id: \.self) { source in
                Text(source.title).tag(source)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .accessibilityIdentifier("notification-source")
    }

    /// Names the unread rows the showing kind hides, so the bell's number and the list never disagree
    /// without saying why.
    private var hintRow: some View {
        HStack(spacing: 4) {
            Text("\(store.hiddenUnread) more unread in other kinds ·")
                .foregroundStyle(PaiPalette.Semantic.textMuted)
            Button("Show all") { Task { await store.setKind(NotificationCenterStore.allKindID) } }
                .buttonStyle(.borderless)
                .foregroundStyle(PaiPalette.Semantic.accentText)
                .accessibilityIdentifier("notifications-show-all")
        }
        .font(PaiTypography.caption.font)
    }

    private var sourceBinding: Binding<NotificationSource> {
        Binding(get: { store.source }, set: { newValue in Task { await store.setSource(newValue) } })
    }

    @ViewBuilder
    private var content: some View {
        if !hasLoadedInitialNotifications {
            centeredRow { ProgressView() }
        } else if let error = store.loadError, store.rows.isEmpty {
            centeredRow {
                ContentUnavailableView {
                    Label("Couldn't load notifications", systemImage: Sign.warning.outline)
                } description: {
                    Text(error)
                }
            }
            .accessibilityIdentifier("notifications-load-error")
        } else if store.rows.isEmpty {
            centeredRow {
                VStack(spacing: 8) {
                    ContentUnavailableView(
                        emptyTitle, systemImage: store.unreadOnly ? Sign.read.symbol : Sign.bell.symbol,
                        description: Text(emptyDetail))
                    if store.hiddenUnread > 0 {
                        Button("Show all") { Task { await store.setKind(NotificationCenterStore.allKindID) } }
                    }
                }
            }
        } else {
            ForEach(store.rows) { notification in
                NotificationRowView(
                    notification: notification, isExpanded: expandedAlertID == notification.id,
                    onTap: { Task { await open(notification) } },
                    onClearAlert: { await clearAlert(notification) }
                )
                // Leading, not trailing — matching `SessionListView`'s own reasoning for why
                // Delete sits behind a sheet rather than a swipe: the destructive direction stays
                // out of reach of a thumb scrolling past. There is no destructive action here at
                // all (no delete — this is a log), so the one swipe action that
                // exists gets the safer edge.
                .swipeActions(edge: .leading) {
                    if notification.isUnread {
                        Button {
                            Task { await store.markRead(notification.id) }
                        } label: {
                            Label("Mark read", systemImage: Sign.read.symbol)
                        }
                        .tint(PaiPalette.primary500)
                    } else {
                        Button {
                            Task { await store.markUnread(notification.id) }
                        } label: {
                            Label("Mark unread", systemImage: Sign.unread.symbol)
                        }
                        .tint(PaiPalette.primary500)
                    }
                }
                .onAppear {
                    guard store.hasMoreRows, !store.isLoadingMoreRows, notification.id == store.rows.last?.id
                    else { return }
                    Task { await store.loadMoreRows() }
                }
            }
            if store.isLoadingMoreRows {
                centeredRow { ProgressView() }
            }
        }
    }

    // MARK: - Actions

    /// A session row marks itself read and navigates; an alert row marks itself read and expands
    /// in place, leaving every other row untouched — no navigation, so the
    /// unread state of the rest of the feed is simply whatever it already was.
    private func open(_ notification: PaiNotification) async {
        await store.markRead(notification.id)
        switch notification.kind {
        case .agent:
            // No session to open — it was deleted since the notification was raised. Marking it
            // read is still the right outcome; there is nowhere further to send the reader.
            guard let sessionId = notification.sessionId else { return }
            // `resolvedAnchorMessageID` re-fetches when this row's own anchor is still nil,
            // rather than trusting whatever the list fetch happened to return — see its doc
            // comment for why that is the common case, not an edge case.
            let messageID = await store.resolvedAnchorMessageID(for: notification.id)
            // Pushed, not replaced: the centre is already on the stack, so this alone gives Back
            // the "return to the list at the position it was left" behaviour wanted here —
            // no extra bookkeeping needed the way a cold push (`RootView`) does need.
            // Beside this list the session may be open already, and an open transcript has to be
            // told where to go.
            if environment.router.show(.session(id: sessionId, messageID: messageID), from: listColumn), let messageID {
                environment.connection?.transcriptJumps.request(sessionID: sessionId, messageID: messageID)
            }
        case .alert:
            expandedAlertID = (expandedAlertID == notification.id) ? nil : notification.id
        case .reminder:
            // A reminder deleted since leaves the row as the record; there is nowhere to go.
            guard let reminderId = notification.reminderId else { return }
            environment.router.show(.reminder(id: reminderId), from: listColumn)
        case .todo, .report:
            // A todo or report that is gone leaves the row as the record: the body opens in place.
            guard let url = notification.url, let link = DeepLink.from(path: url) else {
                expandedAlertID = (expandedAlertID == notification.id) ? nil : notification.id
                return
            }
            // The door a tapped push takes, so the target opens in its own app.
            DeepLinkInbox.shared.receive(link)
        }
    }

    /// The empty list's words name the filter ("No unread reports").
    private var emptyTitle: String {
        let kind = store.kindLabel?.lowercased()
        switch (store.unreadOnly, kind) {
        case (true, let kind?): return "No unread \(kind)"
        case (true, nil): return "No unread notifications"
        case (false, let kind?): return "No \(kind) yet"
        case (false, nil): return "No notifications yet"
        }
    }

    private var emptyDetail: String {
        store.unreadOnly ? "Turn off Unread to see everything." : "Alerts, messages and nudges will appear here."
    }

    /// Marks what the filter shows read and offers Undo for exactly those rows.
    private func markShownRead() async {
        guard let toasts = environment.connection?.toasts else { return }
        guard let result = await store.markShownRead() else {
            toasts.show("Couldn't mark them read", kind: .error)
            return
        }
        guard result.marked > 0 else { return }
        let ids = result.ids ?? []
        let action =
            ids.isEmpty
            ? nil
            : ToastMessage.Action(label: "Undo") { [store] in
                Task { @MainActor in
                    let undone = await store.undoMarkRead(ids: ids)
                    if !undone { toasts.show("Couldn't undo", kind: .error) }
                }
            }
        toasts.show("Marked \(result.marked) read", kind: .info, action: action, lifetimeNanos: 8_000_000_000)
    }

    private func clearAlert(_ notification: PaiNotification) async {
        await store.clearAlert(notification.id)
    }

    /// A push notification or an in-app tap can ask the centre to land on one row the moment it
    /// opens — see `NotificationCenterStore.focus(id:)`. Only ever set for an alert (a session
    /// notification is resolved straight to its session and never routes through this screen at
    /// all — see `RootView.resolveAndOpenNotification`), so this only ever expands, never
    /// navigates again.
    ///
    /// `ensureLoaded` splices the row in if it fell outside the loaded page — an old alert, most
    /// likely — so it is expandable at all rather than silently un-expandable because it was
    /// never fetched.
    private func expandPendingFocusIfAny() async {
        guard let focusID = store.consumePendingFocus() else { return }
        await store.ensureLoaded(id: focusID)
        expandedAlertID = focusID
    }

    private func centeredRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack {
            Spacer()
            content()
            Spacer()
        }
        .padding(.vertical, 24)
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }
}
