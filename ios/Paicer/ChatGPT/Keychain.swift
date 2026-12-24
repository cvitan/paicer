import Foundation
import Security

/// Where the sign-in is kept.
protocol SecretStore: AnyObject {
    func read(_ name: String) -> Data?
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

    func read(_ name: String) -> Data? {
        var query = item(name)
        query[kSecReturnData] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess else { return nil }
        return found as? Data
    }

    func write(_ data: Data, _ name: String) throws {
        let values: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        var status = SecItemUpdate(item(name) as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(item(name).merging(values) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ChatGPTProblem.other("keychain_\(status)") }
    }

    func delete(_ name: String) { SecItemDelete(item(name) as CFDictionary) }
}
