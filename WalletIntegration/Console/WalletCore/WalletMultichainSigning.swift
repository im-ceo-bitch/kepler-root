import Foundation
import WalletCore
import LocalAuthentication

enum WalletMultiSigning {
    static func sign(_ q: WalletMultiQuote, walletID: String, context: LAContext) throws -> WalletMultiSigned {
        try q.fresh(); try WalletEthereumSignature.ensureRuntimeValid(); try SpyderAddressDeriver.validateLibraryVectors()
        guard WalletAddressValidator.check(q.sender,for:.ethereum) == .valid, WalletAddressValidator.check(q.recipient,for:.ethereum) == .valid else { throw WalletExpansionError.invalid }
        var words = try WalletVault.revealForSigning(id:walletID,reason:"\(q.asset.network.name) · \(WalletExactAmount.display(q.units,decimals:q.asset.decimals)) \(q.asset.ticker) → \(q.recipient)",context:context)
        defer { words.removeAll(keepingCapacity:false) }
        guard let wallet = HDWallet(mnemonic:words.joined(separator:" "),passphrase:"") else { throw WalletEVMSigningError.wrongWallet }
        return try signAuthenticated(q,wallet:wallet)
    }
    // Internal vector-test seam, no vault access and no network.
    static func signAuthenticated(_ q: WalletMultiQuote, wallet: HDWallet) throws -> WalletMultiSigned {
        guard wallet.getAddressForCoin(coin:.ethereum).lowercased() == q.sender else { throw WalletEVMSigningError.wrongWallet }
        try q.fresh()
        let digest = WalletEVMKeccak256.hash(try WalletMultiRLP.unsigned(q))
        guard let signature = wallet.getKeyForCoin(coin:.ethereum).sign(digest:digest,curve:.secp256k1),
              try WalletEthereumSignature.recoveredAddress(signature:signature,digest:digest) == q.sender else { throw WalletMultiError.signature }
        let raw = try WalletMultiRLP.signed(q,signature:signature)
        return .init(raw:raw,hash:WalletEVMKeccak256.hex(raw))
    }
}
