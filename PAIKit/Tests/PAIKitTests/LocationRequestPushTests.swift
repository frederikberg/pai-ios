import Foundation
import XCTest

@testable import PAIKit

/// The payload exactly as the backend sends a location request: only that kind may wake the GPS,
/// and only a fix taken around the request ends it.
final class LocationRequestPushTests: XCTestCase {
    func testOnlyTheLocationRequestKindAsksForAFix() {
        XCTAssertTrue(LocationRequestPush.isRequest(["pai_kind": "location_request"]))
        XCTAssertFalse(LocationRequestPush.isRequest([:]))
        XCTAssertFalse(LocationRequestPush.isRequest(["pai_kind": "alarm_stopped", "pai_alarm_id": "a1"]))
    }

    func testAFixFromLongBeforeTheRequestDoesNotAnswerIt() {
        let asked = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(LocationRequestPush.answers(fixTakenAt: asked.addingTimeInterval(4), askedAt: asked))
        XCTAssertTrue(LocationRequestPush.answers(fixTakenAt: asked.addingTimeInterval(-2), askedAt: asked))
        XCTAssertFalse(LocationRequestPush.answers(fixTakenAt: asked.addingTimeInterval(-600), askedAt: asked))
    }
}
