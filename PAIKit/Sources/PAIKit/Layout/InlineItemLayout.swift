import Foundation

/// Which open item a reply embeds at one place.
public enum OpenItemPlace: Hashable, Sendable {
    /// A `{{D<n>}}` line: the session's decision `n`.
    case decision(Int)
    /// A `{{S<n>}}` line: the session's suggestion `n`.
    case suggestion(Int)
    /// A decision block, by its place among the reply's blocks (``DecisionMarkers``).
    case block(position: Int)

    /// The marker line as the agent wrote it; `nil` for a block, which has its own text.
    public var markerText: String? {
        switch self {
        case .decision(let number): "{{D\(number)}}"
        case .suggestion(let number): "{{S\(number)}}"
        case .block: nil
        }
    }
}

/// Where a reply's prose card draws one open item: after `position` of its markdown blocks.
public struct OpenItemSlot: Hashable, Sendable {
    /// How many of the card's blocks come before it.
    public let position: Int
    public let place: OpenItemPlace

    public init(position: Int, place: OpenItemPlace) {
        self.position = position
        self.place = place
    }
}

/// What one open-item place in a reply draws, resolved from the session's items.
public enum InlineItemDisplay: Equatable, Sendable {
    /// The marker line as the text it is: a number the session never had, or an account that sees
    /// no open items.
    case marker(String)
    /// The session's items are not read yet. Draws nothing and takes no room, so a marker never
    /// flashes up as text before its card replaces it.
    case loading
    /// The open item card, the same one the pin and Open items draw.
    case open(InlineOpenItem)
    /// One line: the item's label and title and how it ended. A tap opens it as ``reopened(_:)``.
    case closed(OpenItem)
    /// A closed item the reader tapped open: the same line, then its recommendation, context and
    /// options, the answered one marked. Read-only; a tap on the line closes it again.
    case reopened(OpenItem)
    /// A decision block no card is known for yet (or none was made): its title and body as written,
    /// in a frame with no answers, so the card replaces it without the reply moving.
    case blockText(title: String, body: String)
}

/// An open item as its card inside a reply shows it right now: the item with its server pick, and
/// where that pick stands against the session's draft.
public struct InlineOpenItem: Equatable, Sendable {
    public let item: OpenItem
    public let draftState: OpenItemDraftState

    public init(item: OpenItem, draftState: OpenItemDraftState) {
        self.item = item
        self.draftState = draftState
    }
}

/// Everything a transcript pass knows about the session's open items, resolving each place a reply
/// embeds one.
public struct InlineItemContext: Sendable {
    /// Whether this account sees open items at all; one that does not sees the marker text.
    public let mayDecide: Bool
    /// The session's items in every state (``SessionItemsStore/items(ofSession:)``), `nil` until
    /// first read.
    public let listed: [OpenItem]?
    /// The session's message draft, which says whether a pick is in the message.
    public let draft: String
    /// The ids of the closed items the reader opened again.
    public let reopened: Set<String>

    public init(mayDecide: Bool, listed: [OpenItem]?, draft: String = "", reopened: Set<String> = []) {
        self.mayDecide = mayDecide
        self.listed = listed
        self.draft = draft
        self.reopened = reopened
    }

    /// What `place` in message `messageId` draws. A decision block draws the card the server made
    /// from it, found by the reply and the block's place in it, else its own text; a marker line
    /// draws the item of its kind and number.
    public func display(for place: OpenItemPlace, blockText: String?, inMessage messageId: Int) -> InlineItemDisplay {
        switch place {
        case .block(let position):
            guard mayDecide,
                let made = listed?.first(where: { $0.messageId == messageId && $0.messagePosition == position })
            else {
                let read = DecisionMarkers.readBlock(blockText ?? "")
                return .blockText(title: read.title, body: read.body)
            }
            return display(of: made)
        case .decision(let number):
            return numbered(number, kind: .decision, marker: place.markerText ?? "")
        case .suggestion(let number):
            return numbered(number, kind: .act, marker: place.markerText ?? "")
        }
    }

    private func numbered(_ number: Int, kind: OpenItemKind, marker: String) -> InlineItemDisplay {
        guard mayDecide else { return .marker(marker) }
        guard let listed else { return .loading }
        guard let item = listed.first(where: { $0.kind == kind && $0.number == number }) else {
            return .marker(marker)
        }
        return display(of: item)
    }

    private func display(of item: OpenItem) -> InlineItemDisplay {
        if item.state == .open {
            return .open(InlineOpenItem(item: item, draftState: OpenItemDraftState.of(item, draft: draft)))
        }
        return reopened.contains(item.id) ? .reopened(item) : .closed(item)
    }
}

/// The geometry and words of the open item card, kept here so the height a transcript row reserves
/// and the card in `PAI/` that draws it read the same numbers. Every text that can wrap is a
/// markdown paragraph measured by the transcript's own measurer and drawn by its own markdown view;
/// the head and the status line are one caption line each. Inside a reply the card pins each
/// section to the height measured here, so it cannot disagree with its row; in a list it draws the
/// same sections at their own size.
public enum InlineItemLayout {

    // MARK: - Chrome

    public static let cardHorizontalPadding: Double = 12
    public static let cardVerticalPadding: Double = 12
    /// The gap between the card's sections (head, title, context, answers, status).
    public static let sectionSpacing: Double = 8
    /// A closed item's one line, inside its own border.
    public static let closedVerticalPadding: Double = 8
    /// The blocks chip beside the head sits on the caption line with this padding above and below.
    public static let chipVerticalPadding: Double = 2
    public static let answerColumnSpacing: Double = 8
    public static let answerRowSpacing: Double = 8
    public static let answerHorizontalPadding: Double = 10
    public static let answerVerticalPadding: Double = 8
    /// Answers sit in a grid of this many columns, so every button's width is known before layout.
    public static let answerColumns = 2

    // MARK: - Words

    /// `DECISION · D7` or `SUGGESTION · S7`.
    public static func headLabel(_ item: OpenItem) -> String {
        let kind = item.kind == .act ? "SUGGESTION" : "DECISION"
        guard let label = item.label else { return kind }
        return "\(kind) · \(label)"
    }

    public static func titleBlock(_ item: OpenItem) -> MarkdownBlock {
        .paragraph(InlineText(runs: [InlineRun(text: item.title, style: .bold)]))
    }

    public static func contextBlocks(_ item: OpenItem) -> [MarkdownBlock] {
        item.context.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : MarkdownParser.parse(item.context)
    }

    /// One button of the answer grid, in order: each option, Other… for own words, Todo, Dismiss,
    /// and Transfer where the card offers it.
    public enum Answer: Hashable, Sendable {
        case option(String)
        case ownWords
        case todo
        case dismiss
        case transfer
    }

    /// Transfer only for a free item (a report's items move with the report) on a card that offers
    /// it.
    public static func answers(_ item: OpenItem, offersTransfer: Bool) -> [Answer] {
        let transfer: [Answer] = offersTransfer && item.report == nil ? [.transfer] : []
        return item.options.map(Answer.option) + [.ownWords, .todo, .dismiss] + transfer
    }

    public static func label(of answer: Answer, in item: OpenItem) -> String {
        switch answer {
        case .option(let option):
            item.kind == .decision && item.isRecommended(option) ? "\(option) (recommended)" : option
        case .ownWords: "Other…"
        case .todo: "Todo"
        case .dismiss: "Dismiss"
        case .transfer: "⇄ \(Sign.moveTo.name)"
        }
    }

    /// The line under the answers: where the pick stands against the message. `nil` draws none.
    public static func statusText(_ item: OpenItem, draftState: OpenItemDraftState) -> String? {
        switch draftState {
        case .inMessage: return "In your message"
        case .changed(let line): return "Changed since added: your message says “\(line)”"
        case .none: return item.pick.map { "Picked: \($0) · not in your message yet" }
        }
    }

    /// How a closed item ended, in a few words.
    public static func closedPhrase(_ item: OpenItem) -> String {
        switch item.state {
        case .answered: return item.answer.map { "answered: \($0)" } ?? "answered"
        case .dismissed: return "dismissed"
        case .todo: return "made a todo"
        case .withdrawn: return "withdrawn"
        case .expired: return "expired"
        case .moved:
            let target = item.movedTo?.sessionTitle ?? "another owner"
            guard let number = item.movedTo?.number else { return "moved to \(target)" }
            return "moved to \(target) as \(item.kind == .act ? "S" : "D")\(number)"
        case .open, .unrecognized: return "open"
        }
    }

    /// A closed item's line: label, title, how it ended.
    public static func closedBlock(_ item: OpenItem) -> MarkdownBlock {
        .paragraph(
            InlineText(runs: [
                InlineRun(text: item.label ?? (item.kind == .act ? "Suggestion" : "Decision"), style: .bold),
                InlineRun(text: " \(item.title)"),
                InlineRun(text: " — \(closedPhrase(item))"),
            ]))
    }

    /// A reopened decision's recommendation; `nil` for a suggestion, whose only option is it.
    public static func recommendationBlock(_ item: OpenItem) -> MarkdownBlock? {
        guard item.kind == .decision, !item.recommendation.isEmpty else { return nil }
        return paragraph("Recommended: \(item.recommendation)")
    }

    /// A decision block's title line, bold, before any card exists for it.
    public static func blockTitleBlock(_ title: String) -> MarkdownBlock {
        .paragraph(InlineText(runs: [InlineRun(text: title, style: .bold)]))
    }

    public static func blockBodyBlocks(_ body: String) -> [MarkdownBlock] {
        body.isEmpty ? [] : MarkdownParser.parse(body)
    }

    public static func paragraph(_ text: String) -> MarkdownBlock {
        .paragraph(InlineText(runs: [InlineRun(text: text)]))
    }

    /// `answers` in rows of ``answerColumns``, the shape both the measurement and the grid use.
    public static func rows(_ answers: [Answer]) -> [[Answer]] {
        stride(from: 0, to: answers.count, by: answerColumns).map {
            Array(answers[$0..<min($0 + answerColumns, answers.count)])
        }
    }

    // MARK: - Measurement

    /// One card or line, measured: its total height and each section's, for the view to pin. A
    /// section that is not drawn measures `0`.
    public struct Measured: Hashable, Sendable {
        public let height: Double
        public let head: Double
        /// The title, or a closed item's line.
        public let title: Double
        public let recommendation: Double
        public let context: Double
        /// One height per row of the answer grid.
        public let answerRows: [Double]
        public let status: Double

        public static let zero = Measured(
            height: 0, head: 0, title: 0, recommendation: 0, context: 0, answerRows: [], status: 0)

        public init(
            height: Double, head: Double, title: Double, recommendation: Double, context: Double,
            answerRows: [Double], status: Double
        ) {
            self.height = height
            self.head = head
            self.title = title
            self.recommendation = recommendation
            self.context = context
            self.answerRows = answerRows
            self.status = status
        }
    }

    /// The width a card's text wraps at, inside its padding.
    public static func innerWidth(cardWidth: Double) -> Double {
        max(0, cardWidth - 2 * cardHorizontalPadding)
    }

    /// The width one answer's label wraps at, inside its button.
    public static func answerLabelWidth(cardWidth: Double) -> Double {
        let columns = Double(answerColumns)
        let column = (innerWidth(cardWidth: cardWidth) - answerColumnSpacing * (columns - 1)) / columns
        return max(0, column - 2 * answerHorizontalPadding)
    }

    public static func measure(
        _ display: InlineItemDisplay, width: Double, environment: MeasurementEnvironment,
        metrics: MessageLayoutMetrics, measurer: some BlockMeasuring, cache: BlockHeightCache
    ) -> Measured {
        func height(_ block: MarkdownBlock, at width: Double) -> Double {
            cache.height(of: block, width: width, environment: environment, measurer: measurer)
        }
        func stacked(_ blocks: [MarkdownBlock], at width: Double) -> Double {
            MessageContentLayoutComposer.layout(
                of: blocks, width: width, environment: environment, metrics: metrics, measurer: measurer, cache: cache
            ).totalHeight
        }
        let inner = innerWidth(cardWidth: width)

        switch display {
        case .loading:
            return .zero

        case .marker(let text):
            let line = height(paragraph(text), at: width)
            return Measured(
                height: line, head: 0, title: line, recommendation: 0, context: 0, answerRows: [], status: 0)

        case .blockText(let title, let body):
            let titleHeight = height(blockTitleBlock(title), at: inner)
            let bodyHeight = stacked(blockBodyBlocks(body), at: inner)
            return assembled(
                head: 0, title: titleHeight, recommendation: 0, context: bodyHeight, answerRows: [], status: 0,
                verticalPadding: cardVerticalPadding)

        case .open(let open):
            let item = open.item
            let rows = gridRows(
                answers(item, offersTransfer: true), of: item, cardWidth: width, height: height(_:at:))
            return assembled(
                head: metrics.trailerLineHeight + 2 * chipVerticalPadding,
                title: height(titleBlock(item), at: inner), recommendation: 0,
                context: stacked(contextBlocks(item), at: inner), answerRows: rows,
                status: statusText(item, draftState: open.draftState) == nil ? 0 : metrics.trailerLineHeight,
                verticalPadding: cardVerticalPadding)

        case .closed(let item):
            return assembled(
                head: 0, title: height(closedBlock(item), at: inner), recommendation: 0, context: 0, answerRows: [],
                status: 0, verticalPadding: closedVerticalPadding)

        case .reopened(let item):
            let rows = gridRows(item.options.map(Answer.option), of: item, cardWidth: width, height: height(_:at:))
            return assembled(
                head: 0, title: height(closedBlock(item), at: inner),
                recommendation: recommendationBlock(item).map { height($0, at: inner) } ?? 0,
                context: stacked(contextBlocks(item), at: inner), answerRows: rows, status: 0,
                verticalPadding: closedVerticalPadding)
        }
    }

    /// The sections that are drawn, one gap between every two, inside the padding.
    private static func assembled(
        head: Double, title: Double, recommendation: Double, context: Double, answerRows: [Double], status: Double,
        verticalPadding: Double
    ) -> Measured {
        let grid = answerRows.reduce(0, +) + answerRowSpacing * Double(max(0, answerRows.count - 1))
        let sections = [head, title, recommendation, context, grid, status].filter { $0 > 0 }
        let total = sections.reduce(0, +) + sectionSpacing * Double(max(0, sections.count - 1)) + 2 * verticalPadding
        return Measured(
            height: total, head: head, title: title, recommendation: recommendation, context: context,
            answerRows: answerRows, status: status)
    }

    /// One height per row of an answer grid: the tallest button in it.
    private static func gridRows(
        _ answers: [Answer], of item: OpenItem, cardWidth: Double, height: (MarkdownBlock, Double) -> Double
    ) -> [Double] {
        let labelWidth = answerLabelWidth(cardWidth: cardWidth)
        var heights: [Double] = []
        for row in rows(answers) {
            var tallest: Double = 0
            for answer in row {
                let button = height(paragraph(label(of: answer, in: item)), labelWidth) + 2 * answerVerticalPadding
                tallest = max(tallest, button)
            }
            heights.append(tallest)
        }
        return heights
    }
}
