#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif
import Foundation

/// The end-to-end envelope: one ASCII string holding a field sealed under a person's key. The
/// contract is pai-cloud `docs/architecture/e2e.md`; `shared/e2e-vectors.json` there is what
/// `E2EVectorsTests` holds this file to, byte for byte.
///
/// ```
/// pe1.s.<kid>.<nonce>.<ciphertext>              sealed by a device holding the secret
/// pe1.p.<kid>.<ephemeral>.<nonce>.<ciphertext>  sealed to the public key by the server
/// ```
///
/// Every binary part is canonical unpadded base64url. The authenticated data is the text before
/// the nonce, its last dot included, so version, mode, key id and ephemeral key cannot be swapped.
public struct E2EEnvelope: Equatable, Sendable {
    public enum Mode: String, Sendable {
        /// Sealed with the content key, by a device holding the secret: end to end.
        case secret = "s"
        /// Sealed to the public key by someone without the secret: the server, for text that
        /// reached it in the clear ("encrypted on arrival").
        case `public` = "p"
    }

    public let mode: Mode
    public let kid: String
    /// Mode `p` only: the sender's one-time P-256 point, uncompressed.
    public let ephemeral: Data?
    public let nonce: Data
    /// AES-256-GCM output: the encrypted bytes followed by the 16-byte tag.
    public let ciphertext: Data
    /// The authenticated data: everything before the nonce, its last dot included.
    public let header: String

    static let version = "pe1"
    static let kidBytes = 8
    static let nonceBytes = 12
    static let tagBytes = 16
    static let pointBytes = 65

    /// Reads `text` as an envelope and checks its shape; says nothing about whether it opens.
    public init(parsing text: String) throws(E2EError) {
        guard text.allSatisfy(\.isASCII) else { throw .malformed("an envelope is ASCII text") }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts[0] == Self.version else { throw .malformed("an envelope starts with pe1.") }
        guard parts.count >= 2, let mode = Mode(rawValue: parts[1]) else { throw .malformed("the mode is s or p") }
        guard parts.count == (mode == .secret ? 5 : 6) else { throw .malformed("wrong number of parts") }
        _ = try Base64URL.decode(parts[2], length: Self.kidBytes)
        if mode == .public {
            let point = try Base64URL.decode(parts[3], length: Self.pointBytes)
            _ = try E2ECurve.publicKey(point)
            ephemeral = point
        } else {
            ephemeral = nil
        }
        nonce = try Base64URL.decode(parts[parts.count - 2], length: Self.nonceBytes)
        ciphertext = try Base64URL.decode(parts[parts.count - 1])
        guard ciphertext.count >= Self.tagBytes else { throw .malformed("the ciphertext is shorter than its tag") }
        self.mode = mode
        kid = parts[2]
        header = parts.dropLast(2).joined(separator: ".") + "."
    }

    /// Whether `text` reads as an envelope, whoever it is sealed for.
    public static func isWellFormed(_ text: String) -> Bool {
        (try? E2EEnvelope(parsing: text)) != nil
    }

    /// `plaintext` sealed under `key` behind `header`. `nonce` is fixed only by the vectors.
    static func seal(_ plaintext: Data, key: SymmetricKey, header: String, nonce: Data? = nil) -> String {
        let gcmNonce = nonce.flatMap { try? AES.GCM.Nonce(data: $0) } ?? AES.GCM.Nonce()
        // Sealing with a valid key and a 12-byte nonce cannot fail; a failure here is a broken
        // platform, not an input to handle.
        let box = try! AES.GCM.seal(plaintext, using: key, nonce: gcmNonce, authenticating: Data(header.utf8))
        return header + Base64URL.encode(Data(gcmNonce)) + "." + Base64URL.encode(box.ciphertext + box.tag)
    }

    /// The plaintext, opened with `key`; `.doesNotOpen` when the tag does not authenticate.
    func open(key: SymmetricKey) throws(E2EError) -> Data {
        do {
            let box = try AES.GCM.SealedBox(
                nonce: AES.GCM.Nonce(data: nonce), ciphertext: ciphertext.dropLast(Self.tagBytes),
                tag: ciphertext.suffix(Self.tagBytes))
            return try AES.GCM.open(box, using: key, authenticating: Data(header.utf8))
        } catch {
            throw .doesNotOpen
        }
    }
}

/// Why an envelope, a key or a key text was refused.
public enum E2EError: Error, Equatable, Sendable {
    /// Not an envelope at all: the shape is wrong.
    case malformed(String)
    /// Well formed, but sealed under another key than the one at hand.
    case otherKey
    /// Well formed and under this key, but it does not authenticate.
    case doesNotOpen
    /// It opened, but holds no text for the field asked for.
    case missingField
}

/// The P-256 parts of the contract: public points and the mode-`p` key.
enum E2ECurve {
    /// An uncompressed point as a key; refused when it is not one, or not on the curve.
    static func publicKey(_ point: Data) throws(E2EError) -> P256.KeyAgreement.PublicKey {
        guard point.count == E2EEnvelope.pointBytes, point.first == 4 else {
            throw .malformed("a public key is an uncompressed P-256 point")
        }
        do {
            return try P256.KeyAgreement.PublicKey(x963Representation: point)
        } catch {
            throw .malformed("the point is not on P-256")
        }
    }

    /// The AES key of a mode-`p` envelope: HKDF-SHA256 over the ECDH x-coordinate, salt the
    /// ephemeral point followed by the recipient's.
    static func sealKey(sharedSecret: Data, ephemeral: Data, recipient: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: sharedSecret), salt: ephemeral + recipient,
            info: Data("pai-e2e/v1/seal".utf8), outputByteCount: 32)
    }

    /// The ECDH x-coordinate between `privateKey` and `point`.
    static func sharedSecret(_ privateKey: P256.KeyAgreement.PrivateKey, _ point: P256.KeyAgreement.PublicKey)
        throws(E2EError) -> Data
    {
        do {
            return try privateKey.sharedSecretFromKeyAgreement(with: point).withUnsafeBytes { Data($0) }
        } catch {
            throw .doesNotOpen
        }
    }

    /// `plaintext` sealed to `recipient` (its uncompressed point) under `kid`, as the server seals
    /// a self-report on arrival. Whoever makes it cannot open it. `ephemeralScalar` and `nonce`
    /// are fixed only by the vectors.
    static func sealPublic(
        _ plaintext: Data, recipient: Data, kid: String, ephemeralScalar: Data? = nil, nonce: Data? = nil
    ) throws(E2EError) -> String {
        let ephemeral =
            (ephemeralScalar.flatMap { try? P256.KeyAgreement.PrivateKey(rawRepresentation: $0) })
            ?? P256.KeyAgreement.PrivateKey()
        let point = ephemeral.publicKey.x963Representation
        let shared = try sharedSecret(ephemeral, publicKey(recipient))
        let key = sealKey(sharedSecret: shared, ephemeral: point, recipient: recipient)
        return E2EEnvelope.seal(
            plaintext, key: key, header: "pe1.p.\(kid).\(Base64URL.encode(point)).", nonce: nonce)
    }
}

/// Unpadded base64url, read strictly: one spelling per value, so an envelope cannot be altered
/// without changing its text.
public enum Base64URL {
    public static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// The bytes of `text`; refused for padding, a character outside `A-Z a-z 0-9 - _`, spare
    /// bits that are not zero, or (with `length`) another length.
    public static func decode(_ text: String, length: Int? = nil) throws(E2EError) -> Data {
        let allowed = text.utf8.allSatisfy { byte in
            (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte) || byte == 45
                || byte == 95
        }
        guard allowed, text.utf8.count % 4 != 1 else { throw .malformed("not unpadded base64url") }
        var standard = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        standard += String(repeating: "=", count: (4 - standard.utf8.count % 4) % 4)
        guard let data = Data(base64Encoded: standard), encode(data) == text else {
            throw .malformed("not canonical base64url")
        }
        if let length, data.count != length { throw .malformed("a part of \(data.count) bytes, not \(length)") }
        return data
    }
}
