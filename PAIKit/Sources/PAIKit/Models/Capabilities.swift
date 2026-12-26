/// What the signed-in person may reach, derived from `/api/me`.
///
/// The backend refuses a route a guest may not use with a 403, so every screen or startup call
/// that would reach one asks here first instead of sending the request and handling the refusal.
/// Each question is named for the thing it admits; the role is never compared at a call site.
///
/// The questions mirror pai-cloud's route gates (owner-only routes call `require_owner`); the
/// web UI's `ownerOnly` apps are the same list. Until `/api/me` has answered, and for a role this
/// build does not know, every owner-only question is `false`: withholding a screen for a moment
/// costs less than a request the server refuses.
public struct Capabilities: Sendable, Equatable {
    /// `nil` until `/api/me` has answered.
    public let role: UserRole?
    /// The session types the server offers a guest; `nil` while unread and for anyone else.
    public let offeredTypes: [SessionType]?

    public init(role: UserRole?, offeredTypes: [SessionType]? = nil) {
        self.role = role
        self.offeredTypes = role == .guest ? offeredTypes : nil
    }

    public init(me: MeResponse?) {
        self.init(role: me?.role)
    }

    public static let unknown = Capabilities(role: nil)

    /// Whether `/api/me` has answered; what startup waits for before it sends owner-only calls.
    public var isKnown: Bool { role != nil }

    private var isOwner: Bool { role == .owner }

    /// Any signed-in person the backend knows a role for: the owner and a guest. Per-person
    /// routes (a device token, the alarms, watch keys) are keyed by the caller's own user.
    private var isPerson: Bool { role == .owner || role == .guest }

    /// Whether the server keeps this person's dictation takes (`caps.take_store`, the take
    /// routes). A guest's are never stored and its take routes answer 404, so a guest dictates
    /// with the plain semantics. Only a known guest is excluded: the owner's path must not
    /// change while `/api/me` has not answered.
    public var storesTakes: Bool { role != .guest }

    /// Renaming, pinning, the idle timeout, closing and deleting one's own sessions: every person.
    public var canManageSessions: Bool { isPerson }
    /// The supervisor and moving a session to another machine belong to the owner's namespace.
    public var canSuperviseSessions: Bool { isOwner }
    public var canTransferSessions: Bool { isOwner }
    /// "Never close" as an idle timeout: a guest's sessions always stop when idle.
    public var canKeepSessionsOpen: Bool { isOwner }

    public var canOpenNotes: Bool { isOwner }
    public var canOpenArc: Bool { isOwner }
    public var canOpenScheduler: Bool { isOwner }
    public var canOpenCanteen: Bool { isOwner }
    /// Decisions and Open items: every person, guests too — a guest's sessions ask real decisions.
    public var canOpenDecisions: Bool { isPerson }
    public var canOpenBrowser: Bool { isOwner }
    /// The Trainer app and its session (`/api/apps/trainer/session`): owner-only.
    public var canOpenTrainer: Bool { isOwner }
    /// The Me app and its self-report routes: owner-only, absent from every guest namespace.
    public var canOpenMe: Bool { isOwner }
    /// Reminders (the Scheduler's list, the feed's reminder rows): owner-only, and a guest's feed
    /// never holds one.
    public var canOpenReminders: Bool { isOwner }
    /// The location history, the named places and a day's stays: owner-only. A guest's phone still
    /// sends its latest position for the weather, but nothing is kept and no place is watched.
    public var canReadLocationHistory: Bool { isOwner }

    /// The Mistral sign-in on the VM (`/api/auth/vibe`): owner-only, a guest has no Vibe.
    public var canManageVibe: Bool { isOwner }

    /// The write-only secrets' presence read (`GET /api/settings/secrets`).
    public var canReadSecrets: Bool { isOwner }

    /// `POST /api/devices/register`: a device token belongs to the signed-in person, a guest's
    /// included.
    public var canRegisterPush: Bool { isPerson }

    /// The Alarm app and the watch keys: person routes, open to a guest.
    public var canOpenAlarm: Bool { isPerson }

    /// The Weather app and the location it is answered for: person routes, open to a guest.
    public var canOpenWeather: Bool { isPerson }
    /// Reports: every person, guests too — `/api/dynamic-reports` is open to them, and which
    /// reports a caller reaches follows from their namespaces on the server.
    public var canOpenReports: Bool { isPerson }
    public var canOpenNotifications: Bool { isPerson }
    /// Todos: every person, guests too (`/api/todos` is open to them).
    public var canOpenTodos: Bool { isPerson }

    /// The settings that belong to a person (their registry values, their sign-ins and devices):
    /// the owner and a guest have them.
    public var canOpenPersonSettings: Bool { isPerson }

    /// A call: Computer, or a session's call mode. The voice socket opens dictation only for a
    /// guest and refuses anything that would reach Computer or a call.
    public var canCall: Bool { isOwner }

    /// The Administration side of Settings: instance settings, keys and everyone's devices.
    public var canAdminister: Bool { isOwner }

    public var isGuest: Bool { role == .guest }

    /// Whether a session of `type` can be started. The owner's types are all their own; a guest
    /// starts what the server lists for them, so a type switched off there leaves every screen.
    public func canStartSession(_ type: String) -> Bool {
        guard isGuest else { return true }
        return offeredTypes?.contains { $0.id == type } == true
    }

    /// The type of a guest's own ordinary chat, which the tile and the new-session screen open on;
    /// `nil` for anyone else.
    public var ownChatType: String? {
        offeredTypes?.first { GuestSpace.isSpaceType($0.id) }?.id
    }

    /// Secret grants are the owner's (`/api/secret-pregrant`). Kept while the role is unread.
    public var canGrantSecrets: Bool { !isGuest }
}
