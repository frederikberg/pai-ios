import XCTest

@testable import PAIKit

final class StartGreetingTests: XCTestCase {
    func testANameThatIsMissingOrBlankLeavesNoComma() {
        XCTAssertEqual(StartGreeting.words(hour: 8, displayName: nil), "Good morning")
        XCTAssertEqual(StartGreeting.words(hour: 8, displayName: "  "), "Good morning")
        XCTAssertEqual(StartGreeting.words(hour: 13, displayName: " Anna  Rivers"), "Good afternoon, Anna")
    }

    func testTheNightIsAnEveningOnBothSidesOfMidnight() {
        for hour in [23, 0, 4] { XCTAssertEqual(StartGreeting.words(hour: hour, displayName: nil), "Good evening") }
    }
}
