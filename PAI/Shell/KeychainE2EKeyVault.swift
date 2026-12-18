import Foundation
import PAIKit
import Security

/// Where this phone keeps the person's encryption key: one Keychain item, readable once the phone
/// has been unlocked after a restart (so the share sheet and a background refresh open encrypted
/// items too), never synced to iCloud and never restored onto another device.
///
/// A simulator build without signing has no keychain-access-group entitlement, so fixture runs
/// use `InMemoryE2EKeyVault` instead (`AppEnvironment.makeEncryption`).
struct KeychainE2EKeyVault: E2EKeyVault {
    private let service: String
    private let account = "e2e-key"

    init(service: String = Bundle.main.bundleIdentifier ?? "com.frederikberg.pai") {
        self.service = service
    }

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
    }

    func read() -> Data? {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    /// Delete-then-add, as for the sign-in: an update of a missing item fails.
    @discardableResult
    func write(_ data: Data) -> Bool {
        delete()
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    func delete() {
        SecItemDelete(query as CFDictionary)
    }
}
