import Foundation

@testable import PAIKit

extension SleepModeStore {
    /// A store whose fixed clock sits inside its window (`asleep`) or far from it.
    static func fixed(asleep: Bool) -> SleepModeStore {
        let clock = Date(timeIntervalSince1970: 1_800_000_000)
        let store = SleepModeStore(
            storage: SettingsInMemoryKeyValueStore(), now: { clock }, zone: { TimeZone(identifier: "UTC")! })
        let hour = Int(clock.timeIntervalSince1970 / 3600) % 24
        let start = asleep ? (hour * 60 - 30 + 1440) % 1440 : (hour * 60 + 12 * 60) % 1440
        store.enable(window: SleepWindow(startMinute: start, endMinute: (start + 120) % 1440)!, pin: "1234")
        return store
    }
}
