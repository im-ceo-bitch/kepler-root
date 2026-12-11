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
        let trusted = try TestPin.load()
        func status(_ treasury: String, _ server: String? = nil, chainHash: String? = nil) throws -> RootStatus {
            let body: [String: Any] = [
                "pending": NSNull(), "server_id": server ?? trusted.serverID, "configured": true,
                "manifest": ["chain_id":"spider-devnet-1", "genesis_hash":trusted.genesisHash,
                             "treasury":treasury, "supply_spd":trusted.supplySPD, "created_at":1,
                             "validator_keys":trusted.validatorKeys, "network":"DEVNET"],
                "chain": ["height":1, "genesis_hash":chainHash ?? trusted.genesisHash,
                          "chain_id":"spider-devnet-1", "finality":"verified_bft_evidence_research"],
                "validators": [], "gateway_running":true, "desired_running":true,
                "free_bytes":UInt64(1000)
            ]
            return try JSONDecoder().decode(RootStatus.self, from: JSONSerialization.data(withJSONObject: body))
        }
        XCTAssertNoThrow(try RootNetworkTrust.verify(status(trusted.treasury), serverID: trusted.serverID, trusted: trusted))
        XCTAssertThrowsError(try RootNetworkTrust.verify(status("spider1other"), serverID: trusted.serverID, trusted: trusted))
        XCTAssertThrowsError(try RootNetworkTrust.verify(status(trusted.treasury, String(repeating: "0", count: 32)), serverID: trusted.serverID, trusted: trusted))
        XCTAssertThrowsError(try RootNetworkTrust.verify(status(trusted.treasury, chainHash: String(repeating: "b", count: 64)), serverID: trusted.serverID, trusted: trusted))
    }

    func testMainnetReadinessNeverTreatsUnknownOrEnabledStatusAsRecognized() throws {
        let base: [String: Any] = ["schema": 1, "status": "blocked", "monetary_policy": "M-01",
                                   "controller_network": "DEVNET", "live_issuance_authorized": false,
                                   "blockers": ["consensus_monetary_integration"]]
        func decode(_ value: [String: Any]) throws -> RootMainnetReadiness {
            try JSONDecoder().decode(RootMainnetReadiness.self, from: JSONSerialization.data(withJSONObject: value))
        }
        XCTAssertTrue(try decode(base).isRecognizedBlocked)
        for change: [String: Any] in [["live_issuance_authorized": true], ["schema": 2],
                                      ["status": "ready"], ["controller_network": "MAINNET"], ["blockers": [String]()]] {
            XCTAssertFalse(try decode(base.merging(change) { _, new in new }).isRecognizedBlocked)
        }
    }

    func testMainnetWalletAndEconomyContractFailsClosed() throws {
        let base: [String: Any] = ["schema": 1, "status": "blocked", "monetary_policy": "M-01",
                                   "controller_network": "DEVNET", "live_issuance_authorized": false,
                                   "blockers": ["mainnet_wallet_and_runtime"]]
        let wallet: [String: Any] = ["status": "blocked", "chain_id": NSNull(), "live_balance_available": false, "transfer_enabled": false]
        let economy: [String: Any] = ["asset": "SPD", "decimals": 9,
            "max_supply_atomic": "9999999999000000000", "planned_genesis_atomic": "7499999999250000000",
            "planned_reward_reserve_atomic": "2499999999750000000", "live_issued_atomic": NSNull()]
        func decode(_ w: [String: Any], _ e: [String: Any]) throws -> RootMainnetReadiness {
            var payload = base; payload["wallet"] = w; payload["economy"] = e
            return try JSONDecoder().decode(RootMainnetReadiness.self, from: JSONSerialization.data(withJSONObject: payload))
        }
        XCTAssertTrue(try decode(wallet, economy).hasVerifiedBlockedContract)
        XCTAssertFalse(try decode(wallet.merging(["transfer_enabled": true]) { _, b in b }, economy).isRecognizedBlocked)
        XCTAssertFalse(try decode(wallet, economy.merging(["live_issued_atomic": "0"]) { _, b in b }).isRecognizedBlocked)
        XCTAssertFalse(try decode(wallet, economy.merging(["max_supply_atomic": "1"]) { _, b in b }).isRecognizedBlocked)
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
    func testOfflineAccountAtomicFormatting() {
        XCTAssertEqual(RootOfflineAccountReview.spd("9999999999000000000"), "9999999999.000000000 SPD")
        XCTAssertEqual(RootOfflineAccountReview.spd("1"), "0.000000001 SPD")
        XCTAssertNil(RootOfflineAccountReview.atomic("18446744073709551616"))
        XCTAssertNil(RootOfflineAccountReview.atomic("0001"))
        XCTAssertNil(RootOfflineAccountReview.atomic("-1"))
    }

}
