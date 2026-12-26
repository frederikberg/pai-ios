import PAIKit
import SwiftUI

/// The state mark every session row and the chat header draw: a still dot in the state's hue, and
/// for a working session a still open ring in its place. Nothing here animates.
struct SessionDotView: View {
    let state: SessionDotState
    var size: CGFloat = 8

    var body: some View {
        Circle()
            .fill(state.sign.color)
            .frame(width: size, height: size)
    }
}

/// A working session shows the ring in the dot's own slot rather than beside it, sized to match, so
/// a working row is never taller than an idle one (the constraint on this list, ported from the
/// web's identical 8px rule).
struct SessionStateIndicator: View {
    let dotState: SessionDotState
    let isWorking: Bool
    var size: CGFloat = 8

    var body: some View {
        if isWorking {
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(Sign.working.color, style: StrokeStyle(lineWidth: size / 4, lineCap: .round))
                .padding(size / 8)
                .frame(width: size, height: size)
                .accessibilityElement()
                .accessibilityLabel("Working")
        } else {
            SessionDotView(state: dotState, size: size)
        }
    }
}
