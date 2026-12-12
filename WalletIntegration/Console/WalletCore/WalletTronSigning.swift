import Foundation
import CryptoKit
import WalletCore
import LocalAuthentication

enum WalletTronHash {
    static func sha256(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }
}

enum WalletTronSigning {
    // Public fixture from Trust Wallet Core HDWalletTests.testDeriveTron (not a user wallet).
    private static let vectorPassed: Bool = {
        guard let test = HDWallet(mnemonic: "ripple scissors kick mammal hire column oak again sun offer wealth tomorrow wagon turn fatal", passphrase: "TREZOR") else { return false }
        return test.getAddressForCoin(coin: .tron) == "THJrqfbBhoB1vX97da6S6nXWkafCxpyCNB"
    }()
    static func ensureLibraryVector() throws {
        guard vectorPassed else { throw WalletTronError.signature }
    }
    static func address(walletID: String) throws -> String {
        try ensureLibraryVector()
        var words = try WalletVault.revealForBackup(id: walletID)
        defer { words.removeAll(keepingCapacity: false) }
        guard let wallet = HDWallet(mnemonic: words.joined(separator: " "), passphrase: "") else { throw WalletTronError.signature }
        // WalletCore's TRON coin derives m/44'/195'/0'/0/0, not Ethereum's key.
        let address = wallet.getAddressForCoin(coin: .tron)
        guard let payload = WalletTronAddress.payload(address) else { throw WalletTronError.signature }
        try WalletEthereumSignature.ensureRuntimeValid()
        let digest = WalletTronHash.sha256(Data("Spyder TRON ownership self-test".utf8))
        guard let sig = wallet.getKeyForCoin(coin: .tron).sign(digest: digest, curve: .secp256k1),
              try WalletEthereumSignature.recoveredAddress(signature: sig, digest: digest) == "0x" + WalletTronBytes.hex(Data(payload.dropFirst())) else { throw WalletTronError.signature }
        return address
    }
    static func sign(_ quote: WalletTronQuote, walletID: String) throws -> Data {
        try ensureLibraryVector()
        try quote.ensureFresh()
        let reason = "Перевести \(WalletTronBytes.display(quote.amount)) \(quote.asset.rawValue) · TRON. Получатель \(quote.recipient). Резерв \(WalletTronBytes.display(quote.reserve)) TRX."
        var words = try WalletVault.revealForSigning(id: walletID, reason: reason, context: LAContext())
        defer { words.removeAll(keepingCapacity: false) }
        guard let wallet = HDWallet(mnemonic: words.joined(separator: " "), passphrase: ""),
              wallet.getAddressForCoin(coin: .tron) == quote.sender,
              let sender = WalletTronAddress.payload(quote.sender) else { throw WalletTronError.signature }
        try quote.ensureFresh()
        try WalletEthereumSignature.ensureRuntimeValid()
        let raw = try quote.raw
        let digest = WalletTronHash.sha256(raw)
        guard let sig = wallet.getKeyForCoin(coin: .tron).sign(digest: digest, curve: .secp256k1),
              try WalletEthereumSignature.recoveredAddress(signature: sig, digest: digest) == "0x" + WalletTronBytes.hex(Data(sender.dropFirst())) else { throw WalletTronError.signature }
        try quote.ensureFresh()
        return try WalletTronWire.signed(raw: raw, signature: sig)
    }
}
