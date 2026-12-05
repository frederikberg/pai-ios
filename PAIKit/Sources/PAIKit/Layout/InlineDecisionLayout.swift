import Foundation

/// Where a reply's prose card draws one decision: after `position` of its markdown blocks.
public struct DecisionSlot: Hashable, Sendable {
    /// How many of the card's blocks come before it.
    public let position: Int
    /// The decision's number, or ``DecisionMarkers/blockKey(position:)`` for a decision block.
    public let number: Int

    public init(position: Int, number: Int) {
        self.position = position
        self.number = number
    }
}

/// What one decision place in a reply draws, resolved from the session's decisions.
public enum InlineDecisionDisplay: Hashable, Sendable {
    /// The marker line as the text it is: a guest's transcript, or a number the session never had.
    case marker(number: Int)
    /// The session's decisions are not read yet. Draws nothing and takes no room, so a marker
    /// never flashes up as text before its card replaces it.
    case loading
    /// The card the pin opens to: title, recommendation, context and the answers.
    case open(InlineOpenDecision)
    /// One line: the title and what became of it (``InlineDecisionLayout/resolvedOutcome(_:)``),
    /// green when it was answered. A tap opens it as ``reopened(_:)``.
    case resolved(number: Int, title: String, outcome: String, answered: Bool)
    /// A resolved decision the reader tapped open: the same line, then its recommendation,
    /// context and options, the answered one marked. Read-only; a tap on the line closes it.
    case reopened(Decision)
    /// A decision block no card is known for yet (or none was made): its title and body as written,
    /// in a frame with no answers, so the card replaces it without the reply moving.
    case blockText(title: String, body: String)
}

/// An open decision as its card shows it right now.
public struct InlineOpenDecision: Hashable, Sendable {
    public let decision: Decision
    /// The answer a line of the session's draft gives it: "in your message".
    public let inMessage: String?
    /// A Dismiss from this card is in flight.
    public let isSending: Bool
    /// What this card's last Dismiss attempt was refused with.
    public let errorMessage: String?

    public init(decision: Decision, inMessage: String?, isSending: Bool = false, errorMessage: String? = nil) {
        self.decision = decision
        self.inMessage = inMessage
        self.isSending = isSending
        self.errorMessage = errorMessage
    }
}

/// Everything a transcript pass knows about the session's decisions, resolving each place a reply
/// embeds one.
public struct InlineDecisionContext: Sendable {
    /// Whether this account sees decisions at all (the owner); a guest sees the marker text.
    public let mayDecide: Bool
    /// The session's decisions in every state, `nil` until first read.
    public let listed: [Decision]?
    /// The answers the session's draft carries, by decision number (``AnswerLines``).
    public let draftAnswers: [Int: String]
    /// Per decision number: a Send or Dismiss from its card in flight, and its last refusal.
    public let cardStates: [Int: CardState]
    /// The resolved decisions the reader opened again, by number.
    public let reopened: Set<Int>

    public struct CardState: Hashable, Sendable {
        public let isSending: Bool
        public let errorMessage: String?

        public init(isSending: Bool, errorMessage: String?) {
            self.isSending = isSending
            self.errorMessage = errorMessage
        }
    }

    public init(
        mayDecide: Bool, listed: [Decision]?, draftAnswers: [Int: String] = [:],
        cardStates: [Int: CardState] = [:], reopened: Set<Int> = []
    ) {
        self.mayDecide = mayDecide
        self.listed = listed
        self.draftAnswers = draftAnswers
        self.cardStates = cardStates
        self.reopened = reopened
    }

    /// What a decision block draws: the card the server made from it, found by the reply and the
    /// block's place in it, else its own text. The same for a guest.
    public func display(ofBlock text: String, position: Int, inMessage messageId: Int) -> InlineDecisionDisplay {
        guard mayDecide,
            let made = listed?.first(where: { $0.messageId == messageId && $0.messagePosition == position })
        else {
            let read = DecisionMarkers.readBlock(text)
            return .blockText(title: read.title, body: read.body)
        }
        return display(for: made.number)
    }

    public func display(for number: Int) -> InlineDecisionDisplay {
        guard mayDecide else { return .marker(number: number) }
        guard let listed else { return .loading }
        guard let decision = listed.first(where: { $0.number == number }) else { return .marker(number: number) }
        switch decision.state {
        case .open:
            let state = cardStates[number]
            return .open(
                InlineOpenDecision(
                    decision: decision, inMessage: draftAnswers[number], isSending: state?.isSending ?? false,
                    errorMessage: state?.errorMessage))
        case .answered, .withdrawn, .moved, .dismissed, .todo, .unrecognized:
            if reopened.contains(number) { return .reopened(decision) }
            return .resolved(
                number: number, title: decision.title, outcome: InlineDecisionLayout.resolvedOutcome(decision),
                answered: decision.state == .answered)
        }
    }
}

/// The geometry of an inline decision card, kept here so the height a row reserves and the view
/// in `PAI/` that draws the card read the same numbers. Every text in the card is a markdown
/// paragraph measured by the transcript's own measurer and drawn by its own markdown view, and the
/// view pins each section to the height measured here, so the card cannot disagree with its row.
public enum InlineDecisionLayout {

    // MARK: - Chrome

    public static let cardHorizontalPadding: Double = 12
    public static let cardVerticalPadding: Double = 10
    /// The gap between the card's sections (title, recommendation, chips, context, answers).
    public static let sectionSpacing: Double = 8
    /// A resolved decision's one line, inside its own border.
    public static let resolvedVerticalPadding: Double = 8
    /// The chips beside an open decision (blocks, the answer in the message) sit on one caption line with this
    /// padding above and below.
    public static let chipVerticalPadding: Double = 2
    public static let optionColumnSpacing: Double = 8
    public static let optionRowSpacing: Double = 8
    public static let optionHorizontalPadding: Double = 10
    public static let optionVerticalPadding: Double = 8
    /// Options sit in a grid of this many columns, so every button's width is known before layout.
    public static let optionColumns = 2

    // MARK: - Content

    /// The card's first line: its number in bold, then what a yes sets in motion.
    public static func titleBlock(number: Int, title: String) -> MarkdownBlock {
        .paragraph(InlineText(runs: [InlineRun(text: "D\(number)", style: .bold), InlineRun(text: " \(title)")]))
    }

    public static func recommendationBlock(_ decision: Decision) -> MarkdownBlock {
        paragraph("Recommended: \(decision.recommendation)")
    }

    public static func contextBlocks(_ decision: Decision) -> [MarkdownBlock] {
        decision.context.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? [] : MarkdownParser.parse(decision.context)
    }

    /// One button of the answer grid, in order: each option, Other… for own words, Dismiss.
    public enum Answer: Hashable, Sendable {
        case option(String)
        case ownWords
        case dismiss
    }

    public static func answers(_ decision: Decision) -> [Answer] {
        decision.options.map(Answer.option) + [.ownWords, .dismiss]
    }

    public static func label(of answer: Answer, in decision: Decision) -> String {
        switch answer {
        case .option(let option): decision.isRecommended(option) ? "\(option) (recommended)" : option
        case .ownWords: "Other…"
        case .dismiss: "Dismiss"
        }
    }

    /// Whether the chip line shows: the decision blocks the agent, or the draft answers it.
    public static func showsChips(_ open: InlineOpenDecision) -> Bool {
        open.decision.blocks || open.inMessage != nil
    }

    /// What a resolved decision's line says became of it.
    public static func resolvedOutcome(_ decision: Decision) -> String {
        DecisionAnswerState.of(decision, draftAnswer: nil).label
    }

    /// A reopened decision's option grid: its options only, since Other… and Dismiss answer an
    /// open one.
    public static func reopenedAnswers(_ decision: Decision) -> [Answer] {
        decision.options.map(Answer.option)
    }

    /// A resolved decision's line: number and title, then what became of it.
    public static func resolvedBlock(number: Int, title: String, outcome: String) -> MarkdownBlock {
        .paragraph(
            InlineText(runs: [
                InlineRun(text: "D\(number)", style: .bold),
                InlineRun(text: " \(title)"),
                InlineRun(text: " — \(outcome)"),
            ]))
    }

    /// A decision block's title line, bold, before any card exists for it.
    public static func blockTitleBlock(_ title: String) -> MarkdownBlock {
        .paragraph(InlineText(runs: [InlineRun(text: title, style: .bold)]))
    }

    public static func blockBodyBlocks(_ body: String) -> [MarkdownBlock] {
        body.isEmpty ? [] : MarkdownParser.parse(body)
    }

    public static func markerBlock(number: Int) -> MarkdownBlock {
        paragraph("{{D\(number)}}")
    }

    public static func errorBlock(_ message: String) -> MarkdownBlock {
        paragraph(message)
    }

    private static func paragraph(_ text: String) -> MarkdownBlock {
        .paragraph(InlineText(runs: [InlineRun(text: text)]))
    }

    // MARK: - Measurement

    /// One card, measured: its total height and each section's, for the view to pin.
    public struct Measured: Hashable, Sendable {
        public let height: Double
        public let title: Double
        public let recommendation: Double
        /// `0` when the chip line is not drawn.
        public let chips: Double
        /// `0` when the decision has no context.
        public let context: Double
        /// One height per row of the answer grid.
        public let answerRows: [Double]
        /// `0` when there is no refusal to show.
        public let error: Double

        public static let zero = Measured(
            height: 0, title: 0, recommendation: 0, chips: 0, context: 0, answerRows: [], error: 0)

        public init(
            height: Double, title: Double, recommendation: Double, chips: Double, context: Double,
            answerRows: [Double], error: Double
        ) {
            self.height = height
            self.title = title
            self.recommendation = recommendation
            self.chips = chips
            self.context = context
            self.answerRows = answerRows
            self.error = error
        }

        static func single(_ height: Double) -> Measured {
            Measured(
                height: height, title: 0, recommendation: 0, chips: 0, context: 0, answerRows: [], error: 0)
        }
    }

    /// The width a card's text wraps at, inside its padding.
    public static func innerWidth(cardWidth: Double) -> Double {
        max(0, cardWidth - 2 * cardHorizontalPadding)
    }

    /// The width one answer's label wraps at, inside its button.
    public static func answerLabelWidth(cardWidth: Double) -> Double {
        let columns = Double(optionColumns)
        let column = (innerWidth(cardWidth: cardWidth) - optionColumnSpacing * (columns - 1)) / columns
        return max(0, column - 2 * optionHorizontalPadding)
    }

    public static func measure(
        _ display: InlineDecisionDisplay, width: Double, environment: MeasurementEnvironment,
        metrics: MessageLayoutMetrics, measurer: some BlockMeasuring, cache: BlockHeightCache
    ) -> Measured {
        func height(_ block: MarkdownBlock, at width: Double) -> Double {
            cache.height(of: block, width: width, environment: environment, measurer: measurer)
        }

        switch display {
        case .loading:
            return .zero

        case .marker(let number):
            return .single(height(markerBlock(number: number), at: width))

        case .blockText(let title, let body):
            let inner = innerWidth(cardWidth: width)
            let titleHeight = height(blockTitleBlock(title), at: inner)
            let bodyHeight =
                MessageContentLayoutComposer.layout(
                    of: blockBodyBlocks(body), width: inner, environment: environment, metrics: metrics,
                    measurer: measurer, cache: cache
                ).totalHeight
            let sections = [titleHeight, bodyHeight].filter { $0 > 0 }
            let total =
                sections.reduce(0, +) + sectionSpacing * Double(max(0, sections.count - 1))
                + 2 * cardVerticalPadding
            return Measured(
                height: total, title: titleHeight, recommendation: 0, chips: 0, context: bodyHeight, answerRows: [],
                error: 0)

        case .resolved(let number, let title, let outcome, _):
            let line = height(
                resolvedBlock(number: number, title: title, outcome: outcome), at: innerWidth(cardWidth: width))
            return .single(line + 2 * resolvedVerticalPadding)

        case .open(let open):
            let inner = innerWidth(cardWidth: width)
            let decision = open.decision
            let title = height(titleBlock(number: decision.number, title: decision.title), at: inner)
            let recommendation = height(recommendationBlock(decision), at: inner)
            let chips = showsChips(open) ? metrics.trailerLineHeight + 2 * chipVerticalPadding : 0
            let context =
                MessageContentLayoutComposer.layout(
                    of: contextBlocks(decision), width: inner, environment: environment, metrics: metrics,
                    measurer: measurer, cache: cache
                ).totalHeight

            let answerRows = gridRows(answers(decision), of: decision, cardWidth: width, height: height(_:at:))
            let grid = gridHeight(answerRows)

            let error = open.errorMessage.map { height(errorBlock($0), at: inner) } ?? 0

            let sections = [title, recommendation, chips, context, grid, error].filter { $0 > 0 }
            let total =
                sections.reduce(0, +) + sectionSpacing * Double(max(0, sections.count - 1))
                + 2 * cardVerticalPadding
            return Measured(
                height: total, title: title, recommendation: recommendation, chips: chips, context: context,
                answerRows: answerRows, error: error)

        case .reopened(let decision):
            let inner = innerWidth(cardWidth: width)
            let line = height(
                resolvedBlock(number: decision.number, title: decision.title, outcome: resolvedOutcome(decision)),
                at: inner)
            let recommendation = height(recommendationBlock(decision), at: inner)
            let context =
                MessageContentLayoutComposer.layout(
                    of: contextBlocks(decision), width: inner, environment: environment, metrics: metrics,
                    measurer: measurer, cache: cache
                ).totalHeight
            let answerRows = gridRows(reopenedAnswers(decision), of: decision, cardWidth: width, height: height(_:at:))
            let sections = [line, recommendation, context, gridHeight(answerRows)].filter { $0 > 0 }
            let total =
                sections.reduce(0, +) + sectionSpacing * Double(max(0, sections.count - 1))
                + 2 * resolvedVerticalPadding
            return Measured(
                height: total, title: line, recommendation: recommendation, chips: 0, context: context,
                answerRows: answerRows, error: 0)
        }
    }

    /// One height per row of an answer grid: the tallest button in it.
    private static func gridRows(
        _ answers: [Answer], of decision: Decision, cardWidth: Double, height: (MarkdownBlock, Double) -> Double
    ) -> [Double] {
        let labelWidth = answerLabelWidth(cardWidth: cardWidth)
        let buttons = answers.map { answer in
            height(paragraph(label(of: answer, in: decision)), labelWidth) + 2 * optionVerticalPadding
        }
        var rows: [Double] = []
        var index = 0
        while index < buttons.count {
            let row = buttons[index..<min(index + optionColumns, buttons.count)]
            rows.append(row.max() ?? 0)
            index += optionColumns
        }
        return rows
    }

    private static func gridHeight(_ rows: [Double]) -> Double {
        rows.reduce(0, +) + optionRowSpacing * Double(max(0, rows.count - 1))
    }
}
