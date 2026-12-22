import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// What the Calendar section of Todos' settings needs from the backend: the routes under
/// `/api/todos/calendar`, which guests reach like the owner.
public protocol TodosCalendarBackend: Sendable {
    func calendarRead() async throws -> TodoCalendarAnswer
    func calendarSignIn(_ request: TodoCalendarAccountRequest) async throws -> TodoCalendarAccount
    func calendarSetPassword(accountId: String, _ request: TodoCalendarPasswordRequest) async throws
        -> TodoCalendarAccount
    /// Forgets an account and its password; the server refuses while a link uses it.
    func calendarForgetAccount(accountId: String) async throws -> TodoCalendarAccount
    func calendarCalendars(accountId: String) async throws -> TodoCalendarsAnswer
    func calendarCreateCalendar(accountId: String, name: String) async throws -> TodoCalendarChoice
    func calendarCreateLink(_ request: TodoCalendarLinkRequest) async throws -> TodoCalendarLink
    func calendarPatchLink(id: String, _ patch: TodoCalendarLinkPatch) async throws -> TodoCalendarLink
    /// `existing` previews what starting does with the events already in the calendar under that
    /// choice; `pairs` previews a resolve naming them.
    func calendarPreview(linkId: String, existing: TodoCalendarExisting?, pairs: [String]?) async throws
        -> TodoCalendarPreview
    func calendarStart(linkId: String, _ request: TodoCalendarStartRequest) async throws -> TodoCalendarSyncAnswer
    func calendarResolve(linkId: String, _ request: TodoCalendarResolveRequest) async throws
        -> TodoCalendarSyncAnswer
    func calendarSync(linkId: String) async throws -> TodoCalendarSyncAnswer
    func calendarActivity(linkId: String, limit: Int) async throws -> TodoCalendarActivityAnswer
    func calendarUndo(linkId: String, _ request: TodoCalendarUndoRequest) async throws -> TodoCalendarUndoAnswer
    /// `dryRun` counts what a disconnect would remove and writes nothing.
    func calendarDisconnect(linkId: String, removeEvents: Bool, dryRun: Bool) async throws
        -> TodoCalendarDisconnectAnswer
}

extension PaiApiClient: TodosCalendarBackend {
    public func calendarRead() async throws -> TodoCalendarAnswer {
        try await todosSend("GET", "/calendar")
    }

    public func calendarSignIn(_ request: TodoCalendarAccountRequest) async throws -> TodoCalendarAccount {
        try await todosSend("POST", "/calendar/accounts", body: Self.jsonBody(request))
    }

    public func calendarSetPassword(accountId: String, _ request: TodoCalendarPasswordRequest) async throws
        -> TodoCalendarAccount
    {
        try await todosSend(
            "PATCH", "/calendar/accounts/\(Self.calendarSegment(accountId))", body: Self.jsonBody(request))
    }

    public func calendarForgetAccount(accountId: String) async throws -> TodoCalendarAccount {
        try await todosSend("DELETE", "/calendar/accounts/\(Self.calendarSegment(accountId))")
    }

    public func calendarCalendars(accountId: String) async throws -> TodoCalendarsAnswer {
        try await todosSend("GET", "/calendar/accounts/\(Self.calendarSegment(accountId))/calendars")
    }

    public func calendarCreateCalendar(accountId: String, name: String) async throws -> TodoCalendarChoice {
        try await todosSend(
            "POST", "/calendar/accounts/\(Self.calendarSegment(accountId))/calendars",
            body: Self.jsonBody(TodoCalendarCreateRequest(name: name)))
    }

    public func calendarCreateLink(_ request: TodoCalendarLinkRequest) async throws -> TodoCalendarLink {
        try await todosSend("POST", "/calendar/links", body: Self.jsonBody(request))
    }

    public func calendarPatchLink(id: String, _ patch: TodoCalendarLinkPatch) async throws -> TodoCalendarLink {
        try await todosSend(
            "PATCH", "/calendar/links/\(Self.calendarSegment(id))", body: Self.jsonBody(patch))
    }

    public func calendarPreview(linkId: String, existing: TodoCalendarExisting?, pairs: [String]?) async throws
        -> TodoCalendarPreview
    {
        try await todosSend(
            "POST", "/calendar/links/\(Self.calendarSegment(linkId))/preview",
            query: existing.map { [URLQueryItem(name: "existing", value: $0.rawValue)] } ?? [],
            body: try pairs.map { try Self.jsonBody(TodoCalendarPreviewRequest(pairs: $0)) })
    }

    public func calendarStart(linkId: String, _ request: TodoCalendarStartRequest) async throws
        -> TodoCalendarSyncAnswer
    {
        try await todosSend(
            "POST", "/calendar/links/\(Self.calendarSegment(linkId))/start", body: Self.jsonBody(request))
    }

    public func calendarResolve(linkId: String, _ request: TodoCalendarResolveRequest) async throws
        -> TodoCalendarSyncAnswer
    {
        try await todosSend(
            "POST", "/calendar/links/\(Self.calendarSegment(linkId))/resolve", body: Self.jsonBody(request))
    }

    public func calendarSync(linkId: String) async throws -> TodoCalendarSyncAnswer {
        try await todosSend("POST", "/calendar/links/\(Self.calendarSegment(linkId))/sync")
    }

    public func calendarActivity(linkId: String, limit: Int) async throws -> TodoCalendarActivityAnswer {
        try await todosSend(
            "GET", "/calendar/links/\(Self.calendarSegment(linkId))/activity",
            query: [URLQueryItem(name: "limit", value: String(limit))])
    }

    public func calendarUndo(linkId: String, _ request: TodoCalendarUndoRequest) async throws
        -> TodoCalendarUndoAnswer
    {
        try await todosSend(
            "POST", "/calendar/links/\(Self.calendarSegment(linkId))/undo", body: Self.jsonBody(request))
    }

    public func calendarDisconnect(linkId: String, removeEvents: Bool, dryRun: Bool) async throws
        -> TodoCalendarDisconnectAnswer
    {
        try await todosSend(
            "DELETE", "/calendar/links/\(Self.calendarSegment(linkId))",
            query: [
                URLQueryItem(name: "events", value: removeEvents ? "remove" : "keep"),
                URLQueryItem(name: "dry_run", value: dryRun ? "true" : "false"),
            ])
    }

    /// A path segment: ids are uuids, but nothing here trusts that.
    private static func calendarSegment(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_.~")))
            ?? value
    }
}
