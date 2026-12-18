import PAIKit
import SwiftUI

/// The Trainer app: the ordinary session screen, for the session the server says the app shows.
///
/// The session id last answered is kept on the phone (`Router.appSessionIDs`), so the screen
/// opens on the transcript at once and the server's answer only replaces it when the app shows
/// another session by now.
struct TrainerScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(SessionListStore.self) private var sessions
    @Environment(DraftStore.self) private var drafts
    @Environment(ToastCenter.self) private var toasts
    @State private var failure: String?
    @State private var attempt = 0

    private let typing = AppSessionTyping.shared

    private var me: MeStore? { environment.connection?.me }
    private var sessionID: String? { environment.router.appSessionIDs[AppRegistry.trainerID] }
    private var shownState: SessionState? { sessionID.flatMap { sessions.session(withId: $0) }?.state }
    private var isShownSessionKnown: Bool { sessionID.flatMap { sessions.session(withId: $0) } != nil }
    /// Moves when another session is shown and with every request for the keyboard.
    private var typingCue: String { "\(sessionID ?? "")|\(typing.requests)" }

    var body: some View {
        Group {
            if let capabilities = me?.capabilities, capabilities.isKnown, !capabilities.canOpenTrainer {
                ContentUnavailableView(
                    "Owner Only", systemImage: "lock",
                    description: Text("The Trainer can only be opened by the account owner.")
                )
                .trainerPlaceholder()
            } else if let sessionID {
                // Keyed on the session, like the session route: a fresh trainer session replaces
                // this one in place, and the transcript belongs to one session each.
                SessionDetailView(sessionID: sessionID)
                    .id(sessionID)
            } else if let failure {
                ContentUnavailableView {
                    Label("Trainer did not open", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(failure)
                } actions: {
                    Button("Try again") { attempt += 1 }
                }
                .trainerPlaceholder()
            } else {
                ProgressView()
                    .trainerPlaceholder()
            }
        }
        .accessibilityIdentifier("trainer-screen")
        .fixtureFact("trainerSession", sessionID ?? "none")
        .task(id: attempt) { await load() }
        .task(id: typingCue) { await raiseKeyboard() }
        // A row that reads closed only after the keyboard was asked for (the phone held an older
        // state of it) takes the composer away again; starting the session brings it back.
        .onChange(of: shownState) { _, _ in wakeIfTypingIsExpected() }
        // The session was deleted: the server answers the next read with a new one.
        .onChange(of: isShownSessionKnown) { wasKnown, isKnown in
            if wasKnown, !isKnown { attempt += 1 }
        }
    }

    private func load() async {
        guard let connection = environment.connection else { return }
        await connection.me.ensureKnown()
        guard connection.me.capabilities.canOpenTrainer else {
            typing.cancel()
            return
        }
        let problem = await AppSessionOpening.load(
            appID: AppRegistry.trainerID, api: connection.apiClient, sessions: sessions,
            router: environment.router)
        // With a session on screen already, a read that failed is only worth a word.
        if let problem, sessionID != nil { toasts.show(problem, kind: .error) }
        failure = problem
    }

    /// Answers a request to arrive with the keyboard up, once it is known which session to type
    /// into. The composer on screen takes the keyboard now; one that is only built later (the row
    /// is not read yet, or the session has to be started first) takes it when it appears.
    private func raiseKeyboard() async {
        guard let sessionID, typing.consume() else { return }
        typing.expect(sessionID: sessionID)
        drafts.requestComposerFocus(key: sessionID)
        wakeIfTypingIsExpected()
    }

    private func wakeIfTypingIsExpected() {
        guard let sessionID, shownState == .closed, typing.isExpected(sessionID: sessionID),
            let api = environment.connection?.apiClient
        else { return }
        Task {
            let problem = await AppSessionOpening.wake(sessionID: sessionID, api: api, sessions: sessions)
            guard let problem else { return }
            // Without this the row reading closed again would ask for the next launch at once.
            typing.cancel()
            toasts.show(problem, kind: .error)
        }
    }
}

extension View {
    /// What the Trainer's screen wears while it has no session to draw: the app's name and the
    /// header every app's first screen has. The session screen brings its own.
    fileprivate func trainerPlaceholder() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .paiScreenBackground()
            .navigationTitle("Trainer")
            .navigationBarTitleDisplayMode(.inline)
            .appHeader()
    }
}
