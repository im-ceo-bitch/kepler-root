import XCTest
import WalletCore
@testable import SpyderRoot

/// Public fixture only; runs on an Apple SDK with the pinned WalletCore dependency.
final class WalletMultichainSigningTests: XCTestCase {
    func testFiveChainSignaturesAndWalletBinding() throws {
        let wallet = try XCTUnwrap(HDWallet(mnemonic:"ripple scissors kick mammal hire column oak again sun offer wealth tomorrow wagon turn fatal",passphrase:""))
        let sender = wallet.getAddressForCoin(coin:.ethereum).lowercased()
        var hashes = Set<String>()
        for network in WalletEVMNetwork.allCases where network != .ethereum {
            let q = WalletMultiQuote(asset:.native(network),sender:sender,recipient:"0x2222222222222222222222222222222222222222",units:"1000000000000000",nonce:1,gas:25200,price:1000000000,l1Fee:"0",operatorFee:"0",endpoint:network.endpoints[0],checkedAt:Date())
            let signed = try WalletMultiSigning.signAuthenticated(q,wallet:wallet)
            XCTAssertEqual(signed.hash,WalletEVMKeccak256.hex(signed.raw))
            let digest = WalletEVMKeccak256.hash(try WalletMultiRLP.unsigned(q))
            let signature = try XCTUnwrap(wallet.getKeyForCoin(coin:.ethereum).sign(digest:digest,curve:.secp256k1))
            XCTAssertEqual(try WalletEthereumSignature.recoveredAddress(signature:signature,digest:digest),sender)
            XCTAssertEqual(signed.raw,try WalletMultiRLP.signed(q,signature:signature))
            XCTAssertTrue(hashes.insert(signed.hash).inserted)
            let wrong = try XCTUnwrap(HDWallet(mnemonic:"ripple scissors kick mammal hire column oak again sun offer wealth tomorrow wagon turn fatal",passphrase:"TREZOR"))
            XCTAssertThrowsError(try WalletMultiSigning.signAuthenticated(q,wallet:wrong))
        }
    }
}
