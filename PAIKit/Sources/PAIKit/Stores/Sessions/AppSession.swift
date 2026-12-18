import Foundation
import Observation

/// What opening an app that is one session needs from the backend.
public protocol AppSessionApiClient: Sendable {
    func getAppSession(appId: String) async throws -> AppSessionResponse
    func freshAppSession(appId: String) async throws -> AppSessionResponse
    func resumeSession(sessionId: String) async throws -> ResumeResponse
}

extension PaiApiClient: AppSessionApiClient {}

/// An app whose whole screen is one session (the Trainer). The server says which session that is
/// and marks its row with the app's id (``Session/app``); the session itself is an ordinary one,
/// drawn by the ordinary session screen.
@MainActor
public enum AppSessionOpening {

    /// Reads the session `appID` shows, puts its row where the session screen finds it and tells
    /// the router which one it is. Answers what went wrong in words, or `nil`.
    public static func load(
        appID: String, api: any AppSessionApiClient, sessions: SessionListStore, router: Router
    ) async -> String? {
        do {
            show(try await api.getAppSession(appId: appID).session, for: appID, sessions: sessions, router: router)
            return nil
        } catch {
            return (error as? PaiError)?.userMessage ?? "Could not open the session."
        }
    }

    /// Starts a new session for `appID` and shows that one. The session it showed stays as it is
    /// and is a row of the session list again. Answers what went wrong in words, or `nil`.
    public static func startFresh(
        appID: String, api: any AppSessionApiClient, sessions: SessionListStore, router: Router
    ) async -> String? {
        do {
            show(try await api.freshAppSession(appId: appID).session, for: appID, sessions: sessions, router: router)
            return nil
        } catch {
            return (error as? PaiError)?.userMessage ?? "Could not start a fresh session."
        }
    }

    private static func show(_ session: Session, for appID: String, sessions: SessionListStore, router: Router) {
        sessions.adoptAppSession(session)
        router.showAppSession(session.id, for: appID)
    }

    /// Starts a closed session so its composer is there to type into. The row reads `starting` at
    /// once, which is what puts the composer in place of the Resume bar; a launch that is refused
    /// or fails puts it back to `closed` and answers why. A session that is running answers `nil`
    /// and nothing is sent.
    public static func wake(
        sessionID: String, api: any AppSessionApiClient, sessions: SessionListStore
    ) async -> String? {
        guard let session = sessions.session(withId: sessionID), session.state == .closed,
            !SessionMoved.isMoved(session)
        else { return nil }
        sessions.replaceSession(with(session, state: .starting, displayState: .starting))
        let failure: String?
        do {
            let result = try await api.resumeSession(sessionId: sessionID)
            if result.status == .refused {
                failure = result.detail ?? "This session could not be resumed"
            } else {
                failure = nil
                if let resumed = result.session { sessions.replaceSession(resumed) }
            }
        } catch {
            failure = (error as? PaiError)?.userMessage ?? "Could not resume this session"
        }
        if failure != nil, let held = sessions.session(withId: sessionID) {
            sessions.replaceSession(with(held, state: .closed, displayState: .closed))
        }
        return failure
    }

    private static func with(_ session: Session, state: SessionState, displayState: DisplayState) -> Session {
        session.withLiveStatus(
            state: state, blocker: nil, turnState: session.turnState, displayState: displayState,
            activityCounts: session.activityCounts, secretGrantable: session.secretGrantable,
            secretPrompt: session.secretPrompt, liveModel: session.liveModel, model: session.model,
            pendingModel: session.pendingModel)
    }
}

/// A request to arrive in an app's session with the keyboard up, made by the Control Center
/// control and the Open Trainer action.
///
/// In memory and short-lived, like ``NotesFilterFocus``: a route is restorable, and a restored
/// session that raises the keyboard by itself is a screen that cannot be read. It has two steps,
/// because the request is made before anyone knows which session it is for: the app's screen
/// takes the request (``consume()``) and names the session (``expect(sessionID:)``), and that
/// session's composer takes the keyboard when it is built after that (``take(sessionID:)``),
/// which is what happens when the session has to be started first.
@MainActor
@Observable
public final class AppSessionTyping {
    public static let shared = AppSessionTyping()

    /// How long a request stays good. Long enough for a cold start and a session's launch, short
    /// enough that a request nothing answered cannot raise the keyboard on a later visit.
    public static let lifetime: TimeInterval = 20

    /// Moves with every request, for a screen that is already showing to react to.
    public private(set) var requests = 0
    @ObservationIgnored private var armedUntil: Date?
    @ObservationIgnored private var expected: (sessionID: String, until: Date)?
    @ObservationIgnored private let now: () -> Date

    public init(now: @escaping () -> Date = { Date() }) {
        self.now = now
    }

    public func arm() {
        armedUntil = now().addingTimeInterval(Self.lifetime)
        requests += 1
    }

    /// True at most once per ``arm()``, and only while the request is fresh.
    public func consume() -> Bool {
        defer { armedUntil = nil }
        guard let armedUntil else { return false }
        return now() < armedUntil
    }

    /// Names the session whose composer takes the keyboard if it is built from here on.
    public func expect(sessionID: String) {
        expected = (sessionID, now().addingTimeInterval(Self.lifetime))
    }

    /// Whether the keyboard is still wanted in `sessionID`.
    public func isExpected(sessionID: String) -> Bool {
        guard let expected else { return false }
        return expected.sessionID == sessionID && now() < expected.until
    }

    /// True once for a composer of the expected session, built while the request is fresh.
    public func take(sessionID: String) -> Bool {
        guard isExpected(sessionID: sessionID) else { return false }
        expected = nil
        return true
    }

    /// Withdraws a request nothing will act on.
    public func cancel() {
        armedUntil = nil
        expected = nil
    }
}
