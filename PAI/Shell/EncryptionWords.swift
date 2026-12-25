import PAIKit

/// The words every encryption control and lock shares, so Todos, Notes, Me and Settings say the
/// same thing as the web does.
enum EncryptionWords {
    static let firstThenWrite = "Encrypt first, then write. What was here before stays in history and backups."

    /// Under a lock: why the words cannot be read here, and how to read them.
    static func lockedHint(hasKey: Bool) -> String {
        hasKey
            ? "It does not open with the key on this \(ThisDevice.name)."
            : "Enter your encryption key in Settings › Encryption to read it."
    }
}
