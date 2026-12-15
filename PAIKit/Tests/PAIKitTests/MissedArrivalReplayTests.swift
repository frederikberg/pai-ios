import XCTest

@testable import PAIKit

/// The banner shown again when the app returns soon after an arrival it was away for.
@MainActor
final class MissedArrivalReplayTests: XCTestCase {

    private let origin = Date(timeIntervalSince1970: 1_800_000_000)
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private var shown: [String] = []

    private func row(_ id: String, at offset: TimeInterval, read: Bool = false) -> PaiNotification {
        PaiNotification(
            id: id, kind: .agent, title: "done", body: "",
            createdAt: IsoTimestamp.utcString(from: origin.addingTimeInterval(offset)),
            readAt: read ? "2026-11-17T12:00:00+00:00" : nil, sessionId: nil, sessionTitle: nil, anchor: nil,
            alert: nil, taskId: nil, taskName: nil, runSlug: nil)
    }

    private func replay(unread: [PaiNotification], window: Double? = 30) -> MissedArrivalReplay {
        let replay = MissedArrivalReplay(
            now: { self.clock }, fetchUnread: { unread }, show: { self.shown.append($0.id) })
        replay.setWindow(window)
        return replay
    }

    /// Leaves `from` seconds after the origin, returns `after` seconds later.
    private func awayFor(_ after: TimeInterval, _ replay: MissedArrivalReplay, from: TimeInterval = 0) async {
        clock = origin.addingTimeInterval(from)
        replay.left()
        clock = origin.addingTimeInterval(from + after)
        await replay.returned()
    }

    func testAnArrivalWhileAwayShowsOnceOnAReturnInsideTheWindow() async {
        let replay = replay(unread: [row("new", at: 10)])
        await awayFor(25, replay)
        XCTAssertEqual(shown, ["new"])

        // The next absence starts after the arrival, which therefore is not new to it.
        await awayFor(5, replay, from: 30)
        XCTAssertEqual(shown, ["new"])
    }

    func testNothingShowsWhenTheReturnIsPastTheWindowOfTheArrival() async {
        let replay = replay(unread: [row("late", at: 5)])
        await awayFor(40, replay)
        XCTAssertEqual(shown, [])
    }

    func testAnArrivalLongAfterLeavingWasPushedAndIsNotReplayed() async {
        let replay = replay(unread: [row("pushed", at: 50)])
        await awayFor(55, replay)
        XCTAssertEqual(shown, [])
    }

    func testARowFromBeforeLeavingOrAlreadyReadShowsNothing() async {
        let replay = replay(unread: [row("old", at: -5), row("read", at: 10, read: true)])
        await awayFor(20, replay)
        XCTAssertEqual(shown, [])
    }

    func testAnOlderServerWithoutAWindowNeverReplays() async {
        let replay = replay(unread: [row("new", at: 10)], window: nil)
        await awayFor(20, replay)
        XCTAssertEqual(shown, [])
    }

    func testAFirstLaunchHasNoDepartureToReturnFrom() async {
        let replay = replay(unread: [row("new", at: 10)])
        await replay.returned()
        XCTAssertEqual(shown, [])
    }

    func testInactiveThenBackgroundIsOneAbsence() async {
        let replay = replay(unread: [row("new", at: 20)])
        clock = origin
        replay.left()
        clock = origin.addingTimeInterval(15)
        replay.left()
        clock = origin.addingTimeInterval(25)
        await replay.returned()
        XCTAssertEqual(shown, ["new"])
    }

    func testTheWindowOfAnEventWithAFractionDecodes() throws {
        let json =
            #"{"notification": {"id": "n", "kind": "agent", "title": "t", "body": "", "#
            + #""created_at": "2026-11-17T12:00:00+00:00", "read_at": null, "session_id": null, "#
            + #""session_title": null, "anchor": null, "alert": null, "task_id": null, "task_name": null}, "#
            + #""unread": 1, "in_use": true, "return_window_s": 30.0}"#
        let event = try JSONDecoder().decode(SseNotificationEvent.self, from: Data(json.utf8))
        XCTAssertEqual(event.returnWindowS, 30)
    }
}
