import Foundation
import WalletCore
import LocalAuthentication

/// The result contains only public addresses. No seed, key, signature or network call.
struct WalletRecoveryProbe: Sendable, Equatable {
    let ethereum: String
    let bitcoin: String
    let solana: String
    let tron: String
    static func derive(phrase: String) throws -> Self {
        let canonical = try WalletVault.canonicalPhrase(phrase)
        let addresses = try SpyderAddressDeriver.addresses(phrase: canonical)
        guard let eth = addresses.first(where: { $0.chain == .ethereum })?.value,
              let btc = addresses.first(where: { $0.chain == .bitcoin })?.value,
              let sol = addresses.first(where: { $0.chain == .solana })?.value,
              addresses.allSatisfy({ WalletAddressValidator.check($0.value, for: $0.chain) == .valid }),
              let wallet = HDWallet(mnemonic: canonical, passphrase: "") else { throw SpyderDerivationError.invalidTestVector }
        try WalletTronSigning.ensureLibraryVector()
        let tron = wallet.getAddressForCoin(coin: .tron)
        guard WalletTronAddress.payload(tron) != nil else { throw SpyderDerivationError.invalidTestVector }
        return Self(ethereum: eth.lowercased(), bitcoin: btc.lowercased(), solana: sol, tron: tron)
    }
    static func authenticated(walletID: String, context: LAContext) throws -> Self {
        var words = try WalletVault.revealForSigning(id: walletID, reason: "Проверить адреса восстановления Spyder Wallet. Без перевода средств.", context: context)
        defer { words.removeAll(keepingCapacity: false) }
        return try derive(phrase: words.joined(separator: " "))
    }
}
