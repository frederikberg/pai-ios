import Foundation
import Observation

/// The camera quick action's request to the new-session screen: open the camera as soon as the
/// screen is up, so the photo lands in the composer with the keyboard ready.
@MainActor
public final class CameraLaunchRequest {
    public static let shared = CameraLaunchRequest()

    private var armed = false

    public init() {}

    public func arm() {
        armed = true
    }

    /// True at most once per ``arm()``.
    public func consume() -> Bool {
        defer { armed = false }
        return armed
    }

    /// Lets a tile that wants no camera clear a request an earlier tap left behind.
    public func cancel() {
        armed = false
    }
}

/// The kind of session a tile, a control, a shortcut or a link names for the next opening of the
/// new-session screen. It wins over the default and over what the draft holds, for that one opening.
///
/// One-shot, for the reason ``CallModeLaunchRequest`` is, and short-lived: a request no screen
/// answered must not choose the kind of a later visit.
@MainActor
@Observable
public final class NewSessionAsk {
    public static let shared = NewSessionAsk()

    /// Long enough for a cold start and a sign-in's first answers.
    public static let lifetime: TimeInterval = 60

    /// Moves with every request, for a screen that is already showing to react to.
    public private(set) var requests = 0
    @ObservationIgnored private var asked: (type: String, until: Date)?
    @ObservationIgnored private let now: () -> Date

    public init(now: @escaping () -> Date = { Date() }) {
        self.now = now
    }

    public func ask(_ type: String) {
        asked = (type, now().addingTimeInterval(Self.lifetime))
        requests += 1
    }

    /// The asked kind, at most once per ``ask(_:)`` and only while the request is fresh.
    public func consume() -> String? {
        defer { asked = nil }
        guard let asked, now() <= asked.until else { return nil }
        return asked.type
    }

    public func cancel() {
        asked = nil
    }
}

/// A new session that is meant to become a call the moment it exists.
///
/// A one-shot side channel rather than a field on ``Route/createSession``, for the same reason
/// ``NoteCreationFocus`` is one: a navigation path is restorable from disk on relaunch, and a
/// route that remembered "this one was going to be a call" would turn a cold launch weeks later
/// into an unasked-for recording. The intent belongs to the single navigation that follows the
/// tap, and to nothing else.
///
/// There is no session id here because there is no session yet. Creating one requires a first
/// message — the backend refuses an empty one — so a call cannot be opened first and filled in
/// afterwards. What happens instead: the new-session
/// screen comes up with the microphone already live, the first prompt is spoken into it, and the
/// session that send creates is the one the call then binds to.
@MainActor
public final class CallModeLaunchRequest {
    public static let shared = CallModeLaunchRequest()

    private var armed = false

    public init() {}

    /// Called by whatever is about to navigate to the new-session screen.
    public func arm() {
        armed = true
    }

    /// True at most once per ``arm()``. Consumed either way, so a second appearance of the same
    /// screen — a rotation, a return from the photo picker — never re-arms the microphone.
    public func consume() -> Bool {
        defer { armed = false }
        return armed
    }

    /// Withdraws a request that will not be acted on — the screen was dismissed without sending,
    /// or the microphone could not be reserved. Without this an abandoned request would sit
    /// waiting and turn the *next* new session into a call nobody asked for.
    public func cancel() {
        armed = false
    }
}

/// The new-session screen's own choices, carried across a visit that left its take recording.
///
/// That screen is rebuilt for each opening, and its machine and "becomes a call" choices live
/// nowhere else, so a reader who steps away mid-dictation would come back to the same words headed
/// for a different machine, or no longer a call. In memory only, and one-shot: a take that did not
/// survive to the next opening has nothing to carry on, and a choice must not outlive it.
@MainActor
public final class NewSessionReturn {
    public static let shared = NewSessionReturn()

    public struct Kept: Equatable, Sendable {
        public let machine: String?
        public let startsCall: Bool
    }

    private var kept: Kept?

    public init() {}

    public func keep(machine: String?, startsCall: Bool) {
        kept = Kept(machine: machine, startsCall: startsCall)
    }

    /// What the last visit left, at most once.
    public func consume() -> Kept? {
        defer { kept = nil }
        return kept
    }
}

/// The one moment in a new session's life that the new-session screen cannot see for itself.
///
/// A send from that screen does not wait for the network — it hands the message to
/// ``OutboxStore`` and returns — so the session it creates arrives later, on the outbox's own
/// worker, with no awaited call to return it to. ``createdSessionID`` is how that id reaches the
/// screen. The screen is deliberately the one that opens it: a push made from anywhere else
/// would be a push from behind a dismissing sheet, which iOS drops silently.
///
/// One-shot, for the reason ``CallModeLaunchRequest`` is: a navigation path survives a relaunch
/// and an intent must not, or a cold launch weeks later opens a screen nobody asked for.
@MainActor
@Observable
public final class NewSessionHandoff {
    public static let shared = NewSessionHandoff()

    /// The session a send composed on the new-session screen has just created, for as long as
    /// that screen has not yet acted on it. Set unconditionally when a create lands: a screen
    /// that is no longer on top simply never observes it, which is the same "do not yank the
    /// reader somewhere they have moved on from" rule the web applies by only following while
    /// its own new-session view is still showing.
    public private(set) var createdSessionID: String?

    public init() {}

    public func created(sessionID: String) {
        createdSessionID = sessionID
    }

    /// True at most once per ``created(sessionID:)``, and only for a screen that is there to take
    /// it. Consumed either way.
    public func consumeCreated() -> String? {
        defer { createdSessionID = nil }
        return createdSessionID
    }

    /// Drops a created session nobody opened — the new-session screen's own teardown. Without it
    /// a send that landed just as the screen was dismissed would fire against the next visit to
    /// that screen instead, opening a session composed minutes ago.
    public func withdrawCreated() {
        createdSessionID = nil
    }
}

/// A notes index that should come up with its filter field focused and the keyboard open.
///
/// Same one-shot shape and the same reason: `Route.notes` is restorable, and a restored index
/// that raises the keyboard by itself is a screen that cannot be read.
@MainActor
public final class NotesFilterFocus {
    public static let shared = NotesFilterFocus()

    private var armed = false

    public init() {}

    public func arm() {
        armed = true
    }

    public func consume() -> Bool {
        defer { armed = false }
        return armed
    }
}
