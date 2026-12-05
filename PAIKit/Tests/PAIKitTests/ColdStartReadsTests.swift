import XCTest

@testable import PAIKit

/// The reads that depend on who is signed in (reply cards, the slot's reports) wait for `/api/me`
/// instead of being dropped at a cold start, and the slot's reports come from their own route.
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

    private final class SlotApi: SlotReportsApiClient, @unchecked Sendable {
        var served: [DynamicReport] = []
        func listSlotReports() async throws -> DynamicReportsResponse { DynamicReportsResponse(reports: served) }
    }

    private func parked(_ id: String) -> DynamicReport {
        DynamicReport(
            id: id, title: "T \(id)", sessionId: nil, sessionTitle: nil, url: "https://x/apps/reports/\(id)",
            createdAt: "2026-11-26T18:30:00+00:00", updatedAt: "2026-11-26T18:30:00+00:00", format: .content,
            version: 1, unread: false, items: [], answers: nil, owner: OpenItemOwner(kind: .new))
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

    func testTheSlotsReportsComeFromTheirOwnListWhateverTheReportsFilter() async {
        let api = SlotApi()
        api.served = [parked("a"), parked("b")]
        let store = SlotReportsStore(
            api: api, capabilities: { Capabilities(role: .guest) }, awaitKnown: {})
        await store.refresh()
        XCTAssertEqual(store.reports.map(\.id), ["a", "b"])
        let slot = SlotContents(items: [], reports: store.reports)
        XCTAssertEqual(slot.reports.map(\.id), ["a", "b"], "a parked report with no open item is still listed")
        XCTAssertEqual(SlotTakeover.line(items: [], reports: store.reports), "Takes over: 2 reports")
    }
}
