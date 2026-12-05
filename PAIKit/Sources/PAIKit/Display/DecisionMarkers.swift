import Foundation

/// A decision embedded in an assistant reply, in two forms. A line that is exactly `{{D<n>}}` (up
/// to three spaces of indent, as markdown allows before a paragraph, and trailing spaces or tabs)
/// stands for the session's decision `n`. A decision block, a line opening `> [!decision] Title`
/// and the `>` lines after it, is the decision written out in the reply; the server makes it the
/// session's card when the reply lands and remembers which of the reply's blocks it is, counted in
/// reading order from 0 whether or not it made a card. Either is drawn as the card. Inside a
/// fenced code block both are code and stay text, so a reply can show them. Where a fence and a
/// block are is read as the server reads them (`fenceRun`, `calloutKind`), held to it by
/// `docs/fixtures/decision-blocks.json`. Swift port of the web's
/// `utils/decisionMarkers.ts`; the contract is pai-cloud's `docs/architecture/notifications.md` →
/// Decisions.
public enum DecisionMarkers {

    /// One piece of a reply cut at its markers.
    public enum Segment: Equatable, Sendable {
        case markdown(String)
        case decision(Int)
        /// A line that is exactly `{{S<n>}}`: the session's suggestion `n`, which lives in the open
        /// items and is not drawn inside the reply.
        case suggestion(Int)
        /// A decision block with its place among the reply's blocks and its lines as written.
        case block(position: Int, text: String)
    }

    /// Where one embedded decision is drawn: a `{{D<n>}}` line names its number; a block is found
    /// by its position, and keeps its text for the card that has not arrived yet.
    public struct Place: Equatable, Sendable {
        /// The decision number, or ``blockKey(position:)`` for a block.
        public let key: Int
        public let blockText: String?
    }

    /// A key that no decision number can be, naming the block at `position`.
    public static func blockKey(position: Int) -> Int { -(position + 1) }

    /// A block's position from its ``blockKey(position:)``, `nil` for a decision number.
    public static func blockPosition(ofKey key: Int) -> Int? { key < 0 ? -key - 1 : nil }

    /// A block read for drawing it without its card: the title without its `{#key}` and `{blocks}`
    /// marks, and the lines after it as the markdown they are.
    public static func readBlock(_ text: String) -> (title: String, body: String) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let title = lines.first.flatMap(blockHead).map(strippingTitleMarks) ?? ""
        let body = lines.dropFirst().map { line -> String in
            guard line.hasPrefix(">") else { return String(line) }
            let rest = line.dropFirst()
            return String(rest.first == " " ? rest.dropFirst() : rest)
        }
        return (title, body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The reply cut at its decision markers: the markdown between them, and the numbers they
    /// name, in order. A chunk that is only whitespace is dropped; text without a marker is one
    /// segment.
    public static func split(_ text: String) -> [Segment] {
        guard text.contains("{{D") || text.contains("{{S") || text.contains("[!") else { return [.markdown(text)] }
        var segments: [Segment] = []
        var chunk: [Substring] = []
        var fence: String?

        func flush() {
            let joined = chunk.joined(separator: "\n")
            if !joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                segments.append(.markdown(joined))
            }
            chunk = []
        }

        var position = 0
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var index = 0
        while index < lines.count {
            let line = lines[index]
            index += 1
            if let open = fence {
                if fenceRun(line)?.hasPrefix(open) == true { fence = nil }
                chunk.append(line)
                continue
            }
            if let opened = fenceRun(line) {
                fence = opened
                chunk.append(line)
                continue
            }
            if let kind = calloutKind(line) {
                var block = [line]
                while index < lines.count, lines[index].hasPrefix(">") {
                    block.append(lines[index])
                    index += 1
                }
                if kind == "decision" {
                    flush()
                    segments.append(.block(position: position, text: block.joined(separator: "\n")))
                    position += 1
                } else {
                    chunk.append(contentsOf: block)
                }
                continue
            }
            if let number = markerNumber(line, letter: "D") {
                flush()
                segments.append(.decision(number))
                continue
            }
            if let number = markerNumber(line, letter: "S") {
                flush()
                segments.append(.suggestion(number))
                continue
            }
            chunk.append(line)
        }
        flush()
        return segments
    }

    /// The decision numbers `text` embeds, in order.
    public static func embeddedNumbers(in text: String) -> [Int] {
        guard text.contains("{{D") else { return [] }
        return split(text).compactMap { if case .decision(let number) = $0 { number } else { nil } }
    }

    /// Every place `text` draws a decision, in order.
    public static func places(in text: String) -> [Place] {
        guard text.contains("{{D") || text.contains("[!") else { return [] }
        return split(text).compactMap { segment in
            switch segment {
            case .markdown, .suggestion: nil
            case .decision(let number): Place(key: number, blockText: nil)
            case .block(let position, let text): Place(key: blockKey(position: position), blockText: text)
            }
        }
    }

    /// The decision numbers one message embeds: only an assistant reply's own text can.
    public static func embeddedNumbers(of message: Message) -> [Int] {
        guard message.type == .assistant, let content = message.content else { return [] }
        return embeddedNumbers(in: content)
    }

    // MARK: - Line grammar

    /// The text after `> [!decision]` on a block's first line, `nil` when the line opens no block.
    private static func blockHead(_ line: Substring) -> Substring? {
        calloutHead(line, kind: "decision")
    }

    /// The lowercased kind of a `decision`, `act` or `more` callout a line opens, `nil` for any
    /// other line. An `act` or `more` callout takes its `>` lines with it, a nested decision block
    /// included.
    private static func calloutKind(_ line: Substring) -> String? {
        ["decision", "act", "more"].first { calloutHead(line, kind: $0) != nil }
    }

    private static func calloutHead(_ line: Substring, kind: String) -> Substring? {
        guard line.hasPrefix(">") else { return nil }
        var rest = line.dropFirst()
        if let first = rest.first, first.isWhitespace { rest = rest.dropFirst() }
        let tag = "[!\(kind)]"
        guard rest.lowercased().hasPrefix(tag) else { return nil }
        rest = rest.dropFirst(tag.count)
        if let sign = rest.first, sign == "+" || sign == "-" { rest = rest.dropFirst() }
        return rest.drop { $0 == " " || $0 == "\t" }
    }

    /// The run of three or more backticks or tildes a line starts with after any indent, `nil`
    /// when it starts with none. A fence opens on such a line however indented and closes on the
    /// first later line starting with the same run: an info string, a longer run or trailing text
    /// does not matter. This is the server's reading, which differs from markdown's own.
    private static func fenceRun(_ line: Substring) -> String? {
        let rest = line.drop { $0.isWhitespace }
        guard let first = rest.first, first == "`" || first == "~" else { return nil }
        let run = rest.prefix { $0 == first }
        return run.count >= 3 ? String(run) : nil
    }

    /// A title without the `{#key}` and `{blocks}` marks it may carry.
    private static func strippingTitleMarks(_ title: Substring) -> String {
        title.replacingOccurrences(
            of: #"\s*\{(?:#[^}\s]+|blocks)\}\s*"#, with: " ", options: [.regularExpression, .caseInsensitive]
        ).trimmingCharacters(in: .whitespaces)
    }

    /// The number of a line that is exactly `{{<letter><n>}}`, trailing spaces or tabs allowed.
    private static func markerNumber(_ line: Substring, letter: Character) -> Int? {
        guard var rest = MarkdownFence.dropIndent(line), rest.hasPrefix("{{\(letter)") else { return nil }
        rest = rest.dropFirst(3)
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, let number = Int(digits) else { return nil }
        rest = rest.dropFirst(digits.count)
        guard rest.hasPrefix("}}") else { return nil }
        rest = rest.dropFirst(2)
        return rest.allSatisfy { $0 == " " || $0 == "\t" } ? number : nil
    }
}
