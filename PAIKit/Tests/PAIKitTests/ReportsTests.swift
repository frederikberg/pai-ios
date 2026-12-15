import XCTest

@testable import PAIKit

/// The Reports app's package side: the wire shape, the host side of the page protocol, the
/// sandbox's decisions, the links that open a report, and the stores.
@MainActor
final class ReportsTests: XCTestCase {

    private func message(_ type: String, _ fields: String = "") -> String {
        """
        {"protocol": "pai-report", "version": 2, "type": "\(type)"\(fields.isEmpty ? "" : ", " + fields)}
        """
    }

    private func json(_ text: String?) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try XCTUnwrap(text).utf8)) as? [String: Any])
    }

    // MARK: Wire

    /// The fixtures follow the backend's wire, so a model that drifts from it fails here before a
    /// phone shows an empty list.
    func testTheFixtureReportsDecode() async throws {
        let list = try JSONDecoder().decode(
            DynamicReportsResponse.self, from: PaiFixtures.data(PaiFixtures.dynamicReports))
        XCTAssertEqual(list.reports.map(\.kind), [.session, .pai])
        XCTAssertEqual(list.facets?.families.first?.family, "security")
        let one = try JSONDecoder().decode(
            DynamicReportResponse.self, from: PaiFixtures.data(PaiFixtures.dynamicReportDetail))
        XCTAssertEqual(one.report.items?.map(\.kind), [.decision, .act])
        XCTAssertEqual(one.report.items?.first?.decision?.reportId, PaiFixtures.reportFixtureID)
    }

    func testTheFixtureRoutesAnswerTheScreensRequests() async {
        for (method, path) in [
            ("GET", "/api/dynamic-reports"), ("GET", "/api/dynamic-reports/anything"),
            ("GET", "/api/dynamic-reports/anything/page"), ("POST", "/api/dynamic-reports/anything/archive"),
            ("POST", "/api/dynamic-reports/anything/read"), ("POST", "/api/dynamic-reports/anything/viewed"),
            ("PUT", "/api/dynamic-reports/anything/items/k"),
        ] {
            XCTAssertEqual(PaiFixtureURLProtocol.route(method: method, path: path).status, 200, path)
        }
    }

    // MARK: The page protocol

    /// The page is untrusted: only well-formed messages of this protocol, within their limits, reach
    /// the host.
    func testOnlyWellFormedMessagesWithinTheirLimitsParse() async {
        XCTAssertEqual(
            ReportProtocol.parse(json: message("pick", #""key": "k", "answer": null"#)), .pick(key: "k", answer: nil))
        XCTAssertEqual(
            ReportProtocol.parse(json: message("act", #""key": "k", "action": "dismiss", "note": null"#)),
            .act(key: "k", action: .dismiss, note: nil))
        for bad in [
            message("pick", #""key": "k", "answer": "   ""#), message("vote", #""key": "k", "value": 2"#),
            message("act", #""key": "k", "action": "send""#), message("answers", #""answers": {}"#),
            message("add-to-message", #""text": "x""#), message("pick", #""answer": "yes""#),
            #"{"protocol": "other", "version": 1, "type": "ready"}"#,
            message("pick", #""key": "k", "answer": "\#(String(repeating: "a", count: 4001))""#),
        ] {
            XCTAssertNil(ReportProtocol.parse(json: bad), bad.prefix(80).description)
        }
    }

    /// A page published before the report kit is read-only: the screen says so, and what it posts
    /// changes nothing on the server.
    func testAPagePublishedBeforeTheKitIsReadOnly() async throws {
        let api = FakeReportsApi()
        api.detail = report("r1", format: .page, items: [openItem("q", label: "D9")])
        let store = ReportViewerStore(reportID: "r1", api: api, drafts: FakeComposerDrafts())
        await store.load()
        XCTAssertNotNil(store.notice, "the screen says it is read-only")
        XCTAssertNil(store.receive(json: message("pick", #""key": "q", "answer": "yes""#)))
        XCTAssertEqual(store.itemStates, [:])
        XCTAssertEqual(api.picks.count, 0)
    }

    // MARK: The sandbox

    func testTheContentRulesBlockTheNetworkExceptTheFontHosts() async throws {
        let rules = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(ReportSandbox.contentRules.utf8)) as? [[String: Any]])
        let actions = rules.compactMap { ($0["action"] as? [String: String])?["type"] }
        XCTAssertEqual(actions, ["block", "block", "ignore-previous-rules", "ignore-previous-rules"])
        let filters = rules.compactMap { ($0["trigger"] as? [String: String])?["url-filter"] }
        XCTAssertEqual(filters[0], "^https?://")
        XCTAssertEqual(filters[2], #"^https://fonts\.googleapis\.com/"#)
        XCTAssertEqual(filters[3], #"^https://fonts\.gstatic\.com/"#)
        XCTAssertFalse(filters.contains { $0.contains("|") }, "a url-filter has no alternation")
    }

    func testALinkLeavesThePageOnlyWhenTappedAndConfirmed() async {
        let web = URL(string: "https://example.com/x")!
        XCTAssertEqual(ReportSandbox.decide(url: web, isTappedLink: true), .confirmOpening(web))
        XCTAssertEqual(ReportSandbox.decide(url: web, isTappedLink: false), .cancel, "a script's redirect")
        XCTAssertEqual(ReportSandbox.decide(url: URL(string: "about:blank#top"), isTappedLink: true), .allow)
        XCTAssertEqual(ReportSandbox.decide(url: nil, isTappedLink: false), .allow)
        for odd in ["javascript:alert(1)", "mailto:a@b.c", "tel:123", "file:///etc/passwd", "pai://session/x"] {
            XCTAssertEqual(ReportSandbox.decide(url: URL(string: odd), isTappedLink: true), .cancel, odd)
        }
    }

    func testAHostMessageArrivesAsAnEventFromTheWindowItself() async {
        XCTAssertEqual(ReportSandbox.deliveryScript(messageJSON: "{}"), "window.postMessage({}, '*');")
    }

    /// The page posts to the handler itself; every type the protocol documents, and every one the
    /// fixture page posts, is one the parser reads.
    func testEveryMessageAPagePostsReachesTheHost() async throws {
        let samples = [
            "ready": "", "position": #""y": 0, "progress": 0.5"#, "pick": #""key": "k", "answer": "yes""#,
            "vote": #""key": "k", "value": -1"#, "act": #""key": "k", "action": "todo", "note": null"#,
            "blocks": #""blocks": ["a1"]"#, "nav": #""direction": "prev""#,
        ]
        let posted = try NSRegularExpression(pattern: #"type: '([a-z-]+)'"#)
        let page = PaiFixtures.dynamicReportPage
        let fromThePage = posted.matches(in: page, range: NSRange(page.startIndex..., in: page)).compactMap {
            Range($0.range(at: 1), in: page).map { String(page[$0]) }
        }
        XCTAssertTrue(fromThePage.contains("pick"), "the fixture page answers through the host")
        XCTAssertTrue(page.contains("messageHandlers.\(ReportSandbox.messageHandlerName)"))
        for type in Set(samples.keys).union(fromThePage) {
            XCTAssertNotNil(ReportProtocol.parse(json: message(type, samples[type] ?? "")), type)
        }
    }

    // MARK: Links

    func testALinkOnTheBackendHostOpensTheReport() async {
        func parse(_ string: String, host: String? = "pai.example.com") -> ReportLink? {
            ReportLink.parse(URL(string: string)!, backendHost: host)
        }
        let id = "5d3f7b20-0000-4a6e-9c1d-7e5a2b6f0d77"
        XCTAssertEqual(parse("https://pai.example.com/apps/reports/\(id)"), .report(id: id))
        XCTAssertEqual(parse("https://pai.example.com/apps/reports"), .list)
        XCTAssertNil(parse("https://evil.example.org/apps/reports/\(id)"))
        XCTAssertNil(parse("http://pai.example.com/apps/reports/\(id)"))
        XCTAssertNil(parse("https://pai.example.com/apps/reports/\(id)", host: nil))
        XCTAssertNil(parse("https://pai.example.com/apps/reports/a%2Fb"))
        XCTAssertNil(parse("https://pai.example.com/apps/reports/a/b"))
        XCTAssertNil(parse("https://pai.example.com/apps/notes/\(id)"))
    }

    func testAUniversalLinkAndTheCustomSchemeOpenTheSameScreens() async {
        let id = "5d3f7b20-0000-4a6e-9c1d-7e5a2b6f0d77"
        XCTAssertEqual(
            DeepLink.from(webURL: URL(string: "https://pai.example.com/apps/reports/\(id)")!), .reports(id: id))
        XCTAssertEqual(DeepLink.from(webURL: URL(string: "https://pai.example.com/apps/reports")!), .reports(id: nil))
        XCTAssertNil(DeepLink.from(webURL: URL(string: "https://pai.example.com/apps/reports/-/x")!))
        XCTAssertEqual(DeepLink.from(url: URL(string: "pai://reports/\(id)")!), .reports(id: id))
        XCTAssertEqual(DeepLink.from(url: URL(string: "pai://reports")!), .reports(id: nil))
        XCTAssertEqual(DeepLink.reports(id: id).url, URL(string: "pai://reports/\(id)"))
        XCTAssertEqual(DeepLink.reports(id: id).routes, [.reports, .report(id: id)])
        XCTAssertEqual(DeepLink.reports(id: nil).routes, [.reports])
    }

    func testReportsAreOpenToGuestsAndPutAwayAtNight() async {
        XCTAssertTrue(Capabilities(role: .guest).canOpenReports)
        XCTAssertTrue(Capabilities(role: .owner).canOpenReports)
        XCTAssertFalse(Capabilities.unknown.canOpenReports)
        let entry = AppRegistry.all.first { $0.id == "reports" }
        XCTAssertEqual(entry?.route, .reports)
        XCTAssertEqual(entry?.isNightBlocked, true)
    }

    func testAReportOpenedFromASessionLeavesTheSessionUnderneath() async {
        let router = Router(gate: .ready)
        router.push(.session(id: "s1"))
        router.surface(.report(id: "r1"))
        XCTAssertEqual(router.path, [.session(id: "s1"), .report(id: "r1")])
        XCTAssertEqual(router.openSessionID, "s1")
        router.surface(.report(id: "r1"))
        XCTAssertEqual(router.path.count, 2, "a link tapped twice does not stack two")
    }

    // MARK: Viewer store

    /// A pick is stored on the item, not written into a draft, and the page hears the item's new
    /// state naming that key; once its line is in the owner's draft, the page sees it there.
    func testAPickIsStoredOnTheItemAndThePageSeesItsLineInTheMessage() async throws {
        let api = FakeReportsApi()
        api.detail = report("r1", items: [openItem("q", label: "D9"), openItem("warm", label: "S4", kind: .act)])
        let drafts = FakeComposerDrafts()
        drafts.texts["s1"] = "Looks good."
        let store = ReportViewerStore(reportID: "r1", api: api, drafts: drafts)
        await store.load()
        var delivered: [String] = []
        store.deliver = { delivered.append($0) }

        let opening = try json(store.receive(json: message("ready")))
        XCTAssertEqual(opening["type"] as? String, "init")
        XCTAssertNil(store.receive(json: message("pick", #""key": "q", "answer": "yes""#)))
        await waitUntil { !delivered.isEmpty }
        XCTAssertEqual(api.picks.first?.pick, "yes")
        XCTAssertEqual(drafts.texts["s1"], "Looks good.", "a pick never touches the draft")
        let state = try XCTUnwrap((try json(delivered.last)["items"] as? [String: [String: Any]])?["q"])
        XCTAssertEqual(state["pick"] as? String, "yes")
        XCTAssertEqual(state["in_message"] as? Bool, false)

        drafts.texts["s1"] = AddToMessage.apply(store.openItems, to: "Looks good.")
        XCTAssertEqual(drafts.texts["s1"], "Looks good.\nD9: yes\n")
        XCTAssertEqual(store.itemStates["q"]?.inMessage, true)
        drafts.texts["s1"] = "Looks good."
        XCTAssertEqual(store.itemStates["q"]?.inMessage, false, "deleting the line takes it out of the message")
    }

    /// Todo with words in the Other field stores them as the pick first, so the todo carries them;
    /// a refused write tells the page instead of leaving the tap unanswered.
    func testTodoCarriesTheOtherTextAndARefusalIsDeliveredAsFailed() async throws {
        let api = FakeReportsApi()
        api.detail = report("r1", items: [openItem("warm", label: "S4", kind: .act)])
        let store = ReportViewerStore(reportID: "r1", api: api, drafts: FakeComposerDrafts())
        await store.load()
        var delivered: [String] = []
        store.deliver = { delivered.append($0) }

        _ = store.receive(json: message("act", #""key": "warm", "action": "todo", "note": "only on Friday""#))
        await waitUntil { !delivered.isEmpty }
        XCTAssertEqual(api.picks.map(\.pick), ["only on Friday"])
        XCTAssertEqual(api.actions, ["todo"])

        api.itemError = PaiError.transport("offline")
        _ = store.receive(json: message("act", #""key": "warm", "action": "dismiss", "note": null"#))
        await waitUntil { delivered.count == 2 }
        XCTAssertEqual(try json(delivered.last)["type"] as? String, "failed")
    }

    /// A pick the server cannot take (a restart) stays on the page, the page is told it is not saved
    /// yet, and once the server answers the page holds the saved pick and no error.
    func testAPickTheServerCannotTakeIsKeptAndRetriedUntilItLands() async throws {
        let api = FakeReportsApi()
        api.detail = report("r1", items: [openItem("q", label: "D9")])
        api.pickErrors = [PaiError.http(statusCode: 503, reason: "service unavailable"), PaiError.transport("offline")]
        let saver = PickSaver(send: { id, pick in try await api.pickOpenItem(id: id, pick: pick) }, pause: { _ in })
        let store = ReportViewerStore(reportID: "r1", api: api, drafts: FakeComposerDrafts(), pickSaver: saver)
        await store.load()
        var delivered: [[String: Any]] = []
        store.deliver = { delivered.append((try? self.json($0)) ?? [:]) }

        _ = store.receive(json: message("pick", #""key": "q", "answer": "my own words""#))
        await waitUntil { delivered.last?["type"] as? String == "items" && api.picks.count == 1 }
        XCTAssertEqual(api.picks.first?.pick, "my own words")
        XCTAssertEqual(delivered.filter { $0["type"] as? String == "failed" }.count, 2, "told on each failed try")
        XCTAssertNil(saver.pending(for: "i-q"))
        let state = try XCTUnwrap((delivered.last?["items"] as? [String: [String: Any]])?["q"])
        XCTAssertEqual(state["pick"] as? String, "my own words")
        XCTAssertEqual(store.itemStates["q"]?.pick, "my own words")
    }

    /// Opening marks the report read at once; leaving records the time on screen with the furthest
    /// share reached; a report the reader marked unread stays unread when he leaves.
    func testOpeningMarksReadAndLeavingRecordsTheTimeUnlessMarkedUnread() async throws {
        let api = FakeReportsApi()
        api.detail = report("r1", version: 3)
        var now = Date(timeIntervalSince1970: 0)
        let store = ReportViewerStore(reportID: "r1", api: api, drafts: FakeComposerDrafts(), clock: { now })
        await store.load()
        store.appeared()
        await waitUntil { api.reads.count == 1 }
        XCTAssertEqual(api.reads.first?.version, 3)
        _ = store.receive(json: message("position", #""y": 900, "progress": 0.6"#))
        _ = store.receive(json: message("position", #""y": 100, "progress": 0.3"#))
        now = now.addingTimeInterval(42)
        await store.leave()
        XCTAssertEqual(api.viewed, [42])
        XCTAssertEqual(api.viewedProgress, [0.6], "the furthest share reached, not the last")
        XCTAssertEqual(api.reads.count, 1, "read once")

        let again = ReportViewerStore(reportID: "r1", api: api, drafts: FakeComposerDrafts())
        await again.load()
        _ = await again.markUnread()
        again.appeared()
        await again.leave()
        XCTAssertEqual(api.reads.count, 1, "marked unread, not read again")
    }

    /// The page posts its block fingerprints after the read that opening counted: a second read of
    /// the same version carries them, once, and not for a report the reader marked unread.
    func testBlocksPostedAfterTheFirstReadAreFiledWithASecondRead() async throws {
        let api = FakeReportsApi()
        api.detail = report("r1", version: 3)
        let store = ReportViewerStore(reportID: "r1", api: api, drafts: FakeComposerDrafts())
        await store.load()
        store.appeared()
        await waitUntil { api.reads.count == 1 }
        XCTAssertNil(api.reads[0].blocks)
        _ = store.receive(json: message("blocks", #""blocks": ["a1", "b2"]"#))
        await waitUntil { api.reads.count == 2 }
        XCTAssertEqual(api.reads[1].version, 3)
        XCTAssertEqual(api.reads[1].blocks, ["a1", "b2"])
        await store.leave()
        XCTAssertEqual(api.reads.count, 2, "no third read")

        let unread = ReportViewerStore(reportID: "r1", api: api, drafts: FakeComposerDrafts())
        await unread.load()
        unread.appeared()
        await waitUntil { api.reads.count == 3 }
        _ = await unread.markUnread()
        _ = unread.receive(json: message("blocks", #""blocks": ["a1"]"#))
        await unread.leave()
        XCTAssertEqual(api.reads.count, 3, "marked unread stays unread")
    }

    // MARK: List store

    func testTheListIsNewestFirstAndItsViewAndTypesAreKeptOnTheDevice() async throws {
        let api = FakeReportsApi()
        api.list = [report("a", unread: false), report("b", unread: true), report("c", unread: false)]
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "reports-test-\(UUID().uuidString)"))
        let store = ReportListStore(api: api, storage: defaults)
        await store.setQuery(ReportListQuery(text: "disk", view: .archive, types: ["pai", "security"]))
        XCTAssertEqual(store.shown.map(\.id), ["a", "b", "c"], "the server's order: what the reader pages through")
        XCTAssertEqual(
            Set(api.queries.last?.queryItems.map { "\($0.name)=\($0.value ?? "")" } ?? []),
            ["q=disk", "view=archive", "types=pai,security"])

        let restored = ReportListStore(api: api, storage: defaults)
        XCTAssertEqual(restored.query, ReportListQuery(view: .archive, types: ["pai", "security"]))
    }

    func testReadingTheListAgainKeepsTheOlderPagesTheReaderLoaded() async {
        let api = FakeReportsApi()
        api.paged = true
        api.list = (0..<250).map {
            report("r\($0)", created: String(format: "2026-11-26T18:%02d:%02d+00:00", $0 / 60, $0 % 60))
        }
        let store = ReportListStore(api: api)
        await store.load()
        await store.loadMore()
        await store.loadMore()
        XCTAssertEqual(store.shown.count, 250)

        await store.load()
        XCTAssertEqual(store.shown.map(\.id), api.list.map(\.id), "the same rows, in the same order, after the reread")
        XCTAssertFalse(store.hasMore)

        var other = store.query
        other.view = .archive
        await store.setQuery(other)
        XCTAssertEqual(store.shown.count, 100, "another view starts from its first page")
        XCTAssertTrue(store.hasMore)
    }

    func testTheTypeChipIsAPaiReportsFamilyOrSession() {
        func make(_ kind: DynamicReportKind, slug: String?, family: String?) -> DynamicReport {
            DynamicReport(
                id: "r", title: "T", sessionId: nil, sessionTitle: nil, url: "https://x/apps/reports/r",
                createdAt: "2026-11-26T18:30:00+00:00", updatedAt: "2026-11-26T18:30:00+00:00", kind: kind,
                slug: slug, family: family)
        }
        XCTAssertEqual(make(.pai, slug: "ai-news", family: "ai").typeChip, "ai")
        XCTAssertEqual(make(.pai, slug: "solo", family: nil).typeChip, "solo")
        XCTAssertEqual(make(.pai, slug: nil, family: nil).typeChip, "PAI")
        XCTAssertEqual(make(.session, slug: nil, family: nil).typeChip, "Session")
    }

    // MARK: Helpers

    private func report(
        _ id: String, created: String = "2026-11-26T18:30:00+00:00", format: DynamicReportFormat = .content,
        version: Int = 1, unread: Bool = false, items: [ReportItem] = [], answers: [String: PaiJSONValue]? = nil
    ) -> DynamicReport {
        DynamicReport(
            id: id, title: "T \(id)", sessionId: "s1", sessionTitle: "Session", url: "https://x/apps/reports/\(id)",
            createdAt: created, updatedAt: created, format: format, version: version, unread: unread, items: items,
            answers: answers, owner: OpenItemOwner(kind: .session, sessionId: "s1", sessionTitle: "Session"))
    }

    private func openItem(_ key: String, label: String, kind: OpenItemKind = .decision) -> ReportItem {
        ReportItem(
            key: key, kind: kind == .act ? .act : .decision, title: "Q",
            item: OpenItem(id: "i-\(key)", kind: kind, label: label, title: "Q", reportKey: key))
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(condition(), "timed out")
    }
}

@MainActor
final class FakeComposerDrafts: ComposerDrafts {
    var texts: [String: String] = [:]
    func draftText(for key: String) -> String { texts[key] ?? "" }
    func setDraftText(key: String, text: String) { texts[key] = text }
}

final class FakeReportsApi: DynamicReportsApiClient, @unchecked Sendable {
    var list: [DynamicReport] = []
    var queries: [ReportListQuery] = []
    var detail: DynamicReport?
    var itemError: Error?
    var viewed: [Int] = []
    var viewedProgress: [Double?] = []
    var reads: [(version: Int, blocks: [String]?)] = []

    /// Serves `list` a page at a time by `before` (each report's `createdAt` is the cursor) instead of whole.
    var paged = false

    func listDynamicReports(_ query: ReportListQuery, before: String?) async throws -> DynamicReportsResponse {
        queries.append(query)
        guard paged else { return DynamicReportsResponse(reports: list) }
        let start = before.flatMap { cursor in list.firstIndex { $0.createdAt == cursor } }.map { $0 + 1 } ?? 0
        return DynamicReportsResponse(reports: Array(list[start...].prefix(ReportListStore.pageSize)))
    }
    func getDynamicReport(id: String) async throws -> DynamicReport { try XCTUnwrap(detail) }
    func getDynamicReportPage(id: String) async throws -> String { "<html>page</html>" }
    func deleteDynamicReport(id: String) async throws {}
    func markDynamicReportRead(id: String, version: Int, blocks: [String]?) async throws -> DynamicReport {
        reads.append((version, blocks))
        return try XCTUnwrap(detail)
    }
    func markDynamicReportUnread(id: String) async throws -> DynamicReport { try XCTUnwrap(detail) }
    func markAllDynamicReportsRead() async throws {}
    func recordDynamicReportViewed(id: String, seconds: Int, version: Int?, progress: Double?) async throws {
        viewed.append(seconds)
        viewedProgress.append(progress)
    }
    func putReportItemVote(reportId: String, key: String, vote: Int) async throws -> ReportItem {
        if let itemError { throw itemError }
        return ReportItem(key: key, kind: .topic, title: "x", vote: vote)
    }
    func setDynamicReportArchived(id: String, archived: Bool) async throws -> DynamicReport {
        try XCTUnwrap(detail).replacing(archived: archived)
    }
    var picks: [(id: String, pick: String?)] = []
    var actions: [String] = []
    /// Errors the next pick writes fail with, one each, before one succeeds.
    var pickErrors: [Error] = []
    func pickOpenItem(id: String, pick: String?) async throws -> OpenItem {
        if !pickErrors.isEmpty { throw pickErrors.removeFirst() }
        if let itemError { throw itemError }
        picks.append((id, pick))
        return OpenItem(id: id, label: "D9", title: "Q", pick: pick)
    }
    private func act(_ action: String, _ id: String, state: OpenItemState) throws -> OpenItem {
        if let itemError { throw itemError }
        actions.append(action)
        return OpenItem(id: id, label: "S4", title: "Q", state: state)
    }
    func todoOpenItem(id: String) async throws -> OpenItem { try act("todo", id, state: .todo) }
    func dismissOpenItem(id: String) async throws -> OpenItem { try act("dismiss", id, state: .dismissed) }
    func reopenOpenItem(id: String) async throws -> OpenItem { try act("reopen", id, state: .open) }
}

/// A weekly review filed into the Reports app has no note: the Me overview still decodes, and the
/// review opens the report.
final class MeReviewReportTests: XCTestCase {
    func testAReviewWithoutANoteOpensItsReport() throws {
        let json =
            #"{"title": "Week 49 review", "report_id": "r1", "note_id": null, "week": 49, "compass_session_id": null}"#
        let review = try JSONDecoder().decode(MeReview.self, from: Data(json.utf8))
        XCTAssertEqual(review.route, .report(id: "r1"))
        XCTAssertEqual(MeReview(title: "old", noteId: "n1").route, .note(id: "n1"))
    }
}
