import Foundation

/// The tone of one part of a status line, mirroring Android's `StatusTone`.
public enum AppStatusTone: Sendable, Equatable {
    case plain
    case accent
    case warn
    case late
}

/// One thing a status line says, with the colour it is drawn in.
public struct AppStatusPart: Sendable, Equatable {
    public let text: String
    public let tone: AppStatusTone

    public init(_ text: String, tone: AppStatusTone = .plain) {
        self.text = text
        self.tone = tone
    }
}

/// The line under an app tile's name: parts set apart by a dot, each in its own colour.
/// `nil` when the app has nothing to say — the tile then shows the name alone.
public struct AppStatusLine: Sendable, Equatable {
    public let parts: [AppStatusPart]

    public init(_ parts: [AppStatusPart]) {
        self.parts = parts
    }
}

/// The rules for what each app says under its name on the start screen, in Android's words.
/// Pure functions over plain values: the view reads the stores and passes what they hold; a
/// store that has loaded nothing yet passes `nil` and gets no line, never a wrong one.
public enum AppStatusLines {
    /// A non-breaking space, keeping a number and the word after it on the same line when the
    /// text wraps at the largest sizes.
    private static let noBreak = "\u{00A0}"

    /// Keeps the first word of a part attached to what comes before it: "1 waiting" never
    /// breaks after "1", "2 late" never after "2".
    private static func glued(_ text: String) -> String {
        guard let space = text.firstIndex(of: " ") else { return text }
        var result = text
        result.replaceSubrange(space...space, with: noBreak)
        return result
    }

    // MARK: Sessions

    /// "N waiting on you" (warn) when sessions wait for the person; else the title of the
    /// latest one that is not closed. A hidden session is not in the list, so it counts neither
    /// here nor on the card that opens one. Nil while the list has not loaded.
    public static func sessions(_ sessions: [Session], hasLoaded: Bool) -> AppStatusLine? {
        guard hasLoaded else { return nil }
        let listed = sessions.filter { !$0.isHidden }
        let waiting = listed.filter { $0.displayState == .blocked }.count
        if waiting > 0 {
            return AppStatusLine([AppStatusPart(glued("\(waiting) waiting on you"), tone: .warn)])
        }
        let latestOpen =
            listed
            .filter { $0.displayState != .closed }
            .max { ($0.lastActivityAt ?? "") < ($1.lastActivityAt ?? "") }?.title
        guard let latestOpen else { return nil }
        return AppStatusLine([AppStatusPart(latestOpen)])
    }

    // MARK: Todos

    /// "N for today" and, when any are late, "M late" in the late tone, read off the Today
    /// view's own loaded rows so the line says what opening Todos shows. The server's total
    /// covers rows beyond the first answer; local ticks and pending creates adjust the rows here.
    /// Nil while the Today page or the person's day has not loaded.
    public static func todos(
        page: TodoPageResult?, pending: [String], todos: [String: Todo], tickedIds: Set<String>, day: String?
    ) -> AppStatusLine? {
        guard let page, let day else { return nil }
        let rows = TodoRows.build(
            result: page, pending: pending, todos: todos, expanded: [], children: [:]
        )
        var openRows = 0
        var lateRows = 0
        for row in rows {
            guard case .todo(let id, _, _, _) = row, let todo = todos[id] else { continue }
            let done = todo.status != .open || tickedIds.contains(id)
            guard !done else { continue }
            openRows += 1
            if let when = todo.when, when.date < day { lateRows += 1 }
        }
        let shown = Set(page.groups.flatMap { $0.ids }).count
        let todayCount = max(0, page.total - shown + openRows)
        return Self.todos(todayCount: todayCount, lateCount: lateRows)
    }

    /// The words of a Today count already calculated.
    public static func todos(todayCount: Int?, lateCount: Int?) -> AppStatusLine? {
        guard let todayCount, let lateCount else { return nil }
        var parts: [AppStatusPart] = []
        if todayCount == 0 {
            parts.append(AppStatusPart(glued("Nothing for today")))
        } else {
            parts.append(AppStatusPart(glued("\(todayCount) for today")))
        }
        if lateCount > 0 {
            parts.append(AppStatusPart(glued("\(lateCount) late"), tone: .late))
        }
        return AppStatusLine(parts)
    }

    // MARK: Alarm

    /// The next alarm's day and clock, e.g. "Tomorrow 07:00". Nil when no alarm is armed.
    /// The clock follows the phone's 12/24-hour setting, as the app's other times do; a day
    /// further out than tomorrow is a weekday within the coming week and otherwise its date,
    /// with the year when it is not this one — a bare weekday further out would mean the
    /// coming one. Android's `PaiTime.day` words.
    public static func alarm(
        nextFireDate: Date?, now: Date, calendar: Calendar = .current, locale: Locale = .current
    ) -> AppStatusLine? {
        guard let nextFireDate else { return nil }
        let time = nextFireDate.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
        if calendar.isDate(nextFireDate, inSameDayAs: now) {
            return AppStatusLine([AppStatusPart(glued("Today \(time)"))])
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
            calendar.isDate(nextFireDate, inSameDayAs: tomorrow)
        {
            return AppStatusLine([AppStatusPart(glued("Tomorrow \(time)"))])
        }
        let daysAway =
            calendar.dateComponents(
                [.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: nextFireDate)
            ).day ?? 0
        if (-6...6).contains(daysAway) {
            let day = nextFireDate.formatted(.dateTime.weekday(.abbreviated).locale(locale))
            return AppStatusLine([AppStatusPart(glued("\(day) \(time)"))])
        }
        let sameYear = calendar.component(.year, from: nextFireDate) == calendar.component(.year, from: now)
        let day =
            sameYear
            ? nextFireDate.formatted(.dateTime.day().month(.abbreviated).locale(locale))
            : nextFireDate.formatted(.dateTime.day().month(.abbreviated).year().locale(locale))
        return AppStatusLine([AppStatusPart(glued("\(day) \(time)"))])
    }

    // MARK: Weather

    /// "N° · sky" when the forecast has loaded; "Set a place" when the weather knows no
    /// position. Nil while nothing has loaded.
    public static func weather(tempNow: Int?, sky: String?, hasLocation: Bool, hasLoaded: Bool) -> AppStatusLine? {
        guard hasLoaded else { return nil }
        if !hasLocation {
            return AppStatusLine([AppStatusPart(glued("Set a place"))])
        }
        guard let sky else { return nil }
        var parts: [AppStatusPart] = []
        if let tempNow {
            parts.append(AppStatusPart("\(tempNow)°"))
        }
        parts.append(AppStatusPart(sky.lowercased()))
        return AppStatusLine(parts)
    }

    // MARK: Reports

    /// "N unread" and "M decision(s)", both accent. Nil while the facets have not loaded or
    /// nothing waits.
    public static func reports(unread: Int?, decisions: Int, hasLoaded: Bool) -> AppStatusLine? {
        guard hasLoaded, let unread else { return nil }
        let words = ReportsBadge.words(unread: unread, decisions: decisions)
        guard !words.isEmpty else { return nil }
        return AppStatusLine(words.map { AppStatusPart(glued($0), tone: .accent) })
    }

    // MARK: Usage

    /// The tightest allowance's sentence, in the warn tone when the budget is nearly used.
    /// Nil when no allowance is known.
    public static func usage(allowance: Allowance?) -> AppStatusLine? {
        guard let allowance else { return nil }
        let tone: AppStatusTone = allowance.isMuchUsed ? .warn : .plain
        return AppStatusLine([AppStatusPart(glued(allowance.sentence()), tone: tone)])
    }
}
