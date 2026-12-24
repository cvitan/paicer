import Foundation
import Security

/// Where the sign-in is kept.
protocol SecretStore: AnyObject {
    /// Nothing if there is none. Throws if it can't be read now.
    func read(_ name: String) throws -> Data?
    func write(_ data: Data, _ name: String) throws
    func delete(_ name: String)
}

/// Stays on this phone: it is in no backup and on no other device.
final class Keychain: SecretStore {
    private func item(_ name: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword, kSecAttrService: "fit.paicer.chatgpt",
            kSecAttrAccount: name,
        ]
    }

    func read(_ name: String) throws -> Data? {
        var query = item(name)
        query[kSecReturnData] = true
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw ChatGPTProblem.other("keychain_\(abs(status))") }
        return found as? Data
    }

    func write(_ data: Data, _ name: String) throws {
        let values: [CFString: Any] = [
            kSecValueData: data,
            // Also while locked, because access can be renewed just then.
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(item(name) as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(item(name).merging(values) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ChatGPTProblem.other("keychain_\(abs(status))") }
    }

    func delete(_ name: String) { SecItemDelete(item(name) as CFDictionary) }
}
