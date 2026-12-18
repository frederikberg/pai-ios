#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif
import Foundation
import Synchronization

/// A person's encryption key as a device holds it: the 32-byte secret, what is derived from it,
/// and the P-256 pair whose private half arrives wrapped under it (pai-cloud
/// `docs/architecture/e2e.md` → *The key*). Opens and writes every field of every app.
public struct E2EKey: Sendable, Equatable {
    /// The secret, the person's only copy outside their password manager.
    public let secret: Data
    /// The key id every envelope names: HKDF of the secret, base64url, 11 characters.
    public let kid: String
    /// The P-256 private scalar, big-endian.
    public let privateScalar: Data
    /// The uncompressed public point, what the server seals to.
    public let publicPoint: Data
    private let contentKey: Data
    /// What envelopes opened to, so a list drawn again does not open every row again.
    private let opened = E2EOpenings()

    static let secretBytes = 32
    static let scalarBytes = 32

    /// The key from its secret and private scalar; refused when either is not one.
    public init(secret: Data, privateScalar: Data) throws(E2EError) {
        guard secret.count == Self.secretBytes else { throw .malformed("the secret is 32 bytes") }
        guard privateScalar.count == Self.scalarBytes,
            let privateKey = try? P256.KeyAgreement.PrivateKey(rawRepresentation: privateScalar)
        else { throw .malformed("the private key is a P-256 scalar") }
        self.secret = secret
        self.privateScalar = privateScalar
        publicPoint = privateKey.publicKey.x963Representation
        kid = Self.kid(of: secret)
        contentKey = Self.derive(secret, info: "pai-e2e/v1/enc", bytes: 32)
    }

    /// The key id a secret derives, for comparing an entered key with the server's before
    /// anything is unwrapped.
    public static func kid(of secret: Data) -> String {
        Base64URL.encode(derive(secret, info: "pai-e2e/v1/kid", bytes: 8))
    }

    private static func derive(_ secret: Data, info: String, bytes: Int) -> Data {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: secret), salt: Data(), info: Data(info.utf8), outputByteCount: bytes
        ).withUnsafeBytes { Data($0) }
    }

    // MARK: Making and taking a key

    /// What a new key uploads: the three values of `PUT /api/e2e/key`.
    public struct Upload: Codable, Equatable, Sendable {
        public let kid: String
        public let publicKey: String
        public let wrappedPrivate: String

        enum CodingKeys: String, CodingKey {
            case kid
            case publicKey = "public_key"
            case wrappedPrivate = "wrapped_private"
        }
    }

    /// A new key from the platform's secure random source: a random secret and a random pair.
    public static func generate() -> E2EKey {
        let secret = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let scalar = P256.KeyAgreement.PrivateKey().rawRepresentation
        // Both values were just made to the sizes the initializer checks.
        return try! E2EKey(secret: secret, privateScalar: scalar)
    }

    /// The values the server keeps: the key id, the public point and the private scalar sealed
    /// under the secret.
    public var upload: Upload {
        Upload(
            kid: kid, publicKey: Base64URL.encode(publicPoint),
            wrappedPrivate: seal(.privateScalar, Base64URL.encode(privateScalar)))
    }

    /// The key a device rebuilds from its secret and the server's `wrapped_private`. Refused when
    /// the wrapped value is not under this secret or holds no P-256 scalar.
    public static func unwrap(secret: Data, wrappedPrivate: String) throws(E2EError) -> E2EKey {
        let envelope = try E2EEnvelope(parsing: wrappedPrivate)
        guard envelope.mode == .secret, envelope.kid == kid(of: secret) else { throw .otherKey }
        let content = SymmetricKey(data: derive(secret, info: "pai-e2e/v1/enc", bytes: 32))
        let plaintext = try envelope.open(key: content)
        guard let d = E2EPlaintext.read(plaintext, .privateScalar) else { throw .missingField }
        return try E2EKey(secret: secret, privateScalar: Base64URL.decode(d, length: scalarBytes))
    }

    // MARK: Fields

    /// `text` sealed as `field` (mode `s`). `nonce` is fixed only by the vectors.
    public func seal(_ field: E2EField, _ text: String, nonce: Data? = nil) -> String {
        sealBytes(E2EPlaintext.write(field, text), nonce: nonce)
    }

    func sealBytes(_ plaintext: Data, nonce: Data? = nil) -> String {
        E2EEnvelope.seal(plaintext, key: SymmetricKey(data: contentKey), header: "pe1.s.\(kid).", nonce: nonce)
    }

    /// The text `envelope` holds for `field`.
    public func open(_ envelope: String, _ field: E2EField) throws(E2EError) -> String {
        guard let text = E2EPlaintext.read(try openBytes(envelope), field) else { throw .missingField }
        return text
    }

    /// The plaintext bytes of an envelope of either mode under this key.
    func openBytes(_ text: String) throws(E2EError) -> Data {
        if let known = opened.plaintext(of: text) { return known }
        let plaintext = try openUncached(text)
        opened.remember(plaintext, of: text)
        return plaintext
    }

    private func openUncached(_ text: String) throws(E2EError) -> Data {
        let envelope = try E2EEnvelope(parsing: text)
        guard envelope.kid == kid else { throw .otherKey }
        switch envelope.mode {
        case .secret:
            return try envelope.open(key: SymmetricKey(data: contentKey))
        case .public:
            guard let ephemeral = envelope.ephemeral,
                let privateKey = try? P256.KeyAgreement.PrivateKey(rawRepresentation: privateScalar)
            else { throw .doesNotOpen }
            let shared = try E2ECurve.sharedSecret(privateKey, E2ECurve.publicKey(ephemeral))
            let key = E2ECurve.sealKey(sharedSecret: shared, ephemeral: ephemeral, recipient: publicPoint)
            return try envelope.open(key: key)
        }
    }

    public static func == (lhs: E2EKey, rhs: E2EKey) -> Bool {
        lhs.secret == rhs.secret && lhs.privateScalar == rhs.privateScalar
    }
}

/// Which field an envelope holds: the key of its one-field JSON object.
public enum E2EField: String, Sendable {
    /// A todo's title.
    case title
    /// A todo's description and a note's body.
    case body
    /// A self-report's text.
    case text
    /// The private scalar inside `wrapped_private`.
    case privateScalar = "d"
}

/// The plaintext of an envelope: a UTF-8 JSON object with one field per kind. A reader takes the
/// field it needs and ignores any other key.
enum E2EPlaintext {
    static func write(_ field: E2EField, _ text: String) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        // Encoding a one-string dictionary cannot fail.
        return try! encoder.encode([field.rawValue: text])
    }

    static func read(_ plaintext: Data, _ field: E2EField) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: plaintext) as? [String: Any] else { return nil }
        return object[field.rawValue] as? String
    }
}

// MARK: - The key as text

/// The key as the person keeps it in a password manager: `pai-key-v1.<secret>.<check>`, the check
/// being the first 3 bytes of SHA-256 of the secret, so a typo or a cut paste is caught before
/// anything is asked of the server.
public enum E2EKeyText {
    static let prefix = "pai-key-v1."

    public enum Problem: Error, Equatable, Sendable {
        /// Not shaped like a key: no prefix, a part missing, a foreign character.
        case notAKey
        /// Shaped like one, but the check does not match: a character is wrong.
        case wrongCheck

        public var message: String {
            switch self {
            case .notAKey: "This is not a whole key. It starts with pai-key-v1. and has two more parts."
            case .wrongCheck: "A character of this key is wrong. Paste it again from your password manager."
            }
        }
    }

    public static func text(of secret: Data) -> String {
        prefix + Base64URL.encode(secret) + "." + Base64URL.encode(check(secret))
    }

    /// The secret `text` holds. Surrounding whitespace is forgiven, nothing inside it.
    public static func secret(from text: String) throws(Problem) -> Data {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(prefix) else { throw .notAKey }
        let parts = trimmed.dropFirst(prefix.count).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2,
            let secret = try? Base64URL.decode(String(parts[0]), length: E2EKey.secretBytes),
            let check = try? Base64URL.decode(String(parts[1]), length: 3)
        else { throw .notAKey }
        guard Self.check(secret) == check else { throw .wrongCheck }
        return secret
    }

    private static func check(_ secret: Data) -> Data {
        Data(SHA256.hash(data: secret).prefix(3))
    }
}

// MARK: - Notes

/// An encrypted note's body: exactly one fenced block with the info word `pai-e2e` holding one
/// envelope of `{"body"}`. Its title, frontmatter and attachments stay in the clear, and the fence
/// passes through the sync engine and Obsidian unchanged. The rule is the server's
/// (`e2e.note_envelope`), held to the shared `note_fences` vectors.
public enum E2ENoteBody {
    /// The envelope an encrypted note's body holds; nil for a note in the clear. A body that does
    /// not start with the fence is answered from its first bytes, whatever its length.
    public static func envelope(of body: String) -> String? {
        let start = body.utf8.drop { [32, 9, 10, 13, 11, 12].contains($0) }
        guard start.starts(with: "```pai-e2e".utf8) else { return nil }
        let fence = #/\A```pai-e2e[ \t]*\r?\n(?<envelope>[A-Za-z0-9._-]+)[ \t]*\r?\n```\z/#
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        // By scalars: as a `Character`, CRLF is one grapheme that `\r?\n` would not match.
        guard let match = trimmed.wholeMatch(of: fence.matchingSemantics(.unicodeScalar)) else { return nil }
        let envelope = String(match.output.envelope)
        return E2EEnvelope.isWellFormed(envelope) ? envelope : nil
    }

    public static func isEncrypted(_ body: String) -> Bool { envelope(of: body) != nil }

    /// The body a note is saved with once `text` is sealed under `key`.
    public static func sealed(_ text: String, with key: E2EKey) -> String {
        "```pai-e2e\n" + key.seal(.body, text) + "\n```\n"
    }

    /// The words an encrypted note's body holds; nil for a body in the clear.
    public static func open(_ body: String, with key: E2EKey) throws(E2EError) -> String? {
        guard let envelope = envelope(of: body) else { return nil }
        return try key.open(envelope, .body)
    }
}

/// Envelopes already opened under one key, by their text. Bounded: past the limit it starts over.
/// A note's body is opened once per edit by the notes store itself and is not kept here.
final class E2EOpenings: Sendable {
    private let held = Mutex<[String: Data]>([:])
    static let limit = 4096
    static let longest = 4096

    func plaintext(of envelope: String) -> Data? {
        guard envelope.utf8.count <= Self.longest else { return nil }
        return held.withLock { $0[envelope] }
    }

    func remember(_ plaintext: Data, of envelope: String) {
        guard envelope.utf8.count <= Self.longest else { return }
        held.withLock { opened in
            if opened.count >= Self.limit { opened.removeAll(keepingCapacity: true) }
            opened[envelope] = plaintext
        }
    }
}
