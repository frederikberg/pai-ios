import Foundation
import XCTest

@testable import PAIKit

@MainActor
final class HermesSpendTests: XCTestCase {
    func testCallsWithoutAPriceAreNeverShownAsZeroDollars() async {
        let none = SpendDisplay.describe(HermesSpend(calls: 4, unpricedCalls: 4, costUsd: 0))
        XCTAssertFalse(none.label.contains("$"))
        let part = SpendDisplay.describe(HermesSpend(calls: 10, unpricedCalls: 3, costUsd: 1.5))
        XCTAssertTrue(part.label.contains("unpriced"))
        XCTAssertTrue(part.detail.contains("3 have no known price"))
    }

    func testABatchWithoutSpendKeepsTheLastOneAndSessionsStayApart() async throws {
        let decoder = JSONDecoder()
        let initEvent = try decoder.decode(
            SseInitEvent.self,
            from: Data(
                #"{"entries":[],"cursor":null,"has_more":false,"session_tokens":1200,"hermes_spend":{"calls":3,"unpriced_calls":0,"cost_usd":0.42}}"#
                    .utf8))
        let batch = try decoder.decode(
            SseBatchEvent.self, from: Data(#"{"entries":[],"session_tokens":1300,"hermes_spend":null}"#.utf8))

        let store = TranscriptStore()
        store.applySseInit(sessionId: "a", event: initEvent)
        store.applySseBatch(sessionId: "a", event: batch)
        store.applySseBatch(sessionId: "b", event: batch)

        XCTAssertEqual(store.hermesSpend["a"], HermesSpend(calls: 3, unpricedCalls: 0, costUsd: 0.42))
        XCTAssertNil(store.hermesSpend["b"])
    }
}
