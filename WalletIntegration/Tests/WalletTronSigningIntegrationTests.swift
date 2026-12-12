import XCTest
import WalletCore
@testable import SpyderRoot

/// Public test fixture only. Never uses the user vault or publishes a transaction.
final class WalletTronSigningIntegrationTests: XCTestCase {
    func testPinnedTronDerivationVector() throws {
        try WalletTronSigning.ensureLibraryVector()
        try WalletEthereumSignature.ensureRuntimeValid()
    }
    func testTRXAndUSDTWireSignatureRecoverTheDerivedTronKey() throws {
        let wallet = try XCTUnwrap(HDWallet(mnemonic: "ripple scissors kick mammal hire column oak again sun offer wealth tomorrow wagon turn fatal", passphrase: "TREZOR"))
        let sender = wallet.getAddressForCoin(coin: .tron)
        XCTAssertEqual(sender, "THJrqfbBhoB1vX97da6S6nXWkafCxpyCNB")
        let payload = try XCTUnwrap(WalletTronAddress.payload(sender))
        let key = wallet.getKeyForCoin(coin: .tron)
        let blockID = try XCTUnwrap(WalletTronBytes.decode("000000000000d156d46d1188196e3ee500000000000000000000000000000000", count: 32))
        for asset in WalletTronAsset.allCases {
            let raw = try WalletTronWire.raw(asset: asset, sender: sender, recipient: "TVqTEPUPiTxhzaSnD9xXEvarUQooLibkXM", amount: 1_500_001, blockID: blockID, timestamp: 1793950715968, expiration: 1793950773000, feeLimit: asset == .usdt ? 10_000_000 : 0)
            let digest = WalletTronHash.sha256(raw)
            let signature = try XCTUnwrap(key.sign(digest: digest, curve: .secp256k1))
            XCTAssertEqual(try WalletEthereumSignature.recoveredAddress(signature: signature, digest: digest), "0x" + WalletTronBytes.hex(Data(payload.dropFirst())))
            let envelope = try WalletTronWire.signed(raw: raw, signature: signature)
            XCTAssertNoThrow(try WalletTronWire.validateEnvelope(envelope, txID: WalletTronBytes.hex(digest)))
            var altered = envelope; altered[5] ^= 1
            XCTAssertThrowsError(try WalletTronWire.validateEnvelope(altered, txID: WalletTronBytes.hex(digest)))
        }
    }
}
