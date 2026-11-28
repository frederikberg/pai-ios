import Foundation
import Observation

public protocol WeatherApiClient: Sendable {
    func getWeather() async throws -> WeatherResponse
    func getWeatherRadarPicture(size: Int) async throws -> Data?
}

extension PaiApiClient: WeatherApiClient {}

/// The Weather app's answer. The server computes everything; a read that fails, or brings an
/// answer in which no source said anything, keeps the answer on screen under a line saying since
/// when, so a glance never shows a blank where rain pants were decided a minute ago. An answer
/// older than `keepSeconds` is not kept: rain decided that long ago is no answer.
@MainActor
@Observable
public final class WeatherStore {
    public private(set) var weather: WeatherResponse?
    public private(set) var isLoading = true
    public private(set) var errorMessage: String?
    /// When the last answer that knew something arrived; nil before the first.
    public private(set) var arrivedAt: Date?
    /// That moment while a read since has failed: the screen says "not updated since".
    public private(set) var staleSince: Date?
    /// How long a failed read keeps the answer on screen, as on the watch and the web.
    public static let keepSeconds: TimeInterval = 30 * 60
    /// The radar picture of the current answer (PNG); nil while there is none or it could not load.
    public private(set) var radarPicture: Data?
    /// Edge in pixels the picture is asked for: twice the points it is drawn at.
    public static let radarPictureSize = 720

    private let api: WeatherApiClient
    private let clock: @Sendable () -> Date

    public init(api: WeatherApiClient, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.api = api
        self.clock = clock
    }

    /// When the answer on screen reaches the age a failed read may keep it to; nil without one.
    public var keptUntil: Date? { weather == nil ? nil : arrivedAt?.addingTimeInterval(Self.keepSeconds) }

    public func load() async {
        defer { isLoading = false }
        var fresh: WeatherResponse?
        var failure: String?
        do {
            fresh = try await api.getWeather()
        } catch {
            failure = (error as? PaiError)?.userMessage ?? "Could not load the weather"
        }
        if let fresh, !Self.knowsNothing(fresh) {
            weather = fresh
            arrivedAt = clock()
            staleSince = nil
            errorMessage = nil
            // The picture belongs to this answer: a new answer without one clears the old picture.
            radarPicture =
                fresh.radarPictureAt == nil
                ? nil : try? await api.getWeatherRadarPicture(size: Self.radarPictureSize)
            return
        }
        let kept: Bool = arrivedAt.map { clock().timeIntervalSince($0) < Self.keepSeconds } ?? false
        if !kept {
            // What came instead is shown: the answer that knows nothing, or the failure alone.
            weather = fresh
            radarPicture = nil
        }
        staleSince = arrivedAt
        errorMessage = failure ?? (kept ? "Radar and forecast unreachable" : nil)
    }

    /// An answer for a known location in which no source said anything: a read that brings it
    /// counts as failed.
    static func knowsNothing(_ answer: WeatherResponse) -> Bool {
        answer.now.reason == .sourceUnavailable && answer.later.reason == .sourceUnavailable
            && (answer.conditions.map { $0.reason == .sourceUnavailable } ?? true)
    }
}
