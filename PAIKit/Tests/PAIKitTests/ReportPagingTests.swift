import XCTest

@testable import PAIKit

/// Moving between reports in the reader: the path it pages through, where it goes after a
/// removal, and when a zoomed page hands a drag over to the pager.
@MainActor
final class ReportPagingTests: XCTestCase {
    private func store(_ opened: String, view: ReportListView = .inbox) -> ReportPagingStore {
        ReportPagingStore(openedId: opened, path: ReportPath(rows: ["a", "b", "c", "d"], view: view))
    }

    func testARemovalMovesOnInTheDirectionLastPagedAndFallsBackToTheOtherSide() async {
        let paging = store("b")
        // Before any move: down the list.
        XCTAssertEqual(paging.remove("b"), .advance(to: "c", direction: .older))

        let back = store("c")
        back.move(.newer)
        XCTAssertEqual(back.currentId, "b")
        XCTAssertEqual(back.remove("b"), .advance(to: "a", direction: .newer))
        // Nothing newer than the top: the other side.
        XCTAssertEqual(back.remove("a"), .advance(to: "c", direction: .older))
        XCTAssertEqual(back.remove("c"), .advance(to: "d", direction: .older))
        XCTAssertEqual(back.remove("d"), .exhausted)
    }

    func testARemovedReportIsSkippedAndComesBackInItsPlaceOnUndo() async {
        let paging = store("b")
        XCTAssertEqual(paging.remove("b"), .advance(to: "c", direction: .older))
        XCTAssertEqual(paging.newerId, "a")
        paging.restore("b")
        XCTAssertEqual(paging.newerId, "b")
    }

    func testAReadReportLeftInTheUnreadViewDropsOffThePath() async {
        let paging = store("b", view: .unread)
        paging.move(.older, dropLeft: true)
        XCTAssertEqual(paging.currentId, "c")
        XCTAssertEqual(paging.newerId, "a")
    }

    func testAReportOpenedFromOutsideTheListHasNoNeighbours() async {
        let alone = ReportPagingStore(openedId: "x", path: nil)
        XCTAssertFalse(alone.hasPath)
        XCTAssertNil(alone.olderId)
        XCTAssertFalse(alone.move(.older))
        let stranger = ReportPagingStore(openedId: "x", path: ReportPath(rows: ["a", "b"], view: .inbox))
        XCTAssertFalse(stranger.hasPath, "a path that does not hold the report is no path")
    }

    func testTheReaderDropsAReadReportOnlyInTheUnreadView() async {
        for (view, dropped) in [(ReportListView.unread, true), (.inbox, false)] {
            let api = FakeReportsApi()
            api.detail = DynamicReport(
                id: "b", title: "B", sessionId: nil, sessionTitle: nil, url: "", createdAt: "", updatedAt: "",
                unread: false)
            let reader = ReportReader(
                openedId: "b", path: ReportPath(rows: ["a", "b", "c"], view: view),
                makeStore: { id in ReportViewerStore(reportID: id, api: api, drafts: FakeComposerDrafts()) })
            await reader.prepare("b")
            XCTAssertEqual(reader.current.report?.unread, false, "the fixture report must be read for this test")
            reader.move(.older, via: "test")
            XCTAssertEqual(reader.paging.newerId, dropped ? "a" : "b", view.rawValue)
        }
    }

    func testTheReaderFetchesTwoReportsEitherSideOfTheOneOnScreen() async {
        let api = FakeReportsApi()
        api.detail = DynamicReport(
            id: "x", title: "X", sessionId: nil, sessionTitle: nil, url: "", createdAt: "", updatedAt: "")
        let rows = ["a", "b", "c", "d", "e", "f", "g"]
        let reader = ReportReader(
            openedId: "d", path: ReportPath(rows: rows, view: .inbox),
            makeStore: { id in ReportViewerStore(reportID: id, api: api, drafts: FakeComposerDrafts()) })
        await reader.prepareNeighbours()
        for id in ["b", "c", "e", "f"] {
            XCTAssertNotNil(reader.store(for: id).report, "\(id) is within two of the report on screen")
        }
        for id in ["a", "g"] {
            XCTAssertNil(reader.store(for: id).report, "\(id) is further away than the prefetch reaches")
        }
    }

    func testAZoomedPageHandsOverOnlyFromThePinnedEdgeAndPastTheSlop() {
        XCTAssertEqual(
            ZoomEdgeHandoff.pinnedEdges(zoomScale: 1, offsetX: 0, minOffsetX: 0, maxOffsetX: 0), [],
            "at rest zoom the pager owns sideways drags")
        let pinned = ZoomEdgeHandoff.pinnedEdges(zoomScale: 2, offsetX: 0, minOffsetX: 0, maxOffsetX: 400)
        XCTAssertEqual(pinned, [.leading])
        XCTAssertNil(ZoomEdgeHandoff.handoff(pinned: pinned, translationX: -200, translationY: 0), "away from the edge")
        XCTAssertNil(ZoomEdgeHandoff.handoff(pinned: pinned, translationX: 20, translationY: 0), "inside the slop")
        XCTAssertNil(ZoomEdgeHandoff.handoff(pinned: pinned, translationX: 100, translationY: 90), "mostly vertical")
        let found = ZoomEdgeHandoff.handoff(pinned: pinned, translationX: 100, translationY: 0)
        XCTAssertEqual(found?.edge, .leading)
        XCTAssertEqual(found.map { ZoomEdgeHandoff.direction(for: $0.edge) }, .newer)
    }

    func testThePageSpeaksVersionTwoOnlyAndItsArrowKeysArrive() {
        func message(_ version: Int, _ body: String) -> String {
            #"{"protocol": "pai-report", "version": \#(version), \#(body)}"#
        }
        XCTAssertEqual(ReportProtocol.parse(json: message(2, #""type": "nav", "direction": "next""#)), .nav(.next))
        XCTAssertNil(ReportProtocol.parse(json: message(2, #""type": "nav", "direction": "up""#)))
        XCTAssertNil(ReportProtocol.parse(json: message(1, #""type": "ready""#)), "a version-1 page gets no host")
        XCTAssertEqual(ReportProtocol.parse(json: message(2, #""type": "ready""#)), .ready)
    }
}
