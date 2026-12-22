import Foundation
import Security

/// Keychain 封装。所有 Token、设备 ID、Logto 会话都放这里，不进 UserDefaults。
enum Keychain {
    enum Item {
        static let service = "com.alsoapp.aim"
        static let sessionVault = "session-vault"
        static let deviceIdentity = "device-identity"
        static let logtoTokens = "logto-tokens"
    }

    @discardableResult
    static func set(_ data: Data, account: String, service: String = Item.service) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return true }
        if status == errSecItemNotFound {
            var create = query
            create.merge(attributes) { _, new in new }
            return SecItemAdd(create as CFDictionary, nil) == errSecSuccess
        }
        return false
    }

    static func get(account: String, service: String = Item.service) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    @discardableResult
    static func delete(account: String, service: String = Item.service) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
