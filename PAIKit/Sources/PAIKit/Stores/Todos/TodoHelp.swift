import Foundation

/// The words of Todos' Help page: what a todo's fields are, what asleep and awake mean, the
/// statuses, the query language, the three ways a view shows subtasks, scopes, and the desk
/// against Today. The screen only draws them. Text in `backticks` is a piece of the query
/// language and is drawn as code.
public enum TodoHelp {
    public static let intro =
        "How Todos works in one page: what a todo holds, when it is awake, how to search, and how a view draws subtasks."

    public struct Entry: Equatable, Sendable, Identifiable {
        public let term: String
        public let text: String
        /// An SF Symbol, drawn beside the term.
        public let symbol: String?
        /// The term is typed as written: set in a monospaced face.
        public let isCode: Bool

        public var id: String { term }

        init(_ term: String, _ text: String, symbol: String? = nil, isCode: Bool = false) {
            self.term = term
            self.text = text
            self.symbol = symbol
            self.isCode = isCode
        }
    }

    /// One row of a small picture of a list: a title, how deep it sits, how many matches sit
    /// folded inside it, and the parent's name where the row stands without it above.
    public struct PictureRow: Equatable, Sendable, Identifiable {
        public let title: String
        public let depth: Int
        public let inside: Int?
        public let parent: String?

        public var id: String { "\(depth)/\(title)" }

        init(_ title: String, depth: Int = 0, inside: Int? = nil, parent: String? = nil) {
            self.title = title
            self.depth = depth
            self.inside = inside
            self.parent = parent
        }
    }

    /// One of a view's three Subtasks modes with the list it makes of `TodoHelp.treeSample`.
    public struct SubtaskMode: Equatable, Sendable, Identifiable {
        public let name: String
        public let text: String
        public let rows: [PictureRow]

        public var id: String { name }
    }

    public struct Topic: Equatable, Sendable, Identifiable {
        public let id: String
        public let title: String
        public let symbol: String
        public let color: TodoColor
        /// One sentence under the title.
        public let lead: String
        public let entries: [Entry]
        /// Plain paragraphs, drawn before the entries.
        public let paragraphs: [String]
        /// Short rules, drawn as a list before the entries.
        public let rules: [String]
        /// Only the Subtasks topic has these.
        public let subtaskModes: [SubtaskMode]
        /// A closing remark under the rest.
        public let note: String?

        init(
            id: String, title: String, symbol: String, color: TodoColor, lead: String,
            entries: [Entry] = [], paragraphs: [String] = [], rules: [String] = [],
            subtaskModes: [SubtaskMode] = [], note: String? = nil
        ) {
            self.id = id
            self.title = title
            self.symbol = symbol
            self.color = color
            self.lead = lead
            self.entries = entries
            self.paragraphs = paragraphs
            self.rules = rules
            self.subtaskModes = subtaskModes
            self.note = note
        }
    }

    /// The todos every Subtasks picture is made of: depth 1 is a subtask.
    public static let treeSample: [PictureRow] = [
        PictureRow("Plan the trip"),
        PictureRow("Book the train", depth: 1),
        PictureRow("Pack the bag", depth: 1),
        PictureRow("Water the plants"),
    ]

    public static let subtaskModes: [SubtaskMode] = [
        SubtaskMode(
            name: "Under their parent",
            text: "A matching subtask sits under its matching parent, one row per top-level todo.",
            rows: [
                PictureRow("Plan the trip", inside: 2),
                PictureRow("Book the train", depth: 1),
                PictureRow("Pack the bag", depth: 1),
                PictureRow("Water the plants"),
            ]),
        SubtaskMode(
            name: "Every match on its own",
            text: "Every matching todo is a row, whatever its parent.",
            rows: [
                PictureRow("Plan the trip"),
                PictureRow("Book the train"),
                PictureRow("Pack the bag"),
                PictureRow("Water the plants"),
            ]),
        SubtaskMode(
            name: "Only the next subtask",
            text:
                "One row per matching top-level todo: its first open subtask, or the todo itself when it has none. Matching subtasks of a todo that does not match disappear.",
            rows: [
                PictureRow("Book the train", parent: "Plan the trip"),
                PictureRow("Water the plants"),
            ]),
    ]

    public static let topics: [Topic] = [
        Topic(
            id: "fields", title: "What a todo holds", symbol: "checklist", color: .blue,
            lead: "Only the title is required; every other field is optional.",
            entries: [
                Entry(
                    "Title and description",
                    "The title says what it is; the description holds the detail, links and pasted files.",
                    symbol: "text.alignleft"),
                Entry("List", "Decides who sees the todo: your own list, or a shared one.", symbol: "list.bullet"),
                Entry(
                    "Tags", "Labels you type as `#name`. A slash nests them: `#work/plans` is inside `#work`.",
                    symbol: "number"),
                Entry(
                    "How soon",
                    "When you mean to get to it: Next, This week, Soon, Whenever. A todo you never marked is Whenever.",
                    symbol: "scope"),
                Entry(
                    "Planned day",
                    "The day it is meant for, with an optional time of day. A time is only orientation and never notifies. A future day puts the todo to sleep.",
                    symbol: "calendar"),
                Entry("Someday", "Asleep with no day at all, until you give it one.", symbol: "moon.zzz"),
                Entry(
                    "Deadline",
                    "The day it is owed. The lead time says how many days ahead it starts to count as due today.",
                    symbol: "flag"),
                Entry("Repeat", "After you tick it, it comes back on its next day.", symbol: "repeat"),
                Entry(
                    "Nudges",
                    "The only thing that notifies you. A nudge exists only when you add one, for a time or relative to the planned day or the deadline.",
                    symbol: "bell"),
                Entry(
                    "Desk",
                    "Your hand-ordered working set, with section headings. See Desk and Today below.",
                    symbol: "rectangle.stack"),
                Entry(
                    "Subtasks",
                    "A todo can sit under another one, its parent. A todo without a parent is a top-level todo.",
                    symbol: "arrow.turn.down.right"),
                Entry(
                    "Links and files",
                    "A todo can link to sessions, notes, other todos and web pages, and carry attachments.",
                    symbol: "paperclip"),
                Entry("Status", "Open, done, won't do or deleted. See Status below.", symbol: "circle.dotted"),
            ]),
        Topic(
            id: "sleep", title: "Asleep and awake", symbol: "moon.zzz", color: .indigo,
            lead: "A todo planned for later sleeps until its day, then wakes up by itself.",
            entries: [
                Entry("Asleep", "The todo is on Someday, or its planned day is still ahead.", symbol: "moon.zzz"),
                Entry("Awake", "Everything else: no day, today, or a day that has passed.", symbol: "sun.max"),
                Entry(
                    "Waking up",
                    "It happens by itself when the day comes. You set it through the day picker: choose a future day, or switch Someday on.",
                    symbol: "alarm"),
            ],
            note:
                "A search, view or scope that says nothing about it shows asleep and awake todos together. Add `is:awake` to see only the awake ones, or `is:asleep` for the sleeping ones."
        ),
        Topic(
            id: "status", title: "Status", symbol: "circle.dotted", color: .green,
            lead: "Where a todo stands in its life.",
            entries: [
                Entry(
                    "Open", "Still to do. This is what a search shows unless it says otherwise.", symbol: "circle"),
                Entry("Done", "Ticked off.", symbol: "checkmark.circle"),
                Entry(
                    "Won't do", "You decided not to do it. Kept, but not done.", symbol: "xmark.circle"),
                Entry("Deleted", "In the bin. It can be restored.", symbol: "trash"),
            ],
            note:
                "`is:done`, `is:dropped` and `is:deleted` pick one status (`is:dropped` finds the ones you won't do); `is:any` matches all of them."
        ),
        Topic(
            id: "query", title: "The query language", symbol: "magnifyingglass", color: .amber,
            lead: "The same words in the search box, in a view and in a scope.",
            entries: [
                Entry("#home", "Open todos tagged home, asleep or awake.", isCode: true),
                Entry("#home is:awake", "Only those that are awake.", isCode: true),
                Entry("is:root is:asleep", "Top-level todos that are asleep.", isCode: true),
                Entry("deadline:<=7d", "Due within the next week, or overdue.", isCode: true),
                Entry("#home OR #garden", "Either tag.", isCode: true),
                Entry("is:done completed:-7d..today", "Ticked in the last week.", isCode: true),
            ],
            rules: [
                "Words next to each other must all match (AND).",
                "`AND`, `OR` and `NOT` only count in CAPITAL letters. In lowercase they are searched as ordinary words: `is:root and is:asleep` looks for the word “and” too.",
                "A minus sign in front negates: `-is:done`, `-#home`.",
                "Parentheses only matter around an `OR`: `#home (is:late OR deadline:<=3d)`.",
                "`is:root` means a top-level todo, one without a parent.",
                "Where a query is silent, it gets defaults: only open todos, asleep and awake together, and without tags you marked quiet. Name an axis (`is:done`, `is:awake`, the quiet tag) and that default steps aside.",
            ]),
        Topic(
            id: "subtasks", title: "Subtasks in a view", symbol: "list.bullet.indent", color: .teal,
            lead:
                "Each view chooses how a todo and its subtasks are listed. Change it in the view’s settings under Subtasks.",
            subtaskModes: subtaskModes,
            note: "With `is:root` in the query, the first two look the same: only top-level todos match."),
        Topic(
            id: "scopes", title: "Scopes", symbol: "line.3.horizontal.decrease.circle", color: .violet,
            lead: "A scope narrows everything at once.",
            paragraphs: [
                "A scope is a saved query laid over every view, every list and the desk, with their numbers. Work and Private are the usual two.",
                "Scopes are made and switched in Todos on the web; this app has no screen for them. The one that is on there narrows the views, lists and tags you open here as well.",
            ]),
        Topic(
            id: "desk", title: "Desk and Today", symbol: "rectangle.stack", color: .rose,
            lead: "Two places that look alike and are not.",
            entries: [
                Entry(
                    "Desk",
                    "The few todos you chose to work on, in the order you put them, split by section headings. Nothing on it expires; it stays until you take it off.",
                    symbol: "rectangle.stack"),
                Entry(
                    "Today",
                    "The desk first, then everything else that is due: planned for today or earlier, or with a deadline inside its lead time. It fills itself.",
                    symbol: "sun.max"),
            ]),
    ]
}
