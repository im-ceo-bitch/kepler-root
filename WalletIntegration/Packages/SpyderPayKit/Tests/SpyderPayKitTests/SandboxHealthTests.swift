import Foundation
import XCTest
@testable import SpyderPayKit

final class SandboxHealthTests: XCTestCase {
    func testStrictContract() throws {
        func decode(_ raw: String) throws -> SandboxHealth { try JSONDecoder().decode(SandboxHealth.self, from: Data(raw.utf8)) }
        try decode(#"{"alive":true,"real_money":false,"api_version":3}"#).validate()
        for raw in [#"{"alive":false,"real_money":false,"api_version":3}"#,
                    #"{"alive":true,"real_money":true,"api_version":3}"#,
                    #"{"alive":true,"real_money":false,"api_version":2}"#,
                    #"{"alive":true,"real_money":false}"#,
                    #"{"alive":true,"real_money":"false","api_version":3}"#] {
            XCTAssertThrowsError(try decode(raw).validate())
        }
    }
    func testRejectsUnsafeOriginsBeforeNetwork() async throws {
        for raw in ["http://example.com", "https://user@example.com", "https://example.com/path", "https://example.com?x=1"] {
            do { _ = try await SandboxHealth.check(origin: URL(string: raw)!); XCTFail("unsafe origin") }
            catch { XCTAssertEqual(error as? WalletError, .invalidInput) }
        }
    }
}
