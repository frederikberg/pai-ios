import PAIKit
import SwiftUI

/// What was done between two messages, with whose work it is above it: the pane beside the conversation, and
/// the inside of the sheet over it.
struct WorkStepsPanel: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize: DynamicTypeSize
    let sessionID: String
    let state: WorkStepsState
    let steps: WorkStepsState.Steps
    let store: TranscriptStore
    let apiClient: PaiApiClient
    let searchState: TranscriptSearchState
    /// Goes to the answer this work led to; `nil` where the steps would cover it.
    var onShowAnswer: ((Int) -> Void)?
    /// What a sheet is pulled by its head with; `nil` in a pane, which stays as it is.
    var pulling: AnyGesture<Void>?
    var onPulledDown: () -> Void = {}
    @AccessibilityFocusState private var isHeadFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if let pulling { head.gesture(pulling) } else { head }
            Divider()
            list
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("work-steps")
        .accessibilityAction(.escape) { state.close() }
        // VoiceOver comes along with a press on a line; a search leaves it on the button for the next hit.
        .task(id: steps.visit) { if state.target == nil { isHeadFocused = true } }
    }

    // MARK: - The head

    private var head: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    words
                    buttons.frame(maxWidth: .infinity, alignment: .trailing)
                }
            } else {
                HStack(spacing: 4) {
                    words
                    buttons
                }
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        // The whole head is what a sheet is pulled by.
        .contentShape(Rectangle())
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 1) {
            title.font(PaiTypography.bodyEmphasized.font).foregroundStyle(PaiPalette.Semantic.textPrimary)
            facts.font(PaiTypography.caption.font).foregroundStyle(PaiPalette.Semantic.textMuted)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityFocused($isHeadFocused)
        .accessibilityIdentifier("work-steps-title")
    }

    @ViewBuilder
    private var title: some View {
        if steps.live == nil, let answer = steps.answer, let time = Self.time(of: answer) {
            let names = ViewThatFits(in: .horizontal) {
                Text("What PAI did before the \(time) answer")
                Text("Before the \(time) answer")
            }
            if let onShowAnswer {
                Button {
                    onShowAnswer(answer.id)
                } label: {
                    names
                }
                .buttonStyle(.plain)
                .accessibilityHint("Goes to this answer in the conversation")
            } else {
                names
            }
        } else {
            Text("What PAI did")
        }
    }

    private static func time(of answer: Message) -> String? {
        answer.timestamp.flatMap(IsoTimestamp.date(from:)).map {
            TranscriptListController.timeOnlyFormatter.string(from: $0)
        }
    }

    private var facts: Text {
        var parts: [Text] = []
        switch steps.live {
        case .running: parts.append(Text("Working").foregroundStyle(PaiPalette.Hue.green))
        case .waiting: parts.append(Text("Waiting for you").foregroundStyle(PaiPalette.Hue.amber))
        case .finished, nil: break
        }
        if steps.content.lineIds.isEmpty {
            // Work no line counts: a check that passed, a length with no work of its own.
            parts.append(Text("Not shown in the conversation"))
        } else if steps.isOpenEnded {
            parts.append(Text(WorkSummary.notAllLoaded))
        } else if steps.summary.steps > 0 {
            parts.append(Text(steps.summary.stepsText))
        }
        let line = WorkLineState(turn: .finished, isOpenEnded: steps.isOpenEnded)
        if let failed = line.failedText(steps.summary) {
            parts.append(Text(failed).foregroundStyle(PaiPalette.Semantic.errorText))
        }
        let separated: [Text] = parts.enumerated().flatMap { (index: Int, part: Text) -> [Text] in
            index > 0 ? [Text(verbatim: " · "), part] : [part]
        }
        return TranscriptTextHighlighting.joined(separated).monospacedDigit()
    }

    private var buttons: some View {
        HStack(spacing: 0) {
            button("chevron.left", "Earlier steps", id: "work-steps-earlier", isOn: steps.previousLine != nil) {
                if let line = steps.previousLine { state.open(line) }
            }
            button("chevron.right", "Later steps", id: "work-steps-later", isOn: steps.nextLine != nil) {
                if let line = steps.nextLine { state.open(line) }
            }
            button("arrow.up.and.down.text.horizontal", "Show in place", id: "work-steps-in-place") {
                state.showInPlace()
            }
            .accessibilityHint("Shows everything in the conversation, at this spot")
            button("xmark", "Close the steps", id: "work-steps-close") { state.close() }
        }
    }

    private func button(
        _ symbol: String, _ label: String, id: String, isOn: Bool = true, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(PaiPalette.Semantic.textMuted)
                .opacity(isOn ? 1 : 0.3)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isOn)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    // MARK: - The steps

    private var list: some View {
        WorkStepsList(
            sessionID: sessionID, state: state, steps: steps, target: state.target, endAsked: state.endAsked,
            store: store, apiClient: apiClient, searchState: searchState, onPulledDown: onPulledDown
        )
        .overlay(alignment: .bottomTrailing) {
            if steps.latestLine != nil || (steps.isOnward && !state.isFollowing) { latestButton }
        }
    }

    /// At the accessibility sizes the word would cover a third of the steps: the arrow alone, as on the
    /// conversation's own way to its end.
    @ViewBuilder
    private var latestFace: some View {
        if dynamicTypeSize.isAccessibilitySize {
            Image(systemName: "arrow.down")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 36, height: 36)
        } else {
            Label("Latest", systemImage: "arrow.down")
                .font(PaiTypography.captionEmphasized.font)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
    }

    private var latestButton: some View {
        Button {
            state.followLatest()
        } label: {
            latestFace
                .foregroundStyle(.white)
                .background(PaiPalette.primary500, in: Capsule())
                .shadow(radius: 3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Latest")
        .padding(.trailing, 16)
        .padding(.bottom, 8)
        .accessibilityHint("Goes to the newest step and follows along")
        .accessibilityIdentifier("work-steps-latest")
    }
}

/// The steps over the lower part of the conversation, where there is no room for them beside it.
///
/// Part of the screen rather than a presented sheet: the composer and the find bar under the conversation
/// stay in sight and in use, stepping through hits can open and close it with every step, and the list
/// behind it keeps its size.
struct WorkStepsSheet: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion: Bool
    let panel: WorkStepsPanel
    @Binding var isTall: Bool
    @Binding var covered: Covered
    /// How tall the decision card right above the conversation is.
    let cardHeight: CGFloat
    let onClose: () -> Void

    @GestureState(resetTransaction: Transaction(animation: .snappy(duration: 0.25))) private var pull: CGFloat = 0

    /// What there is nothing left to see of.
    enum Covered { case nothing, conversation, conversationAndCard }

    /// Less room than this, the keyboard being up, the phone turned or the text very large, is taken
    /// whole, and the decision card's with it: what is left would hold a step or two.
    private static let leastRoom: CGFloat = 420
    private static let leastHeight: CGFloat = 300

    var body: some View {
        GeometryReader { (geometry: GeometryProxy) in
            let room: CGFloat = geometry.size.height
            let most: CGFloat = isWhole(room) ? room + cardHeight : room
            let height: CGFloat = min(most, max(0, resting(in: room) - pull))
            sheet(in: room)
                .frame(height: height)
                .frame(height: room, alignment: .bottom)
                .onChange(of: covering(room), initial: true) { (_: Covered, now: Covered) in covered = now }
        }
        .readableColumn()
        .onDisappear { covered = .nothing }
    }

    private func covering(_ room: CGFloat) -> Covered {
        if isWhole(room) { return .conversationAndCard }
        return isTall ? .conversation : .nothing
    }

    private func isWhole(_ room: CGFloat) -> Bool { room < Self.leastRoom }

    private func low(in room: CGFloat) -> CGFloat {
        isWhole(room) ? room + cardHeight : max(Self.leastHeight, room * 0.55)
    }

    private func resting(in room: CGFloat) -> CGFloat { isTall && !isWhole(room) ? room : low(in: room) }

    private func sheet(in room: CGFloat) -> some View {
        VStack(spacing: 0) {
            // Without room to be taller there is nothing to take hold of; the head still pulls it away.
            if !isWhole(room) { handle.highPriorityGesture(pulling(in: room)) }
            pulled(in: room)
        }
        .background(PaiPalette.Semantic.panelBackground, in: shape)
        .clipShape(shape)
        .overlay { shape.stroke(PaiPalette.Semantic.borderDefault, lineWidth: 1) }
        .shadow(color: .black.opacity(0.18), radius: 12, y: -2)
    }

    private func pulled(in room: CGFloat) -> WorkStepsPanel {
        var panel = panel
        panel.pulling = AnyGesture<Void>(pulling(in: room).map { (_: DragGesture.Value) -> Void in () })
        // Pulled at its start the list lowers the sheet, and closes it from its low place.
        panel.onPulledDown = {
            settle { if isTall, !isWhole(room) { isTall = false } else { onClose() } }
        }
        return panel
    }

    private var shape: UnevenRoundedRectangle { UnevenRoundedRectangle(topLeadingRadius: 16, topTrailingRadius: 16) }

    private var handle: some View {
        Button {
            settle { isTall.toggle() }
        } label: {
            Capsule()
                .fill(PaiPalette.Semantic.borderStrong)
                .frame(width: 36, height: 4)
                .frame(maxWidth: .infinity)
                .frame(height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isTall ? "Make the steps lower" : "Make the steps taller")
        .accessibilityIdentifier("work-steps-handle")
    }

    private func pulling(in room: CGFloat) -> some Gesture<DragGesture.Value> {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating($pull) { (value: DragGesture.Value, pull: inout CGFloat, _: inout Transaction) in
                pull = value.translation.height
            }
            .onEnded { (value: DragGesture.Value) in release(value, in: room) }
    }

    private func release(_ value: DragGesture.Value, in room: CGFloat) {
        let height: CGFloat = resting(in: room) - value.predictedEndTranslation.height
        let low: CGFloat = low(in: room)
        settle {
            if height < low * 0.6 {
                onClose()
            } else if !isWhole(room) {
                isTall = height > (low + room) / 2
            }
        }
    }

    private func settle(_ change: () -> Void) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25), change)
    }
}

/// Draws `content` from what the steps hold, so that work going on draws them again and not the session's
/// whole screen.
struct WorkStepsHost<Content: View>: View {
    let state: WorkStepsState
    @ViewBuilder let content: (WorkStepsState.Steps?) -> Content

    var body: some View { content(state.steps) }
}

/// The room beside the conversation while no steps are open.
struct NoStepsOpen: View {
    var body: some View {
        Text("Press a line to see its steps here")
            .font(PaiTypography.body.font)
            .foregroundStyle(PaiPalette.Semantic.textMuted)
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("work-steps-none")
    }
}
