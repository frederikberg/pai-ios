import Foundation
import Observation
import PAIKit
import SwiftUI
import UserNotifications

/// Where the app's connection and its stores live.
///
/// One place builds the API client, so the request factory's guarantee — that base URL and bearer
/// header are owned in exactly one spot — cannot be lost by a second construction site.
///
/// Credentials are held here rather than read from the Keychain per request: a Keychain lookup on
/// every call is both slow and a second source of truth for what the app is currently signed in
/// as.
@Observable
@MainActor
final class AppEnvironment {

    private(set) var router: Router
    private(set) var connection: Connection?

    /// Whether the sessions are put away for the night on this phone. Held here rather than on the
    /// connection: it belongs to the phone, works before and without a sign-in, and the router
    /// asks it on every navigation.
    let sleepMode: SleepModeStore

    /// The Quick Actions arrangement. Belongs to the phone like sleep mode, and needs no sign-in.
    let quickActions: QuickActionsStore

    /// What the server offers a guest to start, and their month of ultra-fast. Belongs to the phone
    /// like the arrangement, so it is known before the server answers.
    let offer: SessionOfferStore

    /// What the signed-in person may reach, with what a guest is offered to start.
    var capabilities: Capabilities { offer.capabilities(for: connection?.me.capabilities ?? .unknown) }

    /// Which app was open before, where the person was in each, and whether the Apps list is
    /// open: the router's, so a new sign-in starts with none.
    var appPlaces: AppPlaces { router.places }

    /// The first tap on the Apps button, waiting for a second. Not observed: every touch in the
    /// window writes it.
    @ObservationIgnored var appsButtonTaps = AppsButtonTaps()

    /// The gate over the start screen's re-reads, so two calls a moment apart make one set of
    /// requests. Not observed: no view draws it.
    @ObservationIgnored private var startStatusRefresh = StartStatusRefresh()

    /// Todos: the cached todos, lists and desk, and the queue of changes not yet sent. Belongs to
    /// the phone rather than the connection, so a todo captured while signed out, or while an
    /// expired sign-in is being renewed, waits instead of being lost; `connect` tells it where to
    /// send.
    let todos: TodosStore

    /// The state of the desk above Todos' pages, per page kind, kept on the phone.
    let todoDeskModes: TodoDeskModes
    /// The Todos page last shown on this phone, and the request to show the Desk in full.
    let todosPlace: TodosPlace
    /// What is typed into a sheet for a new todo, kept until it is sent or discarded.
    let todoEntryDrafts: TodoEntryDrafts

    /// The person's encryption key on this phone. Belongs to the phone like Todos: it is read from
    /// the Keychain before any sign-in, so encrypted todos, notes and entries open offline.
    let encryption: EncryptionStore

    /// Set when the backend refused the stored token, so the shell can offer a way back that is
    /// distinct from first launch.
    private(set) var lastAuthFailure: String?

    var backendURL: String {
        didSet {
            defaults.set(backendURL, forKey: Self.backendURLKey)
            shareCredentials()
        }
    }

    /// The configured backend's host: what decides whether a tapped https link points into this
    /// backend's own web UI.
    var backendHost: String? { URL(string: backendURL)?.host }

    private let defaults: UserDefaults
    private let tokens: KeychainTokenStore
    /// "On path satisfied, attempt immediately" for the outbox — the same rule
    /// `VoiceRecorderController`'s own path observer applies to a reconnect. Held here (not
    /// stopped once started) so a genuinely offline send retries the instant the network comes
    /// back rather than waiting out its own backoff.
    private var outboxPathObserver: NetworkPathObserver?

    /// Everything that only exists once the app has somewhere to talk to.
    ///
    /// Grouped rather than a set of optionals so "configured" is one question with one answer;
    /// separate optionals drift into states where some are set and some are not.
    struct Connection {
        /// Exposed as well as the client because the two streaming clients take the factory
        /// directly rather than going through `PaiApiClient`. A screen that needs a stream must be
        /// handed this one — building a second factory would put a second copy of the base URL and
        /// the bearer header in the app, which is the thing having one factory prevents.
        let requestFactory: PaiRequestFactory
        let apiClient: PaiApiClient
        let sessions: SessionListStore
        let machines: MachineStore
        /// The account's plan usage, shared by the Usage app and the badges on a session and on
        /// the new-session screen.
        let usage: UsageStore
        /// The VM's Claude sign-in — app-wide rather than per-screen, since one credential backs
        /// every session and the banner it drives is mounted once at the root.
        let claudeAuth: ClaudeAuthStore
        let transcript: TranscriptStore
        let settings: SettingsStore
        /// App-wide rather than per-composer: a draft is how a half-written message reaches
        /// another device, and the web syncs them on the same tick as sessions. Scoped to a screen
        /// it would only sync while that screen happened to be open.
        let drafts: DraftStore
        /// Who is signed in — fetched once, not per screen, since every session-action route is
        /// owner-only and asking again on every menu open would cost a round trip for an answer
        /// that never changes within one sign-in.
        let me: MeStore
        /// App-wide home for a toast/snackbar — see `ToastCenter`'s doc comment for why one is
        /// needed at all.
        let toasts: ToastCenter
        /// Whether this install can receive a push, and whether the backend has been told which
        /// device to send it to. Lives on the connection because a device token is worthless
        /// without a backend to register it against.
        let push: PushRegistrationStore
        /// The skill names each composer context offers, for the mentions row and the keyboard
        /// bar's completions.
        let skills: SkillStore
        /// The note index and every note currently open, with whatever is unsaved in each.
        /// App-wide rather than per-screen: an unsaved edit has to survive the editor being
        /// closed, and a note is reachable from three places at once — see `NotesStore`.
        let notes: NotesStore
        /// How the index is being browsed — sort order, and whatever a semantic search returned.
        /// Separate from `NotesStore`, which owns the notes themselves and what is unsaved in them.
        let notesBrowse: NotesBrowseStore
        /// The notes list's semantic query, which is slower than the filter it replaces and so
        /// runs beside it — see `NoteMeaningSearchStore`.
        let noteMeaning: NoteMeaningSearchStore
        /// Photos and files picked in a composer and not yet sent — see `StagedAttachmentStore`.
        let staging: StagedAttachmentStore
        /// The durable send queue — a message is here, and the bubble it drives exists, before
        /// any request has left. App-wide for the same reason `drafts` is: a composer's own
        /// lifetime must never be what a send's durability depends on.
        let outbox: OutboxStore
        /// The microphone, and whatever take is running on it. App-wide because a recording has
        /// to outlive the screen that started it — see `VoiceRecorderController`'s doc comment.
        /// There is one microphone, so there is one of these.
        let voice: VoiceRecorderController
        /// The call with Computer, and the PAI session it may be inside. App-wide for the same
        /// reason `voice` is: a call outlives the screen that shows it, and leaving that screen
        /// to read a session mid-call is what the voice screen is for.
        let computerCall: ComputerCallController
        /// The wake-word sample recorder and the queue that gets its takes to the backend —
        /// app-wide so a queued upload keeps draining whatever screen is open.
        let wakeWordSamples: WakeWordSampleCaptureController
        /// The notification feed — app-wide rather than scoped to its own screen,
        /// since the unread count drives a badge visible from the session list's toolbar and the
        /// springboard, neither of which is that screen.
        let notifications: NotificationCenterStore
        /// Reaches a transcript screen that is already on top for a session a push just arrived
        /// for — see `TranscriptJumpRequests`'s own doc comment for why `Route` alone cannot.
        /// App-wide rather than per-screen so `RootView`, which has no `TranscriptCollectionView`
        /// of its own, can still reach whichever one is alive.
        let transcriptJumps: TranscriptJumpRequests
        /// The Reports list, its filters and facets — app-wide for the unread count on its tile.
        let reports: ReportListStore
        /// Every open item, decisions and suggestions, with the picks stored on the server —
        /// app-wide for the Reports tile's count, the session pins and the Open items tab.
        let openItems: OpenItemsStore
        /// Every item, in any state, of each session a transcript shows, with the live state of
        /// ``openItems`` laid over it: what the cards inside replies draw.
        let sessionItems: SessionItemsStore
        /// What goes along with the next new session's first message, and every change of it.
        let goesAlong: GoesAlongStore
        /// What rings now, for the arrival banner of the open app.
        let ringingAlarms: RingingAlarmsStore
        /// Grants running after their sheet closed; app-wide because a request outlives the sheet
        /// and the session screen that started it.
        let secretGrants: SecretGrantRunStore
        /// Which iPhone reports its location for the Weather app, and what its fixes become.
        /// App-wide because a background relaunch delivers a fix with no screen open.
        let location: LocationReportStore
        /// The Me diary, composer draft and the outbox of entries not yet sent. App-wide because
        /// the launcher's tile and the Me screens write into the same draft, and a waiting entry
        /// must go out whichever screen is open.
        let selfReports: SelfReportStore
        /// The words of the welcome guide and Settings → Help, and whether the guide is up.
        let help: HelpStore
        /// The armed alarms, shared with the Alarm screen so the start screen's line follows its
        /// changes. The start screen's refresh reads them; the screen sets `isAtApp` while open.
        let alarm: AlarmStore
        /// The weather answer, shared with the Weather screen and re-read by the start screen's
        /// refresh while its answer is old enough to say something new.
        let weather: WeatherStore
    }

    nonisolated private static let backendURLKey = "backendURL"
    nonisolated static let defaultBackendURL = "https://pai.frederikberg.com"

    /// The Zitadel native application this app signs in as: a public client, PKCE instead of a
    /// secret, so the client id is no secret either. The roles scope puts the person's project
    /// roles into the access token.
    nonisolated static let signInConfiguration = OidcConfiguration(
        issuer: URL(string: "https://login.bergrunde.net")!,
        clientId: "399443595255349553",
        redirectURI: URL(string: "pai://oauth/callback")!,
        scopes: ["openid", "profile", "email", "offline_access", "urn:zitadel:iam:org:projects:roles"]
    )

    /// The process's one renewer, shared by the connection and the clients App Intents build, so
    /// two refusals from either side still make one refresh.
    nonisolated static let credentialRenewer = CredentialRenewer(
        store: KeychainTokenStore(),
        client: OidcTokenClient(configuration: signInConfiguration),
        onRenewed: { shareStoredCredentials() }
    )

    /// The one environment of the process. A view that declares its own `@State` default would run
    /// the initializer — and with it `connect()`, which builds the stores and starts three network
    /// path monitors — again every time SwiftUI re-creates the view, then discard the result.
    static let shared = AppEnvironment()

    private init(defaults: UserDefaults = .standard, tokens: KeychainTokenStore = KeychainTokenStore()) {
        // One line per process is the expected count; more means something builds a second one.
        AppVoiceDiagnosticsLog.shared.log(.info, .lifecycle, "environment created")
        self.defaults = defaults
        self.tokens = tokens
        self.backendURL = defaults.string(forKey: Self.backendURLKey) ?? Self.defaultBackendURL
        self.sleepMode = Self.makeSleepMode(defaults)
        self.quickActions = Self.makeQuickActions(defaults)
        self.offer = SessionOfferStore(storage: Self.persistentFilterStorage(defaults))
        self.todos = Self.makeTodos()
        self.todoDeskModes = TodoDeskModes(storage: Self.persistentFilterStorage(defaults))
        self.todosPlace = TodosPlace(storage: Self.persistentFilterStorage(defaults))
        self.todoEntryDrafts = TodoEntryDrafts(storage: Self.persistentFilterStorage(defaults))
        self.encryption = Self.makeEncryption()
        self.router = Router(gate: .needsConfiguration, storage: Self.persistentFilterStorage(defaults))
        router.sleepMode = sleepMode
        sleepMode.onSleepBegan = { [weak self] in Task { @MainActor in self?.sleepBegan() } }
        encryption.onKeyChange = { [weak self] key in self?.keyChanged(key) }
        todos.setKey(encryption.key)

        tokens.discardLegacyCredential()
        if tokens.read() != nil {
            connect()
        } else {
            // Signed out, or only a pasted token an earlier version stored: the share extension
            // must not keep a copy of it.
            shareCredentials()
        }
    }

    /// Store a finished Zitadel sign-in and bring the connection up. Returns false if the URL is
    /// unusable or the Keychain refused the tokens.
    @discardableResult
    func signIn(backendURL url: String, signIn tokenSet: OidcTokenSet) -> Bool {
        backendURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard tokens.writeTokenSet(tokenSet) else { return false }
        return connect()
    }

    /// Called when the server rejects the credential — a 401, or the proxy's plain-text 403 — and
    /// renewing it did not help. A JSON 403 from pai-cloud is a refusal of one request and never
    /// reaches here.
    ///
    /// The token is cleared as well as the gate moved: leaving a rejected credential in the
    /// Keychain means the next launch tries it again and lands back here, which reads as the app
    /// being broken rather than as needing a new token.
    func handleAuthenticationFailure(detail: String?) async {
        todos.disconnect()
        encryption.disconnect()
        connection?.sessions.stopPolling()
        connection?.claudeAuth.stopPolling()
        connection?.settings.vibeAccount.stopPolling()
        await connection?.voice.stop()
        await connection?.computerCall.end()
        forgetPushRegistration()
        endSignIn()
        connection = nil
        lastAuthFailure = detail
        router.rejectToken()
    }

    /// A deliberate tap, with Settings already on screen.
    func signOut() async {
        // The queue stays (each change goes out only as the person who made it); what the server
        // said about this person's todos does not.
        todos.disconnect()
        todos.forgetCache()
        // The key belongs to the person signing out; the next one enters their own.
        encryption.disconnect()
        encryption.forget()
        connection?.sessions.stopPolling()
        connection?.claudeAuth.stopPolling()
        connection?.settings.vibeAccount.stopPolling()
        await connection?.voice.stop()
        await connection?.computerCall.end()
        // While the sign-in still works: end it on the backend too, which drops this phone's push
        // token there. Best effort and short, so an offline phone signs out all the same.
        if let client = connection?.apiClient { await ServerSignOut(api: client).run(timeout: 4) }
        forgetPushRegistration()
        endSignIn()
        offer.clear()
        HomeScreenQuickActions.update(for: .unknown)
        PlaybackController.shared.reset()
        connection = nil
        lastAuthFailure = nil
        // The next person to sign in has no session of this one's apps.
        router.forgetAppSessions()
        router = Router(gate: .needsConfiguration, storage: Self.persistentFilterStorage(defaults))
        router.sleepMode = sleepMode
    }

    /// Everything about the agents that is running when sleep time begins ends with it: the screens
    /// leave the path, a dictation into a session is stopped (its words reach that session's draft
    /// and nothing is sent), a call is hung up, a reply stops being read aloud, a wake-word sample
    /// run stops. Dictation into Me or Notes goes on, and the outbox keeps sending what was queued.
    /// The app badge is cleared; the notification summary restores it when the window ends.
    private func sleepBegan() {
        router.sleepBegan()
        guard let connection else { return }
        Task {
            let voice = connection.voice
            if let key = voice.activeDraftKey, !DraftKey.isLocal(key), voice.state != .idle { await voice.stop() }
            await connection.computerCall.end()
            PlaybackController.shared.pause()
            connection.wakeWordSamples.stopRun()
            try? await UNUserNotificationCenter.current().setBadgeCount(0)
        }
    }

    /// The sleep-mode store of this process. A fixture run puts it in a window with a PIN of
    /// 1234 on a clock held still, so a screenshot shows the same screen at any hour; Fixture mode
    /// exists only in a Debug build, which is why the check is guarded.
    private static func makeSleepMode(_ defaults: UserDefaults) -> SleepModeStore {
        #if DEBUG
            if PaiFixtureLaunch.isEnabled(), let state = PaiFixtureLaunch.requestedSleep() {
                let berlin = TimeZone(identifier: "Europe/Berlin")!
                let moment = IsoTimestamp.date(
                    from: state == "on" ? "2026-11-25T23:30:00+01:00" : "2026-11-25T12:00:00+01:00")!
                let store = SleepModeStore(
                    storage: EphemeralSettingsStore(), now: { moment }, zone: { berlin },
                    makeSalt: { "00112233445566778899aabbccddeeff" })
                store.enable(window: .standard, pin: "1234")
                return store
            }
            if PaiFixtureLaunch.isEnabled() {
                return SleepModeStore(storage: EphemeralSettingsStore())
            }
        #endif
        return SleepModeStore(storage: defaults)
    }

    /// Every store that seals or opens follows the key: what was drawn as a lock opens once it is
    /// entered, and what was open shows a lock once it is taken off the phone.
    private func keyChanged(_ key: E2EKey?) {
        todos.setKey(key)
        connection?.selfReports.key = key
        connection?.notes.key = key
    }

    /// The key's vault. A fixture run keeps nothing, so each launch starts without a key; an
    /// unsigned simulator build could not write to the Keychain anyway.
    private static func makeEncryption() -> EncryptionStore {
        #if DEBUG
            if PaiFixtureLaunch.isEnabled() {
                let seeded =
                    PaiFixtureLaunch.requestedEncryption() == "key"
                    ? EncryptionStore.vaultRecord(of: PaiFixtures.e2eKey, person: nil) : nil
                return EncryptionStore(vault: InMemoryE2EKeyVault(seeded))
            }
        #endif
        return EncryptionStore(vault: KeychainE2EKeyVault())
    }

    /// The Quick Actions store of this process. A fixture run keeps nothing, so every launch starts
    /// from the standard arrangement, and `-PaiFixtureQuickShortcuts` adds three example shortcuts
    /// to push the grid past fifteen tiles. Guarded because fixture mode exists only in Debug.
    private static func makeQuickActions(_ defaults: UserDefaults) -> QuickActionsStore {
        #if DEBUG
            if PaiFixtureLaunch.isEnabled() {
                let store = QuickActionsStore(storage: nil)
                if PaiFixtureLaunch.seedsQuickShortcuts() {
                    store.addShortcut(name: "Inbox", urlString: "https://example.com/inbox")
                    store.addShortcut(name: "Calendar", urlString: "calshow://")
                    store.addShortcut(name: "Unset", urlString: "")
                }
                return store
            }
        #endif
        return QuickActionsStore(storage: defaults)
    }

    /// The Todos store over its two directories in Application Support: `TodosOutbox` holds
    /// changes the server has not seen and is backed up like the send outbox, `TodosCache` holds
    /// only what the server has and is kept out of the backup. A fixture run keeps nothing.
    private static func makeTodos() -> TodosStore {
        #if DEBUG
            // The corpus is dated: its clock stands at a morning of its own day, so a time later
            // that day is still ahead.
            if PaiFixtureLaunch.isEnabled() {
                return TodosStore(storage: InMemoryTodosStorage(), now: { PaiFixtures.todosNow })
            }
        #endif
        let support = URL.applicationSupportDirectory
        var cacheRoot = support.appendingPathComponent("TodosCache", isDirectory: true)
        let storage = FileTodosStorage(
            rootURL: support.appendingPathComponent("TodosOutbox", isDirectory: true), cacheDirectory: cacheRoot)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? cacheRoot.setResourceValues(values)
        return TodosStore(storage: storage)
    }

    /// The backend's record of this device's push registration belongs to the person who signed
    /// out; the next sign-in registers afresh. APNs is told the app no longer wants pushes.
    private func forgetPushRegistration() {
        connection?.push.forgetBackendRegistration()
        UIApplication.shared.unregisterForRemoteNotifications()
    }

    /// Clears the sign-in from this phone, and ends it at the provider too so a copy of the refresh
    /// token anywhere is worthless. The revocation is not waited for: an offline phone still signs
    /// out, and the session then lives on at the provider until it expires.
    private func endSignIn() {
        let ended = tokens.readTokenSet()
        tokens.clear()
        shareCredentials()
        guard let ended else { return }
        Task.detached { try? await OidcTokenClient(configuration: Self.signInConfiguration).revoke(ended) }
    }

    /// Keeps the share extension's copy of the sign-in equal to the app's. Runs on every connect,
    /// launch included, so an install signed in before the extension existed gets it too, and
    /// after every renewal. The extension gets the access token only: renewing is the app's alone,
    /// since a rotated refresh token used from two processes signs one of them out.
    private func shareCredentials() {
        Self.shareStoredCredentials(defaults: defaults, tokens: tokens)
    }

    nonisolated private static func shareStoredCredentials(
        defaults: UserDefaults = .standard, tokens: KeychainTokenStore = KeychainTokenStore()
    ) {
        guard let store = SharedCredentialStore() else { return }
        let backendURL = defaults.string(forKey: backendURLKey) ?? defaultBackendURL
        store.write(tokens.read().map { SharedCredentials(backendURL: backendURL, token: $0) })
    }

    @discardableResult
    private func connect() -> Bool {
        shareCredentials()
        guard
            let factory = try? PaiRequestFactory(
                baseURL: backendURL,
                deviceName: UIDevice.current.name,
                tokenProvider: { [tokens] in tokens.read() }
            )
        else {
            return false
        }

        // Weak, and hopped to the main actor: the callback fires from whatever task made the
        // request, and a strong reference here would be a retain cycle through the client the
        // connection holds.
        let client = PaiApiClient(
            requestFactory: factory,
            onAuthenticationFailure: { [weak self] error in
                Task { @MainActor [weak self] in
                    await self?.handleAuthenticationFailure(detail: error.userMessage)
                }
            },
            renewCredential: { await Self.credentialRenewer.renew(rejecting: $0) }
        )
        // Built ahead of the literal rather than inside it: the recorder needs both of these, and
        // a struct literal cannot refer to fields it is still building.
        let settingsStore = SettingsStore(apiClient: client, storage: defaults)
        settingsStore.playbackVoices.player = VoiceSampleOutput()
        #if DEBUG
            // Recordings have no REST route for `PaiFixtureURLProtocol` to answer — they are
            // client-side only, so fixture mode has to seed `SettingsStore` directly. Without
            // this the picker's "Recovered" row is built, tested and never once drawn, even in
            // CI, since nothing else ever exercises `RecordingReconciliation`'s output.
            //
            // Guarded by id rather than seeded unconditionally: `connect()` runs on every launch,
            // and the screenshot workflow relaunches the app once per named screen against the
            // same simulator, so an unconditional `saveRecording` re-added both fixtures on every
            // launch — a real bug caught only by looking at the screenshot rather than trusting
            // that the row drew at all, exactly as it duplicated into a wall of "Recovered" rows.
            if PaiFixtureLaunch.isEnabled() {
                let alreadySeeded = Set(settingsStore.recordings.map(\.id))
                for recording in [
                    PaiFixtures.recordingOrdinary, PaiFixtures.recordingRecovered, PaiFixtures.recordingWithOpenGap,
                ] where !alreadySeeded.contains(recording.id) {
                    settingsStore.saveRecording(recording)
                }
            }
        #endif
        #if DEBUG
            // A draft typed in one section's launch is not another's starting point.
            if PaiFixtureLaunch.isEnabled() { DraftStore.forgetLocalDrafts(in: defaults) }
        #endif
        let draftStore = DraftStore(
            api: client, diagnosticsLog: AppVoiceDiagnosticsLog.shared, localPersistence: defaults)
        let outboxRoot =
            (try? FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            ))?.appendingPathComponent("Outbox", isDirectory: true) ?? FileManager.default.temporaryDirectory
        let outbox = OutboxStore(api: client, storage: FileOutboxStorage(rootURL: outboxRoot))
        let selfReports = SelfReportStore(api: client, storage: defaults, drafts: draftStore)
        selfReports.key = encryption.key
        let notesStore = Self.makeNotesStore(client: client, budgetBytes: settingsStore.notesCacheBudgetBytes)
        notesStore.key = encryption.key
        encryption.connect(client)
        let sessions = SessionListStore(api: client, storage: Self.persistentFilterStorage(defaults))
        // What happens the moment the server has the row lives in `installHandover` rather than
        // in a closure written out here, so the join between a landed send and the screen waiting
        // on it is covered by the package's own tests instead of by this line.
        outbox.installHandover(drafts: draftStore, sessions: sessions, handoff: NewSessionHandoff.shared)
        outboxPathObserver?.stop()
        let pathObserver = NetworkPathObserver()
        // Skipping a send's backoff is for a new network: one that came back or a changed primary
        // interface. A link that stays up while its gateway or DNS changes reports satisfied again
        // and again, and cancelling the backoff on each would send a failing message in a tight
        // loop.
        pathObserver.onRegained = { [todos] in
            Task { @MainActor [weak outbox] in outbox?.retryNow() }
            Task { @MainActor in todos.retryNow() }
            Task { @MainActor [weak selfReports] in await selfReports?.flush() }
            Task { @MainActor [weak notesStore] in
                notesStore?.setPathSatisfied(Self.pathSatisfied(true))
                await notesStore?.resumeSync()
            }
        }
        pathObserver.onEvent = { event in
            guard case .pathSatisfied(let satisfied) = event else { return }
            Task { @MainActor [weak notesStore] in notesStore?.setPathSatisfied(Self.pathSatisfied(satisfied)) }
            guard satisfied else { return }
            Task { @MainActor [weak sessions] in
                // A path change can kill a stream silently: sync the list now and have every
                // stream owner replace its connection.
                sessions?.requestSync()
                StreamWake.post(force: true)
            }
        }
        pathObserver.start()
        outboxPathObserver = pathObserver
        let toasts = ToastCenter()
        // A guest's refused ultra-fast message is back in its box; the server's sentence says why,
        // and what they are offered may have changed.
        outbox.onRefusalReturned = { [weak self, weak toasts] refused, message in
            let told = "\(message) Your message is back in the box."
            if case .newSession = refused.target {
                self?.offer.newChatRefusal = told
            } else {
                toasts?.show(told, kind: .error)
            }
            Task { @MainActor [weak self] in await self?.refreshOffer() }
        }
        // In front a toast; otherwise (a retry that ran while the app was away) a local
        // notification, so the words of a refused todo reach the person either way.
        todos.onRefusal = { [weak toasts] refusal, words in
            let text = refusal.told(about: words)
            guard UIApplication.shared.applicationState != .active else {
                toasts?.show(text, kind: .error)
                return
            }
            let content = UNMutableNotificationContent()
            content.title = "Todo not added"
            content.body = text
            content.threadIdentifier = "todos-refused"
            UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
        todos.connect(client)
        notesStore.onSyncNotice = { [weak self, weak toasts] notice in
            let show = notice.noteId.map { id in
                ToastMessage.Action(label: "Show") { [weak self] in self?.router.openNote(id: id) }
            }
            var kind = ToastMessage.Kind.info
            if case .renameRefused = notice { kind = .error }
            toasts?.show(notice.message, kind: kind, action: show)
        }
        let transcript = TranscriptStore()
        // A send names the newest message its session's view held, so replies it had not seen
        // are pointed out to the session.
        outbox.seenMessageIdAtSend = { [weak transcript] sessionId in transcript?.maxMessageId(for: sessionId) }
        let me = MeStore(api: client)
        let voice = VoiceRecorderController(
            apiClient: client, requestFactory: factory, authToken: { [tokens] in tokens.read() },
            settingsStore: settingsStore, drafts: draftStore, toasts: toasts,
            storesTakes: { [weak me] in me?.capabilities.storesTakes ?? true })
        let computerCall = ComputerCallController(
            requestFactory: factory, authToken: { [tokens] in tokens.read() }, settingsStore: settingsStore,
            voice: voice, drafts: draftStore, toasts: toasts)
        let wakeWordSamples = WakeWordSampleCaptureController(
            apiClient: client, storage: defaults, voice: voice, computerCall: computerCall)

        let staging = StagedAttachmentStore()
        staging.watchNetwork()
        draftStore.serverAttachmentsObserved = { [weak staging] key, ids, requestedAt in
            staging?.dropVanishedUploads(for: key, serverIds: ids, requestedAt: requestedAt)
        }
        // A message taken back out of the queue gives the files it was carrying inline back to the
        // composer; staging them again uploads them onto the draft like any other pick.
        outbox.onFilesReturned = { [weak staging, weak draftStore] returned in
            guard let staging, let draftStore else { return }
            returned.restage(into: draftStore) { key, files in
                staging.stage(files.map(StagedAttachment.init(returned:)), for: key, via: draftStore)
            }
        }

        let notesBrowse = NotesBrowseStore(api: client, storage: defaults)
        let secretGrants = SecretGrantRunStore { sessionId, passphrase, ttlSeconds, scope in
            try await client.grantSecretAccess(
                sessionId: sessionId, passphrase: passphrase, ttlSeconds: ttlSeconds, scope: scope)
        }
        secretGrants.openSession = { [weak self] id in _ = self?.router.openSession(id: id, messageID: nil) }
        let openItems = OpenItemsStore(api: client, capabilities: { [weak me] in me?.capabilities ?? .unknown })
        let reports = ReportListStore(api: client, storage: Self.persistentFilterStorage(defaults))
        let goesAlong = GoesAlongStore(
            api: client, openItems: openItems, drafts: draftStore, toasts: toasts, offer: offer,
            capabilities: { [weak me] in me?.capabilities ?? .unknown },
            awaitKnown: { [weak me] in await me?.ensureKnown() },
            session: { [weak sessions] id in sessions?.session(withId: id) },
            onChanged: { [weak reports] in await reports?.refreshFacets() })
        connection = Connection(
            requestFactory: factory,
            apiClient: client,
            sessions: sessions,
            machines: MachineStore(api: client),
            usage: UsageStore(api: client),
            claudeAuth: ClaudeAuthStore(api: client),
            transcript: transcript,
            settings: settingsStore,
            drafts: draftStore,
            me: me,
            toasts: toasts,
            push: PushRegistrationStore(
                storage: defaults,
                isRegistrationAllowed: { [weak me] in me?.capabilities.canRegisterPush ?? false }
            ) { token, sleep in
                try await client.registerDevice(token: token, sleep: sleep)
            },
            skills: SkillStore(api: client),
            notes: notesStore,
            notesBrowse: notesBrowse,
            noteMeaning: NoteMeaningSearchStore { query, window in
                try await notesBrowse.searchSemantic(q: query, window: window)
            },
            staging: staging,
            outbox: outbox,
            voice: voice,
            computerCall: computerCall,
            wakeWordSamples: wakeWordSamples,
            notifications: NotificationCenterStore(api: client, storage: Self.persistentFilterStorage(defaults)),
            transcriptJumps: TranscriptJumpRequests(),
            reports: reports,
            openItems: openItems,
            sessionItems: SessionItemsStore(
                api: client, openItems: openItems, capabilities: { [weak me] in me?.capabilities ?? .unknown },
                awaitKnown: { [weak me] in await me?.ensureKnown() }),
            goesAlong: goesAlong,
            ringingAlarms: RingingAlarmsStore(api: client),
            secretGrants: secretGrants,
            location: LocationReportStore(
                api: client, settings: settingsStore.registry, cache: defaults,
                queue: LocationQueue(
                    fileURL: URL.applicationSupportDirectory.appending(path: "Location/location-queue.jsonl")),
                placeName: { latitude, longitude in
                    await LocationReporter.placeName(latitude: latitude, longitude: longitude)
                },
                capabilities: { [weak me] in me?.capabilities ?? .unknown }),
            selfReports: selfReports,
            help: HelpStore(api: client, storage: Self.persistentFilterStorage(defaults)),
            alarm: {
                let store = AlarmStore(api: client)
                store.isAtApp = false
                return store
            }(),
            weather: WeatherStore(api: client)
        )
        PlaybackController.shared.configure(
            api: client, transcript: transcript, sessions: sessions, toasts: toasts,
            settings: settingsStore.registry, voice: voice, computerCall: computerCall)
        lastAuthFailure = nil
        router.gate = .ready
        return true
    }

    /// The fetches that must happen before any screen asks a question that depends on them.
    ///
    /// Secret presence is the one that bites: a cold start that has not asked yet refuses
    /// recording with no explanation, which reads as a broken feature rather than an
    /// unconfigured one.
    func loadStartupState() async {
        guard let connection else { return }
        // First, before any fetch: a send left on disk by the last run goes out at once. Here and
        // not in the store's initializer because this runs only for the environment that is
        // installed in the view tree.
        connection.outbox.resume()
        // Diary entries written offline go out the same way.
        Task { [selfReports = connection.selfReports] in await selfReports.flush() }
        // Edits left on disk by the last run go out too; not awaited, since they need nothing
        // below and nothing below needs them.
        Task { [notes = connection.notes] in await notes.resumeSync() }
        // Who is signed in comes first: every call below that only the owner may make waits on
        // the answer, and a guest's request for one would be refused.
        await connection.me.refresh()
        encryption.signedIn(as: connection.me.me?.userId)
        Task { [encryption] in await encryption.refresh() }
        if connection.me.capabilities.canReadSecrets {
            await connection.settings.refreshSecretPresence()
        }
        // The settings registry (the person's recording mode, playback speed, mail switch, and for
        // the owner the instance's) is read once per launch; the Settings screen reads it again
        // when it opens.
        await connection.settings.registry.load()
        if connection.me.capabilities.canOpenWeather {
            await connection.location.resolveCurrentSignIn()
            LocationReporter.shared.reconcile()
            LocationReporter.shared.foregroundFix()
        }
        await connection.machines.refresh()
        await connection.staging.loadPersisted()
        await connection.notifications.refreshSummary()
        // The start screen's status lines read what they show when the screen appears and when
        // the app comes to the front over it — `refreshStartStatus()`, called from there, not
        // from here: an iPhone keeps an app alive for days, and a line read once at launch
        // would soon say yesterday's weather.
        // Synchronous and disk-only — no reason to make a take the user is trying to find wait on
        // anything above it. See `VoiceRecorderController.reconcileTakes()`.
        connection.voice.reconcileTakes()
        // Session polling belongs to the app, not to the list screen. Tied to a view it stops
        // the moment a session is opened — so states, titles and warning badges freeze exactly
        // while the user is reading one — and restarting it on return re-fetches the first page,
        // discarding whatever they had scrolled to. The web polls from its root for the same
        // reason.
        connection.sessions.startPolling()
        connection.claudeAuth.startPolling()
        // The Mistral sign-in belongs to the owner: a guest has no Vibe, and its routes refuse.
        if connection.me.capabilities.canManageVibe { connection.settings.vibeAccount.startPolling() }
    }

    /// Reads what a guest is offered again and lays it over everything that shows a choice: the
    /// quick actions' standard layout and the Home Screen items.
    func refreshOffer() async {
        guard let connection else { return }
        await connection.me.ensureKnown()
        await offer.refresh(role: connection.me.me?.role, api: connection.apiClient)
        quickActions.adopt(guest: capabilities.isGuest)
        HomeScreenQuickActions.update(for: capabilities)
    }

    /// What the start screen's tiles and card show, read again each time the screen appears and
    /// each time the app comes to the front while it shows: an iPhone keeps an app alive for
    /// days, and a line read once at launch would soon say yesterday's weather or miss an alarm
    /// set elsewhere. One place decides what to read, capability checks included, so the view
    /// only asks; the gate keeps two calls within a few seconds from doubling the requests, and
    /// Weather is spared while its answer is young. Android's start route re-reads the same way.
    /// Sessions are left to their app-wide polling and RootView's sync on foreground.
    func refreshStartStatus() async {
        guard let connection else { return }
        guard startStatusRefresh.begin(now: Date()) else { return }
        defer { startStatusRefresh.end() }
        // The offer first: a guest's Usage line counts their credit share, and the quick
        // actions follow what they are offered. RootView reads the offer on the screens that
        // are not the start screen, so one foreground never reads it twice.
        await refreshOffer()
        // Todos: everything read again (so a cold start without a network still had the cache),
        // then whatever waits is sent, then the Today page the tile's line counts.
        await todos.refresh()
        if let page = todos.todayPage { await todos.loadPage(page) }
        await connection.usage.refresh()
        let capabilities = self.capabilities
        if capabilities.canOpenReports {
            await connection.reports.load()
            await connection.openItems.refresh()
        }
        if capabilities.canOpenAlarm {
            await connection.alarm.load()
        }
        if capabilities.canOpenWeather,
            StartStatusRefresh.weatherIsDue(arrivedAt: connection.weather.arrivedAt, now: Date())
        {
            await connection.weather.load()
        }
    }

    /// The notes store over its two directories in Application Support. `NotesCache` holds only
    /// what the server has and is kept out of the device backup; `NoteOutbox` holds edits the
    /// server has not seen and is backed up, like the send outbox.
    /// Where the list filters are kept. A fixture run keeps none, so each launch of the same
    /// simulator starts unfiltered. Fixture mode exists only in a Debug build, which is why the
    /// check is guarded: `PaiFixtureLaunch` does not compile in Release.
    private static func persistentFilterStorage(_ defaults: UserDefaults) -> UserDefaults? {
        #if DEBUG
            if PaiFixtureLaunch.isEnabled() { return nil }
        #endif
        return defaults
    }

    private static func makeNotesStore(client: PaiApiClient, budgetBytes: Int) -> NotesStore {
        let support =
            (try? FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        var cacheRoot = support.appendingPathComponent("NotesCache", isDirectory: true)
        let cache = FileNotesCacheStorage(rootURL: cacheRoot)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? cacheRoot.setResourceValues(values)
        let outbox = FileNoteOutboxStorage(rootURL: support.appendingPathComponent("NoteOutbox", isDirectory: true))
        #if DEBUG
            if PaiFixtureLaunch.isEnabled() {
                PaiFixtureNotesSeed.seed(cache: cache, outbox: outbox, pdf: FixturePdf.make())
            }
        #endif
        let store = NotesStore(api: client, cache: cache, outbox: outbox)
        store.setCacheBudget(budgetBytes)
        return store
    }

    /// What the path monitor says, except that a fixture run started offline (or switched
    /// offline by the debug bridge) reads as no network, the way flight mode does on a phone.
    nonisolated static func pathSatisfied(_ satisfied: Bool) -> Bool {
        #if DEBUG
            if PaiFixtureLaunch.isEnabled(), PaiFixtureLaunch.isOffline() { return false }
        #endif
        return satisfied
    }

    /// An API client built from stored credentials alone, for code that runs without an
    /// `AppEnvironment` — an App Intent can be invoked while the app is not running, and the
    /// Shortcuts app asks it for a list of notes before anything of this app's own has started.
    ///
    /// Lives here rather than at that call site so the two facts this type exists to own — where
    /// the backend URL is stored, and what the app is signed in as — still have exactly one
    /// home. `nil` means not signed in, which an intent must present as such rather than as an
    /// empty vault.
    ///
    /// No auth-failure callback: there is no screen to send anyone to, and clearing the token
    /// from a background invocation would sign the app out without the person ever seeing why.
    /// A refused token is still renewed, through the same renewer the connection uses.
    static func standaloneClient(
        defaults: UserDefaults = .standard, tokens: KeychainTokenStore = KeychainTokenStore()
    ) -> PaiApiClient? {
        guard tokens.read() != nil else { return nil }
        let url = defaults.string(forKey: Self.backendURLKey) ?? Self.defaultBackendURL
        guard
            let factory = try? PaiRequestFactory(
                baseURL: url, deviceName: UIDevice.current.name, tokenProvider: { tokens.read() })
        else { return nil }
        return PaiApiClient(
            requestFactory: factory, renewCredential: { await credentialRenewer.renew(rejecting: $0) })
    }

    /// Keep the machine directory current for as long as the app is in front of the user.
    ///
    /// A laptop coming online or going offline is the one thing here that genuinely changes minute
    /// to minute — it decides which machines the launch picker offers, so a stale answer offers a
    /// machine that cannot take the session. The web polls this on its own faster tick for the
    /// same reason; the interval is taken from there rather than picked.
    ///
    /// The loop ends when the task is cancelled, which SwiftUI does when the view it is attached
    /// to goes away.
    func pollMachines() async {
        guard let connection else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled else { return }
            await connection.machines.refresh()
        }
    }

    /// Keeps the bell badge honest while the app is in front of the reader — the same
    /// self-healing role `getNotificationsSummary()`'s doc comment already describes, just driven
    /// on a schedule rather than only at launch. The notification stream (`RootView`) carries the
    /// count live while the app is in front but replays nothing, so this poll is what heals a gap
    /// in it; APNs's own `aps.badge` already covers the count while the app is not running at all.
    func pollNotificationSummary() async {
        guard let connection else { return }
        // Refreshed immediately rather than only after the first sleep — otherwise the bell
        // reads whatever it started at (zero, on a fresh install) for the first 30 seconds of
        // every run this loop starts on its own, which is exactly the half-minute someone opens
        // the app to check it. `loadStartupState()` already primes this once at launch, but this
        // loop is what runs it again after a background suspension with no launch of its own to
        // prime it — it should not depend on that separate call to be correct standalone.
        await connection.notifications.refreshSummary()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            await connection.notifications.refreshSummary()
        }
    }
}
