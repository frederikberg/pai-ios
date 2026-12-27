import Foundation

/// How fresh the start screen's reading is, and whether a re-read may start. The screen
/// re-reads what its tiles and card show each time it appears and each time the app comes to
/// the front while it shows; this gate keeps two calls a moment apart — the screen appearing
/// and the app waking — from doubling the requests, and spares Weather while its answer is
/// young, as Android's `DerivedStatus` does. Plain values: the environment holds one and
/// decides from it, so the rule is testable without a single store.
public struct StartStatusRefresh: Sendable {
    /// Two refreshes beginning within this interval make one set of requests.
    public static let minimumInterval: TimeInterval = 5

    /// Weather is re-read only once its answer is this old or older.
    public static let weatherMaxAge: TimeInterval = 15 * 60

    private var lastStartedAt: Date?
    private var running = false

    public init() {}

    /// Whether a refresh may start now, marking it started. False while one is running and
    /// false again within the minimum interval of the last one's start.
    public mutating func begin(now: Date) -> Bool {
        if running { return false }
        if let lastStartedAt, now.timeIntervalSince(lastStartedAt) < Self.minimumInterval { return false }
        running = true
        lastStartedAt = now
        return true
    }

    /// Marks the running refresh finished, so a later one may start.
    public mutating func end() {
        running = false
    }

    /// Whether Weather is due a re-read: nothing has answered yet, or the answer is at least
    /// `weatherMaxAge` old.
    public static func weatherIsDue(arrivedAt: Date?, now: Date) -> Bool {
        guard let arrivedAt else { return true }
        return now.timeIntervalSince(arrivedAt) >= weatherMaxAge
    }
}
