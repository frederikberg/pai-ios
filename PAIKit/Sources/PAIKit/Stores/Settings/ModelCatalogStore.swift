import Foundation
import Observation

/// What `ModelCatalogStore` needs from the API; `PaiApiClient` conforms structurally.
public protocol ModelCatalogApiClient: Sendable {
    func getSessionModels() async throws -> SessionModelsResponse
}

extension PaiApiClient: ModelCatalogApiClient {}

/// The model catalogue as a settings page reads it: the entries, the server's groups and whether
/// the Mistral plan is on offer, kept when a read fails.
@MainActor
@Observable
public final class ModelCatalogStore {
    public private(set) var catalog = SessionModelCatalog()
    /// The first read answered, so the page can tell "not loaded" from "no models".
    public private(set) var hasLoaded = false

    private let api: any ModelCatalogApiClient

    public init(api: any ModelCatalogApiClient) {
        self.api = api
    }

    public func load() async {
        guard let response = try? await api.getSessionModels() else { return }
        catalog = SessionModelCatalog(response)
        hasLoaded = true
    }

    /// The choices the Start-with picker offers, under the server's headers: every entry the server
    /// lists for this person. Which of them can start in the session type a person then picks is
    /// the New Session screen's to say.
    public var startSections: [ModelPickerSection] { catalog.sections(of: catalog.models) }
}
