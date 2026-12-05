import Foundation

/// What the next new session takes over from the slot: the reports parked there, each with its open
/// items, and the open items that belong to no report and move alone.
public struct SlotContents: Equatable, Sendable {
    public struct ReportEntry: Equatable, Identifiable, Sendable {
        public let id: String
        public let title: String
        /// The report's open items in the slot.
        public let openItems: Int
    }

    public let reports: [ReportEntry]
    /// Open items of no report; each can move alone.
    public let freeItems: [OpenItem]
    /// Every open item the slot holds, reported or free.
    public let itemCount: Int

    public var isEmpty: Bool { reports.isEmpty && freeItems.isEmpty }

    /// - Parameters:
    ///   - items: every open item the app knows.
    ///   - reports: the reports the app knows; the ones the slot owns count whether or not an item
    ///     of theirs is open.
    public init(items: [OpenItem], reports: [DynamicReport]) {
        let slotItems = items.filter { $0.state == .open && $0.owner.kind == .new }
        var order: [String] = []
        var titles: [String: String] = [:]
        var counts: [String: Int] = [:]
        for item in slotItems {
            guard let report = item.report else { continue }
            if titles[report.id] == nil { order.append(report.id) }
            titles[report.id] = report.title
            counts[report.id, default: 0] += 1
        }
        for report in reports where report.owner.kind == .new {
            if titles[report.id] == nil { order.append(report.id) }
            titles[report.id] = report.title
        }
        self.reports = order.map { ReportEntry(id: $0, title: titles[$0] ?? "", openItems: counts[$0] ?? 0) }
        freeItems = slotItems.filter { $0.report == nil }
        itemCount = slotItems.count
    }
}
