import Foundation

/// What the server keeps of a person's key (`GET /api/e2e/key`): nothing that opens anything
/// without the secret.
public struct E2EServerKey: Decodable, Equatable, Sendable {
    public let kid: String
    public let publicKey: String
    public let wrappedPrivate: String
    public let createdAt: String?

    public init(kid: String, publicKey: String, wrappedPrivate: String, createdAt: String? = nil) {
        self.kid = kid
        self.publicKey = publicKey
        self.wrappedPrivate = wrappedPrivate
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case kid
        case publicKey = "public_key"
        case wrappedPrivate = "wrapped_private"
        case createdAt = "created_at"
    }
}

public protocol E2EKeyApi: Sendable {
    /// The caller's key; nil while they have none.
    func getE2EKey() async throws -> E2EServerKey?
    /// Stores a new key: 201, or 200 for the same three values again; 409 when another exists.
    func putE2EKey(_ upload: E2EKey.Upload) async throws -> E2EServerKey
}

extension PaiApiClient: E2EKeyApi {
    public func getE2EKey() async throws -> E2EServerKey? {
        do {
            return try await send(path: "/api/e2e/key")
        } catch let error as PaiError where error.isNotFound {
            return nil
        }
    }

    public func putE2EKey(_ upload: E2EKey.Upload) async throws -> E2EServerKey {
        try await send(path: "/api/e2e/key", method: "PUT", body: try Self.jsonBody(upload))
    }
}
