import PAIKit
import SwiftUI

/// The feedback button of a session's top bar. A dot says a draft is waiting; a red one, that a
/// report could not be sent.
struct FeedbackButton: View {
    @Environment(DraftStore.self) private var drafts
    @Environment(OutboxStore.self) private var outbox

    let sessionID: String
    @State private var isPresenting = false

    private var hasDraft: Bool {
        !drafts.draft(for: FeedbackWords.draftKey(sessionId: sessionID)).text
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var hasFailed: Bool {
        outbox.feedbackEntries(for: sessionID).contains { $0.state == .failed }
    }

    var body: some View {
        Button {
            isPresenting = true
        } label: {
            Image(systemName: Sign.reportProblem.symbol)
                .foregroundStyle(Sign.reportProblem.color)
                .overlay(alignment: .topTrailing) {
                    if hasFailed || hasDraft {
                        Circle()
                            .fill(hasFailed ? PaiPalette.red500 : PaiPalette.primary500)
                            .frame(width: 8, height: 8)
                            .offset(x: 3, y: -3)
                    }
                }
        }
        .accessibilityLabel(
            hasFailed
                ? "\(FeedbackWords.title), one report could not be sent"
                : hasDraft ? "\(FeedbackWords.title), a draft is waiting" : FeedbackWords.title
        )
        .accessibilityIdentifier("feedback-button")
        .sheet(isPresented: $isPresenting) { FeedbackSheet(sessionID: sessionID) }
        .task {
            #if DEBUG
                if let words = PaiFixtureLaunch.requestedFeedback() {
                    drafts.setDraftText(key: FeedbackWords.draftKey(sessionId: sessionID), text: words)
                    isPresenting = true
                }
            #endif
        }
    }
}

/// What a person liked or did not like about a session or PAI: the session composer itself, writing
/// a report that goes to the feedback route instead of into the conversation.
struct FeedbackSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(DraftStore.self) private var drafts
    @Environment(OutboxStore.self) private var outbox
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss

    /// Empty for the report from Settings, which belongs to no session.
    let sessionID: String

    private var isProblem: Bool { sessionID.isEmpty }
    private var isGuest: Bool { environment.connection?.me.isGuest == true }
    private var explanation: String {
        isProblem ? FeedbackWords.whereGuestProblem : FeedbackWords.explanation(isGuest: isGuest)
    }
    private var isWaiting: Bool {
        isProblem && outbox.feedbackEntries(for: sessionID).contains { $0.state == .queued && $0.attempts > 0 }
    }
    private var failed: OutboxEntry? {
        outbox.feedbackEntries(for: sessionID).first { $0.state == .failed }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if let failed { failureBanner(failed) }
            if isWaiting {
                Text(FeedbackWords.waiting)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textSecondary)
                    .padding(.horizontal, 16)
            }
            Spacer(minLength: 0)
            if isProblem { GuestSpaceChooser(title: "Filed in").frame(maxWidth: .infinity).padding(.bottom, 4) }
            ComposerBar(
                sessionID: FeedbackWords.draftKey(sessionId: sessionID), feedbackSessionID: sessionID,
                onSent: {
                    toasts.show(FeedbackWords.toast)
                    dismiss()
                })
        }
        .sheetHeights([.medium, .large])
        .fixtureFact("feedbackSheet", isGuest ? "guest" : "owner")
        .recordScreen(draftKey: FeedbackWords.draftKey(sessionId: sessionID))
        .accessibilityIdentifier("feedback-sheet")
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                Label(FeedbackWords.title, systemImage: Sign.reportProblem.symbol)
                    .font(PaiTypography.bodyEmphasized.font)
                Text(explanation)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
            }
            Spacer(minLength: 4)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close the report, the draft is kept")
        }
        .padding(16)
    }

    private func failureBanner(_ entry: OutboxEntry) -> some View {
        HStack {
            Text("Could not send a report: \(entry.lastError ?? "refused").")
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.errorText)
            Spacer(minLength: 4)
            Button("Put it back here") { outbox.putBackInComposer(id: entry.id, drafts: drafts) }
                .font(PaiTypography.captionEmphasized.font)
        }
        .padding(.horizontal, 16)
    }
}
