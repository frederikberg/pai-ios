import Foundation
import Observation

/// What `PlaybackUsageStore` needs from the API; `PaiApiClient` conforms structurally.
public protocol PlaybackUsageApiClient: Sendable {
    func getPlaybackMonthUsage() async throws -> PlaybackMonthUsage
}

extension PaiApiClient: PlaybackUsageApiClient {}

/// The owner's read of the billing month's read-aloud characters, per model and per person.
@MainActor
@Observable
public final class PlaybackUsageStore {
    /// `nil` until the first answer.
    public private(set) var usage: PlaybackMonthUsage?
    public private(set) var loadError: String?

    @ObservationIgnored private let api: any PlaybackUsageApiClient

    public init(api: any PlaybackUsageApiClient) {
        self.api = api
    }

    public func load() async {
        do {
            usage = try await api.getPlaybackMonthUsage()
            loadError = nil
        } catch {
            loadError = (error as? PaiError)?.userMessage ?? "Could not load the month's usage"
        }
    }
}
