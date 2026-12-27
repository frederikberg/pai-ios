import Foundation

/// The kinds of step a run of work counts, in the order a line shows them.
public enum WorkKind: CaseIterable, Sendable {
    case thought, command, read, search, edit, web, helper, other

    /// What a running line says it is at.
    public var doing: String {
        switch self {
        case .thought: "Thinking"
        case .command: "Running a command"
        case .read: "Reading a file"
        case .search: "Searching"
        case .edit: "Editing a file"
        case .web: "On the web"
        case .helper: "With a helper"
        case .other: "Using a tool"
        }
    }

    fileprivate init(toolName: String) {
        switch toolName.lowercased() {
        case "bash": self = .command
        case "read": self = .read
        case "grep", "glob": self = .search
        case "edit", "multiedit", "write": self = .edit
        case "websearch", "webfetch": self = .web
        case "agent", "task": self = .helper
        default: self = .other
        }
    }
}

/// What one run of work between two messages amounts to: everything its line says, in the web's
/// words (`workSummary.ts`).
public struct WorkSummary: Equatable, Sendable {

    public enum Headline: Sendable {
        case worked, lookedUp, thought, askedHelpers, checked
    }

    public struct Changed: Equatable, Sendable {
        /// The one changed file; `nil` when there are several.
        public let file: String?
        public let files: Int
        public let added: Int
        public let removed: Int
    }

    /// The newest step: its kind and the command, file, query or address it is at.
    public struct Latest: Equatable, Sendable {
        public let kind: WorkKind
        public let detail: String?
    }

    public let headline: Headline
    public let steps: Int
    public let counts: [WorkKind: Int]
    public let failed: Int
    /// How long the turn took, `nil` until that is known.
    public let seconds: Double?
    /// `nil` when nothing was changed.
    public let changed: Changed?
    public let latest: Latest?
    /// When the first step began, for the running clock.
    public let startedAt: Date?

    /// The work of `messages`, which are the folded rows of one run, in order.
    public init(of messages: [Message]) {
        var tally = WorkTally()
        for message in messages { tally.add(message) }
        self.init(tally)
    }

    fileprivate init(_ tally: WorkTally) {
        steps = tally.steps
        counts = tally.counts
        failed = tally.failedCalls.count + tally.failedChecks
        seconds = tally.seconds
        startedAt = tally.startedAt.flatMap(IsoTimestamp.date(from:))
        latest = tally.latest.map { Latest(kind: $0.kind, detail: $0.call.flatMap(Self.detail)) }

        // An edit whose result is an error changed nothing. The files a command's recorded diff names
        // count also when the command then failed: they are changed all the same.
        var changes = tally.recorded
        for edit in tally.edits where !tally.failedCalls.contains(edit.call) {
            changes[edit.path, default: WorkTally.Lines()] += edit.lines
        }
        let files = changes.count + tally.unnamedFiles
        let lines = changes.values.reduce(into: WorkTally.Lines(), +=)
        changed =
            changes.isEmpty
            ? nil
            : Changed(
                file: files == 1 ? changes.keys.first.map(Self.fileName) : nil, files: files, added: lines.added,
                removed: lines.removed)

        if counts[.helper] != nil {
            headline = .askedHelpers
        } else if counts[.command] != nil || counts[.edit] != nil || !changes.isEmpty {
            headline = .worked
        } else if steps == 0, tally.failedChecks > 0 {
            headline = .checked
        } else if counts[.read] != nil || counts[.search] != nil || counts[.web] != nil {
            headline = .lookedUp
        } else {
            headline = .thought
        }
    }

    /// The last part of a path, the name a person recognises.
    private static func fileName(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init).flatMap {
            $0.isEmpty ? nil : $0
        } ?? path
    }

    /// What a person recognises of a step: the command, file name, query or address.
    private static func detail(_ call: ToolCall) -> String? {
        switch MessageDisplay.spec(for: call) {
        case .bash(let command): command.components(separatedBy: "\n").first
        case .inline(let text):
            if call.name.lowercased() == "read", case .string(let path)? = call.input["file_path"] {
                fileName(path)
            } else {
                text.isEmpty ? nil : text
            }
        case .edit(let path, _, _), .write(let path, _): fileName(path)
        case .agent(let headline, _, _): headline
        case .keyValue(let lines): lines.first
        }
    }

    /// A duration row's content, "12.3s".
    fileprivate static func seconds(_ content: String?) -> Double? {
        guard let text = content?.trimmingCharacters(in: .whitespacesAndNewlines), text.hasSuffix("s") else {
            return nil
        }
        return Double(text.dropLast())
    }
}

/// The work of a run counted message by message, so a run that grows is not counted from its start
/// again with every step that arrives.
public struct WorkTally: Sendable {

    struct Lines: Sendable {
        var added = 0
        var removed = 0

        static func += (lines: inout Lines, more: Lines) {
            lines.added += more.added
            lines.removed += more.removed
        }
    }

    fileprivate var steps = 0
    fileprivate var counts: [WorkKind: Int] = [:]
    /// By call: one whose result arrives twice failed once.
    fileprivate var failedCalls: Set<String> = []
    fileprivate var failedChecks = 0
    fileprivate var seconds: Double?
    fileprivate var startedAt: String?
    fileprivate var latest: (kind: WorkKind, call: ToolCall?)?
    /// What the edits asked for, each with its call: whether it failed is known only later.
    fileprivate var edits: [(call: String, path: String, lines: Lines)] = []
    /// What commands changed, by path, as their recorded diffs say.
    fileprivate var recorded: [String: Lines] = [:]
    /// Files a recorded diff names only by their number.
    fileprivate var unnamedFiles = 0

    public init() {}

    public var summary: WorkSummary { WorkSummary(self) }

    public mutating func add(_ message: Message) {
        if let hooks = message.hookSummary, hooks.hasErrors || hooks.preventedContinuation { failedChecks += 1 }
        if message.thinking?.isEmpty == false { step(.thought, nil, at: message.timestamp) }
        for call in message.toolCalls ?? [] {
            let kind = WorkKind(toolName: call.name)
            step(kind, call, at: message.timestamp)
            if kind == .edit { edit(call) }
        }
        if let result = message.toolResult {
            if result.isError { failedCalls.insert(result.toolUseId) }
            unnamedFiles += result.bashEditDiff?.moreFiles ?? 0
            for file in result.bashEditDiff?.files ?? [] {
                for line in file.hunks.lazy.flatMap(\.lines) {
                    let lines = Lines(added: line.hasPrefix("+") ? 1 : 0, removed: line.hasPrefix("-") ? 1 : 0)
                    recorded[file.filePath, default: Lines()] += lines
                }
                recorded[file.filePath, default: Lines()] += Lines()
            }
        }
        if message.type == .system, message.subtype == "duration" { seconds = WorkSummary.seconds(message.content) }
    }

    private mutating func step(_ kind: WorkKind, _ call: ToolCall?, at timestamp: String?) {
        steps += 1
        counts[kind, default: 0] += 1
        startedAt = startedAt ?? timestamp
        latest = (kind, call)
    }

    private mutating func edit(_ call: ToolCall) {
        switch MessageDisplay.spec(for: call) {
        case .edit(let path, let old, let new) where !path.isEmpty:
            var lines = Lines()
            if let old, let new {
                let counted = EditDiff.lineCounts(old: old, new: new)
                lines = Lines(added: counted.added, removed: counted.removed)
            }
            edits.append((call.id, path, lines))
        case .write(let path, _) where !path.isEmpty: edits.append((call.id, path, Lines()))
        default: break
        }
    }
}

/// The tally of a run that is read again and again while it grows, each reading going on from the last.
public struct GrowingTally: Sendable {
    private var first: Int?
    private var counted = 0
    private var last: Int?
    private var tally = WorkTally()

    public init() {}

    /// Counts what `items` has gained at its end, or all of it when it is not the same run any longer.
    /// `step` gives the message an item counts as.
    public mutating func count<Item>(_ items: [Item], id: (Item) -> Int, step: (Item) -> Message?) {
        let isGrown =
            counted > 0 && counted <= items.count && items.first.map(id) == first && id(items[counted - 1]) == last
        if !isGrown {
            self = GrowingTally()
            first = items.first.map(id)
        }
        for item in items[counted...] { if let message = step(item) { tally.add(message) } }
        counted = items.count
        last = items.last.map(id)
    }

    /// `length` is a duration that stands outside of what was counted.
    public func summary(with length: Message? = nil) -> WorkSummary {
        guard let length else { return tally.summary }
        var whole = tally
        whole.add(length)
        return whole.summary
    }
}

// MARK: - The words a line says

extension WorkSummary {

    /// The word a line opens with; with the number of helpers where there were any.
    public var headlineText: String {
        switch headline {
        case .askedHelpers: counts[.helper] == 1 ? "Asked a helper" : "Asked \(counts[.helper] ?? 0) helpers"
        case .worked: "Worked"
        case .lookedUp: "Looked things up"
        case .thought: "Thought"
        case .checked: "Ran checks"
        }
    }

    /// Said in place of every count while a run of work reaches past what is loaded: it would grow
    /// under the reader.
    public static let notAllLoaded = "not all loaded yet"

    public var stepsText: String { "\(steps) \(steps == 1 ? "step" : "steps")" }

    /// The turn's time, from what was asked to its answer, not that of the steps beside it.
    public var answeredAfter: String? { seconds.map { "answered after \(Self.duration($0))" } }

    /// "2 min 10 s", "8 s", "1 h 5 min".
    static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let (hours, minutes, rest) = (total / 3600, total % 3600 / 60, total % 60)
        if total < 60 { return "\(total) s" }
        if hours > 0 { return minutes > 0 ? "\(hours) h \(minutes) min" : "\(hours) h" }
        return rest > 0 ? "\(minutes) min \(rest) s" : "\(minutes) min"
    }

    /// "0:21", "125:05": how long a running turn has worked.
    public func clock(at now: Date) -> String {
        let total = max(0, Int(now.timeIntervalSince(startedAt ?? now)))
        return "\(total / 60):" + String(format: "%02d", total % 60)
    }
}

/// How a line of work stands.
public struct WorkLineState: Equatable, Sendable {
    public enum Turn: Equatable, Sendable {
        case finished
        case running
        /// The turn has stopped for the reader.
        case waiting
    }

    public let turn: Turn
    /// Its work reaches past what is loaded: it says so, and no number of it.
    public let isOpenEnded: Bool

    public init(turn: Turn, isOpenEnded: Bool) {
        self.turn = turn
        self.isOpenEnded = isOpenEnded
    }

    /// The word the line opens with.
    public func headline(_ summary: WorkSummary) -> String {
        switch turn {
        case .waiting: "Waiting for you"
        case .running: "Working"
        case .finished: isOpenEnded ? "Worked" : summary.headlineText
        }
    }

    /// `nil` when nothing failed.
    public func failedText(_ summary: WorkSummary) -> String? {
        guard summary.failed > 0 else { return nil }
        return isOpenEnded ? "some failed" : "\(summary.failed) failed"
    }

    /// What VoiceOver reads of the line.
    public func spoken(_ summary: WorkSummary) -> String {
        var parts = [headline(summary)]
        if turn == .waiting { return parts[0] }
        if isOpenEnded { parts.append(WorkSummary.notAllLoaded) }
        if turn == .running, let latest = summary.latest {
            parts.append(latest.kind.doing)
            if let detail = latest.detail { parts.append(detail) }
        }
        if !isOpenEnded, summary.steps > 0 { parts.append(summary.stepsText) }
        if let failed = failedText(summary) { parts.append(failed) }
        if turn == .finished, !isOpenEnded, let changed = summary.changed {
            parts.append(changed.file.map { "changed \($0)" } ?? "\(changed.files) files changed")
        }
        if turn == .finished, let time = summary.answeredAfter { parts.append(time) }
        return parts.joined(separator: ", ")
    }
}
