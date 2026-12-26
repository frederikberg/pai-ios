import Foundation

/// Where a queued send goes: an existing session, or a session that does not exist yet and this
/// entry itself will create. Two shapes rather than an optional `sessionId` plus a bag of launch
/// fields, so a `.session` entry cannot accidentally carry launch choices nothing will read.
public enum OutboxTarget: Codable, Sendable, Equatable {
    case session(sessionId: String)
    case newSession(agent: String?, sessionType: String?, workingDir: String?, model: String?, thinking: String?)
    /// A feedback report filed from this session: it goes to the feedback route, never into the
    /// session's own conversation.
    case feedback(sessionId: String)

    /// The session a feedback report was filed from.
    var feedbackSessionId: String? {
        if case let .feedback(sessionId) = self { return sessionId }
        return nil
    }

    var sessionId: String? {
        if case let .session(sessionId) = self { return sessionId }
        return nil
    }
    var agent: String? {
        if case let .newSession(agent, _, _, _, _) = self { return agent }
        return nil
    }
    var sessionType: String? {
        if case let .newSession(_, sessionType, _, _, _) = self { return sessionType }
        return nil
    }
    var workingDir: String? {
        if case let .newSession(_, _, workingDir, _, _) = self { return workingDir }
        return nil
    }
    var model: String? {
        if case let .newSession(_, _, _, model, _) = self { return model }
        return nil
    }
    var thinking: String? {
        if case let .newSession(_, _, _, _, thinking) = self { return thinking }
        return nil
    }

    /// One FIFO worker per key — preserves order for one session, and the server's own outbox
    /// preserves it again. Every `.newSession` entry shares one key: a follow-up typed there
    /// before the first has gone creates a second, honest, session — never attaches to the first.
    var workerKey: String {
        switch self {
        case let .session(sessionId): return "session:\(sessionId)"
        case .newSession: return "new"
        case let .feedback(sessionId): return "feedback:\(sessionId)"
        }
    }
}

/// One file staged with this send whose bytes never reached the server as a draft attachment —
/// still uploading, or its upload failed — so it travels inline instead. `localId` is what the
/// caller's own staging store already knows this file by; the bytes themselves live in
/// ``OutboxStorage``, never inline in ``OutboxEntry`` itself, so the entry stays small enough to
/// hold many of at once in memory for the UI.
public struct OutboxInlineFile: Codable, Sendable, Equatable {
    public let localId: String
    public let filename: String
    public let mimeType: String

    public init(localId: String, filename: String, mimeType: String) {
        self.localId = localId
        self.filename = filename
        self.mimeType = mimeType
    }
}

public enum OutboxEntryState: String, Codable, Sendable, Equatable {
    case queued
    case sending
    case sent
    case failed
}

/// What actually reached the server for a `.sent` entry — the caller reads this to clear the
/// draft it came from, insert the session it created, and reconcile with the transcript's own
/// `pending_sends`/`outbox_id` machinery, which takes over from here.
public struct OutboxResult: Codable, Sendable, Equatable {
    public let sessionId: String
    public let messageId: Int
    /// The version of the draft this send consumed and cleared server-side — what
    /// `DraftStore.recordVersionAfterSend` records so this device's own next poll is a no-op.
    public let draftVersion: Int?

    public init(sessionId: String, messageId: Int, draftVersion: Int? = nil) {
        self.sessionId = sessionId
        self.messageId = messageId
        self.draftVersion = draftVersion
    }
}

/// One send, persisted before the composer that produced it is ever cleared — the whole point of
/// an outbox: this entry, and the bubble built from it, exist and are correct before any network
/// request has even left, and survive a reload or an app kill exactly as they were.
///
/// `id` is `clientMessageId` itself — the uuid v4 minted the moment Send was pressed and never
/// re-minted for a retry, which is what makes every resend of this entry idempotent server-side.
public struct OutboxEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String { clientMessageId }
    /// The `DraftStore` key this send came from — `target`'s own session id, or
    /// `DraftKey.newSession` for a not-yet-created session. What "Put back in composer" writes
    /// the text back onto.
    public var draftKey: String {
        if let feedback = target.feedbackSessionId { return FeedbackWords.draftKey(sessionId: feedback) }
        return target.sessionId ?? DraftKey.newSession
    }
    public let clientMessageId: String
    public var target: OutboxTarget
    public var text: String
    /// Ids of attachments already uploaded onto the draft this send is consuming — claimed
    /// explicitly, never "whatever the draft happens to hold" at the moment the request lands.
    public var draftAttachmentIds: [String]
    public var inlineFiles: [OutboxInlineFile]
    /// The draft uploads those inline files came from. Each may still land, or may have landed
    /// unanswered, so the send names them for the server to drop. Optional so an entry persisted
    /// without it still decodes.
    public var supersededUploadIds: [String]?
    /// How this message was produced — `"call"` for one dictated during a Computer call,
    /// `nil` for an ordinary typed or dictated send.
    public var clientMode: String?
    /// The voice take this send waits on — Send pressed while the take was still finishing or
    /// transcribing. Fixed when the entry is made and sent unchanged on every retry, so the
    /// server composes the message from the same `before`/`after` however often it is resent.
    public var heldTake: HeldTake?
    /// A new session created with no memory: nothing of it reaches PAI memory and it is deleted on
    /// close. Meaningful for a ``OutboxTarget/newSession`` entry only; optional so an entry
    /// persisted without it still decodes.
    public var noMemory: Bool?
    /// The version of the draft row the composer had last reconciled with when Send was pressed.
    /// The server clears the draft with the send only while the row is at or below it (or holds
    /// the sent text), so text another device wrote since stays. Set once and sent unchanged on
    /// every retry; nil for a draft the server never listed.
    public var draftVersion: Int?
    /// The newest transcript message the session view held when Send was pressed, so the session
    /// can be told which of its replies the writer had not seen yet. Captured once at Send and
    /// reused for every resend; nil for a new session or a view holding no messages.
    public var seenMessageId: Int?
    /// The report a new session continues: the server moves its open decisions there.
    public var fromReport: String?
    /// The namespace a guest keeps a new ultra-fast chat or a report without a session in.
    public var namespace: String?
    /// A refusal the server would repeat gives the words back to the composer instead of leaving
    /// a failed bubble: a guest's ultra-fast is paused or switched off as a whole.
    public var returnsTextOnRefusal: Bool?
    public var state: OutboxEntryState
    public var attempts: Int
    public var lastError: String?
    public var createdAt: Date
    public var result: OutboxResult?

    /// Every draft row this entry accounts for, whichever way its file travels.
    public var namedAttachmentIds: [String] { draftAttachmentIds + (supersededUploadIds ?? []) }

    public init(
        clientMessageId: String = UUID().uuidString, target: OutboxTarget, text: String,
        draftAttachmentIds: [String] = [], inlineFiles: [OutboxInlineFile] = [],
        supersededUploadIds: [String]? = nil, clientMode: String? = nil,
        heldTake: HeldTake? = nil, noMemory: Bool? = nil, fromReport: String? = nil,
        namespace: String? = nil, returnsTextOnRefusal: Bool? = nil,
        state: OutboxEntryState = .queued, attempts: Int = 0, lastError: String? = nil,
        createdAt: Date = Date(),
        result: OutboxResult? = nil
    ) {
        self.clientMessageId = clientMessageId
        self.target = target
        self.text = text
        self.draftAttachmentIds = draftAttachmentIds
        self.inlineFiles = inlineFiles
        self.supersededUploadIds = supersededUploadIds
        self.clientMode = clientMode
        self.heldTake = heldTake
        self.noMemory = noMemory
        self.fromReport = fromReport
        self.namespace = namespace
        self.returnsTextOnRefusal = returnsTextOnRefusal
        self.state = state
        self.attempts = attempts
        self.lastError = lastError
        self.createdAt = createdAt
        self.result = result
    }
}
