import Foundation
import Security

/// Minimal zero-dependency macOS Keychain helper for sensitive credentials
/// (ListenBrainz token, Last.fm secret/session key, Local API Bearer token).
enum KeychainStore {
    nonisolated static let service = "com.nonbytes.auralis"

    /// Reads a UTF-8 secret from the user's Keychain.
    nonisolated static func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Inserts or updates a UTF-8 secret in the user's Keychain.
    /// Passing an empty string deletes the stored item cleanly.
    @discardableResult
    nonisolated static func write(_ value: String, account: String) -> Bool {
        if value.isEmpty {
            return delete(account: account)
        }
        let encoded = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: encoded,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = encoded
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        }
        return false
    }

    @discardableResult
    nonisolated static func delete(account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    /// One-time migration: moves any legacy plaintext value from `UserDefaults` into Keychain and removes it from the plist.
    nonisolated static func loadOrMigrate(account: String, defaults: UserDefaults, key: String) -> String {
        if let stored = read(account: account), !stored.isEmpty {
            // Ensure legacy plaintext entry is scrubbed if it still exists.
            if defaults.object(forKey: key) != nil {
                defaults.removeObject(forKey: key)
            }
            return stored
        }
        if let legacy = defaults.string(forKey: key), !legacy.isEmpty {
            if write(legacy, account: account) {
                defaults.removeObject(forKey: key)
            }
            return legacy
        }
        return ""
    }
}
