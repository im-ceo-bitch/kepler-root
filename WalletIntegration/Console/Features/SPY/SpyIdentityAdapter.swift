#if SPY_EXPERIMENTAL
import Foundation
import CryptoKit
import SpyderCore
import LocalAuthentication

// This adapter is intentionally outside the SDK. No seed is passed to Rust or persisted.
// SPY uses a separate, recoverable X25519 key. A signed card binds it to the existing
// Ed25519 identity. The contact's full identity ID must be verified out of band.
enum SpyIdentityAdapter {
    private static func derive(_ canonical: String, purpose: String) -> Data {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(canonical.utf8)),
            salt: Data("com.spyder.wallet.root.v1".utf8), info: Data(purpose.utf8), outputByteCount: 32).withUnsafeBytes { Data($0) }
    }
    private static func withPhrase<T>(_ binding: SpyderPersonalBinding, operation: (String) throws -> T) throws -> T {
        guard try SpyderPersonalBinding.read() == binding else { throw SpyError.authentication }
        let context = LAContext()
        defer { context.invalidate() }
        guard let certificate = try PersonalIdentityStore.unlock(role: .wallet, context: context),
              certificate.identityID == binding.identityID else { throw SpyError.authentication }
        try Task.checkCancellation()
        let signingContext = LAContext()
        defer { signingContext.invalidate() }
        let words = try WalletVault.revealForSigning(id: binding.accountID, reason: "Authenticate for SPY", context: signingContext)
        let canonical = try PersonalIdentity.canonicalPhrase(words.joined(separator: " "))
        guard try PersonalIdentity.identityID(canonical) == binding.identityID,
              try SpyderPersonalBinding.read() == binding else { throw SpyError.authentication }
        try Task.checkCancellation()
        return try operation(canonical)
    }
    static func privateKey(_ binding: SpyderPersonalBinding) throws -> Data {
        try withPhrase(binding) { derive($0, purpose: "spy-file-recipient-x25519.v1") }
    }
    static func card(_ binding: SpyderPersonalBinding) throws -> SpyRecipientCard {
        try withPhrase(binding) { phrase in
            var rootBytes = derive(phrase, purpose: "identity-signing.v1")
            var recipientBytes = derive(phrase, purpose: "spy-file-recipient-x25519.v1")
            defer { rootBytes.resetBytes(in: 0..<rootBytes.count); recipientBytes.resetBytes(in: 0..<recipientBytes.count) }
            let root = try Curve25519.Signing.PrivateKey(rawRepresentation: rootBytes)
            let recipient = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: recipientBytes)
            let prefix = SpyRecipientCard.magic + root.publicKey.rawRepresentation + recipient.publicKey.rawRepresentation
            let bytes = prefix + (try root.signature(for: SpyRecipientCard.domain + prefix))
            return try SpyRecipientCard.parse(bytes.base64EncodedString(), expectedID: binding.identityID)
        }
    }
}
#endif
