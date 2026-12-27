import PAIKit
import SwiftUI

/// The work between two messages as one line of the conversation (``Conversation``).
///
/// Always ``TranscriptRowLayout/workLineHeight(metrics:)`` tall, so nothing it says can move the list.
/// What does not fit its width is left out, the counts per kind first, then the time, then the number
/// of steps; what failed is the last to go.
struct WorkLineView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass: UserInterfaceSizeClass?
    @Environment(\.colorScheme) private var colorScheme: ColorScheme
    let summary: WorkSummary
    let state: WorkLineState
    let metrics: MessageLayoutMetrics
    /// Whether a link, a search or a change of view landed here.
    var isRinged = false
    /// Whether its steps are shown.
    var isOpen = false
    /// How many of its messages the search under way finds something in.
    var hits = 0
    /// Opens the steps; `nil` for a line that cannot be pressed.
    var onOpen: (() -> Void)?

    /// The step a running line names, which stands for a moment before the next replaces it.
    @State private var named: WorkSummary.Latest?
    @State private var namedAt: ContinuousClock.Instant?
    private static let namedFor: Duration = .milliseconds(1500)

    var body: some View {
        Button {
            onOpen?()
        } label: {
            line
        }
        .buttonStyle(.plain)
        .allowsHitTesting(onOpen != nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hits > 0 ? "\(state.spoken(summary)), \(hitsWords)" : state.spoken(summary))
        .accessibilityAddTraits(onOpen == nil ? [] : .isButton)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
        .accessibilityHint(onOpen == nil ? "" : isOpen ? "Closes its steps" : "Shows its steps")
        .accessibilityAction { onOpen?() }
        .accessibilityIdentifier("work-line")
        .task(id: summary.latest) { await nameLatest() }
    }

    private var line: some View {
        content
            .frame(height: metrics.proseLineHeight)
            .padding(.vertical, TranscriptRowMetrics.workLinePadding)
            .padding(.horizontal, TranscriptRowMetrics.workLinePadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(0.08), in: box)
            .overlay { box.strokeBorder(border, lineWidth: isRinged || isOpen ? 2 : 1) }
            .padding(.vertical, TranscriptRowMetrics.workLineOuterPadding)
            .padding(.leading, TranscriptRowMetrics.activityHorizontalInset)
            .padding(.trailing, TranscriptRowMetrics.activityTrailingInset)
            .contentShape(Rectangle())
    }

    private var box: RoundedRectangle { RoundedRectangle(cornerRadius: 10) }

    // MARK: - What the line says, longest first

    private var content: some View {
        ViewThatFits(in: .horizontal) {
            if state.turn == .running {
                row(running(detail: true), steps: true, time: true)
                row(running(detail: false), steps: true, time: true)
                row(EmptyView(), steps: true, time: true)
            } else {
                if sizeClass == .regular { row(kinds, steps: true, time: true) }
                row(EmptyView(), steps: true, time: true)
                row(EmptyView(), steps: true, time: false)
            }
            row(EmptyView(), steps: false, time: false)
            row(EmptyView(), steps: false, time: false, failed: false, isCut: true)
        }
        .font(PaiTypography.caption.font)
        .foregroundStyle(PaiPalette.Semantic.textMuted)
        .lineLimit(1)
    }

    /// Every piece is as wide as what it says: a stack offers a flexible one only its share of the room,
    /// which cuts it beside free space. What gives way is a running step's detail, and the headline of
    /// the last row (`isCut`).
    private func row(_ middle: some View, steps: Bool, time: Bool, failed: Bool = true, isCut: Bool = false)
        -> some View
    {
        HStack(spacing: 6) {
            sign
            Text(state.headline(summary))
                .font(PaiTypography.bodyEmphasized.font)
                .foregroundStyle(state.turn == .finished ? PaiPalette.Semantic.textPrimary : tint)
                .fixedSize(horizontal: !isCut, vertical: false)
            if steps, let words = stepsWords { Text(words).fixedSize() }
            middle.layoutPriority(1)
            Spacer(minLength: 0)
            if failed, let words = state.failedText(summary) {
                HStack(spacing: 3) {
                    Image(systemName: Sign.warning.outline)
                    Text(words)
                }
                .fixedSize()
                .foregroundStyle(PaiPalette.Semantic.errorText)
            }
            if !isCut, hits > 0 {
                Text(hitsWords)
                    .fixedSize()
                    .padding(.horizontal, 6)
                    .background(PaiPalette.yellow400.opacity(0.35), in: Capsule())
                    .foregroundStyle(PaiPalette.Semantic.textPrimary)
            }
            if time { timeText.fixedSize() }
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(PaiPalette.Semantic.textFaint)
        }
    }

    private var hitsWords: String { hits == 1 ? "1 hit" : "\(hits) hits" }

    private var stepsWords: String? {
        guard state.turn != .waiting else { return nil }
        if state.isOpenEnded { return state.turn == .running ? nil : WorkSummary.notAllLoaded }
        // A running line says them beside its clock.
        return state.turn == .running || summary.steps == 0 ? nil : summary.stepsText
    }

    @ViewBuilder
    private var timeText: some View {
        switch state.turn {
        case .waiting: EmptyView()
        case .finished: if let words = summary.answeredAfter { Text(words) }
        case .running:
            if !state.isOpenEnded {
                TimelineView(.periodic(from: .now, by: 1)) { (context: TimelineViewDefaultContext) in
                    Text("\(summary.stepsText) · \(summary.clock(at: context.date))").monospacedDigit()
                }
            }
        }
    }

    @ViewBuilder
    private var sign: some View {
        switch state.turn {
        case .running: Circle().fill(tint).frame(width: 8, height: 8)
        case .waiting: Image(systemName: Sign.warning.outline).foregroundStyle(tint)
        case .finished: Image(systemName: "sparkles").foregroundStyle(PaiPalette.Semantic.textFaint)
        }
    }

    private func running(detail: Bool) -> some View {
        HStack(spacing: 4) {
            if let step = named ?? summary.latest {
                Text(step.kind.doing).fixedSize()
                if detail, let words = step.detail {
                    Text("· \(words)")
                        .font(.system(size: 11, design: .monospaced))
                        .truncationMode(.tail)
                        // Cut to the room there is rather than asking for its whole length.
                        .frame(idealWidth: 60, maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    /// The steps by kind and the changed file, where the window is as wide as an iPad's.
    private var kinds: some View {
        HStack(spacing: 8) {
            if !state.isOpenEnded, state.turn == .finished {
                ForEach(WorkKind.allCases.filter { summary.counts[$0] != nil }, id: \.self) { (kind: WorkKind) in
                    HStack(spacing: 2) {
                        Image(systemName: TranscriptCardKindView.icon(of: kind))
                        Text("\(summary.counts[kind] ?? 0)")
                    }
                }
                if let changed = summary.changed {
                    Text(changed.file ?? "\(changed.files) files")
                    if changed.added > 0 { Text("+\(changed.added)").foregroundStyle(PaiPalette.Hue.green) }
                    if changed.removed > 0 {
                        Text("−\(changed.removed)").foregroundStyle(PaiPalette.Semantic.errorText)
                    }
                }
            }
        }
        .fixedSize()
    }

    // MARK: - Colour is state

    private var tint: Color {
        switch state.turn {
        case .running: PaiPalette.Hue.green
        case .waiting: PaiPalette.Hue.amber
        case .finished: .clear
        }
    }

    private var border: Color {
        // The ring a landed message wears.
        if isRinged { return colorScheme == .dark ? PaiPalette.yellow500 : PaiPalette.yellow400 }
        if isOpen { return PaiPalette.primary500 }
        return state.turn == .finished ? PaiPalette.Semantic.borderDefault : tint
    }

    /// Names the newest step once the one named has stood long enough to be read, so quick steps are
    /// skipped rather than flashing by. A newer step cancels the wait and starts its own.
    private func nameLatest() async {
        if let namedAt {
            try? await Task.sleep(until: namedAt + Self.namedFor, clock: .continuous)
            guard !Task.isCancelled else { return }
        }
        named = summary.latest
        namedAt = .now
    }
}
