import Foundation

/// The banner for an arrival the person was away for. The server holds a push for a short
/// window (the stream event's `return_window_s`) after the person's client stops being in use, and
/// drops it when they come back; this shows that arrival's banner once when the app returns to
/// the foreground within the window of it, which is the arrival that replaces the push.
///
/// The arrival is not taken from the stream: the stream is closed while the app is in the
/// background, so a notification arriving there is never seen by the app. Coming back asks the
/// server for the newest unread rows instead, and picks the one that arrived after the app was left
/// and at most the window before now. A row that arrived more than the window after leaving was
/// pushed at once and is not replayed.
@MainActor
public final class MissedArrivalReplay {
    private let now: @MainActor () -> Date
    private let fetchUnread: @MainActor () async -> [PaiNotification]
    private let show: @MainActor (PaiNotification) -> Void

    private var window: TimeInterval?
    private var leftAt: Date?

    /// `fetchUnread` answers the newest unread rows, newest first, empty when the read failed.
    public init(
        now: @escaping @MainActor () -> Date = { Date() },
        fetchUnread: @escaping @MainActor () async -> [PaiNotification],
        show: @escaping @MainActor (PaiNotification) -> Void
    ) {
        self.now = now
        self.fetchUnread = fetchUnread
        self.show = show
    }

    /// The window of the latest arrival event; `nil` (an older server) switches replay off.
    public func setWindow(_ seconds: Double?) {
        window = seconds.flatMap { $0 > 0 ? $0 : nil }
    }

    /// The app stopped being in use. Only the first departure counts: `inactive` then
    /// `background` is one absence.
    public func left() {
        if leftAt == nil { leftAt = now() }
    }

    /// The app is in use again. Nothing is shown for a first launch (no departure) or an absence
    /// too long for any arrival to still be inside its window.
    public func returned() async {
        guard let leftAt else { return }
        self.leftAt = nil
        guard let window else { return }
        let back = now()
        // An arrival came after leaving by at most one window (later ones were pushed at once),
        // and the return is at most one window after it.
        guard back.timeIntervalSince(leftAt) <= 2 * window else { return }
        let rows = await fetchUnread()
        let missed = rows.first { row in
            guard row.readAt == nil, let arrived = IsoTimestamp.date(from: row.createdAt) else { return false }
            return arrived > leftAt && arrived.timeIntervalSince(leftAt) <= window
                && back.timeIntervalSince(arrived) <= window
        }
        if let missed { show(missed) }
    }
}
