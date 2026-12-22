import PAIKit
import SwiftUI

/// What a Hermes session's model calls have cost so far, beside the context count. The web shows
/// the sentence behind the label on hover; here a tap opens it.
struct SpendCounter: View {
    let spend: HermesSpend
    @State private var isShowingDetail = false

    private var described: (label: String, detail: String) { SpendDisplay.describe(spend) }

    var body: some View {
        Button {
            isShowingDetail = true
        } label: {
            Text(described.label)
                .monospacedDigit()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Model spend: \(described.detail)")
        .accessibilityIdentifier("session-spend")
        .popover(isPresented: $isShowingDetail) {
            Text(described.detail)
                .font(PaiTypography.caption.font)
                .fixedSize(horizontal: false, vertical: true)
                .padding(14)
                .frame(maxWidth: 320, alignment: .leading)
                .presentationCompactAdaptation(.popover)
        }
    }
}
