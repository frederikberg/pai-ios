import Foundation

/// The words of Todos' Help page: what a todo's fields are, what asleep and awake mean, the
/// statuses, the query language, the three ways a view shows subtasks, scopes, and the desk
/// against Today. The screen only draws them.
public enum TodoHelp {
    public struct Entry: Equatable, Sendable, Identifiable {
        public let term: String
        public let text: String
        /// An SF Symbol, drawn beside the term when the entry stands for a field or a state.
        public let symbol: String?
        /// Set in a monospaced face: a piece of the query language to type as written.
        public let isCode: Bool

        public var id: String { term }

        init(_ term: String, _ text: String, symbol: String? = nil, isCode: Bool = false) {
            self.term = term
            self.text = text
            self.symbol = symbol
            self.isCode = isCode
        }
    }

    /// One row of a small picture of a list: a title, how deep it sits, whether it matched the
    /// search, and the parent's name where the row stands without it above.
    public struct PictureRow: Equatable, Sendable, Identifiable {
        public let title: String
        public let depth: Int
        public let matches: Bool
        public let parent: String?

        public var id: String { "\(depth)/\(title)" }

        init(_ title: String, depth: Int = 0, matches: Bool = true, parent: String? = nil) {
            self.title = title
            self.depth = depth
            self.matches = matches
            self.parent = parent
        }
    }

    /// One of a view's three Subtasks modes with the list it makes of `TodoHelp.subtaskExample`.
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
        /// What the topic is about, in a sentence or two.
        public let lead: String
        public let entries: [Entry]
        /// Only the Subtasks topic has these.
        public let subtaskModes: [SubtaskMode]
        /// A closing remark under the entries.
        public let note: String?
    }

    /// The tree every Subtasks picture is made from. Rows with `matches` are what the search
    /// finds; "Garden" does not match, one of its subtasks does.
    public static let subtaskExample: [PictureRow] = [
        PictureRow("Plan trip"),
        PictureRow("Book train", depth: 1),
        PictureRow("Pack bag", depth: 1),
        PictureRow("Garden", matches: false),
        PictureRow("Buy seeds", depth: 1),
    ]

    public static let subtaskModes: [SubtaskMode] = [
        SubtaskMode(
            name: "Under their parent",
            text: "A match sits under the nearest match above it. A match with none above it is a row of its own.",
            rows: [
                PictureRow("Plan trip"),
                PictureRow("Book train", depth: 1),
                PictureRow("Pack bag", depth: 1),
                PictureRow("Buy seeds", parent: "Garden"),
            ]),
        SubtaskMode(
            name: "Every match on its own",
            text: "Each match is a row, whatever it is under.",
            rows: [
                PictureRow("Plan trip"),
                PictureRow("Book train", parent: "Plan trip"),
                PictureRow("Pack bag", parent: "Plan trip"),
                PictureRow("Buy seeds", parent: "Garden"),
            ]),
        SubtaskMode(
            name: "Only the next subtask",
            text:
                "For each matching todo without a parent, its first open subtask, or the todo itself when it has none. Matching subtasks of a todo that does not match disappear.",
            rows: [
                PictureRow("Book train", parent: "Plan trip")
            ]),
    ]

    public static let topics: [Topic] = [
        Topic(
            id: "fields",
            title: "What a todo holds",
            symbol: "checklist",
            color: .blue,
            lead: "Only a title is needed. Everything else is optional and can be added later.",
            entries: [
                Entry(
                    "Title", "What it is, in a line. A long title moves its overflow into the description.",
                    symbol: "textformat"),
                Entry("Description", "Longer text, notes, a checklist in words.", symbol: "text.alignleft"),
                Entry("List", "Where it lives. The list decides who sees it.", symbol: "list.bullet"),
                Entry("Tags", "Labels, written #name. A slash nests them: #home/garden.", symbol: "number"),
                Entry(
                    "Horizon",
                    "How soon you want to get to it without naming a day: Next, This week, Soon or Whenever.",
                    symbol: "scope"),
                Entry(
                    "Planned day",
                    "The day it is meant for, optionally with a time. The time is only orientation; it never notifies.",
                    symbol: "calendar"),
                Entry(
                    "Someday",
                    "Hidden without a date. It stays asleep until you give it one or switch Someday off.",
                    symbol: "moon.zzz"),
                Entry(
                    "Deadline",
                    "The day it is owed. It shows in Today a few days ahead, set in General settings as the lead time.",
                    symbol: "flag"),
                Entry(
                    "Repeat",
                    "Every day, every second week, on the first of the month. Ticking it moves it to the next day.",
                    symbol: "repeat"),
                Entry(
                    "Nudges",
                    "The only thing that notifies you: a reminder at a moment, or a number of days before a day or a deadline. Your default nudges are added by themselves when a day or deadline appears.",
                    symbol: "bell"),
                Entry(
                    "Desk and sections",
                    "Your own hand-ordered working set, split by headings. See Desk and Today below.",
                    symbol: "rectangle.stack"),
                Entry(
                    "Subtasks", "Todos under a todo. A subtask has its own fields and can have subtasks.",
                    symbol: "arrow.turn.down.right"),
                Entry("Links", "Addresses and other todos it refers to.", symbol: "link"),
                Entry("Attachments", "Pictures and files.", symbol: "paperclip"),
                Entry("Status", "Open, done, dropped or deleted. See Status below.", symbol: "circle.dotted"),
            ],
            subtaskModes: [],
            note: nil),
        Topic(
            id: "sleep",
            title: "Asleep and awake",
            symbol: "moon.zzz",
            color: .indigo,
            lead:
                "A todo is asleep while it is Someday or its planned day is still ahead. It wakes by itself when the day comes.",
            entries: [
                Entry("Asleep", "Someday, or a planned day in the future. Nothing to do yet.", symbol: "moon.zzz"),
                Entry("Awake", "Everything else: no day, today, or a day that has passed.", symbol: "sun.max"),
                Entry(
                    "How to put one to sleep",
                    "In the day picker, choose a day ahead or switch Someday on. Choosing today or no day wakes it.",
                    symbol: "calendar.badge.clock"),
            ],
            subtaskModes: [],
            note:
                "A view or a search that says nothing about it shows both. is:awake keeps only the awake ones and is:asleep only the sleeping ones."
        ),
        Topic(
            id: "status",
            title: "Status",
            symbol: "circle.dotted",
            color: .green,
            lead: "A todo is always in one of four states.",
            entries: [
                Entry("Open", "Still to do. What lists show unless the query says otherwise.", symbol: "circle"),
                Entry("Done", "Finished. It stays in the Logbook.", symbol: "checkmark.circle"),
                Entry("Dropped", "Cancelled: decided against, not done.", symbol: "xmark.circle"),
                Entry("Deleted", "Removed, but it can be restored.", symbol: "trash"),
            ],
            subtaskModes: [],
            note: "A query that names no status shows open todos only. is:any shows all four."),
        Topic(
            id: "query",
            title: "Searching and views",
            symbol: "magnifyingglass",
            color: .amber,
            lead:
                "Search and every view use one query language. Words narrow the result: each word you add must also hold.",
            entries: [
                Entry(
                    "tag:home  or  #home", "Todos with the tag, nested ones included.", symbol: "number", isCode: true),
                Entry("list:Groceries", "Todos in that list.", symbol: "list.bullet", isCode: true),
                Entry(
                    "#a OR #b", "Either one. OR is a keyword and must be in capitals.", symbol: "arrow.triangle.branch",
                    isCode: true),
                Entry(
                    "#a AND #b", "Both. AND is the same as writing the words side by side.", symbol: "plus",
                    isCode: true),
                Entry("NOT #a  or  -tag:a", "Leaves out what matches.", symbol: "minus.circle", isCode: true),
                Entry(
                    "(#a OR #b) #c", "Brackets matter only around an OR, to say what it joins.", symbol: "parentheses",
                    isCode: true),
                Entry("is:root", "Todos that have no parent.", symbol: "arrow.up.to.line", isCode: true),
                Entry(
                    "is:asleep  is:awake", "Only the sleeping or only the awake ones.", symbol: "moon.zzz", isCode: true
                ),
                Entry(
                    "is:done  is:dropped  is:any", "Another status, or every status.", symbol: "checkmark.circle",
                    isCode: true),
            ],
            subtaskModes: [],
            note:
                "AND, OR and NOT only count in capitals. In lowercase, and or or are searched for as words in the title and description, which is how \"is:root and is:asleep\" finds far fewer todos than \"is:root is:asleep\". Where a query says nothing about a kind of thing, it shows open todos, awake and asleep, and leaves out the tags marked quiet."
        ),
        Topic(
            id: "subtasks",
            title: "Subtasks in a view",
            symbol: "list.bullet.indent",
            color: .teal,
            lead:
                "A view picks one of three ways to show subtasks. The pictures use this list, where \"Garden\" does not match the search but its subtask does.",
            entries: [],
            subtaskModes: subtaskModes,
            note: "With is:root in the query, the first two look the same, because no subtask matches."),
        Topic(
            id: "scopes",
            title: "Scopes",
            symbol: "scope",
            color: .violet,
            lead:
                "A scope is a named query, such as Work or Private, that you switch on to narrow everything at once.",
            entries: [
                Entry(
                    "What it does", "While a scope is on, it is added to every view, list and the desk.",
                    symbol: "line.3.horizontal.decrease.circle"),
                Entry(
                    "Where to set it",
                    "Scopes are made and switched in Todos on the web. The one that is on narrows the phone as well.",
                    symbol: "safari"),
            ],
            subtaskModes: [],
            note: nil),
        Topic(
            id: "desk",
            title: "Desk and Today",
            symbol: "rectangle.stack",
            color: .rose,
            lead: "Today is a list the app works out. The desk is a list you arrange.",
            entries: [
                Entry(
                    "Today",
                    "Todos whose day is today or has passed, and those whose deadline is close. You do not place anything in it and cannot order it by hand.",
                    symbol: "sun.max"),
                Entry(
                    "Desk",
                    "Your working set, in your order, with headings. You decide what goes on it. It never expires by itself.",
                    symbol: "rectangle.stack"),
                Entry(
                    "Both at once",
                    "A todo on the desk stays where it was and wears a dot in its circle. Being on the desk does not put it in Today.",
                    symbol: "circle.inset.filled"),
                Entry(
                    "At the end of the day",
                    "When the day rolls over, what you finished leaves the desk. The rest stays.",
                    symbol: "moon"),
            ],
            subtaskModes: [],
            note: nil),
    ]
}
