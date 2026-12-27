import PAIKit
import SwiftUI

/// How the start screen's bar opens a new session: to type, or already dictating.
enum StartAsk: String, Identifiable {
    case type, speak

    var id: String { rawValue }
}

/// The top of the start screen: the greeting and the day, then the way into a new session.
struct StartHeader: View {
    let ask: (StartAsk) -> Void

    @Environment(AppEnvironment.self) private var environment

    private var displayName: String? { environment.connection?.me.me?.displayName }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // The greeting and the day turn by themselves while the screen stays open.
            TimelineView(.everyMinute) { (timeline: TimelineViewDefaultContext) in
                greeting(at: timeline.date)
            }
            AskBar(ask: ask)
        }
    }

    private func greeting(at date: Date) -> some View {
        let hour: Int = Calendar.current.component(.hour, from: date)
        let words: String = StartGreeting.words(hour: hour, displayName: displayName)
        let day: String = date.formatted(.dateTime.weekday(.wide).month(.wide).day())
        return VStack(alignment: .leading, spacing: 4) {
            Text(words)
                .font(.largeTitle.bold())
                // Past this a word of the greeting is wider than a phone.
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .foregroundStyle(PaiPalette.Semantic.textStrong)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("start-greeting")
            Text(day)
                .font(.subheadline)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 4)
    }
}

/// A field to look at and a button to press: a tap opens the new-session screen with the keyboard
/// up, the microphone opens it listening.
private struct AskBar: View {
    let ask: (StartAsk) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize: DynamicTypeSize

    private static let shape = RoundedRectangle(cornerRadius: 28)

    var body: some View {
        Button {
            ask(.type)
        } label: {
            label
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityHint("Opens a new session")
        .accessibilityIdentifier("start-ask")
        .overlay(alignment: .trailing) { microphone }
    }

    private var label: some View {
        HStack(spacing: 12) {
            // At the largest text sizes the words need its room.
            if !typeSize.isAccessibilitySize {
                Image(systemName: "sparkles")
                    .font(.title3)
                    .foregroundStyle(SignHue.violet.color)
                    .accessibilityHidden(true)
            }
            Text("Ask PAI anything")
                .font(.body)
                .foregroundStyle(PaiPalette.Semantic.textMuted)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.leading, 18)
        .padding(.trailing, 62)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 56)
        .background(PaiPalette.Semantic.raisedSurface, in: Self.shape)
        .overlay(Self.shape.stroke(PaiPalette.Semantic.borderDefault, lineWidth: 1))
        .contentShape(Self.shape)
    }

    private var microphone: some View {
        Button {
            ask(.speak)
        } label: {
            Image(systemName: Sign.dictate.filled)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(PaiPalette.primary500, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
        .padding(.trailing, 6)
        .accessibilityLabel("Ask by voice")
        .accessibilityIdentifier("start-ask-voice")
    }
}
