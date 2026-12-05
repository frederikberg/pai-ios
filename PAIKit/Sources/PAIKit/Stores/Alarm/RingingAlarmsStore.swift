import Foundation
import Observation

/// The alarms ringing now, for the banner that tells the open app. The notification stream's
/// `alarm` event (a ring started or stopped) and a (re)connect call ``refresh()``, which reads them
/// the one way the Alarm app does; a failed read keeps what was last known.
@MainActor
@Observable
public final class RingingAlarmsStore {
    public private(set) var ringing: [RingingAlarm] = []
    @ObservationIgnored private let api: AlarmApiClient

    public init(api: AlarmApiClient) {
        self.api = api
    }

    public func refresh() async {
        guard let list = try? await api.listAlarms() else { return }
        ringing = list.ringing
    }

    /// Forgets what rings, for the moment between a tap that opens the Alarm app (which stops
    /// the ring) and the server saying so.
    public func clear() {
        ringing = []
    }

    /// What the banner says: the alarm's name, or how many ring; nil when none does.
    public var bannerTitle: String? {
        switch ringing.count {
        case 0: nil
        case 1: ringing[0].name
        default: "\(ringing.count) alarms ringing"
        }
    }
}
