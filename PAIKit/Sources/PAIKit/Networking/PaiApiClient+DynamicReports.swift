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

    /// `PUT /api/dynamic-reports/{id}/items/{key}` with `{vote}`: a thumb on a votable topic.
    public func putReportItemVote(reportId: String, key: String, vote: Int) async throws -> ReportItem {
        struct Vote: Encodable { let vote: Int }
        struct Response: Decodable { let item: ReportItem }
        let encodedKey = key.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? key
        let response: Response = try await send(
            path: "/api/dynamic-reports/\(reportId)/items/\(encodedKey)", method: "PUT",
            body: try Self.jsonBody(Vote(vote: vote)))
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
}

extension PaiApiClient {

    /// `GET /api/dynamic-reports?owner=new` — every report parked on the New Session slot, in any
    /// view and under no filter: what goes along with the next new session.
    public func listSlotReports() async throws -> DynamicReportsResponse {
        try await send(path: "/api/dynamic-reports", query: [URLQueryItem(name: "owner", value: "new")])
    }
}
