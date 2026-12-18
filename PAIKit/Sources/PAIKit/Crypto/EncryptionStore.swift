import Foundation
import Observation

/// Where this phone keeps the key: the Keychain in the app, memory in tests. One item, written
/// whole and read whole.
public protocol E2EKeyVault: Sendable {
    func read() -> Data?
    @discardableResult func write(_ data: Data) -> Bool
    func delete()
}

/// The person's encryption key on this phone: whether the server knows one, whether this phone
/// holds it, and the three things a person does with it (make one, enter one, take it off the
/// phone). pai-cloud `docs/architecture/e2e.md` → *A device taking the key*.
///
/// The key is read from the vault at once, before anyone is signed in, so encrypted items open
/// offline from the first frame. It belongs to the person it was entered for: a sign-in as
/// someone else drops it.
@MainActor
@Observable
public final class EncryptionStore {
    /// What the server said about the person's key.
    public enum ServerKey: Equatable, Sendable {
        /// Not asked yet in this run, or not answered.
        case unknown
        /// The person has no key: one can be made.
        case none
        /// The person has this key.
        case exists(kid: String, createdAt: String?)
    }

    /// Why making or entering a key did not work, in words for the person.
    public struct Failure: Error, Equatable, Sendable {
        public let message: String
        public init(_ message: String) { self.message = message }
    }

    /// The key this phone holds for the signed-in person; nil while it holds none.
    public private(set) var key: E2EKey?
    public private(set) var server = ServerKey.unknown
    /// False when the vault refused the key: it is held until the app closes and has to be
    /// entered again after that.
    public private(set) var keptOnPhone = true
    /// Told whenever ``key`` changes, so the stores that seal and open can follow.
    @ObservationIgnored public var onKeyChange: (@MainActor (E2EKey?) -> Void)?

    private struct Stored: Codable {
        let person: String?
        let secret: String
        let d: String
    }

    private let vault: any E2EKeyVault
    @ObservationIgnored private var api: (any E2EKeyApi)?
    @ObservationIgnored private var person: String?
    /// A key made and sent whose answer did not arrive: the server may hold it, so the next try
    /// sends the same key again (the server takes that as a repeat) instead of a second one the
    /// server would refuse while this one is lost.
    @ObservationIgnored private var unanswered: E2EKey?

    public init(vault: any E2EKeyVault) {
        self.vault = vault
        if let data = vault.read(), let stored = try? JSONDecoder().decode(Stored.self, from: data),
            let secret = try? Base64URL.decode(stored.secret), let d = try? Base64URL.decode(stored.d)
        {
            person = stored.person
            key = try? E2EKey(secret: secret, privateScalar: d)
        }
    }

    public func connect(_ api: any E2EKeyApi) { self.api = api }

    public func disconnect() {
        api = nil
        server = .unknown
    }

    /// Who is signed in, once `/api/me` said so. A key kept for someone else is dropped.
    public func signedIn(as person: String?) {
        guard let person else { return }
        if let held = self.person, held != person { forget() }
        self.person = person
    }

    /// Asks the server for the person's key. A key held here under another key id the server
    /// names is no longer theirs and is dropped: nothing sealed under it would be taken. An answer
    /// of "none" (a 404, which a wrong address or a proxy gives as readily as the server does)
    /// never drops a key: a person who had to paste it again from their password manager loses
    /// more than a useless key costs.
    public func refresh() async {
        guard let api else { return }
        do {
            let answer = try await api.getE2EKey()
            server = answer.map { .exists(kid: $0.kid, createdAt: $0.createdAt) } ?? .none
            if let key, let answer, key.kid != answer.kid { forget() }
        } catch {
            // Unanswered: what is held stays, and the screen says it could not ask.
        }
    }

    /// The key's text form for the person to see again, nil while this phone holds no key.
    public var keyText: String? { key.map { E2EKeyText.text(of: $0.secret) } }

    /// Makes a key, stores it with the server and only then keeps it here and returns it to be
    /// shown: a key the server refuses is never shown, so no person saves a key that opens
    /// nothing. After a failure without an answer the same key is sent again.
    public func makeKey() async throws(Failure) -> E2EKey {
        let made = unanswered ?? E2EKey.generate()
        unanswered = made
        do {
            try await create(made)
        } catch {
            if case .exists(let kid, _) = server, kid != made.kid { unanswered = nil }
            throw error
        }
        unanswered = nil
        return made
    }

    /// Stores a key made on this phone with the server and keeps it here.
    public func create(_ made: E2EKey) async throws(Failure) {
        guard let api else { throw Failure("Not connected to PAI Cloud.") }
        do {
            let answer = try await api.putE2EKey(made.upload)
            server = .exists(kid: answer.kid, createdAt: answer.createdAt)
        } catch let error as PaiError where Self.isConflict(error) {
            await refresh()
            throw Failure("You have a key already. Enter it from your password manager instead.")
        } catch {
            throw Failure((error as? PaiError)?.userMessage ?? "Could not reach PAI Cloud.")
        }
        keep(made)
    }

    /// Takes the key from its text form: checked before any request, compared with the server's
    /// key id before anything is unwrapped.
    public func enter(_ text: String) async throws(Failure) {
        let secret: Data
        do {
            secret = try E2EKeyText.secret(from: text)
        } catch {
            throw Failure(error.message)
        }
        guard let api else { throw Failure("Not connected to PAI Cloud.") }
        let answer: E2EServerKey?
        do {
            answer = try await api.getE2EKey()
        } catch {
            throw Failure((error as? PaiError)?.userMessage ?? "Could not reach PAI Cloud.")
        }
        guard let answer else {
            server = .none
            throw Failure("You have no encryption key yet. Create one instead.")
        }
        server = .exists(kid: answer.kid, createdAt: answer.createdAt)
        guard E2EKey.kid(of: secret) == answer.kid else { throw Failure("This is not your key.") }
        do {
            keep(try E2EKey.unwrap(secret: secret, wrappedPrivate: answer.wrappedPrivate))
        } catch {
            throw Failure("The key on PAI Cloud does not open with this one.")
        }
    }

    /// Takes the key off this phone. Encrypted items show a lock here until it is entered again.
    public func forget() {
        vault.delete()
        keptOnPhone = true
        guard key != nil else { return }
        key = nil
        onKeyChange?(nil)
    }

    private static func isConflict(_ error: PaiError) -> Bool {
        switch error {
        case .detail(_, 409), .http(409, _): true
        default: false
        }
    }

    /// What the vault holds for `key`, kept for `person`.
    public static func vaultRecord(of key: E2EKey, person: String?) -> Data? {
        try? JSONEncoder().encode(
            Stored(person: person, secret: Base64URL.encode(key.secret), d: Base64URL.encode(key.privateScalar)))
    }

    private func keep(_ key: E2EKey) {
        keptOnPhone = Self.vaultRecord(of: key, person: person).map { vault.write($0) } ?? false
        self.key = key
        onKeyChange?(key)
    }
}

/// A vault in memory, for tests and fixture runs.
public final class InMemoryE2EKeyVault: E2EKeyVault, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?

    public init(_ data: Data? = nil) { self.data = data }

    public func read() -> Data? { lock.withLock { data } }

    @discardableResult public func write(_ data: Data) -> Bool {
        lock.withLock { self.data = data }
        return true
    }

    public func delete() { lock.withLock { data = nil } }
}
