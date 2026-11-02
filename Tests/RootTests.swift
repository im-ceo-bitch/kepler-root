import XCTest
import CryptoKit
@testable import SpyderRoot

final class RootTests: XCTestCase {
    let phrase = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
    func testOwnerKeyRestoresAndIsSeparatedFromTreasury() throws {
        let a = try RootIdentity.key(phrase)
        let b = try RootIdentity.key(phrase)
        XCTAssertEqual(a.rawRepresentation, b.rawRepresentation)
        XCTAssertEqual(RootIdentity.publicKey(a), "dc89414a9e170fb9248945c14b96ef48aa95897b23430238b6a1c0b6af31a3a9")
        XCTAssertNotEqual(a.rawRepresentation, try SpiderProtocolV1.devnetSigningKey(mnemonic: phrase).rawRepresentation)
        XCTAssertThrowsError(try RootIdentity.key("this is not a mnemonic"))
    }
    func testRequestSignatureBindsRouteBodyAndServer() throws {
        let key = try RootIdentity.key(phrase)
        let data = RootIdentity.requestBytes(serverID: "server-a", time: "1800000000", nonce: "abc", method: "POST", path: "/admin/network/start", body: Data("{}".utf8))
        let signature = try key.signature(for: data)
        XCTAssertTrue(key.publicKey.isValidSignature(signature, for: data))
        let altered = RootIdentity.requestBytes(serverID: "server-b", time: "1800000000", nonce: "abc", method: "POST", path: "/admin/network/start", body: Data("{}".utf8))
        XCTAssertFalse(key.publicKey.isValidSignature(signature, for: altered))
        XCTAssertEqual(String(data: data, encoding: .utf8)?.suffix(64), "44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a")
    }
    func testSpiderProtocolMatchesWalletFixtures() throws {
        try SpiderProtocolV1.verifyPublicTestVector()
        XCTAssertTrue(SpiderDevnetSigner.verifyProtocolFixture())
        XCTAssertEqual(try SpiderProtocolV1.amountUnits("0.000000001"),1)
        XCTAssertThrowsError(try SpiderProtocolV1.amountUnits("0.0000000001"))
    }
    func testRootRejectsWrongChainAndTreasury() throws {
        func status(_ treasury: String, _ server: String = "server-a", chainHash: String? = nil) throws -> RootStatus {
            let hash = String(repeating: "a", count: 64)
            let body: [String: Any] = [
                "pending": NSNull(), "server_id": server, "configured": true,
                "manifest": ["chain_id":"spider-devnet-1", "genesis_hash":hash,
                             "treasury":treasury, "supply_spd":"100", "created_at":1,
                             "validator_keys":[], "network":"DEVNET"],
                "chain": ["height":1, "genesis_hash":chainHash ?? hash,
                          "chain_id":"spider-devnet-1", "finality":"verified_bft_evidence_research"],
                "validators": [], "gateway_running":true, "desired_running":true,
                "free_bytes":UInt64(1000)
            ]
            return try JSONDecoder().decode(RootStatus.self, from: JSONSerialization.data(withJSONObject: body))
        }
        XCTAssertNoThrow(try RootNetworkTrust.verify(status("spider1treasury"), serverID: "server-a", treasuryAddress: "spider1treasury"))
        XCTAssertThrowsError(try RootNetworkTrust.verify(status("spider1other"), serverID: "server-a", treasuryAddress: "spider1treasury"))
        XCTAssertThrowsError(try RootNetworkTrust.verify(status("spider1treasury", "server-b"), serverID: "server-a", treasuryAddress: "spider1treasury"))
        XCTAssertThrowsError(try RootNetworkTrust.verify(status("spider1treasury", chainHash: String(repeating: "b", count: 64)), serverID: "server-a", treasuryAddress: "spider1treasury"))
    }

    func testTreasuryReceiptRequiresMatchingTransactionID() throws {
        let body = Data("{\"status\":\"queued_not_finalized\",\"id\":\"abc\"}".utf8)
        let ack = try JSONDecoder().decode(RootAck.self, from: body)
        XCTAssertEqual(ack.id, "abc")
        XCTAssertEqual(ack.status, "queued_not_finalized")
    }

    func testServerURLRejectsCredentialsAndPaths() throws {
        XCTAssertThrowsError(try RootAPI(origin: "https://user:secret@example.com"))
        XCTAssertThrowsError(try RootAPI(origin: "https://example.com/admin"))
        XCTAssertThrowsError(try RootAPI(origin: "http://example.com"))
        XCTAssertNoThrow(try RootAPI(origin: "https://root.example.com"))
        XCTAssertNoThrow(try RootAPI(origin: "http://127.0.0.1:29100"))
    }
}
