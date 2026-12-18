import PAIKit
import SwiftUI

/// The welcome guide: a few cards, one idea each, swiped or stepped through with Next. Skip and the
/// last card's button both dismiss it for good on this phone (``HelpStore/dismissGuide(identity:)``);
/// Settings → Help opens it again.
struct WelcomeGuideView: View {
    let steps: [HelpGuideStep]
    let onDone: () -> Void

    @State private var index = 0

    private var isLast: Bool { index >= steps.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            TabView(selection: $index) {
                ForEach(Array(steps.enumerated()), id: \.element.id) { position, step in
                    GuideCard(step: step)
                        .tag(position)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            buttons
        }
        .background(PaiPalette.Semantic.panelBackground)
        .presentationDetents([.large])
        .interactiveDismissDisabled()
        .accessibilityIdentifier("welcome-guide")
    }

    private var topBar: some View {
        HStack {
            ProgressDots(count: steps.count, current: index)
            Spacer()
            Button("Skip", action: onDone)
                .font(PaiTypography.body.font)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
                .accessibilityIdentifier("welcome-guide-skip")
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            if index > 0 {
                Button("Back") { withAnimation { index -= 1 } }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
            }
            Button {
                if isLast { onDone() } else { withAnimation { index += 1 } }
            } label: {
                Text(isLast ? "Got it" : "Next")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityIdentifier("welcome-guide-next")
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 24)
    }
}

/// Which card is showing, as a row of dots with the current one wide.
private struct ProgressDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { position in
                Capsule()
                    .fill(position == current ? Color.accentColor : PaiPalette.surface300)
                    .frame(width: position == current ? 20 : 6, height: 6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Card \(current + 1) of \(count)")
    }
}

/// One card: a big glyph, the title, a sentence or two, and for a card with entries a small legend.
private struct GuideCard: View {
    let step: HelpGuideStep

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if step.symbol != nil {
                    HelpSymbolView(name: step.symbol, size: 30)
                        .frame(width: 64, height: 64)
                        .background(PaiPalette.Semantic.raisedSurface, in: RoundedRectangle(cornerRadius: 16))
                        .padding(.bottom, 4)
                }
                Text(step.title)
                    .font(PaiTypography.screenTitle.font)
                    .foregroundStyle(PaiPalette.Semantic.textStrong)
                Text(step.text)
                    .font(.body)
                    .foregroundStyle(PaiPalette.Semantic.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(step.entries) { entry in
                    HelpEntryRow(entry: entry)
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 28)
        }
    }
}
