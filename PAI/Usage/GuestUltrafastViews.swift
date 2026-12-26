import PAIKit
import SwiftUI

/// The few words of a guest's month of ultra-fast that fit a header: never an amount of money.
struct CreditBadge: View {
    let display: GuestCreditDisplay

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: Sign.ultrafast.filled)
                .foregroundStyle(PaiPalette.surface500)
            Text(display.label())
                .foregroundStyle(display.tone.color)
        }
        .monospacedDigit()
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(display.sentence())
        .accessibilityIdentifier("credit-badge")
    }
}

/// Which of a guest's spaces a new chat or a report is kept in, shown only where there is a
/// choice, with who reads it.
struct GuestSpaceChooser: View {
    let title: String
    @Environment(AppEnvironment.self) private var environment

    private var spaces: [GuestSpace] { environment.offer.spaces }
    private var selected: GuestSpace? { environment.offer.space }

    var body: some View {
        VStack(spacing: 6) {
            if spaces.count > 1 {
                HStack(spacing: 8) {
                    Text(title)
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.textMuted)
                    ForEach(spaces) { space in
                        chip(space)
                    }
                }
            }
            if spaces.count > 1 || selected?.shared == true, let note = GuestSpace.readersNote(selected) {
                Text(note)
                    .font(PaiTypography.caption.font)
                    .foregroundStyle(PaiPalette.Semantic.textMuted)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("space-readers")
            }
        }
    }

    private func chip(_ space: GuestSpace) -> some View {
        let isSelected: Bool = selected?.slug == space.slug
        let background: Color = isSelected ? PaiPalette.Semantic.accentBackground : PaiPalette.Semantic.raisedSurface
        let foreground: Color = isSelected ? PaiPalette.Semantic.accentText : PaiPalette.Semantic.textPrimary
        return Button {
            environment.offer.choose(space: space.slug)
        } label: {
            Text(space.name)
                .font(PaiTypography.captionEmphasized.font)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(background, in: Capsule())
                .foregroundStyle(foreground)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier("space-\(space.slug)")
    }
}
