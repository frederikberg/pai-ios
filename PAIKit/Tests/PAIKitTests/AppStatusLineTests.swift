import XCTest

@testable import PAIKit

/// The rules for what each app says under its name on the start screen: Android's words,
/// a store that has loaded nothing giving no line, and numbers that never break mid-figure.
final class AppStatusLineTests: XCTestCase {

    // MARK: Sessions

    func testSessionsSaysHowManyWaitWhenAnyDo() {
        let line = AppStatusLines.sessions(
            [
                makeSession(displayState: .blocked), makeSession(displayState: .blocked),
                makeSession(displayState: .blocked), makeSession(displayState: .working, title: "Some title"),
            ], hasLoaded: true)
        XCTAssertEqual(line?.parts.count, 1)
        XCTAssertEqual(line?.parts[0].text, "3\u{00A0}waiting on you")
        XCTAssertEqual(line?.parts[0].tone, .warn)
    }

    func testSessionsSaysOneWaitingWithSingularWord() {
        let line = AppStatusLines.sessions([makeSession(displayState: .blocked)], hasLoaded: true)
        XCTAssertEqual(line?.parts[0].text, "1\u{00A0}waiting on you")
    }

    func testSessionsShowsLatestOpenTitleWhenNoneWait() {
        let line = AppStatusLines.sessions(
            [
                makeSession(displayState: .working, title: "Older", lastActivityAt: "2026-12-26T10:00:00Z"),
                makeSession(displayState: .working, title: "Train to Hamburg", lastActivityAt: "2026-12-27T10:00:00Z"),
                makeSession(displayState: .closed, title: "Closed", lastActivityAt: "2026-12-27T11:00:00Z"),
            ], hasLoaded: true)
        XCTAssertEqual(line?.parts[0].text, "Train to Hamburg")
        XCTAssertEqual(line?.parts[0].tone, .plain)
    }

    func testSessionsGivesNoLineWhileTheListHasNotLoaded() {
        XCTAssertNil(AppStatusLines.sessions([makeSession(displayState: .blocked)], hasLoaded: false))
    }

    func testSessionsGivesNoLineWhenNothingIsOpenAndNoneWait() {
        XCTAssertNil(AppStatusLines.sessions([makeSession(displayState: .closed)], hasLoaded: true))
        XCTAssertNil(AppStatusLines.sessions([], hasLoaded: true))
    }

    func testSessionsLeavesHiddenOnesOutOfTheCount() {
        let line = AppStatusLines.sessions(
            [
                makeSession(displayState: .blocked, hiddenAt: "2026-12-27T09:00:00Z"),
                makeSession(displayState: .blocked),
            ], hasLoaded: true)
        XCTAssertEqual(line?.parts[0].text, "1\u{00A0}waiting on you")
    }

    func testSessionsLeavesAHiddenOneOutOfTheLatestTitle() {
        let line = AppStatusLines.sessions(
            [
                makeSession(displayState: .working, title: "Visible", lastActivityAt: "2026-12-26T10:00:00Z"),
                makeSession(
                    displayState: .working, title: "Hidden", lastActivityAt: "2026-12-27T10:00:00Z",
                    hiddenAt: "2026-12-27T09:00:00Z"),
            ], hasLoaded: true)
        XCTAssertEqual(line?.parts[0].text, "Visible")
    }

    func testSessionsGiveNoLineWhenOnlyAHiddenOneWaits() {
        let line = AppStatusLines.sessions(
            [makeSession(displayState: .blocked, hiddenAt: "2026-12-27T09:00:00Z")], hasLoaded: true)
        XCTAssertNil(line)
    }

    // MARK: Todos

    func testTodosSaysTodayAndLateCounts() {
        let line = AppStatusLines.todos(todayCount: 7, lateCount: 2)
        XCTAssertEqual(line?.parts.count, 2)
        XCTAssertEqual(line?.parts[0].text, "7\u{00A0}for today")
        XCTAssertEqual(line?.parts[0].tone, .plain)
        XCTAssertEqual(line?.parts[1].text, "2\u{00A0}late")
        XCTAssertEqual(line?.parts[1].tone, .late)
    }

    func testTodosOmitsLateWhenNoneAreLate() {
        let line = AppStatusLines.todos(todayCount: 5, lateCount: 0)
        XCTAssertEqual(line?.parts.count, 1)
        XCTAssertEqual(line?.parts[0].text, "5\u{00A0}for today")
    }

    func testTodosSaysNothingForTodayWhenTheDayIsEmpty() {
        let line = AppStatusLines.todos(todayCount: 0, lateCount: 0)
        XCTAssertEqual(line?.parts[0].text, "Nothing\u{00A0}for today")
    }

    func testTodosGivesNoLineWhileTodayHasNotLoaded() {
        XCTAssertNil(AppStatusLines.todos(todayCount: nil, lateCount: nil))
        XCTAssertNil(AppStatusLines.todos(todayCount: 3, lateCount: nil))
        XCTAssertNil(AppStatusLines.todos(todayCount: nil, lateCount: 1))
        XCTAssertNil(AppStatusLines.todos(page: nil, pending: [], todos: [:], tickedIds: [], day: "2026-11-26"))
    }

    func testTodosCountsOnlyTheTodayPagesOwnRows() throws {
        let late = try makeTodo(id: "late", date: "2026-11-25")
        let today = try makeTodo(id: "today", date: "2026-11-26")
        let elsewhere = try makeTodo(id: "elsewhere", date: "2026-11-24")
        let page = TodoPageResult(
            groups: [TodoQueryGroup(key: "all", label: "All", ids: [late.id, today.id])],
            total: 2, nextCursor: nil, seq: 1
        )
        let line = AppStatusLines.todos(
            page: page, pending: [], todos: [late.id: late, today.id: today, elsewhere.id: elsewhere],
            tickedIds: [], day: "2026-11-26"
        )
        XCTAssertEqual(line?.parts.map(\.text), ["2\u{00A0}for today", "1\u{00A0}late"])
        XCTAssertEqual(line?.parts.map(\.tone), [.plain, .late])
    }

    func testTodosPageCountFollowsLocalTicksAndPendingCreates() throws {
        let ticked = try makeTodo(id: "ticked", date: "2026-11-26")
        let open = try makeTodo(id: "open", date: "2026-11-26")
        let pending = try makeTodo(id: "pending", date: "2026-11-26")
        let page = TodoPageResult(
            groups: [TodoQueryGroup(key: "all", label: "All", ids: [ticked.id, open.id])],
            total: 2, nextCursor: nil, seq: 1
        )
        let line = AppStatusLines.todos(
            page: page, pending: [pending.id],
            todos: [ticked.id: ticked, open.id: open, pending.id: pending],
            tickedIds: [ticked.id], day: "2026-11-26"
        )
        XCTAssertEqual(line?.parts.count, 1)
        XCTAssertEqual(line?.parts[0].text, "2\u{00A0}for today")
    }

    func testTodosPageCountKeepsRowsBeyondTheFirstAnswer() throws {
        let open = try makeTodo(id: "open", date: "2026-11-26")
        let page = TodoPageResult(
            groups: [TodoQueryGroup(key: "all", label: "All", ids: [open.id])],
            total: 3, nextCursor: "next", seq: 1
        )
        let line = AppStatusLines.todos(
            page: page, pending: [], todos: [open.id: open], tickedIds: [], day: "2026-11-26"
        )
        XCTAssertEqual(line?.parts[0].text, "3\u{00A0}for today")
    }

    // MARK: Alarm

    func testAlarmSaysTodayWithTheClockTime() {
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 10))!
        let fire = calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 14, minute: 30))!
        let line = AppStatusLines.alarm(nextFireDate: fire, now: now, calendar: calendar)
        XCTAssertEqual(line?.parts.count, 1)
        XCTAssertTrue(line?.parts[0].text.hasPrefix("Today\u{00A0}") == true)
    }

    func testAlarmSaysTomorrowForTheNextDay() {
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 22))!
        let fire = calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 7))!
        let line = AppStatusLines.alarm(nextFireDate: fire, now: now, calendar: calendar)
        XCTAssertTrue(line?.parts[0].text.hasPrefix("Tomorrow\u{00A0}") == true)
    }

    func testAlarmNamesTheWeekdayForADayFurtherOut() {
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 10))!
        let fire = calendar.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 9))!
        let line = AppStatusLines.alarm(
            nextFireDate: fire, now: now, calendar: calendar, locale: Locale(identifier: "en_GB"))
        // The clock's own digits differ between platforms, so the day's words are what is held.
        XCTAssertTrue(line?.parts[0].text.hasPrefix("Wed\u{00A0}") == true)
    }

    func testAlarmNamesTheDateBeyondTheComingWeek() {
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 10))!
        // Seven days out: a weekday would read as the coming one, so the date says which week.
        let fire = calendar.date(from: DateComponents(year: 2027, month: 1, day: 3, hour: 7))!
        let line = AppStatusLines.alarm(
            nextFireDate: fire, now: now, calendar: calendar, locale: Locale(identifier: "en_GB"))
        XCTAssertTrue(line?.parts[0].text.hasPrefix("3\u{00A0}Jan 2027 ") == true)
    }

    func testAlarmNamesTheDateWithoutTheYearWhenItIsThisOne() {
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 10))!
        let fire = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 7))!
        // Four days out is still within the week; three weeks out is not.
        let near = AppStatusLines.alarm(
            nextFireDate: fire, now: now, calendar: calendar, locale: Locale(identifier: "en_GB"))
        XCTAssertTrue(near?.parts[0].text.hasPrefix("Thu\u{00A0}") == true)
        let nowEarlier = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 10))!
        let line = AppStatusLines.alarm(
            nextFireDate: fire, now: nowEarlier, calendar: calendar, locale: Locale(identifier: "en_GB"))
        XCTAssertTrue(line?.parts[0].text.hasPrefix("31\u{00A0}Dec ") == true)
    }

    func testAlarmGivesNoLineWhenNoneIsArmed() {
        XCTAssertNil(AppStatusLines.alarm(nextFireDate: nil, now: Date()))
    }

    // MARK: Weather

    func testWeatherSaysDegreesAndSky() {
        let line = AppStatusLines.weather(tempNow: 9, sky: "Cloudy", hasLocation: true, hasLoaded: true)
        XCTAssertEqual(line?.parts.count, 2)
        XCTAssertEqual(line?.parts[0].text, "9°")
        XCTAssertEqual(line?.parts[1].text, "cloudy")
    }

    func testWeatherSaysSetAPlaceWhenThereIsNoLocation() {
        let line = AppStatusLines.weather(tempNow: nil, sky: nil, hasLocation: false, hasLoaded: true)
        XCTAssertEqual(line?.parts[0].text, "Set\u{00A0}a place")
    }

    func testWeatherGivesNoLineWhileNothingHasLoaded() {
        XCTAssertNil(AppStatusLines.weather(tempNow: 9, sky: "Cloudy", hasLocation: true, hasLoaded: false))
    }

    func testWeatherGivesNoLineWhenTheForecastHasNoSky() {
        XCTAssertNil(AppStatusLines.weather(tempNow: 9, sky: nil, hasLocation: true, hasLoaded: true))
    }

    // MARK: Reports

    func testReportsSaysUnreadAndDecisions() {
        let line = AppStatusLines.reports(unread: 2, decisions: 1, hasLoaded: true)
        XCTAssertEqual(line?.parts.count, 2)
        XCTAssertEqual(line?.parts[0].text, "2\u{00A0}unread")
        XCTAssertEqual(line?.parts[0].tone, .accent)
        XCTAssertEqual(line?.parts[1].text, "1\u{00A0}decision")
        XCTAssertEqual(line?.parts[1].tone, .accent)
    }

    func testReportsPluralisesDecisions() {
        let line = AppStatusLines.reports(unread: 0, decisions: 3, hasLoaded: true)
        XCTAssertEqual(line?.parts.count, 1)
        XCTAssertEqual(line?.parts[0].text, "3\u{00A0}decisions")
    }

    func testReportsGivesNoLineWhenNothingWaits() {
        XCTAssertNil(AppStatusLines.reports(unread: 0, decisions: 0, hasLoaded: true))
    }

    func testReportsGivesNoLineWhileFacetsHaveNotLoaded() {
        XCTAssertNil(AppStatusLines.reports(unread: nil, decisions: 2, hasLoaded: false))
    }

    // MARK: Usage

    func testUsageSaysTheAllowanceSentence() {
        let allowance = Allowance(budget: .week, percentUsed: 62)
        let line = AppStatusLines.usage(allowance: allowance)
        XCTAssertEqual(line?.parts.count, 1)
        XCTAssertTrue(line?.parts[0].text.contains("62%") == true)
        XCTAssertEqual(line?.parts[0].tone, .plain)
    }

    func testUsageWarnsWhenTheBudgetIsNearlyUsed() {
        let allowance = Allowance(budget: .week, percentUsed: 85)
        let line = AppStatusLines.usage(allowance: allowance)
        XCTAssertEqual(line?.parts[0].tone, .warn)
    }

    func testUsageGivesNoLineWhenNoAllowanceIsKnown() {
        XCTAssertNil(AppStatusLines.usage(allowance: nil))
    }

    // MARK: No-break spaces

    func testNumbersNeverBreakFromTheirWord() {
        let line = AppStatusLines.reports(unread: 12, decisions: 3, hasLoaded: true)
        XCTAssertEqual(line?.parts.map(\.text), ["12\u{00A0}unread", "3\u{00A0}decisions"])
    }

    // MARK: Helpers

    private func makeSession(
        displayState: DisplayState, title: String? = "A session",
        lastActivityAt: String? = "2026-12-27T10:00:00Z", hiddenAt: String? = nil
    ) -> Session {
        Session(
            id: UUID().uuidString, sessionType: "default", status: .active, state: .ready,
            blocker: nil, displayState: displayState,
            title: title, titleLocked: nil, initialMessage: nil, sessionTokens: 0,
            claudeSessionId: nil, idleTimeoutMinutes: nil, effectiveIdleTimeoutMinutes: nil,
            cseId: nil, createdAt: "2026-12-27T10:00:00Z", updatedAt: "2026-12-27T10:00:00Z",
            lastActivityAt: lastActivityAt, workingDir: nil, agent: nil, kind: nil,
            parentSessionId: nil, subagentName: nil, subagentType: nil, subagentDescription: nil,
            remoteControl: nil, discovered: nil, projectId: nil, phaseId: nil, projectName: nil,
            hiddenAt: hiddenAt
        )
    }

    private func makeTodo(id: String, date: String, status: TodoStatus = .open) throws -> Todo {
        var todo = try TodosWireSamples.decode(TodosQueryAnswer.self, "query-open").todos[0]
        todo.id = id
        todo.rootId = id
        todo.parentId = nil
        todo.context = nil
        todo.status = status
        todo.when = TodoWhen(date: date)
        return todo
    }
}
