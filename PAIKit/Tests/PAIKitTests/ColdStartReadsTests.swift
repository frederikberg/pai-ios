import XCTest

@testable import PAIKit

/// The reads that depend on who is signed in (reply cards) wait for `/api/me` instead of being
/// dropped at a cold start.
@MainActor
final class ColdStartReadsTests: XCTestCase {

    private final class Role {
        var capabilities = Capabilities.unknown
    }

    private final class IdleOpenItemsApi: OpenItemsApiClient, @unchecked Sendable {
        func getOpenItems() async throws -> OpenItemsResponse { OpenItemsResponse(items: []) }
        func pickOpenItem(id: String, pick: String?) async throws -> OpenItem { throw PaiError.transport("unused") }
        func dismissOpenItem(id: String) async throws -> OpenItem { throw PaiError.transport("unused") }
        func todoOpenItem(id: String) async throws -> OpenItem { throw PaiError.transport("unused") }
        func answerDecision(
            sessionId: String, number: Int, answer: String, updatedAt: String, clientMessageId: String
        ) async throws {}
        func reopenOpenItem(id: String) async throws -> OpenItem { throw PaiError.transport("unused") }
        func transferOpenItem(id: String, to target: TransferTarget) async throws -> OpenItem {
            throw PaiError.transport("unused")
        }
        func transferDynamicReport(id: String, to target: TransferTarget) async throws -> DynamicReport {
            throw PaiError.transport("unused")
        }
    }

    private final class SessionItemsApi: SessionItemsApiClient, @unchecked Sendable {
        var reads = 0
        func getSessionItems(sessionId: String) async throws -> OpenItemsResponse {
            reads += 1
            return OpenItemsResponse(items: [OpenItem(id: "i1", label: "D1", number: 1, title: "Q")])
        }
    }

    func testAReplysCardsLoadOnceTheRoleIsKnownNotOnlyOnTheNextEvent() async {
        let role = Role()
        let api = SessionItemsApi()
        let openItems = OpenItemsStore(api: IdleOpenItemsApi(), capabilities: { role.capabilities })
        let store = SessionItemsStore(
            api: api, openItems: openItems, capabilities: { role.capabilities },
            awaitKnown: { role.capabilities = Capabilities(role: .owner) })
        XCTAssertNil(store.items(ofSession: "s"))
        await store.watch(sessionId: "s")
        XCTAssertEqual(api.reads, 1)
        XCTAssertEqual(store.items(ofSession: "s")?.count, 1)
    }

    func testAnUnknownRoleThatNeverAnswersReadsNothing() async {
        let role = Role()
        let api = SessionItemsApi()
        let openItems = OpenItemsStore(api: IdleOpenItemsApi(), capabilities: { role.capabilities })
        let store = SessionItemsStore(
            api: api, openItems: openItems, capabilities: { role.capabilities }, awaitKnown: {})
        await store.watch(sessionId: "s")
        XCTAssertEqual(api.reads, 0)
        XCTAssertNil(store.items(ofSession: "s"))
    }
}
