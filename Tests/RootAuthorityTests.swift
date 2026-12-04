import XCTest
import CryptoKit
@testable import SpyderRoot

/// Variant C: trust anchor + Root Authority vs Treasury Authority (no real phrases used).
final class RootAuthorityTests: XCTestCase {
    // Public BIP-39 test phrase; its address is NOT the production treasury.
    let testPhrase = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"

    func pinned() throws -> TrustedDevnet { try TestPin.load() }

    func status(_ trusted: TrustedDevnet, serverID: String? = nil, chainID: String? = nil, network: String? = nil,
                genesis: String? = nil, treasury: String? = nil, supply: String? = nil, keys: [String]? = nil,
                configured: Bool = true, chainGenesis: String? = nil) throws -> RootStatus {
        var body: [String: Any] = ["pending": NSNull(), "server_id": serverID ?? trusted.serverID, "configured": configured,
            "validators": [], "gateway_running": false, "desired_running": false, "free_bytes": UInt64(1)]
        if configured {
            body["manifest"] = ["chain_id": chainID ?? trusted.chainID, "genesis_hash": genesis ?? trusted.genesisHash,
                "treasury": treasury ?? trusted.treasury, "supply_spd": supply ?? trusted.supplySPD, "created_at": 1,
                "validator_keys": keys ?? trusted.validatorKeys, "network": network ?? trusted.network]
            if let chainGenesis {
                body["chain"] = ["height": 5, "genesis_hash": chainGenesis, "chain_id": trusted.chainID, "finality": "verified_bft_evidence_research"]
            }
        }
        return try JSONDecoder().decode(RootStatus.self, from: JSONSerialization.data(withJSONObject: body))
    }

    func testBundledPinIsExactlyTheProductionDevnet() throws {
        let t = try pinned()
        XCTAssertEqual(t.chainID, "spider-devnet-1")
        XCTAssertEqual(t.network, "DEVNET")
        XCTAssertEqual(t.genesisHash, "4b006e0ebf04fbe10be534f791ef8d40cbbe6941c73abcc7ff51e3a00afa4110")
        XCTAssertEqual(t.treasury, "spider1mqq4e5hn7se0r9n357er25k59y8s3ct758jvln")
        XCTAssertEqual(t.serverID, "3a11ff10691d722cdf4d28ada2170c9c")
        XCTAssertEqual(t.supplySPD, "1000000")
        XCTAssertEqual(t.validatorKeys.count, 4)
    }
    func testExactPinnedStatusIsAccepted() throws {
        let t = try pinned()
        XCTAssertNoThrow(try RootNetworkTrust.verify(status(t), serverID: t.serverID, trusted: t))
        XCTAssertNoThrow(try RootNetworkTrust.verify(status(t, chainGenesis: t.genesisHash), serverID: t.serverID, trusted: t))
    }
    func testWrongGenesisHashIsRejectedEvenIfWellFormed() throws {
        let t = try pinned(); let other = String(repeating: "a", count: 64)
        XCTAssertThrowsError(try RootNetworkTrust.verify(status(t, genesis: other), serverID: t.serverID, trusted: t))
        XCTAssertThrowsError(try RootNetworkTrust.verify(status(t, chainGenesis: other), serverID: t.serverID, trusted: t))
    }
    func testWrongChainNetworkServerTreasurySupplyValidatorsAreRejected() throws {
        let t = try pinned()
        let cases: [RootStatus] = [
            try status(t, chainID: "spider-devnet-2"), try status(t, network: "TESTNET"),
            try status(t, serverID: String(repeating: "0", count: 32)),
            try status(t, treasury: SpiderDevnetSigner.address(for: Data(repeating: 7, count: 32))),
            try status(t, supply: "1000001"), try status(t, keys: Array(t.validatorKeys.reversed())),
            try status(t, configured: false)]
        for value in cases { XCTAssertThrowsError(try RootNetworkTrust.verify(value, serverID: t.serverID, trusted: t)) }
        // /health server_id mismatch is refused before any request is signed.
        XCTAssertThrowsError(try RootNetworkTrust.verifyServer(String(repeating: "f", count: 32), trusted: t))
        XCTAssertThrowsError(try RootNetworkTrust.verify(status(t), serverID: String(repeating: "f", count: 32), trusted: t))
    }
    func testMalformedPinIsRefused() throws {
        let t = try pinned()
        var raw: [String: Any] = ["chain_id": t.chainID, "network": t.network, "genesis_hash": t.genesisHash, "treasury": t.treasury,
                                  "server_id": t.serverID, "supply_spd": t.supplySPD, "validator_keys": t.validatorKeys]
        XCTAssertEqual(try TrustedDevnet(raw), t)
        for (k, v) in [("genesis_hash", "XYZ"), ("server_id", "short"), ("treasury", "spider1bad"), ("network", "MAINNET"), ("chain_id", "x")] as [(String, Any)] {
            var bad = raw; bad[k] = v; XCTAssertThrowsError(try TrustedDevnet(bad), k)
        }
        raw["validator_keys"] = [t.validatorKeys[0]]; XCTAssertThrowsError(try TrustedDevnet(raw))
    }
    func testTreasuryImportRejectsPhraseOfAnotherAddress() throws {
        let t = try pinned()
        XCTAssertThrowsError(try TreasuryAuthority.derive(testPhrase, expected: t.treasury))
        XCTAssertThrowsError(try TreasuryAuthority.signingKey(testPhrase, expected: t.treasury))
        // Same phrase is accepted when (and only when) it matches the expected address.
        let own = try SpiderProtocolV1.account(mnemonic: testPhrase).address
        XCTAssertEqual(try TreasuryAuthority.derive(testPhrase, expected: own).address, own)
        let key = try TreasuryAuthority.signingKey(testPhrase, expected: own)
        XCTAssertEqual(SpiderDevnetSigner.address(for: key.publicKey.rawRepresentation), own)
    }
    func testLegacyCopyWritesOnlyAfterBothIdentitiesMatch() throws {
        let admin = RootIdentity.publicKey(try RootIdentity.key(testPhrase))
        let treasury = try SpiderProtocolV1.account(mnemonic: testPhrase).address
        var writes = 0
        func add(_ phrase: String, _ address: String) throws -> String {
            XCTAssertEqual(phrase, testPhrase)
            XCTAssertEqual(address, treasury)
            writes += 1
            return address
        }
        XCTAssertThrowsError(try TreasuryAuthority.copyLegacy(expectedAdmin: String(repeating: "0", count: 64),
            expectedTreasury: treasury, readLegacy: { self.testPhrase }, addTreasury: add))
        XCTAssertThrowsError(try TreasuryAuthority.copyLegacy(expectedAdmin: admin,
            expectedTreasury: pinned().treasury, readLegacy: { self.testPhrase }, addTreasury: add))
        XCTAssertThrowsError(try TreasuryAuthority.copyLegacy(expectedAdmin: admin,
            expectedTreasury: treasury, readLegacy: { throw RootFailure.message("cancelled") }, addTreasury: add))
        XCTAssertEqual(writes, 0)
        try TreasuryAuthority.copyLegacy(expectedAdmin: admin, expectedTreasury: treasury,
            readLegacy: { self.testPhrase }, addTreasury: add)
        XCTAssertEqual(writes, 1)
    }
    func testAdminKeyIsNeverTheTreasuryKey() throws {
        let admin = try RootIdentity.key(testPhrase)
        let treasury = try SpiderProtocolV1.devnetSigningKey(mnemonic: testPhrase)
        XCTAssertNotEqual(admin.publicKey.rawRepresentation, treasury.publicKey.rawRepresentation)
        let adminAddress = SpiderDevnetSigner.address(for: admin.publicKey.rawRepresentation)
        XCTAssertNotEqual(adminAddress, try SpiderProtocolV1.account(mnemonic: testPhrase).address)
    }
    func testTreasuryProofMessageMatchesServer() {
        let m = TreasuryAuthority.proofMessage(serverID: String(repeating: "a", count: 32), chainID: "spider-devnet-1",
            genesisHash: String(repeating: "b", count: 64), treasury: "spider1mqq4e5hn7se0r9n357er25k59y8s3ct758jvln",
            adminKey: String(repeating: "c", count: 64), timestamp: 1_800_000_000, nonce: String(repeating: "d", count: 32))
        // Same vector computed by Node/service.py treasury_proof_message.
        XCTAssertEqual(RootIdentity.hex(Data(SHA256.hash(data: m))), "1674d0f7437a3c7e66b1f59bcb2110133826ae49e9150f27238c4411c766976c")
    }
    func testFinancialActionsDisabledWithoutVerifiedTreasury() {
        XCTAssertFalse(RootOperations.canDistribute(health: .ready, busy: false, hasChain: true, hasPending: false, hasBalance: true, treasuryVerified: false))
        XCTAssertTrue(RootOperations.canDistribute(health: .ready, busy: false, hasChain: true, hasPending: false, hasBalance: true, treasuryVerified: true))
        XCTAssertFalse(TreasuryAuthorityState.connected.isVerified)
        XCTAssertFalse(TreasuryAuthorityState.mismatch("x").isVerified)
        XCTAssertFalse(TreasuryAuthorityState.notConnected.isVerified)
        XCTAssertTrue(TreasuryAuthorityState.verified.isVerified)
    }
}

/// Hosted tests read the pin from the app bundle. The headless SPM harness
/// (ci/swift-harness) has no app bundle, so it points at the SAME shipped plist.
enum TestPin {
    static func load() throws -> TrustedDevnet {
        if let value = try? TrustedDevnet.bundled() { return value }
        guard let path = ProcessInfo.processInfo.environment["SPYDER_ROOT_INFO_PLIST"],
              let dict = NSDictionary(contentsOfFile: path) as? [String: Any],
              let raw = dict[TrustedDevnet.infoKey] as? [String: Any] else { return try TrustedDevnet.bundled() }
        return try TrustedDevnet(raw)
    }
}
