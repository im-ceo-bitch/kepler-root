import Foundation
import XCTest
@testable import SpyderRoot
final class WalletQRTransferTests: XCTestCase {
    private let seed = Array(repeating: "abandon", count: 23).joined(separator: " ") + " art"
    func testRoundTripAndReplayRejection() throws {
        let receiver = try WalletQRTransfer.Session()
        let request = try WalletQRTransfer.validateRequest(receiver.code, confirmation: receiver.verification)
        let offer = try WalletQRTransfer.issue(request: request, phrase: seed)
        XCTAssertFalse(offer.code.contains(seed))
        XCTAssertThrowsError(try receiver.recover(responseCode: offer.code, confirmation: "0000000000000000"))
        XCTAssertEqual(try receiver.recover(responseCode: offer.code, confirmation: offer.confirmation), seed)
        XCTAssertThrowsError(try receiver.recover(responseCode: offer.code, confirmation: offer.confirmation))
    }
    func testWrongReceiverAndRequestCode() throws {
        let receiver = try WalletQRTransfer.Session()
        let other = try WalletQRTransfer.Session()
        XCTAssertThrowsError(try WalletQRTransfer.validateRequest(receiver.code, confirmation: other.verification))
        let request = try WalletQRTransfer.validateRequest(receiver.code, confirmation: receiver.verification)
        let offer = try WalletQRTransfer.issue(request: request, phrase: seed)
        XCTAssertThrowsError(try other.recover(responseCode: offer.code, confirmation: offer.confirmation))
    }
    func testExpiredRequest() throws {
        let request = WalletQRTransfer.Request(nonce: Data(repeating: 1, count: 32), receiver: Data(repeating: 2, count: 32), issued: 1)
        XCTAssertThrowsError(try request.validate(now: 301))
        XCTAssertThrowsError(try WalletQRTransfer.issue(request: request, phrase: seed))
    }
}
