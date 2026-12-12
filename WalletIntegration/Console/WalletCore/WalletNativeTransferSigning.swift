import Foundation
import CryptoKit
import WalletCore
import LocalAuthentication

enum WalletNativeSigning {
    static func address(walletID: String, kind: WalletNativeKind) throws -> String {
        var words = try WalletVault.revealForBackup(id: walletID)
        defer { words.removeAll(keepingCapacity: false) }
        let entries = try SpyderAddressDeriver.addresses(phrase: words.joined(separator: " "))
        guard let value = entries.first(where: { $0.chain == kind.chain })?.value, let normalized = WalletNativeBytes.recipient(value, kind: kind) else { throw WalletNativeError.signature }
        return normalized
    }
    static func sign(_ quote: WalletNativeQuote, walletID: String) throws -> WalletNativeSigned {
        try quote.fresh()
        let amount = WalletNativeBytes.display(quote.amount, decimals: quote.decimals)
        let fee = WalletNativeBytes.display(quote.fee, decimals: quote.kind.feeDecimals)
        let reason = "Перевод \(amount) \(quote.kind.rawValue) · \(quote.kind.network). Получатель \(quote.recipient). Комиссия \(fee) \(quote.kind.feeTicker)."
        var words = try WalletVault.revealForSigning(id: walletID, reason: reason, context: LAContext())
        defer { words.removeAll(keepingCapacity: false) }
        try quote.fresh()
        try SpyderAddressDeriver.validateLibraryVectors()
        guard let hd = HDWallet(mnemonic: words.joined(separator: " "), passphrase: "") else { throw WalletNativeError.signature }
        return try signAuthenticated(quote, wallet: hd)
    }
    // Shared implementation for production and the public offline signing fixture.
    static func signAuthenticated(_ quote: WalletNativeQuote, wallet hd: HDWallet) throws -> WalletNativeSigned {
        try quote.fresh()
        if let plan = quote.btc {
            let key = hd.getKeyForCoin(coin: .bitcoin), pub = key.getPublicKeySecp256k1(compressed: true)
            guard hd.getAddressForCoin(coin: .bitcoin).lowercased() == quote.sender,
                  try WalletNativeBytes.btcScript(quote.sender) == Data([0,20]) + Hash.sha256RIPEMD(data: pub.data) else { throw WalletNativeError.signature }
            let signatures = try plan.inputs.indices.map { index -> Data in
                let digest = try plan.digest(index: index)
                guard let sig = key.sign(digest: digest, curve: .secp256k1), sig.count == 65, pub.verify(signature: Data(sig.prefix(64)), message: digest) else { throw WalletNativeError.signature }; return sig
            }
            try quote.fresh()
            return .init(raw: try plan.signed(publicKey: pub.data, signatures: signatures), id: try plan.txID())
        }
        guard let plan = quote.sol, hd.getAddressForCoin(coin: .solana) == quote.sender else { throw WalletNativeError.signature }
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: hd.getKeyForCoin(coin: .solana).data)
        guard try key.publicKey.rawRepresentation == WalletNativeBytes.solKey(quote.sender) else { throw WalletNativeError.signature }
        let message = try plan.message(), signature = try key.signature(for: message)
        guard key.publicKey.isValidSignature(signature, for: message) else { throw WalletNativeError.signature }
        try quote.fresh()
        return .init(raw: try plan.transaction(signature: signature), id: WalletNativeBytes.base58(signature))
    }
}
