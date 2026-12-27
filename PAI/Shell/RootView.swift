import PAIKit
import SwiftUI
import UserNotifications

/// The app's outermost screen: the gate, and the navigation stack behind it.
struct RootView: View {
    @State private var environment = AppEnvironment.shared
    /// Whatever `CrashReporter` captured before this launch, if any — read once on appear rather
    /// than continuously, since nothing after launch can change what already happened before it.
    @State private var pendingCrash: CrashRecord?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var widthClass: UserInterfaceSizeClass?
    /// An iPad window's width, and the detail column's in a wide one: the widths a page is centred in.
    @State private var windowWidth: CGFloat = 0
    @State private var detailWidth: CGFloat = 0
    /// Whether a wide window shows its list column.
    @State private var columns: NavigationSplitViewVisibility = .all
    /// The account-wide notification stream — live only while the phone is actually
    /// in front of the reader. Rebuilt on every foreground rather than reused across a
    /// background/foreground cycle: `PaiNotificationStreamClient.disconnect()` is a one-shot stop
    /// for the whole instance, matching `PaiSseClient`'s own lifetime, so "resume" here means a
    /// fresh client the same way opening a session again builds a fresh `PaiSseClient` rather
    /// than un-stopping the old one.
    @State private var notificationStream: PaiNotificationStreamClient?
    /// When a notification for the open session counts as seen — see `SessionAttention`.
    @State private var attention = SessionAttention()
    /// A notification arriving while the app is open: nothing is pushed while it is in use, so this
    /// shows it instead.
    @State private var arrivals = RootView.makeArrivals()
    /// Tells the server while the app is in front, so no device of this person is pushed meanwhile.
    @State private var presence: PresenceReporter?
    /// Shows an arrival's banner again when the app returns within the server's push-hold window.
    @State private var missedArrivals: MissedArrivalReplay?
    /// The New todo sheet, opened by the control and the Home Screen quick actions, in the mode
    /// the way in asked for.
    @State private var addingTodo = false
    @State private var addingMode: TodoAddMode = .line
    /// A todo opened from outside: a nudge's push, a link to it, or the first of the todos plain
    /// words became in the sheet above.
    @State private var openedTodo: TodoSheetTarget?
    @State private var landedAtLaunch = false
    /// The new-session screen over the start screen, the way its bar asked for it.
    @State private var startAsk: StartAsk?

    /// The parked deep link, if one is waiting. Read through the observable inbox rather than
    /// polled, so a notification tapped while the app is already open navigates immediately
    /// rather than on whatever the next redraw happens to be.
    private var deepLinks: DeepLinkInbox { DeepLinkInbox.shared }

    var body: some View {
        content
            .preferredColorScheme(colorScheme)
            .task(id: environment.connection == nil) {
                // Signed out: the stream of the sign-in that ended would retry for as long as the
                // app runs.
                if environment.connection == nil {
                    notificationStream?.disconnect()
                    notificationStream = nil
                }
                await environment.loadStartupState()
                // Set once, unconditionally, rather than left to the `.onChange` below — that
                // only fires on an actual change, so a badge APNs set while the app was
                // backgrounded and then cleared elsewhere (the web, another device) never gets a
                // change to react to here: the launch value and the freshly fetched true value
                // are both zero, and a badge stuck showing a stale count survives indefinitely.
                if let unread = environment.connection?.notifications.unread {
                    try? await UNUserNotificationCenter.current().setBadgeCount(badgeCount(unread: unread))
                }
                // The delivered-notification half of the same self-heal: a banner
                // read from elsewhere while this app was not running yet has no earlier moment
                // to have been cleared at.
                if let connection = environment.connection {
                    await PushRegistrar.reconcileDeliveredNotifications(against: connection.notifications)
                    connectNotificationStream(connection)
                }
                // Concurrent, not sequential: `pollMachines()` never returns on its own (it loops
                // until the task is cancelled), so chaining a second poll after it would simply
                // never run.
                async let machinePoll: Void = environment.pollMachines()
                async let notificationPoll: Void = environment.pollNotificationSummary()
                _ = await (machinePoll, notificationPoll)
            }
            .onAppear { pendingCrash = CrashReporter.readUnseen() }
            // Sleep time begins and ends on the clock, so something has to look at it: a timer to the
            // next boundary, every return to the front, and the clock or the time zone changing.
            .task(id: environment.sleepMode.nextBoundary) { await sleepUntilNextBoundary() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) {
                _ in
                environment.sleepMode.refresh()
                syncSleepToServer()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name.NSSystemTimeZoneDidChange)) { _ in
                environment.sleepMode.refresh()
                syncSleepToServer()
            }
            // The window this phone holds is what the server holds pushes back by: told again
            // whenever the window or the wake-early moment changes, and above whenever the clock or
            // the zone it is read in does.
            .onChange(of: environment.sleepMode.settings) { _, _ in syncSleepToServer() }
            // The springboard badge reads zero while the sessions are put away and the unread count
            // again once the window ends.
            .onChange(of: environment.router.isAsleep) { _, _ in
                guard let unread = environment.connection?.notifications.unread else { return }
                Task { try? await UNUserNotificationCenter.current().setBadgeCount(badgeCount(unread: unread)) }
            }
            // What a screenshot run checks first: behind the sign-in gate, every screen it asks for
            // is the sign-in screen.
            .fixtureFact("gate", String(describing: environment.router.gate))
            .fixtureFact("stackFirst", stackFirstFact)
            // Two triggers, because a link and a usable app arrive in either order: tapped while
            // the app is open, the link is last; tapped from cold, the gate opening is last.
            .onChange(of: deepLinks.pending) { _, _ in consumeDeepLink() }
            .onChange(of: environment.router.gate) { _, _ in
                landAtLaunch()
                consumeDeepLink()
            }
            .task { landAtLaunch() }
            // Reaching a session — by any route other than tapping the notification itself,
            // which already marks its own row read on the way in
            // (`resolveAndOpenNotification`) — clears whatever is still waiting for it, once the
            // reader is engaged (`SessionAttention`): the tap that opened it clears at once, a
            // session restored at launch waits for the first touch. Read from the router rather
            // than tracked separately, the same reason `openSessionID` itself is derived: the
            // session list, a deep link, and a freshly created session all funnel through this one
            // value changing. The live-arrival case (a notification for the session already on
            // screen) is handled where it arrives, in `connectNotificationStream`'s
            // `onNotification`, under the same rule.
            .onChange(of: environment.router.openSessionID) { _, sessionID in
                guard let sessionID, let store = environment.connection?.notifications else { return }
                if attention.shouldClearNow(sessionID) {
                    Task { await store.markSessionRead(sessionID) }
                }
            }
            // The held request is released by the next touch or key in any window.
            .onAppear {
                UserActivityRecognizer.onActivity = { [attention, environment] in
                    guard let held = attention.noteActivity(), held == environment.router.openSessionID,
                        let store = environment.connection?.notifications
                    else { return }
                    Task { await store.markSessionRead(held) }
                }
                // A second tap on the Apps button lands on the Apps list rising over it, so it is
                // recognised here, from the window's touches, rather than by the button.
                UserActivityRecognizer.onTouchDown = { [environment] (point: CGPoint) in
                    let time: TimeInterval = ProcessInfo.processInfo.systemUptime
                    if environment.appsButtonTaps.touchDown(at: point, time: time) { environment.openAppBefore() }
                }
                UserActivityRecognizer.installOnAllWindows()
            }
            // The URL half — a shortcut or widget that opens the app by URL rather than through
            // an App Intent, and a universal link tapped in another app, which SwiftUI hands
            // here as its URL rather than as a browsing user activity. Parked through the same
            // inbox so there is one path to a screen from outside, not two that can disagree.
            .onOpenURL { url in
                guard let link = DeepLink.from(url: url) ?? DeepLink.from(webURL: url) else { return }
                deepLinks.receive(link)
            }
            // The network came back while the app is in front: replace a stream the path change
            // may have killed without a word.
            .onReceive(NotificationCenter.default.publisher(for: StreamWake.name)) { note in
                notificationStream?.reviveIfStale(force: StreamWake.isForced(note))
            }
            // Presented once per capture, then only marked seen — never deleted on dismiss: this is
            // the only capture of the reason string Apple's own crash report leaves out, so the
            // file stays reachable from Settings until deleted there or through the debug bridge's
            // `POST /crash/clear`.
            .sheet(item: $pendingCrash) { crash in
                CrashReportSheet(record: crash)
                    .onAppear { CrashReporter.markSeen(crash) }
            }
            // The Apps list of every top bar's Apps button. Presented from here, above the
            // navigation stack, so the screen that asked for it can be replaced underneath it.
            .sheet(isPresented: appsListBinding) {
                AppsHomeSheet()
                    .environment(environment)
            }
    }

    /// The arrival store; a fixture run asking for the banner keeps it up instead of letting it go.
    private static func makeArrivals() -> ArrivalBannerStore {
        #if DEBUG
            if PaiFixtureLaunch.isEnabled(), PaiFixtureLaunch.showsArrivalBanner() {
                return ArrivalBannerStore(sleep: { _ in try await Task.sleep(for: .seconds(3600)) })
            }
        #endif
        return ArrivalBannerStore()
    }

    /// `-PaiFixtureArrivalBanner`: one notification arrives as the screen opens.
    private func showFixtureArrival() {
        #if DEBUG
            guard PaiFixtureLaunch.isEnabled(), PaiFixtureLaunch.showsArrivalBanner() else { return }
            arrivals.show(
                PaiNotification(
                    id: "fixture-arrival", kind: .agent, title: "Nightly checks finished", body: "",
                    createdAt: "2026-01-01T00:00:00Z",
                    readAt: nil, sessionId: nil, sessionTitle: nil, anchor: nil, alert: nil, taskId: nil, taskName: nil)
            )
        #endif
    }

    @ViewBuilder
    private var content: some View {
        switch environment.router.gate {
        case .needsConfiguration:
            SignInView(environment: environment, reason: .firstLaunch)
                .readableColumn(ReadableWidth.page)
                .paiScreenBackground()
        case .tokenRejected:
            SignInView(environment: environment, reason: .rejected(environment.lastAuthFailure))
                .readableColumn(ReadableWidth.page)
                .paiScreenBackground()
        case .ready:
            if let connection = environment.connection {
                ZStack(alignment: .bottom) {
                    // A plain `VStack`, not `.safeAreaInset(edge: .top)` on the `NavigationStack`.
                    // The inset approach let the banner draw see-through over a pushed screen's
                    // own content instead of pushing it down — a pushed `List` that paints its own
                    // edge-to-edge background (`paiScreenBackground()`'s `ignoresSafeAreaEdges:
                    // .all`) does not reliably inherit an inset reserved by an ancestor outside the
                    // `NavigationStack`, across a UIKit-bridged push. A `VStack` sidesteps that
                    // whole class of interaction: the banner's natural height is ordinary layout,
                    // not a safe-area negotiation, so the `NavigationStack` genuinely gets a
                    // smaller frame rather than a promise of one. It still sits below the status
                    // bar the same way, since a `VStack` respects the top safe area by default.
                    VStack(spacing: 0) {
                        // About the agents' sign-in, so it waits with them.
                        if !environment.router.isAsleep {
                            ClaudeAuthBanner()
                            VibeSignInPrompt()
                        }
                        // Sits with the auth banner rather than inside the stack, and for the
                        // same reason its own comment gives: this has to push the screen down,
                        // not draw over it, and a pushed screen that paints its own background
                        // does not reliably honour a safe-area inset reserved outside the stack.
                        ComputerCallBar(
                            controller: connection.computerCall,
                            sessions: connection.sessions,
                            isShowingCall: environment.router.path.last == .computerCall
                        ) {
                            environment.router.surface(.computerCall)
                        }
                        // A take that records into a session while the reader is elsewhere: the way
                        // back to that session.
                        RecordingReturnBar(
                            voice: connection.voice, sessions: connection.sessions,
                            top: environment.router.path.last, callIsLive: connection.computerCall.isLive
                        ) { destination in
                            openRecording(destination)
                        }
                        navigation
                    }
                    ToastOverlay(toasts: connection.toasts, clearsBottomBars: true)
                }
                .overlay(alignment: .top) {
                    ArrivalBannerView(
                        store: arrivals, alarms: connection.ringingAlarms,
                        isOnAlarmScreen: environment.router.path.contains(.alarm),
                        onOpen: { environment.router.surfaceInItsApp(.notifications) },
                        onOpenAlarm: { environment.router.surfaceInItsApp(.alarm) })
                }
                // The one page ground for every screen the stack pushes — none of them paint
                // their own, so this is what stops each one falling through to pure black. See
                // `paiScreenBackground()`'s own doc comment for why that step matters.
                .paiScreenBackground()
                .fullScreenCover(isPresented: $addingTodo) {
                    TodoAddSheet(
                        todos: environment.todos,
                        draft: TodoCaptureDraft { [client = connection.apiClient] text in
                            try await client.todosParse(text: text, list: nil, source: .ios)
                        },
                        initialMode: addingMode,
                        onOpen: { todoId in openAddedTodo(todoId) },
                        onComposed: { composed in openComposedTodo(composed, toasts: connection.toasts) })
                }
                .sheet(item: $openedTodo) { target in TodoSheetView(todoId: target.id) }
                .sheet(isPresented: guideBinding(connection)) { welcomeGuide(connection) }
                .task(id: connection.me.me?.identity) { await offerWelcomeGuide(connection) }
                .task { showFixtureArrival() }
                .environment(environment)
                .environment(environment.encryption)
                .environment(connection.sessions)
                .environment(connection.machines)
                .environment(connection.usage)
                .environment(connection.claudeAuth)
                .environment(connection.settings.vibeAccount)
                .environment(connection.transcript)
                .environment(connection.settings)
                .environment(connection.drafts)
                .environment(connection.me)
                .environment(connection.selfReports)
                .environment(connection.toasts)
                .environment(connection.secretGrants)
                .environment(connection.notes)
                .environment(connection.notesBrowse)
                .environment(connection.noteMeaning)
                .environment(connection.staging)
                .environment(connection.outbox)
                .environment(connection.notifications)
                // Only settles a token the backend has not seen yet — silent, and a no-op in the
                // common case. Asking for permission is deliberately NOT here: the system prompt
                // appears at most once per install and never again, so spending it the instant
                // the app opens, over whatever screen happens to be in front of the person, is
                // the worst possible moment. It lives behind an explicit control in Settings.
                .task {
                    // 🚨 Both halves, every launch, and the order matters less than the fact that
                    // the first one happens at all. Apple's contract is that an app asks for a
                    // token on every launch, because a token is not permanent — a restore from
                    // backup or an OS-level rotation issues a new one and silently invalidates
                    // the old. Asking only from the Settings button would mean never asking
                    // again after the first grant, since that button is shown only while the
                    // permission is still unanswered. Push would then go quiet with the app
                    // still reporting notifications as on, which is the worst way to fail.
                    await PushRegistrar.registerForRemoteNotificationsIfAuthorized(store: connection.push)
                    // Whether this person's device may be registered depends on who they are.
                    await connection.me.ensureKnown()
                    // A read the stream's connect asked for before the role was known was dropped.
                    await connection.openItems.refresh()
                    await connection.push.setSleep(environment.sleepMode.deviceChoice())
                    await connection.push.registerWithBackendIfNeeded()
                    // Where a silent read-sync push actually reaches app code —
                    // `PushRegistrar.application(_:didReceiveRemoteNotification:fetchCompletionHandler:)`
                    // has no environment of its own to read `connection.notifications` from, since
                    // it can fire before this screen — or any screen — is on top. Set once here,
                    // the same way `PushRegistrar.store` is, and for the same reason.
                    PushRegistrar.notificationsStore = connection.notifications
                    // The scene was already active before the connection existed, so no phase
                    // change will report it.
                    if scenePhase == .active {
                        presenceReporter(connection).setActive(true)
                        environment.todos.follow()
                    }
                }
                .environment(\.terminalStreamClientFactory) { sessionID, callbacks in
                    PaiTerminalStreamClient(
                        sessionId: sessionID,
                        requestFactory: connection.requestFactory,
                        callbacks: callbacks
                    )
                }
                // Mirrors the unread count into the springboard badge — the
                // half `aps.badge` cannot cover, since that only ever updates the badge when a
                // push actually arrives, not when a swipe or a mark-all-read changes the count
                // from inside the running app.
                .onChange(of: connection.notifications.unread) { _, unread in
                    Task { try? await UNUserNotificationCenter.current().setBadgeCount(badgeCount(unread: unread)) }
                }
                // The stream is only ever worth holding open while this screen is actually in
                // front of the reader — see `notificationStream`'s own doc comment for why
                // backgrounding tears it down rather than merely pausing it, and why the
                // foreground side rebuilds rather than resumes. `.inactive` (a brief transitional
                // state — the app switcher, an interruption) is deliberately not a disconnect
                // trigger: treating it as one would thrash the connection on every such transition
                // with no benefit, since the process keeps running throughout.
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active:
                        environment.sleepMode.refresh()
                        syncSleepToServer()
                        attention.setAppActive(true)
                        presenceReporter(connection).setActive(true)
                        let replay = missedArrivalReplay(connection)
                        Task { await replay.returned() }
                        UserActivityRecognizer.installOnAllWindows()
                        AppVoiceDiagnosticsLog.shared.log(.info, .lifecycle, "app active")
                        // Back from `.inactive` the stream was never closed; `StreamWake` below
                        // replaces it if it went quiet.
                        if notificationStream == nil { connectNotificationStream(connection) }
                        connection.openItems.retryPicks()
                        connection.wakeWordSamples.drain()
                        // A send or a dictation still owed to the server picks up at once rather
                        // than after whatever backoff it was waiting out while suspended.
                        connection.outbox.retryNow()
                        connection.voice.resumeOwedTakes()
                        Task { await connection.notes.resumeSync() }
                        // Todos waiting to go out leave now; what changed elsewhere is read.
                        environment.todos.retryNow()
                        environment.todos.follow()
                        // Sync at once instead of up to a poll interval from now, and let the
                        // open transcript replace a connection the OS suspended while away.
                        connection.sessions.requestSync()
                        LocationReporter.shared.foregroundFix()
                        // A guest's switches may have been turned meanwhile. Over the start
                        // screen its refresh reads the offer with everything else, so one
                        // foreground never reads it twice.
                        if isOnStart {
                            Task { await environment.refreshStartStatus() }
                        } else {
                            Task { await environment.refreshOffer() }
                        }
                        // A file shared into a session from another app is on its draft by now.
                        Task { await connection.drafts.syncFromServer() }
                        StreamWake.post(force: false)
                        Task {
                            await connection.notifications.refreshSummary()
                            await PushRegistrar.reconcileDeliveredNotifications(against: connection.notifications)
                        }
                        // Banners of alarms that stopped while the phone was away. Only a read
                        // that succeeded counts: no answer must not clear a ringing alarm's banners.
                        Task {
                            guard let list = try? await connection.apiClient.listAlarms() else { return }
                            await PushRegistrar.clearStoppedAlarmNotifications(ringing: Set(list.ringing.map(\.id)))
                        }
                    case .background:
                        environment.todos.unfollow()
                        environment.todos.flushCache()
                        attention.setAppActive(false)
                        presence?.setActive(false)
                        missedArrivals?.left()
                        // The one place a backgrounding is guaranteed to be observed — flushed here
                        // rather than trusting the periodic loop alone, since a device suspended
                        // for hours right after this could otherwise lose everything since its
                        // last tick.
                        AppVoiceDiagnosticsLog.shared.log(.info, .lifecycle, "app backgrounded")
                        AppVoiceDiagnosticsLog.shared.flush()
                        notificationStream?.disconnect()
                        notificationStream = nil
                    case .inactive:
                        attention.setAppActive(false)
                        presence?.setActive(false)
                        missedArrivals?.left()
                    @unknown default:
                        break
                    }
                }
            } else {
                // `ready` without a connection should be unreachable; showing sign-in is the only
                // state a user can act on, and a blank screen is the alternative.
                SignInView(environment: environment, reason: .firstLaunch)
            }
        }
    }

    // MARK: - Navigation

    private var isOnStart: Bool { shownPath.isEmpty && !environment.router.isAsleep }

    /// The screens, and over them what the start screen's bar opens. Presented from here because
    /// an iPad replaces the start screen's stack with two columns the moment the new session opens.
    private var navigation: some View {
        screens
            .sheet(item: $startAsk) { (ask: StartAsk) in CreateSessionView(dictates: ask == .speak) }
            // A link or a notification that moves on takes the screen with it, as it does everywhere.
            .onChange(of: isOnStart) { (_: Bool, isOnStart: Bool) in
                if !isOnStart { startAsk = nil }
            }
    }

    @ViewBuilder
    private var screens: some View {
        if DeviceKind.isPad { padNavigation } else { stackNavigation }
    }

    /// Every screen on one stack: a phone, and an iPad window too narrow for two columns.
    private var stackNavigation: some View {
        NavigationStack(path: navigationPath) {
            rootScreen
                .readablePage(.apps)
                .navigationDestination(for: Route.self) { route in
                    page(for: route)
                }
        }
    }

    private func page(for route: Route) -> some View {
        destination(for: route).benchAppearance(route).readablePage(route)
    }

    /// The two columns of a wide iPad window; `nil` in a narrow one and on the start screen.
    private var split: WideSplit? {
        guard DeviceKind.isPad, widthClass == .regular, windowWidth == 0 || windowWidth >= DeviceKind.wideWindow,
            landedAtLaunch || !environment.router.path.isEmpty
        else { return nil }
        return WideSplit(path: environment.router.path, asleep: environment.router.isAsleep)
    }

    private var padNavigation: some View {
        VStack(spacing: 0) {
            if let split {
                splitNavigation(split)
            } else {
                stackNavigation.environment(\.pageWidth, windowWidth)
            }
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { (width: CGFloat) in windowWidth = width }
        .sheet(isPresented: newSessionBinding) {
            CreateSessionView().environment(\.listColumn, split?.list == .sessions ? .sessions : nil)
        }
        .fixtureFact("wideList", split.map { String(describing: $0.list) } ?? "none")
        .fixtureFact("wideDetail", split.map { String($0.detail.count) } ?? "none")
    }

    /// The new-session screen over both columns; the stack presents its own.
    private var newSessionBinding: Binding<Bool> {
        Binding(
            get: { split != nil && environment.router.path.contains(.createSession) },
            set: { (shown: Bool) in if !shown { environment.router.removeRoute(.createSession) } })
    }

    private func splitNavigation(_ split: WideSplit) -> some View {
        NavigationSplitView(columnVisibility: $columns) {
            listColumn(split)
                // One control hides and shows the list, at one place in the detail column.
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(min: 300, ideal: 340, max: 420)
        } detail: {
            detailColumn(split)
        }
        .navigationSplitViewStyle(.balanced)
        // With nothing picked the list is what the person came for.
        .onChange(of: split.detail.isEmpty, initial: true) { (_: Bool, isEmpty: Bool) in
            if isEmpty { columns = .all }
        }
    }

    private func listColumn(_ split: WideSplit) -> some View {
        NavigationStack {
            listScreen(split.list)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { leaveListButton(split) }
                }
        }
        .environment(\.listColumn, split.list)
        .id(split.list)
    }

    @ViewBuilder
    private func listScreen(_ list: Route) -> some View {
        switch list {
        case .apps: AppsColumn()
        case .todosBrowse: TodoBrowseScreen().appHeader().paiListBackground()
        default: destination(for: list)
        }
    }

    private func leaveListButton(_ split: WideSplit) -> some View {
        Button {
            environment.router.back(to: split.pathBeforeList(asleep: environment.router.isAsleep))
        } label: {
            Image(systemName: "chevron.left")
        }
        .accessibilityLabel("Back")
        .accessibilityIdentifier("leave-list")
    }

    /// Keyed on its root: another pick in the list is another stack, so nothing the last one had
    /// pushed or was showing carries over.
    private func detailColumn(_ split: WideSplit) -> some View {
        NavigationStack(path: detailPath(split)) {
            detailRoot(split)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { listToggle }
                }
                .navigationDestination(for: Route.self) { route in
                    page(for: route)
                }
        }
        .environment(\.isListBeside, columns != .detailOnly)
        .environment(\.pageWidth, detailWidth)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { (width: CGFloat) in detailWidth = width }
        .id(split.detail.first)
    }

    @ViewBuilder
    private func detailRoot(_ split: WideSplit) -> some View {
        if let first = split.detail.first {
            page(for: first)
        } else {
            NothingPickedView(list: split.list).paiScreenBackground()
        }
    }

    private var listToggle: some View {
        let isShown: Bool = columns != .detailOnly
        return Button {
            withAnimation { columns = isShown ? .detailOnly : .all }
        } label: {
            Image(systemName: "sidebar.left")
        }
        .accessibilityLabel(isShown ? "Hide the list" : "Show the list")
        .accessibilityIdentifier("toggle-list")
    }

    /// What is pushed on the detail column's root. Written only by the stack's own Back, like
    /// `navigationPath`, and not by a stack whose root has already been replaced.
    private func detailPath(_ drawn: WideSplit) -> Binding<[Route]> {
        Binding(
            get: { Array((split ?? drawn).detail.dropFirst()) },
            set: { (pushed: [Route]) in
                guard let current = split, let root = current.detail.first, root == drawn.detail.first,
                    pushed != Array(current.detail.dropFirst())
                else { return }
                let asleep: Bool = environment.router.isAsleep
                let next: [Route] = current.path(showing: [root] + pushed, asleep: asleep)
                environment.router.back(
                    to: Route.pathAfterLeavingSubagents(from: environment.router.path, to: next))
            })
    }

    /// The sleep screen while the sessions are put away, the start screen otherwise.
    @ViewBuilder
    private var rootScreen: some View {
        if environment.router.isAsleep {
            SleepScreen()
        } else {
            AppsHomeScreen { (ask: StartAsk) in startAsk = ask }
        }
    }

    /// Tells the backend this phone's sleep window if it differs from what it was last told.
    /// Nothing happens without a connection or a push token.
    private func syncSleepToServer() {
        guard let push = environment.connection?.push else { return }
        let choice = environment.sleepMode.deviceChoice()
        Task { await push.setSleep(choice) }
    }

    /// What the springboard badge shows: nothing while asleep.
    private func badgeCount(unread: Int) -> Int {
        environment.router.isAsleep ? 0 : unread
    }

    /// Waits for the moment `isAsleep` can next change, then recomputes it. Re-run whenever that
    /// moment changes, so a changed window or a woken-early night restarts the wait. A wait that
    /// ends a hair before the boundary on the wall clock looks again rather than giving up.
    private func sleepUntilNextBoundary() async {
        let sleep = environment.sleepMode
        while !Task.isCancelled, let boundary = sleep.nextBoundary {
            let wait = boundary.timeIntervalSinceNow
            do { try await Task.sleep(for: .seconds(max(wait, 0) + 0.05)) } catch { return }
            sleep.refresh()
            if sleep.nextBoundary != boundary { return }
        }
    }

    // Every app's first screen wears the shared header (`appHeader`): Apps button, bell, and what the
    // app adds around them. Screens with controls of their own call it themselves.
    @ViewBuilder
    private func destination(for route: Route) -> some View {
        switch route {
        case .session(let id, let messageID):
            // Explicit identity, keyed on the session id alone (never `messageID` — see
            // `Route.session`'s own doc comment on why that stays out of equality). Without this,
            // `Router.enter(_:)` swapping a `.session(id: "A")` destination for a
            // `.session(id: "B")` one at the same stack depth can leave `NavigationStack` treating
            // it as the same destination updated in place rather than a new one pushed — a
            // documented `NavigationStack` bug when a path is replaced wholesale with a
            // same-length array whose values differ (Apple Feedback FB18336684). `SessionDetailView`
            // itself would still pick up the new title from its `sessionID` property either way,
            // since that part is plain SwiftUI state; what does not recover on its own is
            // `TranscriptCollectionView`'s `UIViewControllerRepresentable`, whose
            // `updateUIViewController` is deliberately a no-op (the controller is meant to be torn
            // down and rebuilt on every navigation into a session, never reconfigured for a new
            // one) — so a reused destination left session A's transcript view controller mounted
            // under session B's title. Forcing the identity here makes SwiftUI discard the whole
            // subtree and rebuild it, restoring "recreated on every navigation into a session" for
            // this path the same as an ordinary push already gets it for free.
            SessionDetailView(sessionID: id, initialJumpMessageID: messageID)
                .id(id)
        case .terminal(let sessionID):
            TerminalScreen(sessionID: sessionID)
        case .settings:
            SettingsScreen()
        case .settingsCategory(let category):
            SettingsCategoryScreen(category: category)
        case .createSession:
            CreateSessionRouteScreen()
        case .subagents(let parentID):
            // Keyed on the parent, like `.session`: the list and its pages belong to one parent.
            SubagentListScreen(parentSessionId: parentID)
                .id(parentID)
        case .notes:
            NoteListScreen()
        case .note(let id):
            // Same reasoning and the same fix as `.session` above — `Router.openNote(id:)` is the
            // one path that replaces a `.note(id:)` destination for a *different* note at the same
            // stack depth (`enter([.notes, .note(id: id)])`), reached from a deep link or a
            // home-screen shortcut. `MarkdownSourceTextView`'s own `updateUIView` is not a no-op —
            // unlike the transcript's, it genuinely detects and applies a changed `text` — so a
            // reused destination would still end up showing the right note body. What it would not
            // recover on its own is `NoteEditorScreen`'s own screen-level `@State`: `titleText` and
            // `isTitleFocused` in particular, which a reused identity carries over from the note
            // just left. The concrete failure that opens: mid-edit on note A's title when a
            // shortcut switches to note B, `.onChange(of: title)` skips updating `titleText` because
            // `isTitleFocused` is still (stalely) true, and the next commit renames note B using
            // note A's half-typed title. `.id(id)` removes the whole class rather than patching
            // that one field.
            //
            // `startsInPreview` reads the stored preference rather than defaulting to edit: this
            // route names no mode of its own, so the last mode the user actively chose (the
            // editor's own toggle — see `NotesBrowseStore.previewMode`) decides, the same way the
            // web falls back to its stored preference whenever the address says nothing.
            NoteEditorScreen(noteID: id, startsInPreview: environment.connection?.notesBrowse.previewMode ?? false)
                .id(id)
        case .noteContainers:
            NoteContainersScreen()
        case .notePreview(let id, let heading):
            // Reached by an ordinary `push`, from `NoteBodyView` and from the fixture screenshot
            // workflow — never through `enter(_:)`, so this never hits the *same-depth*
            // reuse the two cases above guard against. Identity forced anyway, for the same
            // reason `.note` is: free, and it keeps every note-scoped destination consistent
            // rather than leaving one exception someone has to remember.
            NoteEditorScreen(noteID: id, startsInPreview: true, startsAtHeading: heading)
                .id(id)
        case .notifications:
            NotificationCenterScreen()
        case .recordings:
            RecordingsRouteScreen()
        case .arcSpec(let specUuid):
            // The session this spec was opened from, if the currently open route names one —
            // read from the path rather than threaded through the route itself, since the route
            // carries no session identity of its own (see `Route.arcSpec`'s doc comment). This
            // is only ever an approximation of "which session pushed this screen": correct for
            // the ordinary case (push from the session currently on top, or from that session's
            // own in-session swipe), and simply `nil` — no live SSE signal, poll fallback only —
            // for anything less direct, which is the safe default already documented on
            // `ArcSpecView.sessionID`.
            ArcSpecView(specUuid: specUuid, sessionID: environment.router.openSessionID)
        case .apps:
            AppsHomeScreen { (ask: StartAsk) in startAsk = ask }
        case .sessions:
            SessionListView()
        case .arcSpecList:
            ArcSpecListView()
                .appHeader()
        case .arcReport(let specUuid, let reportUuid):
            ArcReportScreen(specUuid: specUuid, reportUuid: reportUuid)
        case .arcOverview(let specUuid):
            ArcOverviewRouteScreen(specUuid: specUuid)
        case .schedulerList:
            SchedulerListView()
        case .schedulerTask(let id):
            TaskEditorView(taskId: id)
        case .reminder(let id):
            ReminderDetailView(reminderId: id)
        case .quickActions:
            QuickActionsScreen()
        case .computerCall:
            ComputerCallView()
        case .canteen:
            CanteenView()
                .appHeader()
        case .alarm:
            AlarmView()
        case .weather:
            WeatherView()
                .appHeader()
        case .me:
            MeView()
                .appHeader()
        case .todos:
            TodoPageScreen(page: nil)
        case .todosBrowse:
            TodoBrowseScreen()
        case .todosPage(let page):
            TodoPageScreen(page: page)
        case .todosSearch:
            TodoSearchScreen()
        case .todosCalendarSettings:
            TodoSettingsScreen(opening: .calendar)
        case .trainer:
            TrainerScreen()
        case .cameraImport:
            CameraImportView()
                .appHeader()
        case .usage:
            UsageView()
                .appHeader()
        case .openItems:
            OpenItemsScreen()
                .appHeader()
        case .reports:
            ReportListScreen()
        case .report(let id):
            // Keyed on the report, like `.browser`: a link to another report replaces this
            // destination in place, and the page and its answers belong to one report each.
            ReportViewerScreen(reportID: id)
                .id(id)
        case .browserList:
            BrowserListScreen()
                .appHeader()
        case .browser(let name):
            // Keyed on the session, like `.session`: a link to another session replaces this
            // destination in place, and the stream and zoom belong to one session each.
            BrowserLiveScreen(name: name)
                .id(name)
        }
    }

    private var appsListBinding: Binding<Bool> {
        Binding(
            get: { environment.appPlaces.isShowingApps }, set: { environment.appPlaces.isShowingApps = $0 })
    }

    private func guideBinding(_ connection: AppEnvironment.Connection) -> Binding<Bool> {
        Binding(get: { connection.help.isGuideShowing }, set: { connection.help.isGuideShowing = $0 })
    }

    /// The welcome guide's steps for this person: an entry about an app they lack here is left out.
    private func welcomeGuide(_ connection: AppEnvironment.Connection) -> some View {
        let capabilities: Capabilities = connection.me.capabilities
        let steps: [HelpGuideStep] = (connection.help.document?.guide ?? []).map { step in
            HelpGuideStep(
                id: step.id, title: step.title, text: step.text, symbol: step.symbol,
                entries: HelpStore.entries(step.entries, for: capabilities))
        }
        let identity: String? = connection.me.me?.identity
        return WelcomeGuideView(steps: steps) { connection.help.dismissGuide(identity: identity) }
    }

    /// Opens the welcome guide once for a person signing in on this phone. A fixture run shows it
    /// only when asked to, or it would stand over every screenshot. A run a link brought the app up
    /// in does not show it: the link's screen is what the person came for, and the guide is
    /// offered again the next time the app starts on its own.
    private func offerWelcomeGuide(_ connection: AppEnvironment.Connection) async {
        guard let identity = connection.me.me?.identity, !deepLinks.hasReceived else { return }
        #if DEBUG
            if PaiFixtureLaunch.isEnabled(), !PaiFixtureLaunch.showsWelcomeGuide() { return }
        #endif
        await connection.help.offerGuide(to: identity) { deepLinks.hasReceived }
    }

    /// The strip above the screens, tapped: the session a take dictates into, or the new-session
    /// screen whose draft it writes to.
    private func openRecording(_ destination: RecordingReturn.Destination) {
        switch destination {
        case let .session(id): environment.router.openSession(id: id, messageID: nil)
        case .newSession: environment.router.surface(.createSession)
        case .recordings: environment.router.surface(.recordings)
        }
    }

    /// A start of the app that nothing else steers stays on the start screen, the apps as tiles
    /// in the person's order. A link that brought the app up, a fixture's route and sleep time
    /// keep their own screen.
    private func landAtLaunch() {
        guard !landedAtLaunch, environment.router.gate == .ready else { return }
        landedAtLaunch = true
        guard deepLinks.pending == nil, environment.router.path.isEmpty, !environment.router.isAsleep else { return }
        #if DEBUG
            // A fixture run photographs the screen its route names, the session list included.
            if PaiFixtureLaunch.isEnabled() { return }
        #endif
        environment.router.push(.apps)
    }

    /// Act on a parked deep link, but only once there is a signed-in app to act on it in.
    ///
    /// Left in the inbox otherwise rather than dropped: a notification tapped from cold arrives
    /// well before the token has been read and the connection built, and discarding it there is
    /// exactly the case this whole mechanism exists for.
    private func consumeDeepLink() {
        guard environment.router.gate == .ready, let connection = environment.connection else { return }
        guard let received = deepLinks.consume() else { return }
        let link = received.resolvingTodosHome(lastPage: TodosEntry.lastPage(environment))
        // A link the reader followed from outside the app (a tapped banner, a widget, a shortcut)
        // is a deliberate open with no touch inside the app to show for it.
        attention.noteActivity()
        // A link into an app this person does not have opens their own new chat instead of a
        // screen the server would refuse.
        if let app = link.missingApp(for: environment.capabilities) {
            connection.toasts.show("\(app) is not part of your account")
            OverlayDismissal.dismissAll {
                NewSessionLaunch.start(
                    type: environment.capabilities.ownChatType, environment: environment, drafts: connection.drafts)
            }
            return
        }
        if link == .ultrafast {
            // The new-session screen drops the type where this person is not offered it.
            NewSessionLaunch.start(
                type: CreateSessionStore.ultrafastSessionTypeId, environment: environment, drafts: connection.drafts)
            return
        }
        // The add sheet opens over whatever is on screen; the navigation stays where it was.
        if link == .newTodo || link == .describeTodo {
            addingMode = link == .describeTodo ? .describe : .line
            OverlayDismissal.dismissAll { addingTodo = true }
            return
        }
        // The Sessions app opens as a pick in the Apps list does, on the screens it was left on.
        if link == .sessions, let sessions = AppRegistry.all.first(where: { $0.id == AppRegistry.sessionsID }) {
            OverlayDismissal.dismissAll {
                environment.appPlaces.isShowingApps = false
                environment.open(sessions)
            }
            return
        }
        // A todo by its number: the page the link names, then the todo's own sheet over it.
        if case .todos(_, let number?) = link {
            OverlayDismissal.dismissAll {
                environment.router.enter(link.routes)
                Task { await openTodo(number: number, toasts: connection.toasts) }
            }
            return
        }
        // A push whose answer is a page elsewhere (a Google Maps route) opens it instead of a screen
        // here; the notification it came with is read, since no screen of the app shows it.
        if case .external(let url, let notificationID) = link {
            UIApplication.shared.open(url)
            if let notificationID { Task { await connection.notifications.markRead(notificationID) } }
            return
        }
        // `.notification` is the one case `DeepLink.routes` cannot answer on its own — see its
        // doc comment. Resolving it needs a network round trip, so it gets its own path instead
        // of the synchronous `enter(link.routes)` every other case uses.
        if case .notification(let id) = link {
            Task { await resolveAndOpenNotification(id: id, connection: connection) }
            return
        }
        // A tapped alarm push stops that alarm on the server, so every device stops ringing; the
        // Alarm screen it opens shows the result on its next read.
        if case .alarm(let id?) = link {
            Task {
                do {
                    try await connection.apiClient.dismissAlarm(id: id)
                } catch {
                    connection.toasts.show(
                        (error as? PaiError)?.userMessage ?? "Could not stop the alarm", kind: .error)
                }
            }
        }
        // The control and the Open Trainer action arrive to type: the Trainer's screen raises the
        // keyboard once it knows its session. Not while asleep, when the screen is never shown.
        if case .trainer(typing: true) = link, !environment.router.isAsleep { AppSessionTyping.shared.arm() }
        guard link.dismissesOverlays else {
            environment.router.enter(link.routes)
            return
        }
        // Routed only once the overlays are gone — see `OverlayDismissal`.
        OverlayDismissal.dismissAll { environment.router.enter(link.routes) }
    }

    /// Opens the todo numbered `number`, read from the server when the phone does not hold it.
    private func openTodo(number: Int, toasts: ToastCenter) async {
        guard let id = await environment.todos.todoId(number: number) else {
            toasts.show("T-\(number) could not be opened.", kind: .error)
            return
        }
        openedTodo = TodoSheetTarget(id: id)
    }

    /// A todo opened from the add sheet's note, once that sheet has left: a sheet asked for
    /// while another is still leaving is dropped.
    private func openAddedTodo(_ todoId: String) {
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            openedTodo = TodoSheetTarget(id: todoId)
        }
    }

    /// Plain words became todos: once the server has them the first one opens; several say how
    /// many came in.
    private func openComposedTodo(_ composed: TodosComposed, toasts: ToastCenter) {
        Task {
            // The add sheet is still leaving; a sheet asked for meanwhile is dropped.
            try? await Task.sleep(for: .milliseconds(700))
            switch await environment.todos.settled(composed.changeId, timeout: 15) {
            case .applied:
                if composed.count > 1 {
                    TodoUndoToast.show(
                        "Added \(composed.count) todos", changeId: composed.changeId, store: environment.todos,
                        toasts: toasts)
                }
                openedTodo = TodoSheetTarget(id: composed.firstTodoId)
            case .refused(let refusal):
                toasts.show("Not added: \(refusal.message)", kind: .error)
            case .waiting:
                toasts.show("Saved on this \(ThisDevice.name). It is added once there is a connection.", kind: .info)
            }
        }
    }

    /// What a tapped push notification does once the app can act on it. The payload
    /// only ever carries the notification's own id — the anchor is not resolved at send time —
    /// so this fetches it fresh and routes on what comes back, rather than trusting anything
    /// stale the push itself might have carried.
    ///
    /// Always replaces the whole stack: a cold push arrives knowing nothing about what the app
    /// was showing (`Route.session`'s own doc comment), which is also right for a push tapped
    /// while the app happens to be open — that is a different action from an in-app tap on a row
    /// inside the centre, which `NotificationCenterScreen.open(_:)` handles by pushing instead,
    /// so Back there returns to the list rather than wherever the reader was before the push.
    private func resolveAndOpenNotification(id: String, connection: AppEnvironment.Connection) async {
        guard let notification = try? await connection.apiClient.getNotification(id: id) else {
            environment.router.enter([.notifications])
            return
        }
        await connection.notifications.markRead(id)
        switch notification.kind {
        case .alert:
            environment.router.enter([.notifications])
            connection.notifications.focus(id: notification.id)
        case .reminder:
            // The Scheduler underneath so Back has somewhere to go; a reminder deleted since leaves
            // the centre, where the row is the record.
            guard let reminderId = notification.reminderId else {
                environment.router.enter([.notifications])
                return
            }
            environment.router.enter([.schedulerList, .reminder(id: reminderId)])
        case .todo, .report:
            // The same door a tapped link takes, so the target opens in its own app; one that is gone
            // leaves the row in the centre.
            guard let url = notification.url, let link = DeepLink.from(path: url) else {
                environment.router.enter([.notifications])
                return
            }
            deepLinks.receive(link)
        case .agent:
            guard let sessionId = notification.sessionId else {
                // The session is gone — nowhere to land. The centre is the honest fallback: the
                // notification is real and now marked read, there is simply no transcript left
                // to show for it.
                environment.router.enter([.notifications])
                return
            }
            // A transcript that stays mounted read its jump target once, at construction, so it
            // is sent this one through `TranscriptJumpRequests` — see `Router.openSession`.
            let messageID = notification.anchor?.messageId
            if environment.router.openSession(id: sessionId, messageID: messageID), let messageID {
                connection.transcriptJumps.request(sessionID: sessionId, messageID: messageID)
            }
        }
    }

    /// Builds and connects a fresh notification stream client, replacing whatever was there —
    /// safe to call more than once for the same reason `PushRegistrar.registerForRemoteNotificationsIfAuthorized`
    /// is: idempotent bookkeeping rather than a user-facing action. `onRead` is where the live stream
    /// and the silent push actually meet — a read event both corrects the badge count immediately (through
    /// `applyLiveUnread`, which `.onChange(of: connection.notifications.unread)` above already
    /// mirrors into the springboard) and sweeps whatever delivered banners that same change just
    /// caught up with, and re-reads the open centre's loaded rows. `onNotification` updates the
    /// counts and puts the row at the top of an open centre whose filter shows it.
    private func connectNotificationStream(_ connection: AppEnvironment.Connection) {
        // A client's own task keeps it and its connection alive until it is told to stop, so one
        // that is only replaced goes on delivering every event a second time.
        notificationStream?.disconnect()
        let store = connection.notifications
        let client = PaiNotificationStreamClient(
            requestFactory: connection.requestFactory,
            callbacks: PaiNotificationStreamClient.Callbacks(
                onNotification: { [weak store, arrivals] event in
                    store?.applyLiveUnread(event.unread, byChannel: event.unreadByChannel)
                    store?.insertArrival(event.notification)
                    missedArrivalReplay(connection).setWindow(event.returnWindowS)
                    // No banner while the sessions are put away: it would be about them.
                    if !environment.router.isAsleep { arrivals.show(event.notification) }
                    // Arriving for the session already on screen clears it under the same rule as
                    // reaching the session above: at once while the reader is engaged, otherwise
                    // at the next touch.
                    if let sessionId = event.notification.sessionId, sessionId == environment.router.openSessionID,
                        attention.shouldClearNow(sessionId)
                    {
                        Task { [weak store] in await store?.markSessionRead(sessionId) }
                    }
                },
                onRead: { [weak store] event in
                    store?.applyLiveUnread(event.unread, byChannel: event.unreadByChannel)
                    guard let store else { return }
                    Task {
                        // The open list takes over what was read elsewhere, never removing a row.
                        await store.refreshLoadedRows()
                        await PushRegistrar.reconcileDeliveredNotifications(against: store)
                    }
                },
                // The list is an incremental sync; the stream only says when to run it. Connecting
                // runs one too, since the stream replays nothing from while it was down.
                onSessionsChanged: { [weak sessions = connection.sessions] in sessions?.requestSync() },
                // Read again on connect too: an event sent while the stream was down is not replayed.
                onDecisionsChanged: {
                    [weak openItems = connection.openItems, weak sessionItems = connection.sessionItems] in
                    Task {
                        await openItems?.refresh()
                        await sessionItems?.refresh()
                    }
                },
                onReportsChanged: {
                    [
                        weak reports = connection.reports, weak openItems = connection.openItems,
                        weak goesAlong = connection.goesAlong
                    ] in
                    Task {
                        await reports?.refreshFacets()
                        await openItems?.refresh()
                        await goesAlong?.refresh()
                    }
                },
                onAlarmChanged: { [weak ringing = connection.ringingAlarms] in
                    Task { await ringing?.refresh() }
                },
                onActivity: {},
                onConnected: {
                    [
                        weak sessions = connection.sessions, weak reports = connection.reports,
                        weak openItems = connection.openItems, weak sessionItems = connection.sessionItems,
                        weak ringing = connection.ringingAlarms, weak goesAlong = connection.goesAlong
                    ] in
                    sessions?.requestSync()
                    openItems?.retryPicks()
                    Task {
                        await ringing?.refresh()
                        await reports?.refreshFacets()
                        await openItems?.refresh()
                        await sessionItems?.refresh()
                        await goesAlong?.refresh()
                    }
                },
                onDisconnected: {}
            )
        )
        notificationStream = client
        client.connect()
    }

    /// Built on first use from the connection's client, then kept for the app's life.
    private func presenceReporter(_ connection: AppEnvironment.Connection) -> PresenceReporter {
        if let presence { return presence }
        let client = connection.apiClient
        let clientId = PresenceReporter.clientId()
        let reporter = PresenceReporter(report: { active in
            try? await client.reportPresence(clientId: clientId, active: active)
        })
        presence = reporter
        return reporter
    }

    /// Built on first use from the connection, then kept for the app's life. No banner while the
    /// sessions are put away, or on the Notifications screen, which already shows the row.
    private func missedArrivalReplay(_ connection: AppEnvironment.Connection) -> MissedArrivalReplay {
        if let missedArrivals { return missedArrivals }
        let client = connection.apiClient
        let replay = MissedArrivalReplay(
            fetchUnread: {
                (try? await client.getNotifications(limit: 10, unreadOnly: true))?.notifications ?? []
            },
            show: { [arrivals, environment] notification in
                guard !environment.router.isAsleep, !environment.router.path.contains(.notifications) else { return }
                arrivals.show(notification)
            })
        missedArrivals = replay
        return replay
    }

    /// `nil` is "follow the system", which is what an absent override means to SwiftUI too.
    private var colorScheme: ColorScheme? {
        switch environment.connection?.settings.theme ?? .system {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    /// `set` only ever runs for a change `NavigationStack` itself drove — a swipe back, the back
    /// button, or a long-press jump to an ancestor — never for a programmatic push or replace,
    /// which mutate `Router.path` directly and reach this view through `get` on the next render.
    /// That is what makes `pathAfterLeavingSubagents` safe to apply unconditionally here: it must
    /// correct exactly the interactive case and never a deliberate `Router.enter(_:)` such
    /// as a notification's cold open, which intentionally lands somewhere `Route.subagents` knows
    /// nothing about.
    ///
    /// Back out of a session the new-session screen just opened is left entirely alone here —
    /// the push landed on an empty path (the create screen is a sheet with nothing on it), so an
    /// interactive pop simply empties the path back out, which is what reveals the plain session
    /// list underneath. There is nothing to correct.
    ///
    /// The stack's own entries differ from the router's path by their first one (`StackPath`):
    /// the start screen is the stack's root, and the session list sits on it.
    private var navigationPath: Binding<[Route]> {
        Binding(
            get: { shownPath },
            set: { (shown: [Route]) in
                guard shown != shownPath else { return }
                let asleep: Bool = environment.router.isAsleep
                let corrected: [Route] = Route.pathAfterLeavingSubagents(
                    from: environment.router.path, to: StackPath.path(from: shown, asleep: asleep))
                environment.router.back(to: corrected)
            }
        )
    }

    /// What sits on the start screen: the session list, another screen, or nothing.
    private var stackFirstFact: String {
        guard let first = shownPath.first else { return "start" }
        return first == .sessions ? "sessions" : "other"
    }

    /// What the stack shows. Until the launch has landed an empty path is the start screen
    /// already, so the session list is not drawn for the moment before it does.
    private var shownPath: [Route] {
        let path: [Route] = environment.router.path
        if !landedAtLaunch, path.isEmpty { return [] }
        return StackPath.shown(for: path, asleep: environment.router.isAsleep)
    }
}

/// What `.createSession` pushes to — reproduces the real presentation (a sheet from the session
/// list) rather than pushing `CreateSessionView` directly, so the fixture screenshot workflow
/// photographs the exact thing the user sees rather than that view's own `NavigationStack` nested
/// inside this one with different, misleading chrome. See `Route.createSession`'s doc comment.
///
/// A home-screen shortcut reaches this same route (`DeepLink.createSession`), where — unlike the
/// fixture workflow — nothing else removes it: `CreateSessionView.send()` pushes `.session(id:)`
/// before dismissing (that function's own comment says why), so by the time this fires
/// `.createSession` may no longer be the top of the path — `Router.removeRoute` takes it out
/// wherever it sits rather than assuming it is still on top, so both Back (still on top) and a
/// successful send (now buried under the session just pushed) leave the reader on that session
/// rather than on a blank, transparent screen with a stray system Back button.
private struct CreateSessionRouteScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var isPresented = true

    var body: some View {
        Color.clear
            .sheet(isPresented: $isPresented) {
                CreateSessionView()
            }
            .onChange(of: isPresented) { _, presented in
                guard !presented else { return }
                environment.router.removeRoute(.createSession)
            }
    }
}

/// What `.recordings` pushes to — reproduces the sheet the composer's plus-icon actually
/// presents, since `RecordingsSheet` has no screen of its own to navigate to. See
/// `Route.recordings`'s doc comment for why this route exists at all; shaped exactly like
/// `CreateSessionRouteScreen` above, for the same reason.
private struct RecordingsRouteScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var isPresented = true

    var body: some View {
        Color.clear
            .sheet(isPresented: $isPresented) {
                if let voice = environment.connection?.voice {
                    RecordingsSheet(
                        controller: voice,
                        onInsertTranscript: { _ in },
                        onAttachVoiceLog: { _ in }
                    )
                }
            }
            .onChange(of: isPresented) { _, presented in
                guard !presented else { return }
                environment.router.pop()
            }
    }
}

/// What `.arcOverview` pushes to — reproduces the sheet `ArcSpecView`'s own header button
/// presents, since the overview has no screen of its own to navigate to; real usage never
/// pushes this route, only the fixture screenshot workflow does. Fetches the overview text
/// directly rather than depending on `ArcSpecStore` having loaded, since the whole point is a
/// screenshot the app can reach with nothing else on screen underneath. Shaped exactly like
/// `CreateSessionRouteScreen` above, for the same reason.
private struct ArcOverviewRouteScreen: View {
    let specUuid: String
    @Environment(AppEnvironment.self) private var environment
    @State private var isPresented = true
    @State private var overview: String?

    var body: some View {
        Color.clear
            .task {
                guard let client = environment.connection?.apiClient else { return }
                overview = try? await client.getArcRecover(specUuid: specUuid).overview
            }
            .sheet(isPresented: $isPresented) {
                if let overview {
                    ArcMarkdownFullScreenView(markdown: overview, title: "Overview")
                }
            }
            .onChange(of: isPresented) { _, presented in
                guard !presented else { return }
                environment.router.pop()
            }
    }
}
