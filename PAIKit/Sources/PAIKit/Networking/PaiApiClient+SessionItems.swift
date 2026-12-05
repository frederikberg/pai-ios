import Foundation

extension PaiApiClient {

    /// `GET /api/open-items?owner=<session>&state=all` — one session's decisions and suggestions in
    /// every state, in reading order: what its transcript draws where a reply embeds them.
    public func getSessionItems(sessionId: String) async throws -> OpenItemsResponse {
        try await send(
            path: "/api/open-items",
            query: [URLQueryItem(name: "owner", value: sessionId), URLQueryItem(name: "state", value: "all")])
    }
}
