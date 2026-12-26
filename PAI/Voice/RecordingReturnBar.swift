import PAIKit
import SwiftUI

/// Says that a dictation take is running and which session it writes into, from any screen, and takes
/// one tap to get back to it. A take outlives the screen that started it, so a reader who went
/// elsewhere in the app with many sessions open would otherwise have no way to tell which one is
/// holding the microphone. Static: red while it records, amber while it finishes, is paused or muted.
///
/// Draws nothing while the screen it leads to is on top, while a call owns the strip above the
/// screens (`ComputerCallBar`), and for a take whose composer has a screen of its own (Todos,
/// feedback, the diary).
struct RecordingReturnBar: View {
    let voice: VoiceRecorderController
    let sessions: SessionListStore
    let top: Route?
    let callIsLive: Bool
    let onOpen: (RecordingReturn.Destination) -> Void

    var body: some View {
        if let take = recording, take.isShown(onTop: top, callIsLive: callIsLive) {
            Button {
                onOpen(take.destination)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Text(take.label)
                        .font(PaiTypography.caption.font)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text("Go to it")
                        .font(PaiTypography.caption.font)
                        .fontWeight(.semibold)
                }
                .foregroundStyle(
                    take.isAmber ? PaiPalette.Semantic.warningBannerText : PaiPalette.Semantic.errorBannerText
                )
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity)
                .background(take.isAmber ? PaiPalette.Semantic.warningBackground : PaiPalette.Semantic.errorBackground)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("recording-return-bar")
            .accessibilityLabel(take.accessibilityLabel)
            .fixtureFact("recordingReturnBar", take.label)
        }
    }

    private var recording: RecordingReturn? {
        let key: String? = voice.activeDraftKey
        let title: String? = key.flatMap { sessions.session(withId: $0) }.map {
            SessionListFormat.displayTitle(for: $0)
        }
        return RecordingReturn.make(
            state: voice.state, isMuted: voice.isMuted, sttMode: voice.activeSttMode, draftKey: key,
            sessionTitle: title)
    }
}
