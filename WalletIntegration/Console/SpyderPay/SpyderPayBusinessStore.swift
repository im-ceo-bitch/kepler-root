import Foundation
import Security
import CryptoKit
import SpyderPayKit

struct SpyderPayBusinessStore {
    let origin: URL
    let identity: String
    private var query: [String: Any] {
        let key = SHA256.hash(data: Data((origin.absoluteString + "|" + identity).utf8)).map { String(format: "%02x", $0) }.joined()
        return [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"com.spyder.wallet.pay.business-operation.v1",kSecAttrAccount as String:key,kSecAttrSynchronizable as String:false]
    }
    func load() throws -> SpyderPayBusinessOperation? {
        var q=query; q[kSecReturnData as String]=true; q[kSecMatchLimit as String]=kSecMatchLimitOne
        var item:CFTypeRef?; let status=SecItemCopyMatching(q as CFDictionary,&item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess,let data=item as? Data,data.count <= 4096 else { throw WalletError.invalidResponse }
        let op=try JSONDecoder().decode(SpyderPayBusinessOperation.self,from:data);try op.validate();return op
    }
    func save(_ op:SpyderPayBusinessOperation) throws {
        try op.validate();var q=query;q[kSecAttrAccessible as String]=kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        q[kSecAttrGeneric as String]=Data(op.request.uuidString.utf8);q[kSecValueData as String]=try JSONEncoder().encode(op)
        guard SecItemAdd(q as CFDictionary,nil)==errSecSuccess else { throw WalletError.mismatch }
    }
    func remove(_ op:SpyderPayBusinessOperation) throws {
        var q=query;q[kSecAttrGeneric as String]=Data(op.request.uuidString.utf8)
        guard SecItemDelete(q as CFDictionary)==errSecSuccess else { throw WalletError.mismatch }
    }
}
