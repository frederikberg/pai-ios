import Foundation

/// What the app calls the device it runs on, in the sentences that say so.
public enum ThisDevice {
    /// Written once, as the app starts and before any screen or store reads it.
    nonisolated(unsafe) public static var name = "iPhone"
}
