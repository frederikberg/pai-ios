import PAIKit
import SwiftUI

/// The one record screen, drawn on top of every composer that is not a chat: Todos, feedback and
/// the diary. A session's composer records in place beside the conversation it answers
/// (``RecordingKind/recordsOnScreen``). The take writes into the composer's own draft as it
/// always did; the screen shows it and drives it, so Done leaves the words in the composer and
/// sends nothing.
struct RecordScreen: View {
    @Environment(DraftStore.self) private var drafts
    let controller: VoiceRecorderController
    let draftKey: String

    @State private var openedAt = Date()
    @State private var showingEarlier = false

    private var kind: RecordingKind { RecordingKind.of(draftKey: draftKey) }

    /// The draft as the person will read it: the take's marker is not shown.
    private var words: String { VoiceRecordingResult.withoutSttMarkers(drafts.draft(for: draftKey).text) }

    private var elapsed: Text {
        controller.isMuted ? Text("Muted · \(openedAt, style: .timer)") : Text(openedAt, style: .timer)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            VoiceVolumeOverlay(controller: controller)
            elapsed
                .font(PaiTypography.captionEmphasized.font)
                .foregroundStyle(PaiPalette.Semantic.textSecondary)
            if let notice = controller.lastNotice?.text {
                Text(notice)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.warningText)
                    .accessibilityIdentifier("record-screen-notice")
            }
            ScrollView {
                Text(preview)
                    .font(PaiTypography.body.font)
                    .foregroundStyle(words.isEmpty ? PaiPalette.Semantic.textMuted : PaiPalette.Semantic.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            buttons
        }
        .padding(20)
        .background(PaiPalette.Semantic.raisedSurface.ignoresSafeArea())
        .sheet(isPresented: $showingEarlier) {
            RecordingsSheet(
                controller: controller, kind: kind,
                onInsertTranscript: { prefixed in appendTranscript(prefixed) },
                onAttachVoiceLog: nil)
        }
        .accessibilityIdentifier("record-screen")
    }

    /// An earlier recording's words go on a line of their own at the end of the draft.
    private func appendTranscript(_ prefixed: String) {
        let current = drafts.draft(for: draftKey).text
        drafts.setDraftText(key: draftKey, text: current.isEmpty ? prefixed : "\(current)\n\(prefixed)")
    }

    private var header: some View {
        HStack {
            Text("Dictating into \(kind.place)")
                .font(PaiTypography.bodyEmphasized.font)
            Spacer()
            Button("Earlier") { showingEarlier = true }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("record-screen-earlier")
            Text(controller.activeSttMode == .batch ? "Batch" : "Live")
                .font(PaiTypography.captionEmphasized.font)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(PaiPalette.Semantic.textFaint.opacity(0.2), in: Capsule())
        }
    }

    /// A batch take has no words until it ends.
    private var preview: String {
        if !words.isEmpty { return words }
        return controller.activeSttMode == .batch
            ? "The words come after you press Done." : "The words appear as you speak."
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            Button(role: .cancel) {
                Task { await cancel() }
            } label: {
                Text("Cancel").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("record-screen-cancel")
            Button {
                controller.toggleMute()
            } label: {
                Label(
                    controller.isMuted ? "Unmute" : "Mute",
                    systemImage: controller.isMuted ? "mic.slash.fill" : "mic.fill"
                )
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("record-screen-mute")
            Button {
                Task { await controller.stop() }
            } label: {
                Text("Done").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("record-screen-done")
        }
    }

    /// The take is abandoned and its own live words leave the draft; what was there before stays.
    /// While the take is still connecting there is nothing to cancel but the start.
    private func cancel() async {
        let before = controller.textBeforeTake
        if controller.state == .recording {
            await controller.cancel()
            drafts.setDraftText(key: draftKey, text: before)
        } else {
            await controller.stop()
        }
    }
}

/// Draws ``RecordScreen`` over the composer it is applied to while a take of `draftKey` is
/// running. It closes by itself when the take stops, finishes or ends, so Done needs no state of
/// its own. Applied to each composer's own view rather than the root: a sheet cannot be covered by
/// a presentation made underneath it.
private struct RecordScreenHost: ViewModifier {
    @Environment(AppEnvironment.self) private var environment
    let draftKey: String

    private var voice: VoiceRecorderController? { environment.connection?.voice }

    private var isShown: Bool {
        guard RecordingKind.of(draftKey: draftKey).recordsOnScreen, let voice, voice.activeDraftKey == draftKey
        else { return false }
        return voice.state.showsMicrophoneLevel
    }

    func body(content: Content) -> some View {
        content.fullScreenCover(isPresented: Binding(get: { isShown }, set: { _ in })) {
            if let voice { RecordScreen(controller: voice, draftKey: draftKey) }
        }
    }
}

extension View {
    /// Opens the record screen over this composer whenever a take dictates into `draftKey`.
    func recordScreen(draftKey: String) -> some View {
        modifier(RecordScreenHost(draftKey: draftKey))
    }
}
