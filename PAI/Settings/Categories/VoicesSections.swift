import PAIKit
import SwiftUI

/// How replies, calls and Computer sound to the person. Replies are read by the owner's Google
/// voice model: one place to try one of its voices, then the Read aloud card. Calls and Computer
/// speak with ElevenLabs and are the owner's, so a guest's page holds the first two cards only.
/// Every value is a registry key.
struct VoicesSections: View {
    let settings: SettingsStore
    private var registry: SettingsRegistryStore { settings.registry }

    var body: some View {
        RegistryPlaceholder(store: registry)
        TryVoiceSection(settings: settings)

        ScopedSection(
            title: "Read aloud", scope: .synced,
            footer:
                "Your voice reads replies aloud for you, on every device; the default is the voice the owner set for everyone. Your speed is also set by the speed buttons in the player."
        ) {
            VoiceKeyRow(
                registry: registry, voices: settings.playbackVoices, key: "playback_voice_id",
                title: "Voice", emptyLabel: { "Default (\($0.defaultVoiceLabel))" })
            if registry.field("playback_speed") != nil {
                Picker(
                    "Speed",
                    selection: Binding(
                        get: { registry.playbackSpeed ?? 1 },
                        set: { speed in Task { await registry.updatePerson(["playback_speed": .double(speed)]) } })
                ) {
                    ForEach(PlaybackModel.speeds, id: \.self) { speed in
                        Text("\(speed.formatted())×").tag(speed)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("playback-speed")
            }
        }
        .id(FixtureScrollAnchor.playbackVoice.rawValue)
        .fixtureFact("playbackVoice", readAloudFact)

        if registry.field("call_voice_id") != nil {
            ScopedSection(
                title: "Calls", scope: .synced,
                footer:
                    "Reads a session's replies to you during a call, in an ElevenLabs voice. Replies read aloud outside a call use the voice above."
            ) {
                RegistryRows(store: registry, keys: ["call_voice_id", "call_speed", "call_stt_keyterms"])
            }
        }

        if registry.field("computer_voice_id") != nil {
            ScopedSection(
                title: "Computer", scope: .synced,
                footer:
                    "Computer mode applies from the next call; the switch on the call screen changes the call you are in. The Auto mode pause applies from Computer's next turn. A tunable name the server does not know is refused when you save."
            ) {
                RegistryRows(
                    store: registry,
                    keys: [
                        "computer_voice_id", "computer_speed", ComputerTurnRules.modeKey, "computer_turn_preset",
                    ])
                DisclosureGroup("Advanced") {
                    RegistryRows(store: registry, keys: ["computer_turn_tunables"])
                }
            }
        }
    }

    private var readAloudFact: String {
        guard let list = settings.playbackVoices.voices else { return "" }
        switch PlaybackVoiceSelection.of(registry.playbackVoiceId, listed: list.voices) {
        case .defaultVoice: return "Default (\(list.defaultVoiceLabel))"
        case let .listed(id): return list.voices.first { $0.voiceId == id }?.label ?? id
        case .unlisted: return "unlisted"
        }
    }
}

/// One place to hear a voice of the read-aloud model and make it the person's own: pick it, play a
/// short sample, use it for Read aloud.
struct TryVoiceSection: View {
    let settings: SettingsStore
    @Environment(ToastCenter.self) private var toasts
    /// The voice id tried; empty is the default voice.
    @State private var tried = ""

    private var registry: SettingsRegistryStore { settings.registry }
    private var voices: PlaybackVoicesStore { settings.playbackVoices }

    var body: some View {
        if let list = voices.voices {
            ScopedSection(
                title: "Try a voice", scope: .synced,
                footer:
                    "A sample is made once per voice and counts towards the month's characters of whoever plays it first."
            ) {
                Picker("Voice", selection: $tried) {
                    Text("Default (\(list.defaultVoiceLabel))").tag("")
                    ForEach(list.voices) { voice in
                        Text(voice.label).tag(voice.voiceId)
                    }
                }
                .accessibilityIdentifier("try-voice-picker")
                Button(tryTitle) {
                    // A reply in hand would talk over the sample.
                    PlaybackController.shared.pause()
                    Task { await voices.tryVoice(tried.isEmpty ? nil : tried) }
                }
                .disabled(voices.sampleState == .loading)
                .accessibilityIdentifier("playback-voice-try")
                if let error = voices.sampleError {
                    Text(error)
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.errorText)
                }
                useButton("Use for read aloud", key: "playback_voice_id")
            }
            .onChange(of: list.model) { tried = "" }
            .onDisappear { voices.stopSample() }
        }
    }

    private var tryTitle: String {
        switch voices.sampleState {
        case .idle: "Play sample"
        case .loading: "Loading…"
        case .playing: "Stop"
        }
    }

    private func useButton(_ title: String, key: String) -> some View {
        Button(title) {
            Task {
                let saved = await registry.update(key, to: tried.isEmpty ? .null : .string(tried))
                if let message = registry.errorMessage, !saved {
                    toasts.show(message, kind: .error)
                }
            }
        }
        .disabled(tried.isEmpty ? registry.playbackVoiceId == nil : registry.playbackVoiceId == tried)
        .accessibilityIdentifier("use-voice-\(key)")
    }
}

/// A voice id key as a picker over the read-aloud model's voices: the empty choice (labelled by
/// the caller), a listed voice, or the stored id when the list does not hold it.
struct VoiceKeyRow: View {
    let registry: SettingsRegistryStore
    let voices: PlaybackVoicesStore
    let key: String
    let title: String
    let emptyLabel: (PlaybackVoices) -> String

    @Environment(ToastCenter.self) private var toasts

    /// The key as it stands, in whichever scope the schema puts it.
    private var stored: String? { registry.field(key)?.value.stringValue }

    var body: some View {
        if registry.field(key) != nil, let list = voices.voices {
            let current = PlaybackVoiceSelection.of(stored, listed: list.voices)
            Picker(
                title,
                selection: Binding(get: { current }, set: { save($0) })
            ) {
                Text(emptyLabel(list)).tag(PlaybackVoiceSelection.defaultVoice)
                ForEach(list.voices) { voice in
                    Text(voice.label).tag(PlaybackVoiceSelection.listed(voice.voiceId))
                }
                if case let .unlisted(id) = current {
                    Text("\(id) (not offered)").tag(current)
                }
            }
            .accessibilityIdentifier(key)
        }
    }

    private func save(_ picked: PlaybackVoiceSelection) {
        let value: SettingValue
        switch picked {
        case .defaultVoice: value = .null
        case let .listed(id), let .unlisted(id): value = .string(id)
        }
        Task {
            let saved = await registry.update(key, to: value)
            if let message = registry.errorMessage, !saved { toasts.show(message, kind: .error) }
        }
    }
}
