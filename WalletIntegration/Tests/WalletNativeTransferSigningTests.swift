import XCTest
import CryptoKit
import WalletCore
@testable import SpyderRoot

/// Public mnemonic and synthetic inputs only. No Keychain and no network calls.
final class WalletNativeTransferSigningTests: XCTestCase {
    private let mnemonic = "ripple scissors kick mammal hire column oak again sun offer wealth tomorrow wagon turn fatal"
    func testBitcoinDefaultKeyMatchesBIP84ReceiveAddressAndSigns() throws {
        let wallet = try XCTUnwrap(HDWallet(mnemonic: mnemonic, passphrase: ""))
        let sender = "bc1qpsp72plnsqe6e2dvtsetxtww2cz36ztmfxghpd", recipient = "bc1qqgpqyqszqgpqyqszqgpqyqszqgpqyqsz4desz8"
        XCTAssertEqual(wallet.getAddressForCoin(coin: .bitcoin), sender)
        let plan = try WalletBTCPlan.prepare(sender: sender, recipient: recipient, amount: 100000, available: [.init(txid: String(repeating: "11", count: 32), vout: 1, value: 200000)], rate: 2)
        let q = WalletNativeQuote(kind: .btc, sender: sender, recipient: recipient, amount: plan.amount, decimals: 8, fee: plan.fee, btc: plan, sol: nil, created: Date())
        let signed = try WalletNativeSigning.signAuthenticated(q, wallet: wallet)
        XCTAssertEqual(signed.id, "45f58354ed48a29760686b8bcc2abcc836d4b523a548e09c125db92535545905")
        XCTAssertEqual(signed.raw.prefix(6), Data([2,0,0,0,0,1]))
        XCTAssertGreaterThan(signed.raw.count, try plan.body().count + 8)
        let wrong = try XCTUnwrap(HDWallet(mnemonic: mnemonic, passphrase: "TREZOR"))
        XCTAssertThrowsError(try WalletNativeSigning.signAuthenticated(q, wallet: wrong))
    }
    func testSolanaSignatureMatchesReceiveKeyAndApprovedMessage() throws {
        let wallet = try XCTUnwrap(HDWallet(mnemonic: mnemonic, passphrase: ""))
        let sender = wallet.getAddressForCoin(coin: .solana)
        let recipient = WalletNativeBytes.base58(Data(repeating: 2, count: 32))
        let block = WalletNativeBytes.base58(Data(repeating: 3, count: 32))
        let plan = WalletSolPlan(sender: sender, recipient: recipient, amount: 100000000, blockhash: block, lastHeight: 100, source: nil, destination: nil)
        let q = WalletNativeQuote(kind: .sol, sender: sender, recipient: recipient, amount: plan.amount, decimals: 9, fee: 5000, btc: nil, sol: plan, created: Date())
        let signed = try WalletNativeSigning.signAuthenticated(q, wallet: wallet)
        let signature = Data(signed.raw.dropFirst().prefix(64)), message = Data(signed.raw.dropFirst(65))
        XCTAssertEqual(message, try plan.message())
        XCTAssertEqual(signed.id, WalletNativeBytes.base58(signature))
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: WalletNativeBytes.solKey(sender))
        XCTAssertTrue(key.isValidSignature(signature, for: message))
        var modified = message; modified[modified.count-1] ^= 1
        XCTAssertFalse(key.isValidSignature(signature, for: modified))
    }
}
