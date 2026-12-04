import Foundation
import Observation

/// The filters of the Reports list, as the list route takes them.
public struct ReportListQuery: Equatable, Sendable {
    public var text: String
    public var kind: DynamicReportKind?
    public var family: String?
    public var unreadOnly: Bool

    public init(text: String = "", kind: DynamicReportKind? = nil, family: String? = nil, unreadOnly: Bool = false) {
        self.text = text
        self.kind = kind
        self.family = family
        self.unreadOnly = unreadOnly
    }

    /// The query items of `GET /api/dynamic-reports`, without paging.
    public var queryItems: [URLQueryItem] {
        var items: [URLQueryItem] = []
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { items.append(URLQueryItem(name: "q", value: trimmed)) }
        if let kind { items.append(URLQueryItem(name: "kind", value: kind.rawValue)) }
        if let family { items.append(URLQueryItem(name: "family", value: family)) }
        if unreadOnly { items.append(URLQueryItem(name: "unread", value: "true")) }
        return items
    }

    /// The filters kept across launches; the search text is not.
    struct Kept: Codable {
        let kind: String?
        let family: String?
        let unreadOnly: Bool
    }
}

/// The Reports app's list: the caller's reports under the chosen filters, unread first then
/// newest, paged by the oldest `created_at` held, and the facets of the whole list (the unread
/// count on the Reports tile, the family chips). App-wide, so the tile's count is current
/// wherever the app is; re-read on the stream's `reports` event. The filters are kept per device
/// across launches, as the session list's are. Swift port of `ReportList.tsx`.
@MainActor
@Observable
public final class ReportListStore {
    /// The server's default page; a shorter answer is the last page.
    public nonisolated static let pageSize = 100
    static let storageKey = "reportListFilters"

    public private(set) var reports: [DynamicReport] = []
    public private(set) var facets: ReportFacets?
    public private(set) var isLoading = false
    public private(set) var hasLoaded = false
    public private(set) var hasMore = false
    public private(set) var errorMessage: String?
    public private(set) var query: ReportListQuery

    private let api: DynamicReportsApiClient
    private let storage: UserDefaults?
    private var loadSequence = 0

    /// - Parameter storage: where the filters are kept; `nil` keeps them for the process only.
    public init(api: DynamicReportsApiClient, storage: UserDefaults? = nil) {
        self.api = api
        self.storage = storage
        var restored = ReportListQuery()
        if let data = storage?.data(forKey: Self.storageKey),
            let kept = try? JSONDecoder().decode(ReportListQuery.Kept.self, from: data)
        {
            restored.kind = kept.kind.map { DynamicReportKind.knownValues[$0] ?? .unrecognized($0) }
            restored.family = kept.family
            restored.unreadOnly = kept.unreadOnly
        }
        query = restored
    }

    /// The list as shown: unread first, then newest, each part in the server's order.
    public var shown: [DynamicReport] {
        reports.filter(\.unread) + reports.filter { !$0.unread }
    }

    /// Changes the filters and reads the list again.
    public func setQuery(_ next: ReportListQuery) async {
        guard next != query else { return }
        query = next
        let kept = ReportListQuery.Kept(kind: next.kind?.rawValue, family: next.family, unreadOnly: next.unreadOnly)
        if let data = try? JSONEncoder().encode(kept) { storage?.set(data, forKey: Self.storageKey) }
        await load()
    }

    /// Reads the newest page again under the current filters, replacing what is held. A slower
    /// read for filters since changed does not overwrite a newer one.
    public func load() async {
        loadSequence += 1
        let sequence = loadSequence
        isLoading = true
        errorMessage = nil
        defer { if sequence == loadSequence { isLoading = false } }
        do {
            let response = try await api.listDynamicReports(query, before: nil)
            guard sequence == loadSequence else { return }
            reports = response.reports
            facets = response.facets ?? facets
            hasMore = response.reports.count >= Self.pageSize
            hasLoaded = true
        } catch {
            guard sequence == loadSequence else { return }
            errorMessage = (error as? PaiError)?.userMessage ?? "The reports could not be loaded."
        }
    }

    /// The next, older page.
    public func loadMore() async {
        guard hasMore, let last = reports.last else { return }
        do {
            let response = try await api.listDynamicReports(query, before: last.createdAt)
            let known = Set(reports.map(\.id))
            reports += response.reports.filter { !known.contains($0.id) }
            hasMore = response.reports.count >= Self.pageSize
        } catch {
            errorMessage = (error as? PaiError)?.userMessage ?? "The reports could not be loaded."
        }
    }

    /// Something in the list changed on the server (the stream's `reports` event): read it again.
    public func refreshFacets() async {
        await load()
    }

    public func markUnread(id: String) async {
        guard let updated = try? await api.markDynamicReportUnread(id: id) else { return }
        replace(updated)
        await load()
    }

    public func markAllRead() async {
        do {
            try await api.markAllDynamicReportsRead()
        } catch {
            errorMessage = (error as? PaiError)?.userMessage ?? "Could not mark the reports read."
        }
        await load()
    }

    public func delete(id: String) async {
        do {
            try await api.deleteDynamicReport(id: id)
            remove(id: id)
        } catch {
            errorMessage = (error as? PaiError)?.userMessage ?? "The report could not be deleted."
        }
    }

    /// A report deleted from its own screen leaves the list without another request.
    public func remove(id: String) {
        reports.removeAll { $0.id == id }
    }

    /// A report read or changed elsewhere: its row takes the new state.
    public func replace(_ report: DynamicReport) {
        guard let index = reports.firstIndex(where: { $0.id == report.id }) else { return }
        reports[index] = report
    }
}

/// What one row of the Reports list says, besides its date.
public struct ReportListRow: Equatable, Sendable {
    /// The type chip: a PAI report's family (its type when it has none), or "Session".
    public let chip: String
    /// The session a Session report came from.
    public let source: String?
    public let title: String
    /// The first line of the lead.
    public let lead: String?
    /// Reading time and what waits inside: "4 min · 2 decisions · 1 you could do".
    public let facts: String
    public let unread: Bool

    public init(_ report: DynamicReport) {
        switch report.kind {
        case .pai: chip = report.family ?? report.slug ?? "PAI"
        case .session, .unrecognized: chip = "Session"
        }
        source = report.kind == .pai ? nil : report.sessionTitle
        title = report.title
        lead = report.summary?.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init)
        facts = (["\(report.readMinutes) min"] + [report.openItems.label].compactMap { $0 }).joined(separator: " · ")
        unread = report.unread
    }
}
