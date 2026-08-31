import Foundation
import Security
import Shared

/// Keychain-backed `SecureStore`.
///
/// The Kotlin core declares storage as an interface rather than doing it itself,
/// so this stays in Swift where the Keychain API is native and no C interop is
/// involved. It must subclass `NSObject` - that is how Kotlin/Native exports
/// interfaces for Swift to conform to.
final class KeychainSecureStore: NSObject, SecureStore {

    private let service: String
    private let accessGroup: String?

    /// - Parameter accessGroup: a shared Keychain group lets the phone and the
    ///   watch see the same token. Both need the entitlement; without it, leave
    ///   this nil and the watch relies on the synced snapshot instead.
    init(service: String = "app.openmultisport", accessGroup: String? = nil) {
        self.service = service
        self.accessGroup = accessGroup
    }

    func read(key: String) -> String? {
        var query = baseQuery(for: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func write(key: String, value: String) {
        guard let data = value.data(using: .utf8) else { return }
        let query = baseQuery(for: key)

        let attributes: [String: Any] = [
            kSecValueData as String: data,
            // The watch needs the token after a reboot before the first unlock
            // of the paired phone, so this cannot be ...ThisDeviceOnly.
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]

        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            insert.merge(attributes) { current, _ in current }
            SecItemAdd(insert as CFDictionary, nil)
        }
    }

    func delete(key: String) {
        SecItemDelete(baseQuery(for: key) as CFDictionary)
    }

    private func baseQuery(for key: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        return query
    }
}
