import Foundation

/// The strip that says a dictation take is running, where it dictates into, and where a tap goes:
/// back to the session (or the new-session screen) the words are headed for, whichever screen the
/// reader is on. The web's `RecordingIndicator`, in the same words.
public struct RecordingReturn: Equatable, Sendable {
    public enum Destination: Equatable, Sendable {
        case session(String)
        case newSession
        case recordings
    }

    /// `Rec · live · Fix the parser`, `Muted · batch · New session`, `Finishing · live · …`.
    public let label: String
    /// The take is not plainly recording (finishing, muted, paused): drawn amber rather than red.
    public let isAmber: Bool
    public let destination: Destination

    /// What the strip says for a take, or `nil` when none is shown: no take, or one that dictates
    /// into a composer with a screen of its own over it (Todos, feedback, the diary), which
    /// the cover already says. `draftKey` is the take's composer, `nil` for a standalone recording;
    /// `sessionTitle` is that session's title where the list holds it.
    public static func make(
        state: VoiceRecordingState, isMuted: Bool, sttMode: VoiceSttMode, draftKey: String?, sessionTitle: String?
    ) -> RecordingReturn? {
        guard state != .idle else { return nil }
        let kind = RecordingKind.of(draftKey: draftKey)
        let destination: Destination
        let place: String
        switch kind {
        case .standalone:
            destination = .recordings
            place = "Past recordings"
        case .session:
            if draftKey == DraftKey.newSession {
                destination = .newSession
                place = "New session"
            } else if let draftKey {
                destination = .session(draftKey)
                place = sessionTitle ?? "a session"
            } else {
                return nil
            }
        case .todos, .feedback, .diary, .computer:
            return nil
        }
        let finishing = state == .stopping
        let paused = state == .paused
        let word: String
        if finishing {
            word = "Finishing"
        } else if state == .connecting {
            word = "Starting"
        } else if paused {
            word = "Paused"
        } else if isMuted {
            word = "Muted"
        } else {
            word = "Rec"
        }
        let mode = sttMode.wireValue
        return RecordingReturn(
            label: word + " · " + mode + " · " + place, isAmber: finishing || paused || isMuted,
            destination: destination)
    }

    /// Whether the strip shows on the screen the route stack is on: not on the very screen it leads
    /// to (a session's own transcript, the new-session screen), and not while a call owns the strip.
    public func isShown(onTop top: Route?, callIsLive: Bool) -> Bool {
        guard !callIsLive else { return false }
        switch destination {
        case let .session(id): return top != .session(id: id)
        case .newSession: return top != .createSession
        case .recordings: return top != .recordings
        }
    }

    public var accessibilityLabel: String { label + " — go to the recording" }
}
