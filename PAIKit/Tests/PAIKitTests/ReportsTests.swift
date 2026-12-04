import XCTest

@testable import PAIKit

/// The Reports app's package side: the wire shape, the host side of the page protocol, the
/// sandbox's decisions, the links that open a report, and the stores.
@MainActor
final class ReportsTests: XCTestCase {

    private func message(_ type: String, _ fields: String = "") -> String {
        """
        {"protocol": "pai-report", "version": 1, "type": "\(type)"\(fields.isEmpty ? "" : ", " + fields)}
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
        let open = try JSONDecoder().decode(
            OpenReportItemsResponse.self, from: PaiFixtures.data(PaiFixtures.openReportItems))
        XCTAssertEqual(open.items.first?.item.kind, .act)
        // The list names the report's session, so no detail read is needed to find its draft.
        XCTAssertEqual(open.items.first?.report.sessionId, "305df4d3-1554-4fc3-be04-39a354a9e619")
    }

    func testTheFixtureRoutesAnswerTheScreensRequests() async {
        for (method, path) in [
            ("GET", "/api/dynamic-reports"), ("GET", "/api/dynamic-reports/anything"),
            ("GET", "/api/dynamic-reports/anything/page"), ("GET", "/api/dynamic-reports/items"),
            ("POST", "/api/dynamic-reports/anything/read"), ("POST", "/api/dynamic-reports/anything/viewed"),
            ("PUT", "/api/dynamic-reports/anything/items/k"), ("POST", "/api/dynamic-reports/anything/continue"),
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

    /// A page published before the report kit is read-only: it is told there is no session and no
    /// composer, and whatever it sends changes nothing.
    func testAPagePublishedBeforeTheKitIsReadOnly() async throws {
        let api = FakeReportsApi()
        api.detail = report("r1", format: .page, answers: ["d1": .string("B")])
        let drafts = FakeComposerDrafts()
        let store = ReportViewerStore(
            reportID: "r1", api: api, drafts: drafts, decisions: nil, sessionLoads: { _ in true })
        await store.load()

        let initMessage = try json(store.receive(json: message("ready")))
        XCTAssertEqual(initMessage["composer"] as? Bool, false)
        XCTAssertTrue(initMessage["session"] is NSNull)
        XCTAssertEqual((initMessage["answers"] as? [String: String])?["d1"], "B")
        XCTAssertNotNil(store.notice, "the screen says it is read-only")
        XCTAssertNil(store.receive(json: message("pick", #""key": "k", "answer": "yes""#)))
        XCTAssertEqual(drafts.texts, [:])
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

    func testTheBridgeForwardsOnlyThePagesMessagesOfThisProtocol() async {
        XCTAssertTrue(ReportSandbox.bridgeScript.contains("messageHandlers.paiReport"))
        XCTAssertTrue(ReportSandbox.bridgeScript.contains("event.source !== window"))
        XCTAssertTrue(ReportSandbox.bridgeScript.contains("'pai-report'"))
        XCTAssertFalse(ReportSandbox.bridgeScript.contains("'init'"), "the host's own messages stay in the page")
        XCTAssertEqual(ReportSandbox.deliveryScript(messageJSON: "{}"), "window.postMessage({}, '*');")
    }

    /// A message the bridge does not forward never reaches the host, so the bar would never learn
    /// of the page's answers. Every type the protocol documents, and every one the fixture page
    /// posts, is one the bridge hands over and the parser reads.
    func testEveryMessageAPagePostsReachesTheHost() async throws {
        let samples = [
            "ready": "", "position": #""y": 0, "progress": 0.5"#, "pick": #""key": "k", "answer": "yes""#,
            "vote": #""key": "k", "value": -1"#, "act": #""key": "k", "action": "todo", "note": null"#,
            "blocks": #""blocks": ["a1"]"#,
        ]
        let posted = try NSRegularExpression(pattern: #"type: '([a-z-]+)'"#)
        let page = PaiFixtures.dynamicReportPage
        let fromThePage = posted.matches(in: page, range: NSRange(page.startIndex..., in: page)).compactMap {
            Range($0.range(at: 1), in: page).map { String(page[$0]) }
        }
        XCTAssertTrue(fromThePage.contains("pick"), "the fixture page answers through the host")
        for type in Set(samples.keys).union(fromThePage) {
            XCTAssertTrue(ReportSandbox.bridgeScript.contains("'\(type)'"), "\(type) is not forwarded")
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

    /// A tap on a decision writes its short line into its session's draft, after what is typed,
    /// and is answered with the item's state, naming that key; removing the line opens it again.
    func testAPickWritesTheLineAndIsAnsweredWithTheItemsState() async throws {
        let api = FakeReportsApi()
        api.detail = report(
            "r1", items: [decisionItem("q", number: 9), actItem("warm", title: "Warm the build cache now")])
        let drafts = FakeComposerDrafts()
        drafts.texts["s1"] = "Looks good."
        let store = ReportViewerStore(
            reportID: "r1", api: api, drafts: drafts, decisions: nil, sessionLoads: { _ in true })
        await store.load()

        let opening = try json(store.receive(json: message("ready")))
        XCTAssertEqual((opening["can"] as? [String: Bool])?["send"], true)

        let reply = try json(store.receive(json: message("pick", #""key": "q", "answer": "yes""#)))
        XCTAssertEqual(reply["type"] as? String, "items")
        let state = try XCTUnwrap((reply["items"] as? [String: [String: Any]])?["q"])
        XCTAssertEqual(state["state"] as? String, "drafted")
        XCTAssertEqual(state["pick"] as? String, "yes")
        XCTAssertEqual(state["label"] as? String, "D9")
        _ = store.receive(json: message("pick", #""key": "warm", "answer": "do it""#))
        XCTAssertEqual(drafts.texts["s1"], "Looks good.\nD9: yes\nDo (Warm the build cache…): do it\n")

        drafts.texts["s1"] = "Looks good."
        XCTAssertEqual(store.itemStates["q"]?.state, "open")
        XCTAssertEqual(store.itemStates["warm"]?.state, "open")
    }

    /// Without a session to write to, or for a decision no longer open, the page hears why.
    func testAPickThatCannotBeCarriedOutIsAnsweredWithFailed() async throws {
        let api = FakeReportsApi()
        api.detail = report("r1", items: [decisionItem("q", number: 9, state: .answered)])
        let drafts = FakeComposerDrafts()
        let store = ReportViewerStore(
            reportID: "r1", api: api, drafts: drafts, decisions: nil, sessionLoads: { _ in true })
        await store.load()
        let reply = try json(store.receive(json: message("pick", #""key": "q", "answer": "yes""#)))
        XCTAssertEqual(reply["type"] as? String, "failed")
        XCTAssertEqual(reply["key"] as? String, "q")
        XCTAssertEqual(drafts.texts, [:])
    }

    /// Todo on an item whose line is in the message takes the line out, and a refused write tells
    /// the page instead of leaving the tap unanswered.
    func testTodoTakesTheLineOutAndARefusalIsDeliveredAsFailed() async throws {
        let api = FakeReportsApi()
        api.detail = report("r1", items: [actItem("warm", title: "Warm the cache")])
        api.itemError = PaiError.transport("offline")
        let drafts = FakeComposerDrafts()
        drafts.texts["s1"] = "Hi\nDo (Warm the cache): do it"
        let store = ReportViewerStore(
            reportID: "r1", api: api, drafts: drafts, decisions: nil, sessionLoads: { _ in true })
        await store.load()
        var delivered: [String] = []
        store.deliver = { delivered.append($0) }

        _ = store.receive(json: message("act", #""key": "warm", "action": "todo", "note": null"#))
        XCTAssertEqual(drafts.texts["s1"], "Hi")
        await waitUntil { !delivered.isEmpty }
        XCTAssertEqual(try json(delivered.last)["type"] as? String, "failed")
    }

    /// Leaving records the time on screen and marks the report read at its version with the
    /// page's fingerprints; a report the reader marked unread stays unread when he leaves.
    func testLeavingMarksReadUnlessTheReaderMarkedItUnread() async throws {
        let api = FakeReportsApi()
        api.detail = report("r1", version: 3)
        var now = Date(timeIntervalSince1970: 0)
        let store = ReportViewerStore(
            reportID: "r1", api: api, drafts: FakeComposerDrafts(), decisions: nil, scheduler: NeverScheduler(),
            clock: { now })
        await store.load()
        store.appeared()
        _ = store.receive(json: message("blocks", #""blocks": ["a1", "b2"]"#))
        _ = store.receive(json: message("position", #""y": 900, "progress": 0.6"#))
        _ = store.receive(json: message("position", #""y": 100, "progress": 0.3"#))
        now = now.addingTimeInterval(42)
        await store.leave()
        XCTAssertEqual(api.viewed, [42])
        XCTAssertEqual(api.viewedProgress, [0.6], "the furthest share reached, not the last")
        XCTAssertEqual(api.reads.first?.version, 3)
        XCTAssertEqual(api.reads.first?.blocks ?? [], ["a1", "b2"])

        let again = ReportViewerStore(
            reportID: "r1", api: api, drafts: FakeComposerDrafts(), decisions: nil, scheduler: NeverScheduler())
        await again.load()
        again.appeared()
        _ = await again.markUnread()
        await again.leave()
        XCTAssertEqual(api.reads.count, 1, "marked unread, not read again on leaving")
    }

    // MARK: List store

    func testUnreadComeFirstAndTheFiltersAreKeptOnTheDevice() async throws {
        let api = FakeReportsApi()
        api.list = [
            report("old-unread", created: "1", unread: true), report("new", created: "2"),
            report("u2", created: "3", unread: true),
        ]
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "reports-test-\(UUID().uuidString)"))
        let store = ReportListStore(api: api, storage: defaults)
        await store.setQuery(ReportListQuery(text: "disk", kind: .pai, family: "security", unreadOnly: true))
        XCTAssertEqual(store.shown.map(\.id), ["old-unread", "u2", "new"])
        XCTAssertEqual(
            Set(api.queries.last?.queryItems.map { "\($0.name)=\($0.value ?? "")" } ?? []),
            ["q=disk", "kind=pai", "family=security", "unread=true"])

        let restored = ReportListStore(api: api, storage: defaults)
        XCTAssertEqual(restored.query, ReportListQuery(kind: .pai, family: "security", unreadOnly: true))
    }

    // MARK: Helpers

    private func report(
        _ id: String, created: String = "2026-11-26T18:30:00+00:00", format: DynamicReportFormat = .content,
        version: Int = 1, unread: Bool = false, items: [ReportItem] = [], answers: [String: PaiJSONValue]? = nil
    ) -> DynamicReport {
        DynamicReport(
            id: id, title: "T \(id)", sessionId: "s1", sessionTitle: "Session", url: "https://x/apps/reports/\(id)",
            createdAt: created, updatedAt: created, format: format, version: version, unread: unread, items: items,
            answers: answers)
    }

    private func decisionItem(_ key: String, number: Int, state: DecisionState = .open) -> ReportItem {
        ReportItem(
            key: key, kind: .decision, title: "Q",
            decision: Decision(
                id: "d\(number)", sessionId: "s1", number: number, title: "Q", recommendation: "yes", state: state,
                answer: state == .answered ? "no" : nil))
    }

    private func actItem(_ key: String, title: String) -> ReportItem {
        ReportItem(key: key, kind: .act, title: title)
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(condition(), "timed out")
    }
}

private struct NeverScheduler: DraftScheduler {
    func sleep(seconds: TimeInterval) async throws { try await Task.sleep(nanoseconds: 3_600_000_000_000) }
}

@MainActor
private final class FakeComposerDrafts: ComposerDrafts {
    var texts: [String: String] = [:]
    func draftText(for key: String) -> String { texts[key] ?? "" }
    func setDraftText(key: String, text: String) { texts[key] = text }
}

private final class FakeReportsApi: DynamicReportsApiClient, @unchecked Sendable {
    var list: [DynamicReport] = []
    var queries: [ReportListQuery] = []
    var detail: DynamicReport?
    var itemError: Error?
    var viewed: [Int] = []
    var viewedProgress: [Double?] = []
    var reads: [(version: Int, blocks: [String]?)] = []

    func listDynamicReports(_ query: ReportListQuery, before: String?) async throws -> DynamicReportsResponse {
        queries.append(query)
        return DynamicReportsResponse(reports: list)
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
    func putReportItem(reportId: String, key: String, change: ReportItemChange) async throws -> ReportItem {
        if let itemError { throw itemError }
        return ReportItem(key: key, kind: .act, title: "x", state: "todo")
    }
    func getOpenReportItems() async throws -> [OpenReportItem] { [] }
    func continueDynamicReport(id: String) async throws -> ReportContinuation {
        ReportContinuation(workingDir: nil, text: "")
    }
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
