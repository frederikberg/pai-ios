import Foundation

/// Encrypted notes (pai-cloud `docs/architecture/e2e.md` → *Notes*): the body is one fenced block
/// holding an envelope, the title and everything else stay in the clear. Encrypting and
/// decrypting are ordinary body saves, so autosave, conflicts, the outbox and the offline policy
/// work on the fence unchanged; only the words shown and typed pass through the key.
extension NotesApiClient {
    /// A save of fields other than the body's words, which never decrypts.
    func patchNote(
        id: String, body: String?, frontmatter: String?, name: String?, summary: String?,
        favourite: Bool?, containerId: String?, expectedHash: String?, source: String?
    ) async throws -> NoteSaveResult {
        try await patchNote(
            id: id, body: body, frontmatter: frontmatter, name: name, summary: summary,
            favourite: favourite, containerId: containerId, expectedHash: expectedHash, source: source,
            decrypts: false)
    }
}

extension NotesStore {
    public enum NoteLock: Equatable, Sendable {
        /// The body is in the clear.
        case clear
        /// Encrypted, and the key on this phone opens it.
        case open
        /// Encrypted, and it does not open here: no key, or another one.
        case locked
    }

    /// Whether the note as it stands (an unsaved edit included) is encrypted, and opens here.
    public func lock(for id: String) -> NoteLock {
        guard let body = body(for: id), E2ENoteBody.envelope(of: body) != nil else { return .clear }
        return text(for: id) == nil ? .locked : .open
    }

    /// The words the reader sees and edits: the body itself in the clear, an encrypted body opened
    /// with the key. Nil while the note is not loaded, and for an encrypted body that does not
    /// open here.
    public func text(for id: String) -> String? {
        guard let body = body(for: id) else { return nil }
        guard let envelope = E2ENoteBody.envelope(of: body) else { return body }
        if let known = opened[id], known.body == body { return known.text }
        guard let text = try? key?.open(envelope, .body) else { return nil }
        opened[id] = (body, text)
        return text
    }

    /// The editor's words, saved as the note is: sealed again for an encrypted note, as they are
    /// otherwise. Words that did not change keep the body they were opened from.
    public func write(id: String, text: String) {
        guard let body = body(for: id), E2ENoteBody.envelope(of: body) != nil else {
            edit(id: id, body: text)
            return
        }
        if let known = opened[id], known.text == text {
            edit(id: id, body: known.body)
            return
        }
        guard let key else { return }
        let sealed = E2ENoteBody.sealed(text, with: key)
        opened[id] = (sealed, text)
        edit(id: id, body: sealed)
    }

    /// A task box ticked in the rendered note, which an encrypted note renders from its words.
    @discardableResult
    public func toggleTask(id: String, renderedText: String, mark: NoteTaskMark) -> Bool {
        guard text(for: id) == renderedText, let next = NoteTasks.toggled(renderedText, mark: mark) else {
            return false
        }
        write(id: id, text: next)
        return true
    }

    /// Encrypts a note in the clear: its words sealed as its new body, saved at once. The summary,
    /// plaintext its writer chose, is cleared with it. What the note held before stays in its
    /// version history. False without a key or a loaded body.
    @discardableResult
    public func encrypt(id: String) async -> Bool {
        guard let key, lock(for: id) == .clear, let words = text(for: id) else { return false }
        let sealed = E2ENoteBody.sealed(words, with: key)
        opened[id] = (sealed, words)
        edit(id: id, body: sealed)
        bumpExternalRevision(id)
        await flush(id: id)
        if let summary = details[id]?.summary, !summary.isEmpty { _ = await updateSummary(id: id, summary: "") }
        return true
    }

    /// Stores an encrypted note's words back in the clear, saved at once.
    @discardableResult
    public func decrypt(id: String) async -> Bool {
        guard lock(for: id) == .open, let words = text(for: id) else { return false }
        opened[id] = nil
        edit(id: id, body: words)
        bumpExternalRevision(id)
        await flush(id: id)
        return true
    }

    /// Whether saving `body` over what the server holds turns an encrypted note into text in the
    /// clear. The server refuses that change unless the request says it decrypts, so only a save
    /// that really is the decryption (or an edit queued on one) says so.
    func decrypts(sending body: String?, over server: String?) -> Bool {
        guard let body, let server else { return false }
        return E2ENoteBody.isEncrypted(server) && !E2ENoteBody.isEncrypted(body)
    }

    /// A body as two versions are compared: an encrypted one by its words, since every seal of the
    /// same words differs, and never equal to the same words in the clear, since encrypting or
    /// decrypting is a change of its own. One that does not open is compared as it is.
    func comparable(_ body: String?) -> String? {
        guard let body, let envelope = E2ENoteBody.envelope(of: body),
            let words = try? key?.open(envelope, .body)
        else { return body }
        return "\u{0}pai-e2e\u{0}" + words
    }
}

// MARK: - Previous versions

/// What a previous version's body shows a reader: its words, or that they stay closed here.
public enum NoteRevisionWords: Equatable, Sendable {
    case words(String)
    /// Encrypted, and the key on this phone does not open it (none, or another one).
    case locked

    public static let lockedTitle = "Encrypted version"
    public static let lockedHint = "This device does not hold your key."
    public static let unencryptedRestoreTitle = "Restore unencrypted?"
    public static let unencryptedRestoreMessage =
        "This version is not encrypted: restoring it stores the note readable again, for the server and its agents too."
    public static let unencryptedRestoreAction = "Restore unencrypted"
}

extension NoteRevisionSummary {
    /// Whether this version is an encrypted note. The server's answer when it gave one; a server
    /// that predates the field leaves it to the version's own body, once loaded.
    public func isEncrypted(detail: NoteRevisionDetail?) -> Bool {
        if let encrypted { return encrypted }
        return detail.map { E2ENoteBody.isEncrypted($0.body) } ?? false
    }
}

extension NotesStore {
    /// A version's body as a reader sees it: an encrypted one opened with the key, never the
    /// fence itself.
    public func words(of revision: NoteRevisionDetail) -> NoteRevisionWords {
        guard let envelope = E2ENoteBody.envelope(of: revision.body) else { return .words(revision.body) }
        guard let text = try? key?.open(envelope, .body) else { return .locked }
        return .words(text)
    }

    /// Whether restoring `revision` would store a note that is encrypted now readable again,
    /// which the person confirms first. A version whose kind the list did not say is read from
    /// its body; when that cannot be loaded the answer is yes, the safe side.
    public func restoreNeedsConfirmation(noteId: String, revision: NoteRevisionSummary) async -> Bool {
        guard lock(for: noteId) != .clear else { return false }
        if let encrypted = revision.encrypted { return !encrypted }
        guard let detail = try? await getRevision(noteId: noteId, revisionId: revision.id) else { return true }
        return !revision.isEncrypted(detail: detail)
    }
}
