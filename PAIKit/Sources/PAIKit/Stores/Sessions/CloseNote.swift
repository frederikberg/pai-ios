import Foundation

/// What a closed session says about its close, why and when: the line above Resume. Words per
/// reason mirror the web's `CLOSE_REASON_TEXT` (`utils/sessionState.ts`); a reason this build does
/// not know still shows the time, and a session with neither shows nothing, so the caller keeps
/// its generic sentence.
public enum CloseNote {
    private static let reasonText: [String: String] = [
        "idle": "Closed after sitting idle",
        "user": "Closed by you",
        "compact": "Closed after compacting",
        "reset": "Closed to reset it to an earlier message",
        "scheduled": "Closed when its scheduled run ended",
        "budget": "Stopped when its scheduled run went over budget",
        "supervisor": "Closed by supervision",
        "room": "Closed to make room for another conversation",
        "died": "Its process ended unexpectedly",
        "lost": "Its process was gone when the machine reconnected",
        "launch_failed": "It did not start",
    ]

    /// `nil` for an open session, even while its row still carries the last close.
    public static func text(for session: Session) -> String? {
        guard session.state == .closed else { return nil }
        let reason = session.closeReason.flatMap { reasonText[$0] }
        let when = session.closedAt.flatMap { IsoTimestamp.date(from: $0) }.map(whenText)
        if let reason, let when { return "\(reason) · \(when)" }
        if let reason { return reason }
        return when.map { "Closed · \($0)" }
    }

    private static func whenText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
