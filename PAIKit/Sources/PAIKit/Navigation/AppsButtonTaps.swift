import Foundation

/// Tells a second tap on the Apps button from a single one without holding the first back.
///
/// The first tap opens the Apps list at once. A touch going down where it landed, soon after,
/// is the second: by then the list is rising over the button, so the second tap is seen as a
/// touch in the window (every touch is reported through ``touchDown(at:time:)``), never by the
/// button itself.
public struct AppsButtonTaps: Sendable {
    /// Longest time from the first tap to the second touch going down, in seconds: the system's
    /// own double-tap interval.
    public static let interval: TimeInterval = 0.35
    /// Farthest the second touch may land from the first, in points.
    public static let reach: Double = 44

    private var lastTouch: CGPoint?
    private var firstTap: (point: CGPoint, time: TimeInterval)?

    public init() {}

    /// A touch went down in the window at `point` at `time` (seconds on one monotonic clock).
    /// Answers whether it is the second tap on the Apps button.
    public mutating func touchDown(at point: CGPoint, time: TimeInterval) -> Bool {
        lastTouch = point
        guard let firstTap else { return false }
        self.firstTap = nil
        let distance = hypot(Double(point.x - firstTap.point.x), Double(point.y - firstTap.point.y))
        return time - firstTap.time <= Self.interval && distance <= Self.reach
    }

    /// The Apps button was tapped at `time`: the touch that went down last is the one on it.
    public mutating func buttonTapped(time: TimeInterval) {
        firstTap = lastTouch.map { ($0, time) }
    }
}
