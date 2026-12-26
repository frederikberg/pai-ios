import PAIKit
import SwiftUI

/// What the new-session screen says above the message box while an ultra-fast chat is about to
/// start: the kind, what it can and cannot do, and for a guest how much of the month is used.
struct UltrafastStrip: View {
    let credit: GuestCreditDisplay?
    let onUsage: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: Sign.ultrafast.symbol)
                .foregroundStyle(Sign.ultrafast.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Ultra-fast chat")
                    .font(PaiTypography.bodyEmphasized.font)
                    .foregroundStyle(Sign.ultrafast.color)
                Text("Quick answers with web search. No files, no tools.")
                    .font(PaiTypography.body.font)
                    .foregroundStyle(PaiPalette.Semantic.textPrimary)
                if let credit {
                    monthLine(credit)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Sign.ultrafast.color.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
        // Stands above the keyboard: unbounded text would push the message box off the screen.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ultrafast-strip")
        .fixtureFact("kindStrip", "shown")
    }

    private func monthLine(_ credit: GuestCreditDisplay) -> some View {
        let color: Color = credit.tone == .green ? PaiPalette.Semantic.textMuted : credit.tone.wordColor
        return Button(action: onUsage) {
            Text(credit.label)
                .font(PaiTypography.caption.font)
                .monospacedDigit()
                .foregroundStyle(color)
                .multilineTextAlignment(.leading)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("credit-badge")
        .fixtureFact("creditBadge", credit.label)
    }
}
