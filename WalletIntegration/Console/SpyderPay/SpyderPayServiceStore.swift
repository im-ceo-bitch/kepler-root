import Foundation
import Security
import CryptoKit
import SpyderPayKit

struct SpyderPayServiceStore {
    let origin: URL
    let identity: String
    private var query: [String: Any] {
        let digest = SHA256.hash(data: Data((origin.absoluteString + "|" + identity).utf8))
        let key = digest.map { String(format: "%02x", $0) }.joined()
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.spyder.wallet.pay.service-operation.v1", kSecAttrAccount as String: key, kSecAttrSynchronizable as String: false]
    }
    func load() throws -> SpyderPayServiceOperation? {
        var q = query; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data, data.count <= 16384 else { throw WalletError.invalidResponse }
        let record = try JSONDecoder().decode(SpyderPayServiceOperation.self, from: data)
        try record.validate(); return record
    }
    func save(_ operation: SpyderPayServiceOperation, initial: Bool) throws {
        try operation.validate()
        let data = try JSONEncoder().encode(operation)
        var q = query
        let ref = Data(operation.request.utf8)
        if initial {
            q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            q[kSecAttrGeneric as String] = ref; q[kSecValueData as String] = data
            guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw WalletError.mismatch }
        } else {
            q[kSecAttrGeneric as String] = ref
            guard SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecSuccess else { throw WalletError.mismatch }
        }
    }
    func remove(_ operation: SpyderPayServiceOperation) throws {
        guard operation.terminal else { throw WalletError.mismatch }
        var q = query; q[kSecAttrGeneric as String] = Data(operation.request.utf8)
        guard SecItemDelete(q as CFDictionary) == errSecSuccess else { throw WalletError.mismatch }
    }
}
