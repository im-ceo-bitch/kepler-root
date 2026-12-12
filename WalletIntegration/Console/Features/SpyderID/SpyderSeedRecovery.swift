import Foundation
import CryptoKit
import SpyderCore
import LocalAuthentication

// v1 uses the validated canonical BIP39 mnemonic as high-entropy input.
// Never use a blockchain signing private key for identity or encryption.
enum SpyderSeedRecovery {
    private static func derive(_ phrase: String, purpose: String) throws -> SymmetricKey {
        let canonical = try WalletVault.canonicalPhrase(phrase)
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(canonical.utf8)),
            salt: Data("com.spyder.wallet.root.v1".utf8), info: Data(purpose.utf8), outputByteCount: 32)
    }
    static func vaultKey(_ phrase: String) throws -> SymmetricKey {
        try derive(phrase, purpose: "vault-recovery.v1")
    }
    static func identity(_ phrase: String) throws -> String {
        let canonical = try WalletVault.canonicalPhrase(phrase)
        if canonical.split(separator: " ").count == 24 { return try PersonalIdentity.identityID(canonical) }
        let key = try derive(canonical, purpose: "identity-signing.v1")
        let signing = try Curve25519.Signing.PrivateKey(rawRepresentation: key.withUnsafeBytes { Data($0) })
        return signing.publicKey.rawRepresentation.map { String(format: "%02x", $0) }.joined()
    }
    // No mnemonic in view state, disk, transport or logs.
    static func withWallet<T>(_ id: String, operation: (String) throws -> T) throws -> T {
        let context = LAContext()
        defer { context.invalidate() }
        let words = try WalletVault.revealForSigning(id: id, reason: "Подтвердите доступ к Spyder ID", context: context)
        return try operation(words.joined(separator: " "))
    }
    static func seal(_ records: [SpyderIDRecord], phrase: String) throws -> Data {
        try SpyderIDCodec.seal(records, key: vaultKey(phrase))
    }
}
