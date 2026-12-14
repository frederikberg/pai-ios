import Foundation
import XCTest

@testable import PAIKit

/// What the inbox rebuild reads from and sends to the server: the per-kind fields and counts, the
/// narrowed mark-read request, and the paths a todo or report row opens.
final class NotificationFeedWireTests: XCTestCase {

    override func tearDown() {
        PaiStubURLProtocol.reset()
        super.tearDown()
    }

    private func makeClient() throws -> PaiApiClient {
        let factory = try PaiRequestFactory(
            baseURL: "https://pai.example.com", deviceName: "Test iPhone", tokenProvider: { "jwt" })
        return PaiApiClient(requestFactory: factory, urlSession: PaiStubURLProtocol.makeSession())
    }

    private func page(channel: String? = nil) throws -> NotificationsResponse {
        try JSONDecoder().decode(
            NotificationsResponse.self, from: PaiFixtures.notificationsPage(channel: channel, scheduled: nil))
    }

    func testTodoAndReportRowsDecodeTheirTargetAndChannel() throws {
        let rows = try page().notifications
        let todo = try XCTUnwrap(rows.first { $0.kind == .todo })
        XCTAssertEqual(todo.channelID, "todos")
        XCTAssertEqual(todo.url, "/apps/todos/t/142")
        XCTAssertNotNil(todo.todoId)
        let report = try XCTUnwrap(rows.first { $0.kind == .report })
        XCTAssertEqual(report.url, "/apps/reports/8c1d2e3f-4a5b-4c6d-9e0f-1a2b3c4d5e6f")
        XCTAssertNotNil(report.reportId)
    }

    /// A row served as `agent` to a client that cannot decode its kind still names its channel.
    func testARowKeepsItsChannelWhenItsKindIsServedAsAgent() throws {
        let json = """
            {"id":"n","kind":"agent","channel":"reports","title":"t","body":"b","created_at":"2026-01-01T00:00:00Z",
             "read_at":null,"session_id":null,"session_title":null,"anchor":null,"alert":null}
            """
        let row = try JSONDecoder().decode(PaiNotification.self, from: Data(json.utf8))
        XCTAssertEqual(row.kind, .agent)
        XCTAssertEqual(row.channelID, "reports")
    }

    func testTheFixtureFeedFiltersByChannelAndCountsPerKind() throws {
        let all = try page()
        XCTAssertEqual(all.unreadByChannel?.values.reduce(0, +), all.unread)
        XCTAssertEqual(try page(channel: "todos").notifications.map(\.kind), [.todo])
        XCTAssertEqual(
            Set(try page(channel: "sessions").notifications.map(\.kind)), [.agent])
    }

    func testTheFeedAsksForOneKindByItsId() async throws {
        PaiStubURLProtocol.stub = .init(
            statusCode: 200, headers: ["Content-Type": "application/json"],
            body: Data(#"{"unread":0,"has_more":false,"notifications":[]}"#.utf8))
        _ = try await makeClient().getNotifications(channel: "todos", unreadOnly: true)
        let query = PaiStubURLProtocol.capturedRequest?.url?.query ?? ""
        XCTAssertTrue(query.contains("channel=todos"), query)
        XCTAssertTrue(query.contains("unread=only"), query)
        XCTAssertFalse(query.contains("kind="), query)
    }

    func testMarkAllCarriesTheNarrowingAndAnswersTheIds() async throws {
        PaiStubURLProtocol.stub = .init(
            statusCode: 200, headers: ["Content-Type": "application/json"],
            body: Data(#"{"marked":2,"ids":["a","b"]}"#.utf8))
        let result = try await makeClient().markAllNotificationsRead(channel: "sessions", source: .notScheduled)
        XCTAssertEqual(result.ids, ["a", "b"])
        let sent = try JSONSerialization.jsonObject(with: XCTUnwrap(PaiStubURLProtocol.capturedBody)) as? [String: Any]
        XCTAssertEqual(sent?["all"] as? Bool, true)
        XCTAssertEqual(sent?["channel"] as? String, "sessions")
        XCTAssertEqual(sent?["scheduled"] as? String, "exclude")

        _ = try await makeClient().markAllNotificationsRead()
        let plain = try JSONSerialization.jsonObject(with: XCTUnwrap(PaiStubURLProtocol.capturedBody)) as? [String: Any]
        XCTAssertEqual(plain.map { Set($0.keys) }, ["all"], "an unfiltered mark sends no narrowing")
    }

    func testTheStreamEventsAndSummaryCarryPerKindCounts() throws {
        let read = try JSONDecoder().decode(
            SseNotificationReadEvent.self, from: Data(#"{"unread":3,"unread_by_channel":{"todos":3}}"#.utf8))
        XCTAssertEqual(read.unreadByChannel, ["todos": 3])
        let old = try JSONDecoder().decode(SseNotificationReadEvent.self, from: Data(#"{"unread":3}"#.utf8))
        XCTAssertNil(old.unreadByChannel)
    }

    func testTheServedKindsCarryWhichRowsLandInTheInbox() throws {
        let json = #"{"id":"alarm","label":"Alarms","in_feed":false,"kinds":[]}"#
        let kind = try JSONDecoder().decode(NotificationKindInfo.self, from: Data(json.utf8))
        XCTAssertFalse(kind.inFeed)
        XCTAssertEqual(kind.kinds, [])
        let sessions = try JSONDecoder().decode(
            NotificationKindInfo.self, from: Data(#"{"id":"sessions","kinds":["agent"]}"#.utf8))
        XCTAssertEqual(sessions.kinds, ["agent"])
        XCTAssertTrue(sessions.inFeed)
    }

    func testARowsPathOpensTheTodoOrReportInItsApp() {
        XCTAssertEqual(DeepLink.from(path: "/apps/todos/t/142"), .todos(page: nil, todo: 142))
        XCTAssertEqual(DeepLink.from(path: "/apps/reports/abc"), .reports(id: "abc"))
        XCTAssertNil(DeepLink.from(path: "apps/todos/t/1"))
        XCTAssertNil(DeepLink.from(path: "/apps/unknown/x"))
    }

    func testNotificationsIsAnAppForEveryPersonAndNotBeforeTheRoleIsKnown() {
        let entry = AppRegistry.all.first { $0.id == AppRegistry.notificationsID }
        XCTAssertEqual(entry?.route, .notifications)
        XCTAssertTrue(entry?.isAvailable(Capabilities(role: .owner)) == true)
        XCTAssertTrue(entry?.isAvailable(Capabilities(role: .guest)) == true)
        XCTAssertTrue(entry?.isAvailable(.unknown) == false)
        XCTAssertEqual(NotificationsBadge.text(unread: 0), nil)
        XCTAssertEqual(NotificationsBadge.text(unread: 150), "99+")
    }
}
