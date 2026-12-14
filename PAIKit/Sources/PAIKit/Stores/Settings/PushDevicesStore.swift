import Foundation
import Observation

/// What `PushDevicesStore` needs from the API; `PaiApiClient` conforms structurally.
public protocol PushDevicesApiClient: Sendable {
    func listPushDevices() async throws -> [PushDevice]
    func patchPushDevice(id: String, _ patch: PushDevicePatch) async throws
}

extension PaiApiClient: PushDevicesApiClient {}

/// A pause the person can pick: how long, as the moment it ends.
public struct PushPausePreset: Equatable, Sendable, Identifiable {
    public let label: String
    public let until: Date
    public var id: String { label }

    /// The four choices every client offers: 30 min, 1 h, 3 h, and until the next 07:00 in the
    /// zone the person is in.
    public static func presets(now: Date, zone: TimeZone) -> [PushPausePreset] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let morning = calendar.nextDate(
            after: now, matching: DateComponents(hour: 7, minute: 0, second: 0), matchingPolicy: .nextTime)
        var presets = [
            PushPausePreset(label: "30 min", until: now.addingTimeInterval(30 * 60)),
            PushPausePreset(label: "1 h", until: now.addingTimeInterval(3600)),
            PushPausePreset(label: "3 h", until: now.addingTimeInterval(3 * 3600)),
        ]
        if let morning { presets.append(PushPausePreset(label: "Until 07:00", until: morning)) }
        return presets
    }
}

/// The caller's own devices (iPhones, Android phones and browsers) with what each chose: a tick per
/// notification kind, paused until a time, and an iPhone's sleep window. The phone changes ticks and
/// pause on any device's row; the sleep window it writes itself at registration.
@MainActor
@Observable
public final class PushDevicesStore {
    /// `nil` until the first read succeeds.
    public private(set) var devices: [PushDevice]?
    public private(set) var errorMessage: String?
    public private(set) var isBusy = false

    private let api: any PushDevicesApiClient
    /// Writes in flight; the list is read again once the last one has answered, so a second tick
    /// made before the first answer is not drawn over by a read that predates it.
    private var writesInFlight = 0

    public init(api: any PushDevicesApiClient) {
        self.api = api
    }

    /// This phone's own row, once the list has been read.
    public var thisDevice: PushDevice? { devices?.first { $0.thisDevice && $0.kind == .iphone } }

    /// The person's other devices: every browser, Android phone and any other iPhone.
    public var otherDevices: [PushDevice] { (devices ?? []).filter { $0.id != thisDevice?.id } }

    public func load() async {
        do {
            devices = try await api.listPushDevices()
            errorMessage = nil
        } catch {
            errorMessage = (error as? PaiError)?.userMessage ?? "Could not load the devices"
        }
    }

    /// Ticks or unticks one kind on one device. Shown at once, put back when the server refuses.
    public func setTick(_ kindId: String, on: Bool, for device: PushDevice) async {
        guard let current = devices?.first(where: { $0.id == device.id }),
            current.isTicked(kindId) != on
        else { return }
        var muted = current.mutedChannels.filter { $0 != kindId }
        if !on { muted.append(kindId) }
        replace(current, mutedChannels: muted)
        await write(device, PushDevicePatch(mutedChannels: muted))
    }

    public func pause(_ device: PushDevice, until: Date) async {
        await write(device, PushDevicePatch(pause: .until(IsoTimestamp.utcString(from: until))))
    }

    public func resume(_ device: PushDevice) async {
        await write(device, PushDevicePatch(pause: .resume))
    }

    private func replace(_ device: PushDevice, mutedChannels: [String]) {
        guard let index = devices?.firstIndex(where: { $0.id == device.id }) else { return }
        devices?[index] = PushDevice(
            id: device.id, kind: device.kind, name: device.name, thisDevice: device.thisDevice,
            pausedUntil: device.pausedUntil, sleep: device.sleep, sleepSkipUntil: device.sleepSkipUntil,
            mutedChannels: mutedChannels, lastSuccessAt: device.lastSuccessAt)
    }

    private func write(_ device: PushDevice, _ patch: PushDevicePatch) async {
        writesInFlight += 1
        isBusy = true
        var failed = false
        do {
            try await api.patchPushDevice(id: device.id, patch)
        } catch {
            failed = true
            errorMessage = (error as? PaiError)?.userMessage ?? "Could not change the device"
        }
        writesInFlight -= 1
        guard writesInFlight == 0 else { return }
        isBusy = false
        let message = errorMessage
        await load()
        // A refused write must outlive the read that puts the old ticks back.
        if failed { errorMessage = message }
    }
}

/// What the notification switches and ticks add up to.
@MainActor
public enum NotificationMatrix {
    /// Whether no push can reach any of the person's devices: every kind is off everywhere, or no
    /// device has a kind that is on ticked. Nothing read yet is not an answer. The inbox keeps
    /// everything regardless, which is what the page says beside it.
    public static func reachesNoDevice(
        kinds: [NotificationKindInfo], store: SettingsRegistryStore, devices: [PushDevice]?
    ) -> Bool {
        let on = kinds.filter { store.isOn($0.everywhereKey) }
        guard !kinds.isEmpty, store.isLoaded else { return false }
        if on.isEmpty { return true }
        guard let devices, !devices.isEmpty else { return false }
        return !on.contains { kind in devices.contains { kind.reaches($0) && $0.isTicked(kind.id) } }
    }

    /// What one kind reaches, as the kind's row says it: the devices it is ticked on and Mail.
    /// "Off everywhere" when the kind's switch is off.
    public static func summary(
        of kind: NotificationKindInfo, store: SettingsRegistryStore, devices: [PushDevice]
    ) -> String {
        guard store.isOn(kind.everywhereKey) else { return "Off everywhere" }
        let reached = devices.filter { kind.reaches($0) }
        var parts: [String] = []
        if let here = reached.first(where: { $0.thisDevice }), here.isTicked(kind.id) { parts.append("This device") }
        let others = reached.filter { !$0.thisDevice }
        let ticked = others.filter { $0.isTicked(kind.id) }.count
        if !others.isEmpty, ticked > 0 {
            parts.append(others.count == 1 ? "1 other device" : "\(ticked) of \(others.count) other devices")
        }
        if let mail = kind.mailKey, store.isOn(mail) { parts.append("Mail") }
        return parts.isEmpty ? "Reaches nothing" : parts.joined(separator: " · ")
    }
}
