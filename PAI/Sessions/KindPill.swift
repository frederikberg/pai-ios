import PAIKit
import SwiftUI

/// The mark of a session of a special kind, on its row in the list and at the top of its chat: the
/// kind's sign and name in the kind's hue. The word carries it, the colour only supports it.
struct KindPill: View {
    let sign: Sign

    var body: some View {
        Label(sign.name, systemImage: sign.symbol)
            .labelStyle(.titleAndIcon)
            .font(PaiTypography.captionEmphasized.font)
            .foregroundStyle(sign.color)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(sign.color.opacity(0.12), in: Capsule())
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(sign.name)
            .accessibilityIdentifier("kind-pill")
    }
}
