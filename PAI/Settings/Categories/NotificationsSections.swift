import PAIKit
import SwiftUI

/// What reaches the person, and where. The inbox keeps everything whatever is chosen here.
///
/// One model on every client: each notification kind has an everywhere switch (synced) and a tick
/// per device and for Mail. The kinds are whatever the server serves, so a new kind needs no change
/// here. A push goes out when the kind is on everywhere, the device has it ticked, and the device is
/// neither paused nor in its sleep window.
struct NotificationsSections: View {
    let settings: SettingsStore
    /// Opens the sleep-mode screen from a launch argument; always `false` in a Release build.
    @State private var fixtureSleepSettings = false

    private var registry: SettingsRegistryStore { settings.registry }

    var body: some View {
        RegistryPlaceholder(store: registry)
        KindsSection(settings: settings)
        ThisPhoneDeliverySection(settings: settings)
        ThisPhoneTicksSection(settings: settings)
        Section {
            NavigationLink {
                SleepModeSettingsScreen()
            } label: {
                SleepModeRowLabel()
            }
            .accessibilityIdentifier("open-sleep-mode")
        } header: {
            Text("Sleep mode · \(SettingsScope.thisDevice.label)")
        } footer: {
            Text(
                "Puts the sessions away on this \(ThisDevice.name) and holds back every push except alarms, for a window each day, guarded by a PIN."
            )
        }
        .navigationDestination(isPresented: $fixtureSleepSettings) { SleepModeSettingsScreen() }
        .task {
            #if DEBUG
                if PaiFixtureLaunch.isEnabled(), PaiFixtureLaunch.opensSleepSettings() { fixtureSleepSettings = true }
            #endif
        }
        OtherDevicesSection(settings: settings)
    }
}

/// One row per kind the server serves: its everywhere switch, then a line saying where it reaches,
/// which opens the kind.
private struct KindsSection: View {
    let settings: SettingsStore

    private var registry: SettingsRegistryStore { settings.registry }

    var body: some View {
        if registry.isLoaded {
            ScopedSection(title: "What reaches you", scope: .synced, footer: footer) {
                ForEach(registry.notificationKinds) { kind in
                    NotifySwitch(store: registry, key: kind.everywhereKey, title: kind.label, help: kind.help)
                        .accessibilityIdentifier("notify-\(kind.id)")
                    NavigationLink {
                        NotificationKindScreen(kindId: kind.id, settings: settings)
                    } label: {
                        Text(NotificationMatrix.summary(of: kind, store: registry, devices: devices))
                            .font(PaiTypography.caption.font)
                            .foregroundStyle(PaiPalette.Semantic.textMuted)
                    }
                    .accessibilityIdentifier("notify-where-\(kind.id)")
                }
            }
        }
    }

    private var devices: [PushDevice] { settings.pushDevices.devices ?? [] }

    private var footer: String {
        var text =
            "Everything is always kept in Notifications. A kind switched off here sends no push and no mail; a tick decides which device or Mail gets the rest."
        if NotificationMatrix.reachesNoDevice(
            kinds: registry.notificationKinds, store: registry, devices: settings.pushDevices.devices)
        {
            text += " No push reaches any of your devices."
        }
        return text
    }
}

/// A switch on a boolean registry key that is not drawn as a generic row (the kinds' keys are kept
/// off the generic pages). Shown at once, put back with a toast when refused.
struct NotifySwitch: View {
    let store: SettingsRegistryStore
    let key: String
    let title: String
    var help: String = ""

    @Environment(ToastCenter.self) private var toasts

    var body: some View {
        Toggle(
            isOn: Binding(
                get: { store.isOn(key) },
                set: { on in
                    Task {
                        let saved = await store.update(key, to: .bool(on))
                        if !saved { toasts.show(store.errorMessage ?? "Could not save the setting", kind: .error) }
                    }
                })
        ) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if !help.isEmpty {
                    Text(help)
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.textMuted)
                }
            }
        }
    }
}

/// The row that names the sleep window, or says it is off.
private struct SleepModeRowLabel: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        LabeledContent(
            "Sleep mode", value: environment.sleepMode.window.map { $0.label } ?? "Off")
    }
}

/// This iPhone's push: whether it can receive one, and paused for a while. Which kinds reach it is
/// the ticks below, and which kinds reach the person at all is the switches above.
///
/// Enabling is an explicit opt-in rather than a prompt at launch. iOS shows the system permission
/// alert at most once per install and never again, so asking at a moment the person did not
/// choose spends the only chance there is, over whatever screen they were actually looking at,
/// for a feature they have not asked about yet. Here, the tap is the consent.
struct ThisPhoneDeliverySection: View {
    let settings: SettingsStore
    @Environment(AppEnvironment.self) private var environment

    private var devices: PushDevicesStore { settings.pushDevices }

    var body: some View {
        // Device push registration is a person's own route, a guest's included.
        if environment.connection?.me.capabilities.canRegisterPush == true,
            let push = environment.connection?.push
        {
            Section {
                switch push.registration.status {
                case .notRequested:
                    Button("Enable push on this \(ThisDevice.name)") {
                        Task {
                            await PushRegistrar.requestAuthorizationIfNeeded(store: push)
                            await push.registerWithBackendIfNeeded()
                            await devices.load()
                        }
                    }
                    .accessibilityIdentifier("enable-notifications")
                case .authorized:
                    authorized(push)
                case .denied:
                    LabeledContent("Push on this \(ThisDevice.name)", value: "Off in iOS Settings")
                case .failed:
                    LabeledContent("Push on this \(ThisDevice.name)", value: "Unavailable")
                }
                if let error = devices.errorMessage {
                    Text(error)
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.errorText)
                }
            } header: {
                Text("This \(ThisDevice.name) · \(SettingsScope.thisDevice.label)")
            } footer: {
                Text(footer(push))
            }
        }
    }

    @ViewBuilder
    private func authorized(_ push: PushRegistrationStore) -> some View {
        if let phone = devices.thisDevice {
            PauseRow(device: phone, store: devices)
        } else if push.registration.registeredToken == nil {
            LabeledContent("Push on this \(ThisDevice.name)", value: "Not yet registered")
        } else {
            ProgressView()
        }
    }

    private func footer(_ push: PushRegistrationStore) -> String {
        switch push.registration.status {
        case .denied:
            "Turned off in iOS Settings. Only the Settings app can turn it back on."
        case .failed:
            "This device could not be registered with Apple. It will try again next launch."
        case .authorized:
            "While you are using PAI on any device, nothing is pushed except what asks for it (Todos, Reminders, Alarms): a short banner at the top of the app shows what arrives. Nothing is caught up after a pause."
        default:
            "Get a push on this device when something needs you."
        }
    }
}

/// This iPhone's tick per kind: "no Reports here" is one tap.
private struct ThisPhoneTicksSection: View {
    let settings: SettingsStore

    var body: some View {
        if let phone = settings.pushDevices.thisDevice {
            Section {
                DeviceTickRows(device: phone, settings: settings)
            } header: {
                Text("Reaches this \(ThisDevice.name) · \(SettingsScope.thisDevice.label)")
            } footer: {
                Text(
                    "A kind switched off everywhere stays quiet here whatever is ticked. Nothing ticked: this \(ThisDevice.name) gets no push."
                )
            }
        }
    }
}

/// A device's pause: its end and a way to resume, or the presets to start one.
struct PauseRow: View {
    let device: PushDevice
    let store: PushDevicesStore

    var body: some View {
        if let until = device.pausedUntilDate(after: Date()) {
            HStack {
                Text("Paused until \(until.formatted(date: .omitted, time: .shortened))")
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
                Spacer()
                Button("Resume now") { Task { await store.resume(device) } }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("push-resume")
            }
        } else {
            Menu("Pause notifications…") {
                ForEach(PushPausePreset.presets(now: Date(), zone: .current)) { preset in
                    Button(preset.label) { Task { await store.pause(device, until: preset.until) } }
                }
            }
            .accessibilityIdentifier("push-pause")
        }
    }
}

/// One tick per kind the device can receive, drawn from the device row as the store holds it.
struct DeviceTickRows: View {
    let device: PushDevice
    let settings: SettingsStore

    private var store: PushDevicesStore { settings.pushDevices }
    private var current: PushDevice { store.devices?.first { $0.id == device.id } ?? device }

    var body: some View {
        ForEach(settings.registry.notificationKinds.filter { $0.reaches(device) }) { kind in
            Toggle(
                isOn: Binding(
                    get: { current.isTicked(kind.id) },
                    set: { on in Task { await store.setTick(kind.id, on: on, for: current) } })
            ) {
                Text(kind.label)
            }
            .opacity(settings.registry.isOn(kind.everywhereKey) ? 1 : 0.45)
            .accessibilityIdentifier("tick-\(device.id)-\(kind.id)")
        }
    }
}

/// The person's other devices (iPhones, Android phones, browsers) and Mail: each opens its ticks.
struct OtherDevicesSection: View {
    let settings: SettingsStore

    private var store: PushDevicesStore { settings.pushDevices }
    private var hasMail: Bool { settings.registry.notificationKinds.contains { $0.mailKey != nil } }

    var body: some View {
        if !store.otherDevices.isEmpty || hasMail {
            Section {
                ForEach(store.otherDevices) { device in
                    NavigationLink {
                        NotificationDeviceScreen(deviceId: device.id, settings: settings)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(device.name)
                            Text(detail(device))
                                .font(PaiTypography.caption.font)
                                .foregroundStyle(PaiPalette.Semantic.textMuted)
                        }
                    }
                    .accessibilityIdentifier("push-device-\(device.id)")
                }
                if hasMail {
                    NavigationLink {
                        NotificationMailScreen(settings: settings)
                    } label: {
                        Text("Mail")
                    }
                    .accessibilityIdentifier("notify-mail")
                }
            } header: {
                Text("Your other devices and Mail · \(SettingsScope.synced.label)")
            }
        }
    }

    private func detail(_ device: PushDevice) -> String {
        if let until = device.pausedUntilDate(after: Date()) {
            return "Paused until \(until.formatted(date: .omitted, time: .shortened))"
        }
        let kinds = settings.registry.notificationKinds.filter { $0.reaches(device) }
        let ticked = kinds.filter { device.isTicked($0.id) }.count
        if ticked == 0 { return "Nothing ticked" }
        return "\(ticked) of \(kinds.count) kinds"
    }
}
