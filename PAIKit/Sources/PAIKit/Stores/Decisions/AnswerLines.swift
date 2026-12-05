import Foundation

/// How an answer sits in the owner's message draft: one line, `D9: yes` or `S5: do it` (long form
/// `D9 (Title): yes`), at the start of a line. A pick lives on the item on the server; Add to
/// message writes it as its line. The server reads the same lines when the message is sent, marks
/// what they answer and writes each out in full for the agent, so this grammar is a contract with
/// the backend and the web client.
///
/// Every surface reads whether an item is "in your message" from the draft with these functions,
/// so it cannot disagree with what Send will carry: deleting the line in the composer takes the
/// item out of the message again.
public enum AnswerLines {
    /// A could-act item's line names it by this many words of its title, more when another item
    /// starts the same way.
    public static let actTitleWords = 4

    // MARK: Decisions

    public static func decisionLine(number: Int, answer: String) -> String {
        "D\(number): \(oneLine(answer))"
    }

    /// Each decision number a line of the draft answers, with the answer as typed after the colon.
    /// The first line for a number counts; a line with nothing after its colon answers nothing.
    public static func decisionAnswers(in draft: String) -> [Int: String] {
        var found: [Int: String] = [:]
        for line in draft.components(separatedBy: "\n") {
            guard let (number, answer) = parseDecision(line), found[number] == nil, !answer.isEmpty else { continue }
            found[number] = answer
        }
        return found
    }

    /// The draft with decision `number`'s line set to `answer` where it stands, appended at the
    /// end when there is none, or removed when `answer` is `nil` or blank.
    public static func settingDecision(_ number: Int, answer: String?, in draft: String) -> String {
        let line = answer.flatMap { oneLine($0).isEmpty ? nil : decisionLine(number: number, answer: $0) }
        return setting(line, in: draft) { parseDecision($0)?.number == number }
    }

    // MARK: Open items (decisions and suggestions)

    /// Each item label (`D7`, `S5`) a line of the draft answers, with the answer as typed after
    /// the colon. The first line for a label counts; a line with nothing after its colon answers
    /// nothing.
    public static func itemAnswers(in draft: String) -> [String: String] {
        var found: [String: String] = [:]
        for line in draft.components(separatedBy: "\n") {
            guard let (label, answer) = parseItem(line), found[label] == nil, !answer.isEmpty else { continue }
            found[label] = answer
        }
        return found
    }

    /// The draft with the line of `label` set to `answer` where it stands, appended at the end
    /// when there is none, or removed when `answer` is `nil` or blank.
    public static func settingItem(_ label: String, answer: String?, in draft: String) -> String {
        let line = answer.flatMap { oneLine($0).isEmpty ? nil : "\(label): \(oneLine($0))" }
        return setting(line, in: draft) { parseItem($0)?.label == label }
    }

    // MARK: Could-act items

    /// The start of `title` a line names the item by: ``actTitleWords`` words, a word more while
    /// one of `others` starts the same way, the whole title when it is that short.
    public static func actTitleStart(_ title: String, others: [String] = []) -> String {
        let words = title.split(whereSeparator: \.isWhitespace)
        var count = min(actTitleWords, words.count)
        while count < words.count {
            let start = words.prefix(count).joined(separator: " ")
            if !others.contains(where: { $0 != title && startsTitle($0, start) }) { break }
            count += 1
        }
        return words.prefix(count).joined(separator: " ")
    }

    public static func actLine(title: String, others: [String] = [], answer: String) -> String {
        let start = actTitleStart(title, others: others)
        let shown = start == title.trimmingCharacters(in: .whitespaces) ? start : "\(start)…"
        return "Do (\(shown)): \(oneLine(answer))"
    }

    /// The answer a line of the draft gives the could-act item titled `title`, if any.
    public static func actAnswer(title: String, in draft: String) -> String? {
        for line in draft.components(separatedBy: "\n") {
            if let (start, answer) = parseAct(line), startsTitle(title, start) { return answer.isEmpty ? nil : answer }
        }
        return nil
    }

    public static func settingAct(title: String, others: [String] = [], answer: String?, in draft: String) -> String {
        let line = answer.flatMap { oneLine($0).isEmpty ? nil : actLine(title: title, others: others, answer: $0) }
        return setting(line, in: draft) { line in parseAct(line).map { startsTitle(title, $0.start) } ?? false }
    }

    /// How many lines of the draft are answers of either kind: what the composer counts.
    public static func count(in draft: String) -> Int {
        draft.components(separatedBy: "\n").filter { line in
            if let item = parseItem(line) { return !item.answer.isEmpty }
            return parseAct(line).map { !$0.answer.isEmpty } ?? false
        }.count
    }

    // MARK: Reading and writing lines

    private static let decisionPattern = try! NSRegularExpression(
        pattern: #"^\s*D([0-9]+)(?:\s*\(.*?\))?:[ \t]*(.*)$"#)
    private static let itemPattern = try! NSRegularExpression(
        pattern: #"^\s*([DS][0-9]+)(?:\s*\(.*?\))?:[ \t]*(.*)$"#)
    private static let actPattern = try! NSRegularExpression(pattern: #"^\s*Do \((.+?)\):[ \t]*(.*)$"#)

    /// Whether a line's title start names this title, case aside.
    private static func startsTitle(_ title: String, _ start: String) -> Bool {
        title.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased().hasPrefix(start.lowercased())
    }

    static func parseDecision(_ line: String) -> (number: Int, answer: String)? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = decisionPattern.firstMatch(in: line, range: range),
            let numberRange = Range(match.range(at: 1), in: line), let number = Int(line[numberRange]),
            let answerRange = Range(match.range(at: 2), in: line)
        else { return nil }
        return (number, line[answerRange].trimmingCharacters(in: .whitespaces))
    }

    static func parseItem(_ line: String) -> (label: String, answer: String)? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = itemPattern.firstMatch(in: line, range: range),
            let labelRange = Range(match.range(at: 1), in: line),
            let answerRange = Range(match.range(at: 2), in: line)
        else { return nil }
        return (String(line[labelRange]), line[answerRange].trimmingCharacters(in: .whitespaces))
    }

    static func parseAct(_ line: String) -> (start: String, answer: String)? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = actPattern.firstMatch(in: line, range: range),
            let startRange = Range(match.range(at: 1), in: line),
            let answerRange = Range(match.range(at: 2), in: line)
        else { return nil }
        var start = line[startRange].trimmingCharacters(in: .whitespaces)
        if start.hasSuffix("…") {
            start = String(start.dropLast())
        } else if start.hasSuffix("...") {
            start = String(start.dropLast(3))
        }
        start = start.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !start.isEmpty else { return nil }
        return (start, line[answerRange].trimmingCharacters(in: .whitespaces))
    }

    /// `line` in place of the first line `matches` finds, removed when `line` is `nil`, or appended
    /// after everything typed, ending in a line break so what is typed next starts a line of its
    /// own instead of running on into the answer.
    private static func setting(_ line: String?, in draft: String, matches: (String) -> Bool) -> String {
        var lines = draft.components(separatedBy: "\n")
        if let index = lines.firstIndex(where: matches) {
            if let line { lines[index] = line } else { lines.remove(at: index) }
            return lines.joined(separator: "\n")
        }
        guard let line else { return draft }
        var kept = Substring(draft)
        while let last = kept.last, last.isWhitespace { kept = kept.dropLast() }
        return kept.isEmpty ? "\(line)\n" : "\(kept)\n\(line)\n"
    }

    /// Every line break, with the whitespace around it, becomes one space: an answer that kept
    /// its breaks would end the line the server reads it from.
    static func oneLine(_ answer: String) -> String {
        answer.replacingOccurrences(of: #"\s*\n\s*"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
