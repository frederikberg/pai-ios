import Foundation
import Observation

public protocol SlotReportsApiClient: Sendable {
    func listSlotReports() async throws -> DynamicReportsResponse
}

extension PaiApiClient: SlotReportsApiClient {}

/// The reports parked on the New Session slot, as the server lists them (`owner=new`). The Reports
/// list holds only its current view, filter and first page, so a parked report outside them would
/// be neither counted nor listed there; this list is the slot's own. Port of the web's `SlotLine`
/// read.
@MainActor
@Observable
public final class SlotReportsStore {
    public private(set) var reports: [DynamicReport] = []

    private let api: SlotReportsApiClient
    private let capabilities: @MainActor () -> Capabilities
    private let awaitKnown: @MainActor () async -> Void
    /// Reads are numbered as they start; only one newer than the last applied is kept.
    private var sequence = 0
    private var applied = 0

    public init(
        api: SlotReportsApiClient, capabilities: @escaping @MainActor () -> Capabilities,
        awaitKnown: @escaping @MainActor () async -> Void
    ) {
        self.api = api
        self.capabilities = capabilities
        self.awaitKnown = awaitKnown
    }

    /// Reads the slot's reports again: when the New Session screen appears, on the stream's
    /// `reports` event, on connect and after a Transfer. Best-effort: a failed read keeps what was
    /// shown.
    public func refresh() async {
        await awaitKnown()
        guard capabilities().canOpenReports else { return }
        sequence += 1
        let mine = sequence
        guard let response = try? await api.listSlotReports(), mine > applied else { return }
        applied = mine
        reports = response.reports
    }
}
