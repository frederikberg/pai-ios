import PAIKit
import SwiftUI

/// One notification kind: its everywhere switch, a tick for each device it can reach, and Mail where
/// the kind can mail.
struct NotificationKindScreen: View {
    let kindId: String
    let settings: SettingsStore

    private var registry: SettingsRegistryStore { settings.registry }
    private var kind: NotificationKindInfo? { registry.notificationKinds.first { $0.id == kindId } }
    private var devices: PushDevicesStore { settings.pushDevices }

    var body: some View {
        Form {
            if let kind {
                Section {
                    NotifySwitch(store: registry, key: kind.everywhereKey, title: "\(kind.label) everywhere")
                } footer: {
                    Text(kind.help)
                }
                devicesSection(kind)
                if let mailKey = kind.mailKey { mailSection(kind, mailKey: mailKey) }
            } else {
                Section { ProgressView() }
            }
        }
        .paiListBackground()
        .navigationTitle(kind?.label ?? "Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .task { await devices.load() }
    }

    private func isOff(_ kind: NotificationKindInfo) -> Bool { !registry.isOn(kind.everywhereKey) }

    @ViewBuilder
    private func devicesSection(_ kind: NotificationKindInfo) -> some View {
        let reached = (devices.devices ?? []).filter { kind.reaches($0) }
        Section {
            if reached.isEmpty {
                Text("No device of yours receives this kind.").foregroundStyle(PaiPalette.Semantic.textFaint)
            }
            ForEach(reached) { device in
                Toggle(
                    isOn: Binding(
                        get: { current(device).isTicked(kind.id) },
                        set: { on in Task { await devices.setTick(kind.id, on: on, for: current(device)) } })
                ) {
                    Text(device.thisDevice ? "\(device.name) (this \(ThisDevice.name))" : device.name)
                }
                .opacity(isOff(kind) ? 0.45 : 1)
                .accessibilityIdentifier("tick-\(device.id)-\(kind.id)")
            }
        } header: {
            Text("Devices")
        } footer: {
            if isOff(kind) {
                Text("Switched off everywhere, so none of these reaches you.")
            } else if let error = devices.errorMessage {
                Text(error).foregroundStyle(PaiPalette.Semantic.errorText)
            }
        }
    }

    private func current(_ device: PushDevice) -> PushDevice {
        devices.devices?.first { $0.id == device.id } ?? device
    }

    private func mailSection(_ kind: NotificationKindInfo, mailKey: String) -> some View {
        Section {
            NotifySwitch(store: registry, key: mailKey, title: "Mail")
                .opacity(isOff(kind) ? 0.45 : 1)
            if let address = registry.person["mail_address"]?.stringValue, !address.isEmpty {
                LabeledContent("Address", value: address)
            }
        } header: {
            Text("Mail")
        } footer: {
            if isOff(kind) { Text("Switched off everywhere, so no mail is sent either.") }
        }
    }
}

/// One of the person's other devices: pause, and a tick per kind it can receive.
struct NotificationDeviceScreen: View {
    let deviceId: String
    let settings: SettingsStore

    private var devices: PushDevicesStore { settings.pushDevices }
    private var device: PushDevice? { devices.devices?.first { $0.id == deviceId } }

    var body: some View {
        Form {
            if let device {
                Section {
                    PauseRow(device: device, store: devices)
                    if let sleep = device.sleep {
                        LabeledContent("Sleep mode", value: "\(sleep.start)–\(sleep.end)")
                    }
                } footer: {
                    Text("Nothing is caught up after a pause.")
                }
                Section {
                    DeviceTickRows(device: device, settings: settings)
                } header: {
                    Text("Reaches this device")
                } footer: {
                    if let error = devices.errorMessage {
                        Text(error).foregroundStyle(PaiPalette.Semantic.errorText)
                    } else {
                        Text("A kind switched off everywhere stays quiet here whatever is ticked.")
                    }
                }
            } else {
                Section { Text("This device is gone.").foregroundStyle(PaiPalette.Semantic.textFaint) }
            }
        }
        .paiListBackground()
        .navigationTitle(device?.name ?? "Device")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Mail as a target: a tick per kind that can mail, and the address mail goes to.
struct NotificationMailScreen: View {
    let settings: SettingsStore

    private var registry: SettingsRegistryStore { settings.registry }

    var body: some View {
        Form {
            Section {
                ForEach(registry.notificationKinds.filter { $0.mailKey != nil }) { kind in
                    if let key = kind.mailKey {
                        NotifySwitch(store: registry, key: key, title: kind.label)
                            .opacity(registry.isOn(kind.everywhereKey) ? 1 : 0.45)
                            .accessibilityIdentifier("mail-\(kind.id)")
                    }
                }
            } header: {
                Text("Mail reaches you for")
            } footer: {
                Text("A kind switched off everywhere sends no mail whatever is ticked here.")
            }
            Section {
                RegistryRows(store: registry, keys: ["mail_address"])
            }
        }
        .paiListBackground()
        .navigationTitle("Mail")
        .navigationBarTitleDisplayMode(.inline)
    }
}
