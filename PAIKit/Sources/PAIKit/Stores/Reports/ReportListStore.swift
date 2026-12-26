import Foundation
import Observation

/// The three views of the Reports list: not archived, unread among those, archived.
public enum ReportListView: String, CaseIterable, Sendable, Codable, Identifiable {
    case inbox, unread, archive

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .inbox: "Inbox"
        case .unread: "Unread"
        case .archive: "Archive"
        }
    }
}

/// The filters of the Reports list, as the list route takes them.
public struct ReportListQuery: Equatable, Sendable {
    public var text: String
    public var view: ReportListView
    /// Kinds (`session`, `pai`) and PAI report families; a report of any of them is shown.
    /// Empty shows every type.
    public var types: [String]

    public init(text: String = "", view: ReportListView = .inbox, types: [String] = []) {
        self.text = text
        self.view = view
        self.types = types
    }

    /// The query items of `GET /api/dynamic-reports`, without paging.
    public var queryItems: [URLQueryItem] {
        var items = [URLQueryItem(name: "view", value: view.rawValue)]
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { items.append(URLQueryItem(name: "q", value: trimmed)) }
        if !types.isEmpty { items.append(URLQueryItem(name: "types", value: types.joined(separator: ","))) }
        return items
    }

    /// Adds `type` to the filter, or takes it out.
    public mutating func toggle(type: String) {
        if let index = types.firstIndex(of: type) {
            types.remove(at: index)
        } else {
            types.append(type)
        }
    }

    /// The view and the types, kept across launches; the search text is not.
    struct Kept: Codable {
        let view: ReportListView
        let types: [String]
    }
}

/// What one type of the filter is called: the two kinds by name, a family as itself.
public enum ReportTypeName {
    public static func of(_ type: String) -> String {
        switch type {
        case "session": "Session reports"
        case "pai": "PAI reports"
        default: type
        }
    }
}

/// The Reports app's list: the caller's reports in one view under the chosen types, newest
/// first, paged by the oldest `created_at` held, and the facets of the whole list (the unread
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
    /// The filters the rows in `reports` answer.
    private var heldFor: ReportListQuery?

    /// - Parameter storage: where the filters are kept; `nil` keeps them for the process only.
    public init(api: DynamicReportsApiClient, storage: UserDefaults? = nil) {
        self.api = api
        self.storage = storage
        var restored = ReportListQuery()
        if let data = storage?.data(forKey: Self.storageKey),
            let kept = try? JSONDecoder().decode(ReportListQuery.Kept.self, from: data)
        {
            restored.view = kept.view
            restored.types = kept.types
        }
        query = restored
    }

    /// The list as shown: the server's order, newest first. The reader pages through it in this
    /// order.
    public var shown: [DynamicReport] { reports }

    /// Changes the filters and reads the list again.
    public func setQuery(_ next: ReportListQuery) async {
        guard next != query else { return }
        query = next
        let kept = ReportListQuery.Kept(view: next.view, types: next.types)
        if let data = try? JSONEncoder().encode(kept) { storage?.set(data, forKey: Self.storageKey) }
        await load()
    }

    /// Reads the list again under the current filters, replacing what is held. It reaches as deep
    /// as the list already did for the same filters, so a reader who loaded older pages and went
    /// into a report finds the same rows when the list is read again on the way back, not one page
    /// of them. A slower read for filters since changed does not overwrite a newer one.
    public func load() async {
        loadSequence += 1
        let sequence = loadSequence
        isLoading = true
        errorMessage = nil
        defer { if sequence == loadSequence { isLoading = false } }
        let asked = query
        let depth = heldFor == asked ? reports.count : 0
        do {
            let first = try await api.listDynamicReports(asked, before: nil)
            guard sequence == loadSequence else { return }
            var rows = first.reports
            var lastPage = first.reports.count
            while lastPage >= Self.pageSize, rows.count < depth, let last = rows.last {
                let next = try await api.listDynamicReports(asked, before: last.createdAt)
                guard sequence == loadSequence else { return }
                let known = Set(rows.map(\.id))
                rows += next.reports.filter { !known.contains($0.id) }
                lastPage = next.reports.count
            }
            reports = rows
            heldFor = asked
            facets = first.facets ?? facets
            hasMore = lastPage >= Self.pageSize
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

    /// Goes up on every stream `reports` event, so an open report reads itself again.
    public private(set) var changes = 0

    /// Something in the list changed on the server (the stream's `reports` event): read it again.
    public func refreshFacets() async {
        changes += 1
        await load()
    }

    public func markUnread(id: String) async {
        guard let updated = try? await api.markDynamicReportUnread(id: id) else { return }
        replace(updated)
        await load()
    }

    /// Read without opening it: the row's swipe. Counts as an open on the server, as the read
    /// route always does.
    public func markRead(id: String) async {
        guard let report = reports.first(where: { $0.id == id }),
            let updated = try? await api.markDynamicReportRead(id: id, version: report.version, blocks: nil)
        else { return }
        replace(updated)
        await load()
    }

    /// Into the archive, or out of it again; either way the row leaves the view it was in.
    public func setArchived(id: String, _ archived: Bool) async {
        do {
            _ = try await api.setDynamicReportArchived(id: id, archived: archived)
            remove(id: id)
        } catch {
            errorMessage = (error as? PaiError)?.userMessage ?? "The report could not be moved."
        }
        await load()
    }

    /// The reports shown, read. With no type and no search narrowing the list, that is every
    /// unread report, which the server marks in one request; otherwise each shown one is marked.
    public func markAllRead() async {
        do {
            if query.types.isEmpty, query.text.trimmingCharacters(in: .whitespaces).isEmpty, query.view != .archive {
                try await api.markAllDynamicReportsRead()
            } else {
                for report in shown where report.unread {
                    _ = try await api.markDynamicReportRead(id: report.id, version: report.version, blocks: nil)
                }
            }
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

extension DynamicReport {
    /// The report's type in words: a PAI report's family (its type when it has none), or "Session".
    /// The list row's chip and the reader's header both show it.
    public var typeChip: String {
        switch kind {
        case .pai: family ?? slug ?? "PAI"
        case .session, .unrecognized: "Session"
        }
    }
}

/// What one row of the Reports list says, besides its date.
public struct ReportListRow: Equatable, Sendable {
    /// The type chip: a PAI report's family (its type when it has none), or "Session".
    public let chip: String
    /// Where the report is: in the next new session's message, or in a session; `nil` in none.
    public let source: String?
    public let title: String
    /// The first line of the lead.
    public let lead: String?
    /// Reading time and what waits inside: "4 min · 2 decisions · 1 you could do".
    public let facts: String
    public let unread: Bool

    public init(_ report: DynamicReport) {
        chip = report.typeChip
        source =
            switch report.owner.kind {
            case .new: "goes along with your next message"
            case .session: report.owner.sessionTitle.map { "in “\($0)”" }
            case .nobody, .unrecognized: nil
            }
        title = report.title
        lead = report.summary?.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init)
        facts = (["\(report.readMinutes) min"] + [report.openItems.label].compactMap { $0 }).joined(separator: " · ")
        unread = report.unread
    }
}
