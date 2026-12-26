import Foundation

/// What the server answers a filed report with. The web's outbox shape adds two fields this
/// client has no use for.
public struct FeedbackResponse: Codable, Sendable, Equatable {
    public let id: String
    /// The same `client_message_id` was already on record: the report was taken once.
    public let duplicate: Bool
}

/// The words and the draft key of the feedback screen.
public enum FeedbackWords {
    public static let title = "Feedback"
    public static let placeholder = "What did you like, or not like?"
    public static let toast = "Feedback on its way — thank you"
    /// The report from Settings, which belongs to no session.
    public static let problemTitle = "Report a problem"
    public static let problemPlaceholder = "What went wrong?"
    public static let whereGuestProblem =
        "Something that did not work, or anything you liked or did not like about PAI. A small model sends it where it helps: your own memory, the guest issues the admin works through so it gets fixed, or, when it is about how well PAI works in general, the agent that improves PAI across all accounts."
    public static let waiting = "A report is kept on this phone and goes out by itself once PAI can take it."

    /// Where a report can go, as the composer says it.
    public static let whereOwner =
        "Anything you liked or did not like, about this session or PAI. A small model sends it where it helps: your memory, or the weekly system review that makes PAI work better."
    public static let whereGuest =
        "Anything you liked or did not like, about this session or PAI. A small model sends it where it helps: your own memory, the guest issues the admin works through so it gets fixed, or, when it is about how well PAI works in general, the agent that improves PAI across all accounts."

    public static func explanation(isGuest: Bool) -> String { isGuest ? whereGuest : whereOwner }

    /// The draft of the report being written about one session. Device-only: it is never sent to
    /// the draft routes.
    public static func draftKey(sessionId: String) -> String { DraftKey.local("feedback:\(sessionId)") }
}

/// The one call a feedback report needs, kept apart from ``OutboxSending`` so a sender that never
/// files feedback needs no stand-in for it.
public protocol FeedbackSending: Sendable {
    /// `sessionId` empty files the report without a session; `namespace` then says whose.
    func postFeedback(
        sessionId: String, text: String, clientMessageId: String, files: [PaiFileUpload], namespace: String?
    ) async throws -> FeedbackResponse
}

extension PaiApiClient: FeedbackSending {
    /// `POST /api/feedback`, multipart: `text` (may be empty with files), `session_id`,
    /// `client_message_id` (reused on every retry) and each file as `files`.
    public func postFeedback(
        sessionId: String, text: String, clientMessageId: String, files: [PaiFileUpload], namespace: String? = nil
    ) async throws -> FeedbackResponse {
        let boundary = "PAIKit-\(UUID().uuidString)"
        return try await send(
            path: "/api/feedback", method: "POST",
            body: Self.feedbackBody(
                boundary: boundary, sessionId: sessionId, text: text, clientMessageId: clientMessageId, files: files,
                namespace: namespace),
            contentType: "multipart/form-data; boundary=\(boundary)")
    }

    static func feedbackBody(
        boundary: String, sessionId: String, text: String, clientMessageId: String, files: [PaiFileUpload],
        namespace: String? = nil
    ) -> Data {
        var body = Data()
        appendFormField(&body, boundary: boundary, name: "text", value: text)
        if !sessionId.isEmpty { appendFormField(&body, boundary: boundary, name: "session_id", value: sessionId) }
        if let namespace { appendFormField(&body, boundary: boundary, name: "namespace", value: namespace) }
        appendFormField(&body, boundary: boundary, name: "client_message_id", value: clientMessageId)
        for file in files { appendFormFile(&body, boundary: boundary, name: "files", file: file) }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        return body
    }
}
