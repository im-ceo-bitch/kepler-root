import XCTest
import CryptoKit
@testable import SpyderRoot

final class WalletDualProfileTests: XCTestCase {
    func testProfileStorageNamespacesDoNotOverlapAndPreservePersonalUpgrade() {
        let root = WalletProfile.rootTesting, personal = WalletProfile.personal
        XCTAssertNotEqual(root.gatewayService, personal.gatewayService)
        XCTAssertNotEqual(root.pendingKey, personal.pendingKey)
        XCTAssertNotEqual(root.configurationKey, personal.configurationKey)
        XCTAssertEqual(personal.pendingKey, "spyder.devnet.v1.pending")
        XCTAssertEqual(personal.configurationKey, "spyder.devnet.v1.configuration")
        XCTAssertEqual(personal.gatewayService, "com.spyder.wallet.devnet.gateway.v1")
        XCTAssertEqual(root.other, personal)
        XCTAssertEqual(personal.other, root)
    }
    func testPeerDestinationRequiresSameGenesisAndDistinctAddress() {
        let genesis = String(repeating: "a", count: 64)
        let peer = WalletPeerAddress(address: "spider1recipient", genesis: genesis)
        XCTAssertTrue(peer.matches(genesis: genesis, sender: "spider1sender"))
        XCTAssertFalse(peer.matches(genesis: nil, sender: "spider1sender"))
        XCTAssertFalse(peer.matches(genesis: genesis, sender: nil))
        XCTAssertFalse(peer.matches(genesis: genesis, sender: peer.address))
        XCTAssertFalse(peer.matches(genesis: String(repeating: "b", count: 64), sender: "spider1sender"))
    }
    func testPublicFixtureSeedsHaveIndependentSPDAddressesAndRecoverDeterministically() throws {
        let a = Array(repeating: "abandon", count: 11).joined(separator: " ") + " about"
        let b = Array(repeating: "abandon", count: 23).joined(separator: " ") + " art"
        let keyA = try WalletSpiderProtocolV1.devnetSigningKey(mnemonic: a)
        let keyB = try WalletSpiderProtocolV1.devnetSigningKey(mnemonic: b)
        let addressA = WalletSpiderDevnetSigner.address(for: keyA.publicKey.rawRepresentation)
        let addressB = WalletSpiderDevnetSigner.address(for: keyB.publicKey.rawRepresentation)
        XCTAssertNotEqual(addressA, addressB)
        XCTAssertTrue(WalletSpiderDevnetSigner.isValidAddress(addressA))
        XCTAssertTrue(WalletSpiderDevnetSigner.isValidAddress(addressB))
        let restored = try WalletSpiderProtocolV1.devnetSigningKey(mnemonic: a)
        XCTAssertEqual(addressA, WalletSpiderDevnetSigner.address(for: restored.publicKey.rawRepresentation))
        let tx = try WalletSpiderDevnetSigner.makeSPDTransfer(from: addressA, to: addressB, amountAtomic: 1_000_000_000, nonce: 0, certifiedHeight: 1)
        XCTAssertNoThrow(try WalletSpiderDevnetSigner.sign(tx, privateKey: keyA))
        XCTAssertThrowsError(try WalletSpiderDevnetSigner.sign(tx, privateKey: keyB))
    }
}
