import PAIKit
import SwiftUI

/// The glyph beside a help entry or on a guide card: the symbol this app draws for that thing on its
/// own screens. A name this build does not know draws nothing, so the server can name a symbol
/// before every client has one.
struct HelpSymbolView: View {
    let name: String?
    var size: CGFloat = 17

    var body: some View {
        if let name {
            if let state = Self.dotState(name) {
                StateMark(state: state)
            } else if let sign = Sign(rawValue: name) {
                image(sign.symbol, sign.color)
            } else if let entry = Self.app(name) {
                image(entry.systemImage, entry.hue.color)
            }
        }
    }

    private func image(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: size))
            .foregroundStyle(color)
    }

    private static let statePrefix = "state:"
    private static let appPrefix = "app:"

    /// An app the vocabulary does not name, by its id in the Apps list.
    private static func app(_ name: String) -> AppEntry? {
        guard name.hasPrefix(appPrefix) else { return nil }
        let id = String(name.dropFirst(appPrefix.count))
        return AppRegistry.all.first { $0.id == id }
    }

    private static func dotState(_ name: String) -> SessionDotState? {
        guard name.hasPrefix(statePrefix) else { return nil }
        switch name.dropFirst(statePrefix.count) {
        case "starting": return .starting
        case "working": return .working
        case "done": return .done
        case "blocked": return .blocked
        case "error": return .error
        case "closed": return .closed
        default: return nil
        }
    }
}

/// The session list's mark for a state, drawn as a row draws it: the dot (a ring while working)
/// and, for a session waiting on the person or needing attention, the sign the row adds.
private struct StateMark: View {
    let state: SessionDotState

    var body: some View {
        HStack(spacing: 4) {
            SessionStateIndicator(dotState: state, isWorking: state == .working, size: 10)
            if state == .blocked || state == .error {
                Image(systemName: state.sign.symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(state.sign.color)
            }
        }
        .accessibilityHidden(true)
    }
}

/// One entry: its glyph in a fixed column, its name, and what it is.
struct HelpEntryRow: View {
    let entry: HelpEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            HelpSymbolView(name: entry.symbol)
                .frame(width: 34, alignment: .center)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(PaiTypography.bodyEmphasized.font)
                    .foregroundStyle(PaiPalette.Semantic.textPrimary)
                Text(entry.text)
                    .font(PaiTypography.body.font)
                    .foregroundStyle(PaiPalette.Semantic.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
