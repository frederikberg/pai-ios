import Foundation

extension PaiApiClient {

    // MARK: Open items

    /// Every open, non-expired decision and suggestion of the caller's namespaces, with the open
    /// counts of both kinds.
    public func getOpenItems() async throws -> OpenItemsResponse {
        try await send(path: "/api/open-items")
    }

    /// Stores the pick (or clears it with `nil`) on the item; refused with 409 once it is closed.
    public func pickOpenItem(id: String, pick: String?) async throws -> OpenItem {
        struct Body: Encodable {
            let pick: String?
            // An explicit null clears the stored pick; an omitted key would be refused.
            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(pick, forKey: .pick)
            }
            enum CodingKeys: String, CodingKey { case pick }
        }
        return try await writeOpenItem(id: id, action: "pick", method: "PUT", body: try Self.jsonBody(Body(pick: pick)))
    }

    /// Closes the item as `dismissed`.
    public func dismissOpenItem(id: String) async throws -> OpenItem {
        try await writeOpenItem(id: id, action: "dismiss")
    }

    /// Makes a todo of the item (the server writes it) and closes the item as `todo`.
    public func todoOpenItem(id: String) async throws -> OpenItem {
        try await writeOpenItem(id: id, action: "todo")
    }

    /// Brings a dismissed or todo'd item back to open.
    public func reopenOpenItem(id: String) async throws -> OpenItem {
        try await writeOpenItem(id: id, action: "reopen")
    }

    /// Moves a free item to a session or to the slot; a report's item answers 409 naming its report.
    public func transferOpenItem(id: String, to target: TransferTarget) async throws -> OpenItem {
        struct Body: Encodable { let to: TransferTarget }
        return try await writeOpenItem(
            id: id, action: "transfer", method: "POST", body: try Self.jsonBody(Body(to: target)))
    }

    private func writeOpenItem(id: String, action: String, method: String = "POST", body: Data? = nil) async throws
        -> OpenItem
    {
        let response: OpenItemResponse = try await send(
            path: "/api/open-items/\(id)/\(action)", method: method, body: body,
            contentType: body == nil ? nil : "application/json")
        return response.item
    }
}
