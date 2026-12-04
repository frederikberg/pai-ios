import PAIKit
import SwiftUI

/// Decisions, each a single line — its number, what a yes sets in motion and where its answer
/// is — that opens to its context and the answers it offers. A tap on an answer writes the
/// decision's line into its session's draft (`D9: yes`) and sends nothing: the owner sends the
/// draft with whatever else he writes, and the server marks the decision answered when the message
/// carries its line. Shared by the pin above a transcript and Open items. Swift port of
/// `DecisionList.tsx`.
struct DecisionListView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var state = DecisionListState()
    @State private var dismissing: Decision?
    @FocusState private var focusedOwnWords: String?

    let decisions: [Decision]
    /// Past this height the list scrolls inside itself; `nil` lays it out at its natural height.
    var maxHeight: CGFloat?
    /// Offer "All as recommended" under the lines.
    var offersAllRecommended = true

    private var store: DecisionsStore? { environment.connection?.decisions }
    private var drafts: DraftStore? { environment.connection?.drafts }

    var body: some View {
        Group {
            if let maxHeight {
                ViewThatFits(in: .vertical) {
                    lines
                    ScrollView { lines }.frame(maxHeight: maxHeight)
                }
            } else {
                lines
            }
        }
        .confirmationDialog(
            "Dismiss D\(dismissing?.number ?? 0)?", isPresented: dismissBinding, titleVisibility: .visible,
            presenting: dismissing
        ) { decision in
            Button("Dismiss", role: .destructive) {
                guard let store else { return }
                Task { await state.withdraw(decision, store: store) }
            }
        } message: { _ in
            Text("Use this for a question you already answered in the conversation. The agent is not told anything.")
        }
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(decisions) { decision in
                line(decision)
                if decision.id != decisions.last?.id { Divider() }
            }
            footer
        }
        .accessibilityIdentifier("decision-list")
    }

    private var dismissBinding: Binding<Bool> {
        Binding(get: { dismissing != nil }, set: { if !$0 { dismissing = nil } })
    }

    private func answerState(_ decision: Decision) -> DecisionAnswerState {
        guard let store, let drafts else { return .of(decision, draftAnswer: nil) }
        return .of(decision, draftAnswer: store.answerInDraft(decision, drafts: drafts))
    }

    @ViewBuilder
    private func line(_ decision: Decision) -> some View {
        let isOpen = state.isExpanded(decision)
        let answer = answerState(decision)
        VStack(alignment: .leading, spacing: 8) {
            Button {
                state.toggleExpanded(decision)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("D\(decision.number)").font(PaiTypography.bodyEmphasized.font)
                    Text(decision.title)
                        .font(PaiTypography.body.font)
                        .lineLimit(isOpen ? nil : 2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if decision.blocks { DecisionStateChip(text: "blocks", tone: .red) }
                    DecisionStateChip(answer: answer).frame(maxWidth: 150)
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.caption)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("decision-line-\(decision.number)")
            if isOpen { details(decision, answer: answer) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func details(_ decision: Decision, answer: DecisionAnswerState) -> some View {
        let inMessage = Self.inMessage(answer)
        let otherChosen = isOtherChosen(decision)
        VStack(alignment: .leading, spacing: 10) {
            Text("Recommended: \(decision.recommendation)")
                .font(PaiTypography.caption.font)
                .foregroundStyle(PaiPalette.Semantic.accentText)
            if !decision.context.isEmpty {
                MarkdownContentView(blocks: MarkdownParser.parse(decision.context))
            }
            if decision.state == .open {
                NoteInlineFlowLayout {
                    ForEach(decision.options, id: \.self) { option in
                        DecisionOptionButton(
                            label: option + (decision.isRecommended(option) ? " (recommended)" : ""),
                            selected: inMessage == option
                        ) {
                            guard let store, let drafts else { return }
                            state.choose(option, for: decision, store: store, drafts: drafts)
                        }
                    }
                    DecisionOptionButton(label: "Other…", selected: otherChosen, dashed: true) {
                        guard let store, let drafts else { return }
                        state.toggleOther(decision, store: store, drafts: drafts)
                        if state.writing.contains(decision.id) { focusedOwnWords = decision.id }
                    }
                    DecisionOptionButton(label: "Dismiss", selected: false, muted: true) { dismissing = decision }
                        .accessibilityIdentifier("decision-dismiss-\(decision.number)")
                }
                if otherChosen { ownWordsField(decision) }
            }
        }
    }

    private static func inMessage(_ answer: DecisionAnswerState) -> String? {
        guard case .inMessage(let text) = answer else { return nil }
        return text
    }

    private func isOtherChosen(_ decision: Decision) -> Bool {
        guard let store, let drafts else { return false }
        return state.isOtherChosen(decision, store: store, drafts: drafts)
    }

    /// Other… is an answer like the options: what is typed is the line's answer as it stands.
    private func ownWordsField(_ decision: Decision) -> some View {
        TextField("Your answer to D\(decision.number)", text: ownWordsBinding(decision), axis: .vertical)
            .lineLimit(1...4)
            .textFieldStyle(.roundedBorder)
            .focused($focusedOwnWords, equals: decision.id)
            .accessibilityIdentifier("decision-own-words")
    }

    private func ownWordsBinding(_ decision: Decision) -> Binding<String> {
        Binding(
            get: {
                guard let store, let drafts else { return "" }
                return DecisionListState.ownWords(decision, store: store, drafts: drafts) ?? ""
            },
            set: { text in
                guard let store, let drafts else { return }
                store.write(text, for: decision, drafts: drafts)
            })
    }

    @ViewBuilder
    private var footer: some View {
        let unanswered = decisions.filter { decision in
            guard decision.state == .open else { return false }
            if case .open = answerState(decision) { return true }
            return false
        }
        if (offersAllRecommended && unanswered.count > 1) || state.errorMessage != nil {
            VStack(alignment: .leading, spacing: 8) {
                if offersAllRecommended && unanswered.count > 1 {
                    Button("All as recommended") {
                        guard let store, let drafts else { return }
                        store.writeAllRecommended(unanswered, drafts: drafts)
                    }
                    .font(PaiTypography.captionEmphasized.font)
                    .accessibilityIdentifier("decision-all-recommended")
                }
                if let message = state.errorMessage {
                    Text(message)
                        .font(PaiTypography.caption.font)
                        .foregroundStyle(PaiPalette.Semantic.errorText)
                        .accessibilityIdentifier("decision-error")
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
    }
}

/// One answer of a decision as a button. `muted` is the quieter look of an action that sends
/// nothing (Dismiss).
struct DecisionOptionButton: View {
    let label: String
    let selected: Bool
    var dashed = false
    var muted = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(PaiTypography.captionEmphasized.font)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .foregroundStyle(foreground)
                .background(selected ? DecisionTone.inMessage : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(border, style: StrokeStyle(lineWidth: 1, dash: dashed ? [4] : [])))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var foreground: Color {
        if selected { return .white }
        return muted ? PaiPalette.Semantic.textSecondary : PaiPalette.Semantic.textPrimary
    }

    private var border: Color {
        if selected { return DecisionTone.inMessage }
        return muted ? PaiPalette.Semantic.borderDefault : PaiPalette.Semantic.borderStrong
    }
}

/// The colours of a decision's three states, the same on every surface: amber while its answer
/// sits in the unsent message, green once answered.
enum DecisionTone {
    static let inMessage = PaiPalette.amber500
    static let answered = PaiPalette.green500
}

/// Where a decision's answer is, as a small chip.
struct DecisionStateChip: View {
    let text: String
    let tone: BannerTone?
    let fill: Color?

    init(text: String, tone: BannerTone) {
        self.text = text
        self.tone = tone
        self.fill = nil
    }

    init(answer: DecisionAnswerState) {
        text = answer.label
        switch answer {
        case .open:
            tone = .accent
            fill = nil
        case .inMessage:
            tone = nil
            fill = DecisionTone.inMessage
        case .answered:
            tone = nil
            fill = DecisionTone.answered
        case .withdrawn, .moved:
            tone = .accent
            fill = nil
        }
    }

    var body: some View {
        Text(text)
            .font(PaiTypography.caption.font)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(fill != nil ? Color.white : (tone?.titleColor ?? PaiPalette.Semantic.textPrimary))
            .background(fill ?? tone?.background ?? Color.clear, in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(fill ?? tone?.border ?? Color.clear))
    }
}
