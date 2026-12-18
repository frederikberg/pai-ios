import Foundation

/// Encrypted todos (pai-cloud `docs/architecture/e2e.md` → *Todos*): the title and the description
/// are on the server only as envelopes, the placeholder stands in for the title everywhere a key
/// cannot reach, and everything else about the todo works as for any other.
///
/// The store keeps what the server said untouched (so the cache on disk holds envelopes only) and
/// opens a todo where it is drawn from: ``Todo/revealed(by:)``.
extension Todo {
    /// The title every reader without the key sees (`titles.ENCRYPTED_TITLE`), and the one a
    /// sealed create sends beside its envelope.
    public static let encryptedTitle = "Encrypted todo"

    public var isEncrypted: Bool { sealedTitle != nil }

    /// Encrypted, and its words do not open on this phone: a lock and the placeholder.
    public var isLocked: Bool { isEncrypted && !openedHere }

    /// The todo with its title and description opened by `key`; the placeholder and no words when
    /// they do not open. A todo in the clear comes back as it is.
    public func revealed(by key: E2EKey?) -> Todo {
        guard let sealedTitle else { return self }
        var next = self
        if let title = try? key?.open(sealedTitle, .title) {
            next.title = title
            next.openedHere = true
        } else {
            next.title = Self.encryptedTitle
            next.openedHere = false
        }
        if next.openedHere, let sealedBody, let body = try? key?.open(sealedBody, .body) {
            next.body = body
            next.bodyPreview = TodosOverlay.bodyPreview(body)
        }
        return next
    }
}

extension TodosDetailAnswer {
    func revealed(by key: E2EKey?) -> TodosDetailAnswer {
        TodosDetailAnswer(
            todo: todo.revealed(by: key), children: children?.map { $0.revealed(by: key) }, nudges: nudges,
            history: history)
    }
}

extension TodosSearchAnswer.Hit {
    /// An encrypted hit is drawn by its opened title; the server only matched its placeholder.
    func revealed(by key: E2EKey?) -> TodosSearchAnswer.Hit {
        guard todo.isEncrypted else { return self }
        let todo = todo.revealed(by: key)
        return TodosSearchAnswer.Hit(
            todo: todo, titleParts: [TodoTextPart(t: todo.title, m: false)], snippet: nil, breadcrumb: breadcrumb)
    }
}

/// The ops of an encrypted todo, the ones of `TodoFieldOps` with envelopes in place of words.
public enum TodoSealedOps {
    /// A new title, sealed: `todo.update {set: {sealed_title}}`.
    public static func title(_ todoId: String, _ title: String, key: E2EKey) -> TodoOp? {
        let clean = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !clean.isEmpty else { return nil }
        return TodoFieldOps.update(todoId, ["sealed_title": .string(key.seal(.title, clean))])
    }

    /// A new description, sealed: `todo.body {sealed, if_body_hash?}`. The hash is the one of the
    /// envelope the description was read as.
    public static func body(_ todoId: String, _ text: String, ifBodyHash: String?, key: E2EKey) -> TodoOp {
        var fields: [String: PaiJSONValue] = [
            "op": .string("todo.body"), "todo": .string(todoId), "sealed": .string(key.seal(.body, text)),
        ]
        if let ifBodyHash, ifBodyHash.count == 64 { fields["if_body_hash"] = .string(ifBodyHash) }
        return TodoOp(fields: fields)
    }

    /// Encrypts a todo in the clear. Its words before stay in its history; `body` is its whole
    /// description, nil when it has none.
    public static func encrypt(_ todoId: String, title: String, body: String?, key: E2EKey) -> TodoOp {
        var fields: [String: PaiJSONValue] = [
            "op": .string("todo.encrypt"), "todo": .string(todoId), "sealed_title": .string(key.seal(.title, title)),
        ]
        if let body, !body.isEmpty { fields["sealed_body"] = .string(key.seal(.body, body)) }
        return TodoOp(fields: fields)
    }

    /// Stores an encrypted todo's words back in the clear.
    public static func decrypt(_ todoId: String, title: String, body: String?) -> TodoOp {
        var fields: [String: PaiJSONValue] = [
            "op": .string("todo.decrypt"), "todo": .string(todoId), "title": .string(title),
        ]
        if let body, !body.isEmpty { fields["body"] = .string(body) }
        return TodoOp(fields: fields)
    }

    /// A `todo.create` with its words sealed: the title is the placeholder, the real one and the
    /// description travel as envelopes. A title past the server's limit is cut here, as the
    /// server cuts one in the clear, the rest going to the top of the description.
    public static func create(_ op: TodoOp, key: E2EKey) -> TodoOp {
        let (title, rest) = TodoTitles.split(op.string("title") ?? "")
        let body = [rest, op.string("body") ?? ""].filter { !$0.isEmpty }.joined(separator: "\n\n")
        var fields = op.fields
        fields["title"] = .string(Todo.encryptedTitle)
        fields["sealed_title"] = .string(key.seal(.title, title))
        fields["body"] = nil
        if !body.isEmpty { fields["sealed_body"] = .string(key.seal(.body, body)) }
        return TodoOp(fields: fields)
    }

    /// Whether a todo in `list` may be encrypted: only a personal list holds one, so nobody else
    /// sees a lock in place of a todo someone wrote.
    public static func canHold(_ list: TodoList?) -> Bool {
        list?.kind == .personal
    }
}

extension TodosSearchAnswer {
    /// The answer with its encrypted hits opened, and the encrypted todos held on this phone whose
    /// opened title has every plain word of `query`: the server matched only their placeholder.
    func revealed(by key: E2EKey?, query: String, held: [Todo]) -> TodosSearchAnswer {
        var hits = todos.map { $0.revealed(by: key) }
        let shown = Set(([top].compactMap { $0 } + todos + fewer).map(\.todo.id))
        hits += TodoLocalTitleSearch.hits(query, among: held).filter { !shown.contains($0.todo.id) }
        return TodosSearchAnswer(
            query: self.query, top: top?.revealed(by: key), todos: hits, fewer: fewer.map { $0.revealed(by: key) },
            counts: counts, tags: tags, views: views, lists: lists, offers: offers, nextCursor: nextCursor,
            recents: recents, repeated: repeated, examples: examples)
    }
}

/// The search box's second layer for encrypted todos: their titles are opened only here, so only
/// here can they match. Plain words only: a word with an operator (`#tag`, `@person`, `/list`,
/// `is:`) is the server's to read.
enum TodoLocalTitleSearch {
    static func hits(_ query: String, among held: [Todo]) -> [TodosSearchAnswer.Hit] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init).filter { word in
            !word.contains(":") && !["#", "@", "/", "-"].contains(word.first.map(String.init) ?? "")
        }
        guard !words.isEmpty else { return [] }
        return
            held
            .filter { todo in
                todo.isEncrypted && todo.openedHere && todo.status == .open
                    && words.allSatisfy { todo.title.lowercased().contains($0) }
            }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            .map {
                TodosSearchAnswer.Hit(
                    todo: $0, titleParts: [TodoTextPart(t: $0.title, m: true)], snippet: nil,
                    breadcrumb: [])
            }
    }
}
