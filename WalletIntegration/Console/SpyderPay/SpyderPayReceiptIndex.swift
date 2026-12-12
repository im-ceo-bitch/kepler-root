import Foundation
import Security
import CryptoKit
import SpyderPayKit

/// Local discovery index only. A receipt is always re-fetched and verified by SDK.
/// Individual immutable references avoid overwriting concurrent or unresolved payments.
struct SpyderPayReceiptIndex {
    let origin: URL
    let identity: String
    private var service: String {
        let digest = SHA256.hash(data: Data((origin.absoluteString + "|" + identity).utf8))
        return "com.spyder.wallet.pay.receipt-index.v1." + digest.map { String(format: "%02x", $0) }.joined()
    }
    private var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrSynchronizable as String: false] }
    func save(_ checkout: SandboxCheckout) throws {
        try checkout.validate(); guard checkout.state == "paid" else { throw WalletError.invalidInput }
        var q = query; q[kSecAttrAccount as String] = checkout.id
        let data = try JSONEncoder().encode(checkout)
        var add = q; add[kSecValueData as String] = data; add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let old = result as? Data else { throw WalletError.invalidResponse }
            let saved = try JSONDecoder().decode(SandboxCheckout.self, from: old); try saved.matches(checkout)
            guard saved.state == "paid" else { throw WalletError.mismatch }
        } else if status != errSecSuccess { throw WalletError.invalidResponse }
    }
    func load() throws -> [SandboxCheckout] {
        var q = query; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let records = result as? [Data] else { throw WalletError.invalidResponse }
        return try records.map { data in
            guard data.count <= 16384 else { throw WalletError.invalidResponse }
            let value = try JSONDecoder().decode(SandboxCheckout.self, from: data); try value.validate()
            guard value.state == "paid" else { throw WalletError.invalidResponse }; return value
        }.sorted { ($0.finalized ?? $0.created) > ($1.finalized ?? $1.created) }
    }
}
