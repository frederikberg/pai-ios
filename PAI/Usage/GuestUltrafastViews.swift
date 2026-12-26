import PAIKit
import SwiftUI

/// The month's sentence in the place of an ultra-fast chat's kind mark, once the month has to be
/// spoken of: the same capsule in the colour of its level.
struct CreditBadge: View {
    let display: GuestCreditDisplay

    var body: some View {
        Label(display.label, systemImage: Sign.ultrafast.symbol)
            .labelStyle(.titleAndIcon)
            .font(PaiTypography.captionEmphasized.font)
            .monospacedDigit()
            .foregroundStyle(display.tone.wordColor)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(display.tone.wordColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(display.label)
            .accessibilityIdentifier("credit-badge")
    }
}

extension UsagePaceTone {
    /// The tone as words: the system's yellow and orange cannot be read as text on a light ground.
    var wordColor: Color {
        switch self {
        case .green: return PaiPalette.Hue.green
        case .yellow, .orange: return PaiPalette.Semantic.warningText
        case .red: return PaiPalette.Semantic.errorText
        case .neutral: return PaiPalette.Semantic.textMuted
        }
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
