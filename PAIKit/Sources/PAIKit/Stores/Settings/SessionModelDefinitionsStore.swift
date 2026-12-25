import Foundation
import Observation

/// What `SessionModelDefinitionsStore` needs from the API; `PaiApiClient` conforms structurally.
public protocol SessionModelDefinitionsApiClient: Sendable {
    func getSessionModelDefinitions() async throws -> SessionModelDefinitions
    func revertSessionModelDefinition(family: String) async throws -> SessionModelDefinition
    func followSessionModelDefinition(family: String) async throws -> SessionModelDefinition
}

extension PaiApiClient: SessionModelDefinitionsApiClient {}

/// What each Claude Code session name means (owner only): the version it runs, since when, the
/// machines' standing, and the one move the page offers, going back one version and releasing
/// that skip again.
@MainActor
@Observable
public final class SessionModelDefinitionsStore {
    /// `nil` until the first read succeeds.
    public private(set) var definitions: [SessionModelDefinition]?
    public private(set) var loadError: String?
    public private(set) var actionError: String?
    /// The names with a move in flight.
    public private(set) var busy: Set<String> = []

    private let api: any SessionModelDefinitionsApiClient

    public init(api: any SessionModelDefinitionsApiClient) {
        self.api = api
    }

    public func load() async {
        do {
            definitions = try await api.getSessionModelDefinitions().definitions
            loadError = nil
        } catch {
            loadError = (error as? PaiError)?.userMessage ?? "Could not load the session models"
        }
    }

    /// Goes back one version of `family`, skipping the one left.
    public func goBack(_ family: String) async {
        await move(family) { try await $0.revertSessionModelDefinition(family: family) }
    }

    /// Releases the skip of `family` and moves to the version that was skipped.
    public func useSkippedAgain(_ family: String) async {
        await move(family) { try await $0.followSessionModelDefinition(family: family) }
    }

    private func move(
        _ family: String, _ call: (any SessionModelDefinitionsApiClient) async throws -> SessionModelDefinition
    ) async {
        guard !busy.contains(family) else { return }
        busy.insert(family)
        actionError = nil
        defer { busy.remove(family) }
        do {
            let saved = try await call(api)
            definitions = definitions?.map { $0.family == saved.family ? saved : $0 }
        } catch {
            actionError = (error as? PaiError)?.userMessage ?? "Could not change the model"
        }
    }
}
