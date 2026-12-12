import XCTest
import WalletCore
@testable import SpyderRoot

/// Public fixtures only: no real wallets, Keychain writes, network calls or broadcasts.
final class WalletProductionRecoveryTests: XCTestCase {
    func testTwelveAndTwentyFourWordRecoveryAcrossFourKeyFamilies() throws {
        let twelve = Array(repeating: "abandon", count: 11).joined(separator: " ") + " about"
        let twentyFour = Array(repeating: "abandon", count: 23).joined(separator: " ") + " art"
        for phrase in [twelve, twentyFour] {
            let original = try WalletRecoveryProbe.derive(phrase: phrase)
            let restored = try WalletRecoveryProbe.derive(phrase: phrase.uppercased().replacingOccurrences(of: " ", with: "  "))
            XCTAssertEqual(original, restored)
            let hd = try XCTUnwrap(HDWallet(mnemonic: phrase, passphrase: ""))
            XCTAssertEqual(original.ethereum, hd.getAddressForCoin(coin: .ethereum).lowercased())
            XCTAssertEqual(original.bitcoin, hd.getAddressForCoin(coin: .bitcoin))
            XCTAssertEqual(original.solana, hd.getAddressForCoin(coin: .solana))
            XCTAssertEqual(original.tron, hd.getAddressForCoin(coin: .tron))
        }
        let a = try WalletRecoveryProbe.derive(phrase: twelve)
        let b = try WalletRecoveryProbe.derive(phrase: twentyFour)
        XCTAssertEqual(a.ethereum, "0x9858effd232b4033e47d90003d41ec34ecaeda94")
        XCTAssertNotEqual(a.ethereum,b.ethereum); XCTAssertNotEqual(a.bitcoin,b.bitcoin)
        XCTAssertNotEqual(a.solana,b.solana); XCTAssertNotEqual(a.tron,b.tron)
        XCTAssertThrowsError(try WalletRecoveryProbe.derive(phrase: Array(repeating: "abandon", count: 12).joined(separator: " ")))
    }
}
