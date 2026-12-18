#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif

/// SHA-256, for the PKCE code challenge, the sleep PIN and a file's blob name: CryptoKit's, which
/// swift-crypto provides on Linux.
enum Sha256 {
    static func digest(_ message: [UInt8]) -> [UInt8] {
        Array(SHA256.hash(data: message))
    }
}
