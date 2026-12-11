import PAIKit
import SwiftUI

// The Administration pages: what changes the instance, costs money, or concerns other people. The
// owner has them; a guest's Settings does not list them and none of their requests is made.

/// The machine PAI runs on, and what needs attention. The VM shell is a web-only tool.
struct SystemSections: View {
    let settings: SettingsStore
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        if let claude = environment.connection?.claudeAuth {
            ScopedSection(title: "Machine") {
                LabeledContent("Claude sign-in") {
                    Text(Self.claudeText(claude.auth))
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(PaiPalette.Semantic.textMuted)
                }
                .accessibilityIdentifier("system-claude")
            }
            .task { await claude.refresh() }
        }
        AlertsSection(alerts: settings.alerts)
    }

    private static func claudeText(_ auth: ClaudeAuth) -> String {
        if !auth.known { return "Not reported yet." }
        if ClaudeAuthPredicates.isRejected(auth) {
            return "Anthropic is refusing the credential: sessions cannot start."
        }
        if ClaudeAuthPredicates.needsSignIn(auth) { return "Signed out: sessions cannot start." }
        return auth.subscription.map { "Signed in (\($0))." } ?? "Signed in."
    }
}

struct AlertsAndRoutingSections: View {
    let settings: SettingsStore

    var body: some View {
        AlertRoutingSections(routing: settings.alertRouting)
    }
}

struct MailServerSections: View {
    let settings: SettingsStore

    var body: some View {
        SmtpSection(smtp: settings.smtp)
    }
}

/// The voice everyone starts with, the month's read-aloud use, and what is kept for diagnosing.
struct VoiceSoundSections: View {
    let settings: SettingsStore

    private var registry: SettingsRegistryStore { settings.registry }

    var body: some View {
        RegistryPlaceholder(store: registry)
        ScopedSection(
            title: "Reading aloud", registry: registry, keys: ["playback_model", "playback_default_voice_id"],
            footer:
                "The model reads replies for everyone. A person's own voice that belongs to another model, and a default that does, fall back to the model's built-in voice."
        ) {
            PlaybackModelRow(settings: settings)
            VoiceKeyRow(
                registry: registry, voices: settings.playbackVoices, key: "playback_default_voice_id",
                title: "Default voice", emptyLabel: { _ in "Built-in" })
        }
        PlaybackUsageSection(store: settings.playbackUsage)
        ScopedSection(
            title: "Calls and Computer", registry: registry, keys: ["default_voice_id"],
            footer: "Calls and Computer speak with ElevenLabs."
        ) {
            RegistryRows(store: registry, keys: ["default_voice_id"])
        }
        ScopedSection(
            title: "Computer turn mode", scope: .thisDevice,
            footer:
                "Between your turn and Computer's answer the microphone passes from one audio engine to the other. Hold keeps the audio session active across the hand-over; Release lets each side start it afresh. If a headset or the locked phone misbehaves in turn mode, try the other."
        ) {
            TurnModeAudioRow()
        }
        ScopedSection(title: "Diagnosing", registry: registry, keys: ["debug_recordings_enabled"]) {
            RegistryRows(store: registry, keys: ["debug_recordings_enabled"])
        }
    }
}

/// "Turn mode audio": how this phone hands the audio session between his dictated turn and
/// Computer's answer (`ComputerTurnAudioHandover`). Read at every hand-over, so a change applies
/// from the next one; the voice diagnostics log names the position each hand-over used.
struct TurnModeAudioRow: View {
    @AppStorage(ComputerTurnRules.handoverDefaultsKey) private var handover = ComputerTurnAudioHandover.hold.rawValue

    var body: some View {
        Picker("Turn mode audio", selection: $handover) {
            Text("Hold").tag(ComputerTurnAudioHandover.hold.rawValue)
            Text("Release").tag(ComputerTurnAudioHandover.release.rawValue)
        }
        .onChange(of: handover) { _, value in
            AppVoiceDiagnosticsLog.shared.log(.info, .mode, "turn audio handover set to=\(value)")
        }
        .accessibilityIdentifier("turn-mode-audio")
    }
}

/// The read-aloud model as a choice. The voice list belongs to the model, so it is read again once
/// the server has taken the change.
struct PlaybackModelRow: View {
    let settings: SettingsStore
    @Environment(ToastCenter.self) private var toasts

    var body: some View {
        if let field = settings.registry.field("playback_model"), case let .choice(choices) = field.control {
            VStack(alignment: .leading, spacing: 6) {
                Text(field.label).font(PaiTypography.bodyEmphasized.font)
                Picker(
                    field.label,
                    selection: Binding(get: { field.choice }, set: { save($0) })
                ) {
                    ForEach(choices, id: \.self) { Text(SettingField.choiceLabel($0)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if !field.help.isEmpty {
                    Text(field.help)
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.textMuted)
                }
            }
            .accessibilityIdentifier("setting-playback_model")
        }
    }

    private func save(_ model: String) {
        Task {
            let saved = await settings.registry.update("playback_model", to: .string(model))
            if let message = settings.registry.errorMessage, !saved {
                toasts.show(message, kind: .error)
            }
            await settings.playbackVoices.load()
        }
    }
}

/// The billing month's characters read aloud: per model against its free allowance, and per person.
struct PlaybackUsageSection: View {
    let store: PlaybackUsageStore

    var body: some View {
        if let usage = store.usage {
            Section {
                ForEach(usage.models) { model in
                    LabeledContent(model.label) {
                        Text(Self.modelLine(model))
                            .multilineTextAlignment(.trailing)
                    }
                    .accessibilityIdentifier("playback-usage-\(model.model)")
                }
                ForEach(usage.people) { person in
                    LabeledContent(person.displayName) { Text(Self.count(person.chars)) }
                }
            } header: {
                Text("Read aloud, \(usage.month)")
            } footer: {
                Text("\(Self.count(usage.totalChars)) characters this month.")
            }
        } else if let error = store.loadError {
            Section("Read aloud this month") {
                Text(error)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.errorText)
            }
        }
    }

    private static func count(_ chars: Int) -> String {
        chars.formatted(.number.grouping(.automatic))
    }

    private static func modelLine(_ model: PlaybackMonthUsage.ModelLine) -> String {
        let used = "\(count(model.chars)) of \(count(model.freeChars)) free"
        return model.billedUsd > 0 ? "\(used), $\(model.billedUsd.formatted()) billed" : used
    }
}

struct AgentsSections: View {
    let settings: SettingsStore

    var body: some View {
        StatusMessageSection(store: settings.statusMessage)
    }
}

/// Every person's sign-ins grouped by person, everyone's watch keys, and the machines that reach
/// PAI. Binding a machine key to an agent is a web-only action.
struct PeopleSections: View {
    let store: SignInsStore

    var body: some View {
        SignInListSections(store: store, showsPerson: true)
        Section {
            if store.watchKeys.isEmpty {
                Text("No watch key yet.")
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textFaint)
            }
            ForEach(store.watchKeys) { key in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(key.name) · \(key.displayName ?? "Unknown person")")
                        Text(
                            key.lastUsedAt.flatMap(IsoTimestamp.date(from:))
                                .map {
                                    "\(key.hint)… · last used \($0.formatted(date: .abbreviated, time: .shortened))"
                                }
                                ?? "\(key.hint)… · never used"
                        )
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.textMuted)
                    }
                    Spacer(minLength: 0)
                    Button("Revoke", role: .destructive) { Task { await store.revokeWatchKey(key) } }
                        .buttonStyle(.borderless)
                        .disabled(store.isBusy)
                }
            }
        } header: {
            Text("Watch keys")
        }
        Section {
            if store.machines.isEmpty {
                Text("No key has been used yet.")
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textFaint)
            }
            ForEach(store.machines) { machine in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(SignInLabel.title(machine))
                        Text(machine.active ? SignInLabel.detail(machine) : "Revoked")
                            .font(PaiTypography.caption.font)
                            .foregroundStyle(PaiPalette.Semantic.textMuted)
                    }
                    Spacer(minLength: 0)
                    if machine.active {
                        Button("Revoke", role: .destructive) { Task { await store.revoke(machine) } }
                            .buttonStyle(.borderless)
                            .disabled(store.isBusy)
                    } else {
                        Button("Restore") { Task { await store.restore(machine) } }
                            .buttonStyle(.borderless)
                            .disabled(store.isBusy)
                    }
                }
                .accessibilityIdentifier("access-key-\(machine.id)")
            }
        } header: {
            Text("Access keys")
        } footer: {
            Text("Each key appears the first time it is used. Binding one to an agent is done on the web.")
        }
    }
}

/// What the speech engines heard, for finding out why something was misheard.
struct DiagnosticsSections: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showingDebugRecordings = false
    @State private var showingWakeWordSamples = false

    var body: some View {
        if let connection = environment.connection {
            ScopedSection(
                title: "Recordings",
                footer:
                    "Debug recordings and wake-word samples live on the server, so every device sees the same ones."
            ) {
                Button("Debug Recordings") { showingDebugRecordings = true }
                    .accessibilityIdentifier("open-debug-recordings")
                    .sheet(isPresented: $showingDebugRecordings) {
                        DebugRecordingsSheet(
                            apiClient: connection.apiClient,
                            microphoneBusy: {
                                connection.voice.state != .idle
                                    || connection.computerCall.isLive || connection.wakeWordSamples.isRunning
                            })
                    }
                Button("Wake-word Samples") { showingWakeWordSamples = true }
                    .accessibilityIdentifier("open-wake-word-samples")
                    .sheet(isPresented: $showingWakeWordSamples) {
                        NavigationStack {
                            WakeWordSampleScreen(controller: connection.wakeWordSamples)
                                .toolbar {
                                    ToolbarItem(placement: .cancellationAction) {
                                        Button("Done") { showingWakeWordSamples = false }
                                    }
                                }
                        }
                    }
            }
        }
    }
}
