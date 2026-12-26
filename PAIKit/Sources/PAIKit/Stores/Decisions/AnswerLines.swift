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

    /// The draft without any line of these labels: an item that left the message.
    public static func removing(_ labels: Set<String>, from draft: String) -> String {
        draft.components(separatedBy: "\n")
            .filter { line in parseItem(line).map { !labels.contains($0.label) } ?? true }
            .joined(separator: "\n")
    }

    /// The draft with each answer line's label replaced by the one `labels` gives for it: an item
    /// keeps its line when it is numbered anew.
    public static func renaming(_ labels: [String: String], in draft: String) -> String {
        draft.components(separatedBy: "\n")
            .map { line in
                guard let old = parseItem(line)?.label, let new = labels[old],
                    let range = line.range(of: old)
                else { return line }
                return line.replacingCharacters(in: range, with: new)
            }
            .joined(separator: "\n")
    }

    /// How many lines of the draft answer an item: what the composer counts.
    public static func count(in draft: String) -> Int {
        draft.components(separatedBy: "\n").filter { line in
            parseItem(line).map { !$0.answer.isEmpty } ?? false
        }.count
    }

    /// A sent message as its writer reads it, without the labels, where it is answers and nothing
    /// else.
    public static func withoutLabels(_ message: String) -> String {
        let answers = message.components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { parseItem($0)?.answer ?? "" }
        return answers.isEmpty || answers.contains("") ? message : answers.joined(separator: "\n")
    }

    // MARK: Reading and writing lines

    private static let itemPattern = try! NSRegularExpression(
        pattern: #"^\s*([DS][0-9]+)(?:\s*\(.*?\))?:[ \t]*(.*)$"#)

    static func parseItem(_ line: String) -> (label: String, answer: String)? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = itemPattern.firstMatch(in: line, range: range),
            let labelRange = Range(match.range(at: 1), in: line),
            let answerRange = Range(match.range(at: 2), in: line)
        else { return nil }
        return (String(line[labelRange]), line[answerRange].trimmingCharacters(in: .whitespaces))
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
