import PAIKit
import SwiftUI

// The small parts every decision and open-item surface draws: the answer button, the colours of
// an item's states, the chip.

/// One answer of a decision as a button. `muted` is the quieter look of an action that sends
/// nothing (Dismiss).
struct DecisionOptionButton: View {
    let label: String
    let selected: Bool
    var dashed = false
    var muted = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(PaiTypography.captionEmphasized.font)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .foregroundStyle(foreground)
                .background(selected ? DecisionTone.inMessage : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(border, style: StrokeStyle(lineWidth: 1, dash: dashed ? [4] : [])))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var foreground: Color {
        if selected { return .white }
        return muted ? PaiPalette.Semantic.textSecondary : PaiPalette.Semantic.textPrimary
    }

    private var border: Color {
        if selected { return DecisionTone.inMessage }
        return muted ? PaiPalette.Semantic.borderDefault : PaiPalette.Semantic.borderStrong
    }
}

/// The colours of a decision's three states, the same on every surface: amber while its answer
/// sits in the unsent message, green once answered.
enum DecisionTone {
    static let inMessage = PaiPalette.amber500
    static let answered = PaiPalette.green500
}

/// Where a decision's answer is, as a small chip.
struct DecisionStateChip: View {
    let text: String
    let tone: BannerTone?
    let fill: Color?

    init(text: String, tone: BannerTone) {
        self.text = text
        self.tone = tone
        self.fill = nil
    }

    /// A chip filled with `fill`, white text on it.
    init(text: String, fill: Color) {
        self.text = text
        self.tone = nil
        self.fill = fill
    }

    var body: some View {
        Text(text)
            .font(PaiTypography.caption.font)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(fill != nil ? Color.white : (tone?.titleColor ?? PaiPalette.Semantic.textPrimary))
            .background(fill ?? tone?.background ?? Color.clear, in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(fill ?? tone?.border ?? Color.clear))
    }
}
