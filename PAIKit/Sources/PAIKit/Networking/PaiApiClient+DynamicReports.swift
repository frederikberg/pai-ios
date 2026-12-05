import Foundation

extension PaiApiClient {

    // MARK: Dynamic reports

    /// The caller's reports under `query`, newest first, and the facets of the whole list.
    /// `before` is the oldest `created_at` of the previous page.
    public func listDynamicReports(_ query: ReportListQuery, before: String?) async throws -> DynamicReportsResponse {
        var items = query.queryItems
        if let before { items.append(URLQueryItem(name: "before", value: before)) }
        return try await send(path: "/api/dynamic-reports", query: items)
    }

    public func getDynamicReport(id: String) async throws -> DynamicReport {
        let response: DynamicReportResponse = try await send(path: "/api/dynamic-reports/\(id)")
        return response.report
    }

    /// The report's HTML. The route needs the bearer header, which is why the page is fetched here
    /// and handed to the web view as a string rather than loaded by URL: the page's own scripts
    /// never see the token.
    public func getDynamicReportPage(id: String) async throws -> String {
        let (_, body) = try await sendPassingThrough(
            path: "/api/dynamic-reports/\(id)/page", method: "GET", contentType: nil, passthrough: []
        )
        guard let html = String(data: body, encoding: .utf8) else {
            throw PaiError.transport("The report page was not text")
        }
        return html
    }

    public func deleteDynamicReport(id: String) async throws {
        try await sendDiscardingResponse(path: "/api/dynamic-reports/\(id)", method: "DELETE", contentType: nil)
    }

    /// Read up to `version`, one open counted; `blocks` are the page's block fingerprints.
    public func markDynamicReportRead(id: String, version: Int, blocks: [String]?) async throws -> DynamicReport {
        struct Body: Encodable {
            let version: Int
            let blocks: [String]?
        }
        let response: DynamicReportResponse = try await send(
            path: "/api/dynamic-reports/\(id)/read", method: "POST",
            body: try Self.jsonBody(Body(version: version, blocks: blocks)))
        return response.report
    }

    public func markDynamicReportUnread(id: String) async throws -> DynamicReport {
        let response: DynamicReportResponse = try await send(
            path: "/api/dynamic-reports/\(id)/unread", method: "POST", body: nil, contentType: nil)
        return response.report
    }

    public func markAllDynamicReportsRead() async throws {
        try await sendDiscardingResponse(path: "/api/dynamic-reports/read-all", method: "POST", contentType: nil)
    }

    /// How long the report was on screen, on which client, which version and how far down the page
    /// (0 to 1), recorded for the review of how reports are used.
    public func recordDynamicReportViewed(id: String, seconds: Int, version: Int?, progress: Double?) async throws {
        struct Body: Encodable {
            let seconds: Int
            let device = "phone"
            let version: Int?
            let progress: Double?
        }
        try await sendDiscardingResponse(
            path: "/api/dynamic-reports/\(id)/viewed", method: "POST",
            body: try Self.jsonBody(Body(seconds: seconds, version: version, progress: progress)))
    }

    /// `PUT /api/dynamic-reports/{id}/items/{key}` with `{vote}` or `{action, note}`.
    public func putReportItem(reportId: String, key: String, change: ReportItemChange) async throws -> ReportItem {
        struct Vote: Encodable { let vote: Int }
        struct Action: Encodable {
            let action: String
            let note: String?
        }
        struct Response: Decodable { let item: ReportItem }
        let body: Data
        switch change {
        case .vote(let value): body = try Self.jsonBody(Vote(vote: value))
        case .action(let action, let note): body = try Self.jsonBody(Action(action: action.rawValue, note: note))
        }
        let encodedKey = key.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? key
        let response: Response = try await send(
            path: "/api/dynamic-reports/\(reportId)/items/\(encodedKey)", method: "PUT", body: body)
        return response.item
    }

    /// Moves the report and its open items to a session, to the slot or to nobody.
    public func transferDynamicReport(id: String, to target: TransferTarget) async throws -> DynamicReport {
        struct Body: Encodable { let to: TransferTarget }
        let response: DynamicReportResponse = try await send(
            path: "/api/dynamic-reports/\(id)/transfer", method: "POST", body: try Self.jsonBody(Body(to: target)))
        return response.report
    }

    /// Takes the report out of the inbox (`archive`) or puts it back (`unarchive`).
    public func setDynamicReportArchived(id: String, archived: Bool) async throws -> DynamicReport {
        let response: DynamicReportResponse = try await send(
            path: "/api/dynamic-reports/\(id)/\(archived ? "archive" : "unarchive")", method: "POST", body: nil,
            contentType: nil)
        return response.report
    }

    /// The open could-act items across the caller's reports, newest report first.
    public func getOpenReportItems() async throws -> [OpenReportItem] {
        let response: OpenReportItemsResponse = try await send(
            path: "/api/dynamic-reports/items", query: [URLQueryItem(name: "open", value: "true")])
        return response.items
    }

    /// What the new-session screen opens with to continue the report elsewhere.
    public func continueDynamicReport(id: String) async throws -> ReportContinuation {
        try await send(path: "/api/dynamic-reports/\(id)/continue", method: "POST", body: nil, contentType: nil)
    }
}
