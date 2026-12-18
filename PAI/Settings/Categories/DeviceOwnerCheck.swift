import LocalAuthentication

/// Asks the person to prove they are the one holding the phone: Face ID, with the passcode as the
/// fallback iOS offers itself. A phone with no passcode cannot ask, and the answer is yes there:
/// the Keychain item the key sits in is no safer than the screen is.
enum DeviceOwnerCheck {
    @MainActor
    static func confirm(reason: String) async -> Bool {
        let context = LAContext()
        var unavailable: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &unavailable) else { return true }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }
}
