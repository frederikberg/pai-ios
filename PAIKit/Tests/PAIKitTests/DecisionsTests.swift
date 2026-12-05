import XCTest

@testable import PAIKit

/// The decision wire a report's items still carry.
final class DecisionsTests: XCTestCase {

    func testADecisionWithAnUnknownStateAndAnExtraFieldStillDecodes() throws {
        let json = """
            {"id":"i","session_id":"s","session_title":null,"number":4,"title":"t","context":"","recommendation":"yes",
            "options":["yes","no"],"blocks":false,"state":"parked","answer":null,"created_at":"c","updated_at":"u",
            "resolved_at":null,"priority":"high"}
            """
        let decoded = try JSONDecoder().decode(Decision.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.state, .unrecognized("parked"))
        XCTAssertEqual(decoded.number, 4)
    }
}
