import Foundation

/// A decision embedded in an assistant reply, in two forms. A line that is exactly `{{D<n>}}` (up
/// to three spaces of indent, as markdown allows before a paragraph, and trailing spaces or tabs)
/// stands for the session's decision `n`. A decision block, a line opening `> [!decision] Title`
/// and the `>` lines after it, is the decision written out in the reply; the server makes it the
/// session's card when the reply lands and remembers which of the reply's blocks it is, counted in
/// reading order from 0 whether or not it made a card. Either is drawn as the card. Inside a
/// fenced code block both are code and stay text, so a reply can show them. Swift port of the web's
/// `utils/decisionMarkers.ts`; the contract is pai-cloud's `docs/architecture/notifications.md` →
/// Decisions.
public enum DecisionMarkers {

    /// One piece of a reply cut at its markers.
    public enum Segment: Equatable, Sendable {
        case markdown(String)
        case decision(Int)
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
        guard text.contains("{{D") || text.contains("[!") else { return [.markdown(text)] }
        var segments: [Segment] = []
        var chunk: [Substring] = []
        var fence: (character: Character, length: Int)?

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
                if MarkdownFence.closes(line, character: open.character, length: open.length) { fence = nil }
                chunk.append(line)
                continue
            }
            if let opened = MarkdownFence.opening(line) {
                fence = opened
                chunk.append(line)
                continue
            }
            if blockHead(line) != nil {
                flush()
                var block = [line]
                while index < lines.count, lines[index].hasPrefix(">") {
                    block.append(lines[index])
                    index += 1
                }
                segments.append(.block(position: position, text: block.joined(separator: "\n")))
                position += 1
                continue
            }
            if let number = markerNumber(line) {
                flush()
                segments.append(.decision(number))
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
            case .markdown: nil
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
        guard line.hasPrefix(">") else { return nil }
        var rest = line.dropFirst()
        if rest.first == " " { rest = rest.dropFirst() }
        guard rest.lowercased().hasPrefix("[!decision]") else { return nil }
        rest = rest.dropFirst("[!decision]".count)
        if let sign = rest.first, sign == "+" || sign == "-" { rest = rest.dropFirst() }
        return rest.drop { $0 == " " || $0 == "\t" }
    }

    /// A title without the `{#key}` and `{blocks}` marks it may carry.
    private static func strippingTitleMarks(_ title: Substring) -> String {
        title.replacingOccurrences(
            of: #"\s*\{(?:#[^}\s]+|blocks)\}\s*"#, with: " ", options: [.regularExpression, .caseInsensitive]
        ).trimmingCharacters(in: .whitespaces)
    }

    /// The number of a line that is exactly `{{D<n>}}`, trailing spaces or tabs allowed.
    private static func markerNumber(_ line: Substring) -> Int? {
        guard var rest = MarkdownFence.dropIndent(line), rest.hasPrefix("{{D") else { return nil }
        rest = rest.dropFirst(3)
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, let number = Int(digits) else { return nil }
        rest = rest.dropFirst(digits.count)
        guard rest.hasPrefix("}}") else { return nil }
        rest = rest.dropFirst(2)
        return rest.allSatisfy { $0 == " " || $0 == "\t" } ? number : nil
    }
}
