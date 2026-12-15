import XCTest

@testable import PAIKit

/// The close reason and time a closed session shows above Resume.
@MainActor
final class CloseNoteTests: XCTestCase {
    private let closedAt = "2026-12-15T14:12:00+00:00"

    func testAnOpenSessionSaysNothingEvenWithTheLastCloseStillOnItsRow() async {
        let row = SessionFixture.make(state: .ready, closedAt: closedAt, closeReason: "idle")
        XCTAssertNil(CloseNote.text(for: row))
    }

    func testACloseNobodyRecordedSaysNothing() async {
        XCTAssertNil(CloseNote.text(for: SessionFixture.make(state: .closed)))
    }

    func testReasonsReadDifferentlyAndAnUnknownOneStillShowsItsTime() async {
        func note(_ reason: String) -> String? {
            CloseNote.text(for: SessionFixture.make(state: .closed, closedAt: closedAt, closeReason: reason))
        }
        XCTAssertNotEqual(note("idle"), note("user"))
        XCTAssertTrue(note("a_reason_from_a_newer_server")?.contains("2026") ?? false)
    }

    func testBothFieldsRideTheStatusEventIntoTheRowAndSurviveTheCopies() async throws {
        let json =
            #"{"status":"active","state":"closed","blocker":null,"closed_at":"2026-12-15T14:12:00+00:00","close_reason":"idle"}"#
        let event = try JSONDecoder().decode(SseStatusEvent.self, from: Data(json.utf8))
        let transcript = TranscriptStore()
        transcript.applySseStatus(sessionId: "s1", event: event)
        XCTAssertEqual(transcript.liveStatus["s1"]?.closeReason, "idle")

        let live = SessionFixture.make(state: .ready).withLiveStatus(
            state: .closed, blocker: nil, turnState: nil, displayState: nil, activityCounts: nil,
            secretGrantable: nil, secretPrompt: nil, liveModel: nil, model: nil, pendingModel: nil,
            closedAt: closedAt, closeReason: "idle")
        XCTAssertEqual(live.withPinnedAt(nil).closeReason, "idle")
        XCTAssertEqual(live.withLastActivityAt(nil).closedAt, closedAt)
    }
}
