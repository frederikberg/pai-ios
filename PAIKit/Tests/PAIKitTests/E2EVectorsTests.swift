import Foundation
import Testing

@testable import PAIKit

/// `Resources/e2e-vectors.json` is a byte-identical copy of pai-cloud's `shared/e2e-vectors.json`,
/// the cases the server's Python and the web's WebCrypto are held to as well. A phone that seals
/// a field differently writes envelopes the web cannot open, and one that reads differently shows
/// a lock where the words are. Copied again by hand when it changes there.
///
/// On a Mac this runs against CryptoKit itself (`mac.yml`'s "Test what Linux cannot"); on Linux
/// against swift-crypto, which implements the same API.
@Suite("End-to-end vectors")
struct E2EVectorsTests {
    struct Vectors: Decodable {
        struct Key: Decodable {
            let secret, text, kid, publicKey, privateD: String
            let wrappedPrivate: Sealed
            enum CodingKeys: String, CodingKey {
                case secret, text, kid
                case publicKey = "public_key"
                case privateD = "private_d"
                case wrappedPrivate = "wrapped_private"
            }
        }
        struct Sealed: Decodable {
            let name: String?
            let plaintext, nonce, envelope: String
        }
        struct PublicCase: Decodable {
            let name, plaintext, nonce, envelope, ephemeralPrivate: String
            enum CodingKeys: String, CodingKey {
                case name, plaintext, nonce, envelope
                case ephemeralPrivate = "ephemeral_private"
            }
        }
        struct Malformed: Decodable { let name, fails, envelope: String }
        struct NoteFence: Decodable {
            let name, body: String
            let encrypted: Bool
        }
        struct KeyText: Decodable {
            let name, text: String
            let valid: Bool
        }
        let key: Key
        let symmetric: [Sealed]
        let `public`: [PublicCase]
        let malformed: [Malformed]
        let noteFences: [NoteFence]
        let keyTexts: [KeyText]
        enum CodingKeys: String, CodingKey {
            case key, symmetric, `public`, malformed
            case noteFences = "note_fences"
            case keyTexts = "key_texts"
        }
    }

    static let vectors: Vectors = {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Resources/e2e-vectors.json")
        return try! JSONDecoder().decode(Vectors.self, from: Data(contentsOf: path))
    }()

    static func bytes(_ b64u: String) throws -> Data { try Base64URL.decode(b64u) }

    static func key() throws -> E2EKey {
        try E2EKey(secret: bytes(vectors.key.secret), privateScalar: bytes(vectors.key.privateD))
    }

    @Test("The key derives the vectors' key id and public point, and its text form both ways")
    func theKey() throws {
        let key = try Self.key()
        #expect(key.kid == Self.vectors.key.kid)
        #expect(E2EKey.kid(of: key.secret) == Self.vectors.key.kid)
        #expect(Base64URL.encode(key.publicPoint) == Self.vectors.key.publicKey)
        #expect(E2EKeyText.text(of: key.secret) == Self.vectors.key.text)
        #expect(try E2EKeyText.secret(from: Self.vectors.key.text) == key.secret)
    }

    @Test("wrapped_private is reproduced byte for byte and unwraps to the private scalar")
    func wrappedPrivate() throws {
        let key = try Self.key()
        let wrapped = Self.vectors.key.wrappedPrivate
        #expect(
            key.sealBytes(Data(wrapped.plaintext.utf8), nonce: try Self.bytes(wrapped.nonce)) == wrapped.envelope)
        let unwrapped = try E2EKey.unwrap(secret: key.secret, wrappedPrivate: wrapped.envelope)
        #expect(unwrapped == key)
        // What a new key uploads opens the same way.
        let made = E2EKey.generate()
        #expect(try E2EKey.unwrap(secret: made.secret, wrappedPrivate: made.upload.wrappedPrivate) == made)
    }

    @Test("Every mode-s case opens to its plaintext and is reproduced from its nonce")
    func symmetric() throws {
        let key = try Self.key()
        #expect(!Self.vectors.symmetric.isEmpty)
        for sealed in Self.vectors.symmetric {
            #expect(try key.openBytes(sealed.envelope) == Data(sealed.plaintext.utf8), "\(sealed.name ?? "")")
            #expect(
                key.sealBytes(Data(sealed.plaintext.utf8), nonce: try Self.bytes(sealed.nonce)) == sealed.envelope,
                "\(sealed.name ?? "")")
        }
    }

    @Test("Every mode-p case opens with the unwrapped key and is reproduced from its ephemeral key")
    func publicKeyCases() throws {
        let key = try E2EKey.unwrap(
            secret: try Self.bytes(Self.vectors.key.secret), wrappedPrivate: Self.vectors.key.wrappedPrivate.envelope)
        #expect(!Self.vectors.public.isEmpty)
        for sealed in Self.vectors.public {
            #expect(try key.openBytes(sealed.envelope) == Data(sealed.plaintext.utf8), "\(sealed.name)")
            let made = try E2ECurve.sealPublic(
                Data(sealed.plaintext.utf8), recipient: key.publicPoint, kid: key.kid,
                ephemeralScalar: try Self.bytes(sealed.ephemeralPrivate), nonce: try Self.bytes(sealed.nonce))
            #expect(made == sealed.envelope, "\(sealed.name)")
        }
    }

    @Test("Every malformed case fails at its stage: the shape, or opening")
    func malformed() throws {
        let key = try Self.key()
        #expect(Self.vectors.malformed.contains { $0.fails == "parse" })
        #expect(Self.vectors.malformed.contains { $0.fails == "open" })
        for bad in Self.vectors.malformed {
            switch bad.fails {
            case "parse":
                #expect(!E2EEnvelope.isWellFormed(bad.envelope), "\(bad.name)")
            case "open":
                #expect(E2EEnvelope.isWellFormed(bad.envelope), "\(bad.name)")
                #expect(throws: E2EError.self, "\(bad.name)") { try key.openBytes(bad.envelope) }
            default:
                Issue.record("unknown stage \(bad.fails) in \(bad.name)")
            }
        }
    }

    @Test("Every note body is read as encrypted or not exactly as the server reads it")
    func noteFences() {
        #expect(Self.vectors.noteFences.contains { $0.encrypted })
        #expect(Self.vectors.noteFences.contains { !$0.encrypted })
        for fence in Self.vectors.noteFences {
            #expect(E2ENoteBody.isEncrypted(fence.body) == fence.encrypted, "\(fence.name)")
        }
    }

    @Test("Every key text reads or is refused as the vectors say")
    func keyTexts() {
        for keyText in Self.vectors.keyTexts {
            #expect(((try? E2EKeyText.secret(from: keyText.text)) != nil) == keyText.valid, "\(keyText.name)")
        }
    }

    @Test("A field sealed here opens to the same words, and is refused for another field or key")
    func roundTrip() throws {
        let key = try Self.key()
        let words = "Geschenk für Oma 🎁\nline two \"quoted\" / slash"
        let envelope = key.seal(.title, words)
        #expect(try key.open(envelope, .title) == words)
        #expect(throws: E2EError.missingField) { try key.open(envelope, .body) }
        #expect(throws: E2EError.otherKey) { try E2EKey.generate().open(envelope, .title) }
        // Two seals of the same words differ: nothing about the text shows through.
        #expect(key.seal(.title, words) != envelope)
        let note = E2ENoteBody.sealed("A private note", with: key)
        #expect(E2ENoteBody.isEncrypted(note))
        #expect(try E2ENoteBody.open(note, with: key) == "A private note")
    }
}
