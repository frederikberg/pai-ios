import XCTest

@testable import PAIKit

/// The server owns the pace line and the steps; the client's whole job is decoding the level and
/// painting it, per window, with "no line" staying neutral.
final class UsagePaceTests: XCTestCase {

    private func decode(_ json: String) throws -> Usage {
        try JSONDecoder().decode(Usage.self, from: Data(json.utf8))
    }

    func testEachLevelPaintsItsOwnToneInOrder() throws {
        let usage = try decode(
            """
            {"five_hour": {"utilization": 30, "resets_at": "2026-10-03T12:20:00.207264+00:00",
               "pace": {"line_percent": 25.0, "delta_points": 5.0, "level": "slightly_over"}},
             "seven_day": {"utilization": 12, "resets_at": "2026-10-09T18:00:00.207283+00:00",
               "pace": {"line_percent": 14.3, "delta_points": -2.3, "level": "on_pace"}}}
            """)
        XCTAssertEqual(usage.fiveHour?.paceTone, .yellow)
        XCTAssertEqual(usage.sevenDay?.paceTone, .green)
        XCTAssertEqual(
            [UsagePaceLevel.onPace, .slightlyOver, .over, .farOver].map {
                UsageWindow(
                    utilization: 1, resetsAt: nil,
                    pace: UsagePace(linePercent: 0, deltaPoints: 0, level: $0)
                ).paceTone
            },
            [.green, .yellow, .orange, .red])
    }

    func testAWindowWithoutALineIsNeutralWhetherNullAbsentOrUnknownLevel() throws {
        let usage = try decode(
            """
            {"five_hour": {"utilization": 95, "resets_at": null, "pace": null},
             "seven_day": {"utilization": 95, "resets_at": "2026-10-09T18:00:00+00:00"}}
            """)
        XCTAssertNil(usage.fiveHour?.resetsAt)
        XCTAssertEqual(usage.fiveHour?.paceTone, .neutral)
        XCTAssertEqual(usage.sevenDay?.paceTone, .neutral)

        let future = try decode(
            """
            {"five_hour": {"utilization": 5, "resets_at": "2026-10-03T12:20:00+00:00",
               "pace": {"line_percent": 1, "delta_points": 4, "level": "scorching"}}}
            """)
        XCTAssertEqual(future.fiveHour?.paceTone, .neutral)
    }

    func testDescriptionSaysWhichSideOfTheLine() {
        let over = UsageWindow(
            utilization: 30, resetsAt: nil, pace: UsagePace(linePercent: 25, deltaPoints: 5, level: .over))
        let under = UsageWindow(
            utilization: 12, resetsAt: nil, pace: UsagePace(linePercent: 14.3, deltaPoints: -2.3, level: .onPace))
        XCTAssertEqual(over.paceDescription, "5 points over a steady pace of 25%")
        XCTAssertEqual(under.paceDescription, "2 points under a steady pace of 14%")
        XCTAssertNil(UsageWindow(utilization: 1, resetsAt: nil).paceDescription)
    }

    /// A cleared gate must reach the server as `null`; an omitted key would leave the old value.
    func testClearedPaceGatesAreSentAsNull() throws {
        var fields = TaskWriteFields.fresh(timezone: "UTC")
        fields.sessionPaceGatePoints = 5
        let set = try JSONSerialization.jsonObject(with: JSONEncoder().encode(fields)) as? [String: Any]
        XCTAssertEqual(set?["session_pace_gate_points"] as? Int, 5)

        fields.sessionPaceGatePoints = nil
        let cleared = try JSONSerialization.jsonObject(with: JSONEncoder().encode(fields)) as? [String: Any]
        XCTAssertTrue(cleared?["session_pace_gate_points"] is NSNull)
        XCTAssertTrue(cleared?["weekly_pace_gate_points"] is NSNull)
        XCTAssertTrue(cleared?["max_runtime_minutes"] is NSNull)
    }

    // A week after a free mid-week reset: pressed Tue 20:46 UTC, read Wed 08:00 UTC, the bar at 23%
    // over a line of 16%, full Thu 21:30 UTC at that rate, 20.5 h before Friday's reset.
    private let now = IsoTimestamp.date(from: "2026-12-23T08:00:00+00:00")!
    private let utc = TimeZone(identifier: "UTC")!
    private let posix = Locale(identifier: "en_US_POSIX")

    func testAMidWeekLineNamesTheResetOrPlanChangeItCountsFrom() throws {
        let usage = try decode(
            """
            {"seven_day": {"utilization": 23, "resets_at": "2026-12-25T18:00:00+00:00",
               "pace": {"line_percent": 16.2, "delta_points": 6.8, "level": "over",
                        "since": "2026-12-22T20:46:00+00:00", "since_reason": "reset",
                        "forecast_percent": 142.0, "full_at": "2026-12-24T21:30:00+00:00"}}}
            """)
        let week = try XCTUnwrap(usage.sevenDay)
        XCTAssertEqual(
            week.paceDescription(now: now, timeZone: utc, locale: posix),
            "7 points over a steady pace of 16% since the reset on Tue 20:46")
        XCTAssertEqual(
            week.paceForecast(now: now, timeZone: utc, locale: posix),
            "At this rate it is full Thu 21:30, 20 hours before it resets.")

        let plan = UsageWindow(
            utilization: 23, resetsAt: nil,
            pace: UsagePace(
                linePercent: 16, deltaPoints: 7, level: .over, since: "2026-12-23T06:00:00+00:00",
                sinceReason: "plan"))
        XCTAssertEqual(
            plan.paceDescription(now: now, timeZone: utc, locale: posix),
            "7 points over a steady pace of 16% since the plan change today 06:00")
    }

    func testTheForecastSaysWhereALighterBarEndsAndWhenItIsTooEarly() throws {
        let usage = try decode(
            """
            {"five_hour": {"utilization": 1, "resets_at": "2026-12-23T12:00:00+00:00",
               "pace": {"line_percent": 1, "delta_points": 0, "level": "on_pace",
                        "since": null, "since_reason": null, "forecast_percent": null, "full_at": null}},
             "seven_day": {"utilization": 10, "resets_at": "2026-12-25T18:00:00+00:00",
               "pace": {"line_percent": 16, "delta_points": -6, "level": "on_pace",
                        "since": null, "since_reason": null, "forecast_percent": 79.6, "full_at": null}}}
            """)
        XCTAssertEqual(usage.fiveHour?.paceForecast(now: now), "Too early to say where it is heading.")
        XCTAssertEqual(usage.sevenDay?.paceForecast(now: now), "At this rate it ends at about 80% when it resets.")
        XCTAssertEqual(
            usage.sevenDay?.paceDescription(now: now, timeZone: utc, locale: posix),
            "6 points under a steady pace of 16%")
    }

    func testAServerWithoutAForecastGetsNoForecastLineAndAFullBarSaysFull() {
        let old = UsageWindow(
            utilization: 23, resetsAt: nil, pace: UsagePace(linePercent: 16, deltaPoints: 7, level: .over))
        XCTAssertNil(old.paceForecast(now: now))
        let full = UsageWindow(
            utilization: 100, resetsAt: nil,
            pace: UsagePace(linePercent: 60, deltaPoints: 40, level: .farOver, forecastPercent: 150))
        XCTAssertEqual(full.paceForecast(now: now), "Full until it resets.")
    }

}

/// The Usage screen's rows and store: which windows get a row, in what order, and how far each
/// sits from its line on either side of zero.
@MainActor
final class UsageDisplayTests: XCTestCase {
    private let usage = Usage(
        fiveHour: UsageWindow(
            utilization: 40, resetsAt: "2026-10-03T12:20:00.207264+00:00",
            pace: UsagePace(linePercent: 25, deltaPoints: 15, level: .over)),
        sevenDay: UsageWindow(
            utilization: 10, resetsAt: nil,
            pace: UsagePace(linePercent: 30, deltaPoints: -20, level: .onPace)),
        sevenDayModels: [
            ScopedUsageWindow(
                model: "Fable", utilization: 5, resetsAt: nil,
                pace: UsagePace(linePercent: 30, deltaPoints: -25, level: .onPace)),
            ScopedUsageWindow(model: "Opus", utilization: 0, resetsAt: nil),
        ],
        reportedAt: nil)

    func testRowsAreFiveHourSevenDayThenEachModelCap() async {
        XCTAssertEqual(
            UsageDisplay.rows(usage).map(\.label), ["5-hour", "7-day", "7-day Fable", "7-day Opus"])
    }

    func testAWindowAboveItsLineAndOneBelowItSayWhichSide() async {
        let rows = UsageDisplay.rows(usage)
        XCTAssertEqual(rows[0].paceDescription, "15 points over a steady pace of 25%")
        XCTAssertEqual(rows[0].tone, .orange)
        XCTAssertEqual(rows[1].paceDescription, "20 points under a steady pace of 30%")
        XCTAssertEqual(rows[1].tone, .green)
        XCTAssertEqual(rows[2].paceDescription, "25 points under a steady pace of 30%")
    }

    func testAScopedWindowWithoutALineHasNoDescriptionAndIsNeutral() async {
        let fable = UsageDisplay.rows(usage)[3]
        XCTAssertNil(fable.paceDescription)
        XCTAssertNil(fable.linePercent)
        XCTAssertEqual(fable.tone, .neutral)
    }

    func testScopedWindowDecodesItsPaceOffTheWire() async throws {
        let json = """
            {"model": "Fable", "utilization": 65, "resets_at": "2026-10-09T18:00:00.1+00:00",
             "pace": {"line_percent": 50.0, "delta_points": 15.0, "level": "over"}}
            """
        let window = try JSONDecoder().decode(ScopedUsageWindow.self, from: Data(json.utf8))
        XCTAssertEqual(window.paceDescription, "15 points over a steady pace of 50%")
    }

    /// A guest's answer decodes off the wire, the badge says what is used in its forecast colour,
    /// and the plan's warning stands without a share. An owner's answer has no guest block.
    func testAGuestAnswerDecodesAndReadsAsOneNumberAndAWarning() async throws {
        let guest = try JSONDecoder().decode(Usage.self, from: Data(PaiFixtures.usageGuest.utf8)).guest
        let display = GuestUsageDisplay(try XCTUnwrap(guest))
        XCTAssertEqual(display.allowance?.sentence(), "Claude: 62% used this week")
        XCTAssertEqual(display.tone, .yellow)
        XCTAssertTrue(display.showsPlanAlert)
        XCTAssertTrue(display.summary.hasSuffix("The plan itself is nearly full: its 5-hour window"))

        let alertOnly = GuestUsageDisplay(GuestUsage(share: nil, planAlert: [.sevenDay, .fiveHour]))
        XCTAssertNil(alertOnly.allowance)
        XCTAssertFalse(alertOnly.isEmpty)
        XCTAssertEqual(alertOnly.summary, "The plan itself is nearly full: its week and its 5-hour window")
        XCTAssertTrue(GuestUsageDisplay(GuestUsage(share: nil, planAlert: [])).isEmpty)

        let owner = try JSONDecoder().decode(Usage.self, from: Data(PaiFixtures.usage.utf8))
        XCTAssertNil(owner.guest)
    }

    func testTheMostUsedBudgetIsNamedAndTheEndsStayHonest() throws {
        func share(_ percent: Double) -> GuestShare? {
            try? JSONDecoder().decode(
                GuestShare.self,
                from: Data(
                    #"{"percent":\#(percent),"used_percent":1,"limit_percent":5,"level":"over","resets_at":"2099-01-02T07:00:00+00:00"}"#
                        .utf8))
        }
        func say(_ claude: Double, month: GuestCreditShare?) -> String? {
            let usage = Usage(
                fiveHour: nil, sevenDay: nil, sevenDayModels: nil, reportedAt: nil,
                guest: GuestUsage(share: share(claude), planAlert: []))
            return Allowance.tightest(Allowance.ofGuest(usage: usage, credit: month))?.sentence()
        }
        func month(_ percent: Double, state: String = "ok") -> GuestCreditShare {
            GuestCreditShare(state: state, percent: percent, level: .onPace, resetsAt: "2027-01-01T00:00:00+00:00")
        }

        XCTAssertEqual(say(84, month: month(20)), "Claude: 84% used this week")
        XCTAssertEqual(say(84, month: month(84)), "Ultra-fast: 84% used this month", "the hard stop among equals")
        XCTAssertEqual(say(0, month: nil), "Claude: 0% used this week")
        XCTAssertEqual(say(0.2, month: nil), "Claude: 1% used this week")
        XCTAssertEqual(say(99.6, month: nil), "Claude: 99% used this week")
        XCTAssertEqual(say(312, month: nil), "Claude: 100% used this week")
        XCTAssertEqual(say(10, month: month(80, state: "paused")), "Ultra-fast: paused until 1 January")
    }

    /// The quiet places speak of the month on the server's word, of any other budget from 80% on.
    func testWhenABudgetIsSpokenOf() {
        func month(_ percent: Double, state: String) -> Allowance {
            .ultrafast(
                GuestCreditShare(state: state, percent: percent, level: .onPace, resetsAt: "2027-01-01T00:00:00+00:00"))
        }
        XCTAssertFalse(month(85, state: "ok").isMuchUsed)
        XCTAssertTrue(month(70, state: "warning").isMuchUsed)
        XCTAssertFalse(Allowance(budget: .week, percentUsed: 79, level: .onPace).isMuchUsed)
        XCTAssertTrue(Allowance(budget: .week, percentUsed: 80, level: .onPace).isMuchUsed)
        XCTAssertTrue(Allowance(budget: .week, percentUsed: 40, level: .over).isMuchUsed)
    }

    func testNothingReportedMeansNoRows() async {
        XCTAssertTrue(
            UsageDisplay.rows(Usage(fiveHour: nil, sevenDay: nil, sevenDayModels: nil, reportedAt: nil)).isEmpty)
    }

    func testLoadFailureSurfacesAsAMessageAndKeepsNoRows() async {
        let store = UsageStore(api: FakeUsageApi(result: .failure(.detail("down", statusCode: 502))))
        await store.load()
        XCTAssertEqual(store.errorMessage, "down")
        XCTAssertTrue(store.rows.isEmpty)
        XCTAssertFalse(store.isLoading)
    }

    func testLoadFillsRows() async {
        let store = UsageStore(api: FakeUsageApi(result: .success(usage)))
        await store.load()
        XCTAssertEqual(store.rows.count, 4)
    }

    func testRefreshKeepsTheLastFiguresWhenAReadFails() async {
        let api = FlakyUsageApi(usage: usage)
        let store = UsageStore(api: api)
        await store.refresh()
        XCTAssertNotNil(store.usage)
        api.failing = true
        await store.refresh()
        XCTAssertNotNil(store.usage)
        XCTAssertNil(store.errorMessage)
    }
}

private final class FlakyUsageApi: UsageApiClient, @unchecked Sendable {
    let usage: Usage
    var failing = false
    init(usage: Usage) { self.usage = usage }
    func getUsage() async throws -> Usage {
        if failing { throw PaiError.detail("down", statusCode: 502) }
        return usage
    }
}

private struct FakeUsageApi: UsageApiClient {
    let result: Result<Usage, PaiError>
    func getUsage() async throws -> Usage { try result.get() }

}
