import PAIKit
import SwiftUI

/// What stands for a kind of session: the sign of a kind the vocabulary names, filled and in its
/// hue, else the server's emoji.
struct SessionTypeGlyph: View {
    let type: SessionType
    let size: CGFloat

    var body: some View {
        if let sign = type.kindSign {
            Image(systemName: sign.filled)
                .font(.system(size: size))
                .foregroundStyle(sign.color)
        } else {
            Text(type.icon)
                .font(.system(size: size))
        }
    }
}
