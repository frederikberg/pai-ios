import PAIKit
import SwiftUI
import UIKit

extension TodoColor.Pair {
    /// The pair as one colour that follows the light or dark appearance.
    var color: Color {
        let light = UIColor(todoHex: self.light)
        let dark = UIColor(todoHex: self.dark)
        return Color(UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
}

extension TodoColor {
    var swatch: Color { hue.swatch.color }
    var ink: Color { hue.ink.color }
    var chip: Color { hue.chip.color }
    var chipText: Color { hue.chipText.color }
}

extension UIColor {
    /// `#rrggbb` or `#rrggbbaa`; anything else is clear.
    convenience init(todoHex hex: String) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        let value = UInt64(digits, radix: 16) ?? 0
        let hasAlpha = digits.count == 8
        let red = CGFloat((value >> (hasAlpha ? 24 : 16)) & 0xff) / 255
        let green = CGFloat((value >> (hasAlpha ? 16 : 8)) & 0xff) / 255
        let blue = CGFloat((value >> (hasAlpha ? 8 : 0)) & 0xff) / 255
        let alpha = hasAlpha ? CGFloat(value & 0xff) / 255 : 1
        self.init(red: red, green: green, blue: blue, alpha: digits.count == 6 || hasAlpha ? alpha : 0)
    }
}

/// A todo's tick circle: its horizon's ring while open, a filled circle with a check once done.
/// A dot in the ring's colour in its middle says the todo is on the person's desk.
struct TodoTickCircle: View {
    let mark: TodoHorizonMark
    let done: Bool
    var onDesk = false
    var size: CGFloat = 22

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if done {
                ZStack {
                    Circle().fill(PaiPalette.surface400)
                    Image(systemName: "checkmark")
                        .font(.system(size: size * 0.5, weight: .bold))
                        .foregroundStyle(.white)
                }
                .transition(.scale(scale: 0.6))
            } else {
                Circle().strokeBorder(mark.color.swatch, lineWidth: 2)
                if onDesk { Circle().fill(mark.color.swatch).frame(width: size * 0.38, height: size * 0.38) }
            }
        }
        .frame(width: size, height: size)
        // A tick springs the check in once; nothing here repeats.
        .animation(reduceMotion ? nil : .spring(duration: 0.25, bounce: 0.45), value: done)
        .accessibilityHidden(true)
    }
}

/// A tag as a chip in its colour. A nested tag shows its last part, where a long press tells the
/// whole path; a picker, where tags are told apart, shows the whole name.
struct TodoTagChip: View {
    let name: String
    let color: TodoColor
    var whole = false

    private var leaf: String { whole ? name : TodoIdentity.tagLeaf(name) }

    var body: some View {
        Text(leaf)
            .font(.caption)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(color.chipText)
            .background(RoundedRectangle(cornerRadius: 5).fill(color.chip))
            .accessibilityLabel(name)
            .contextMenu {
                if leaf != name { Text(name) }
            }
    }
}

/// A view's, list's or tag's symbol in its colour.
struct TodoIdentityIcon: View {
    let identity: TodoIdentity
    var size: CGFloat = 18

    var body: some View {
        Image(systemName: identity.icon.systemImage)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(identity.color.ink)
            .frame(width: size + 8)
    }
}
