import XCTest
import CryptoKit
@testable import SpyderCore
final class IdentityTests: XCTestCase {
    let phrase = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon art"
    func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
    func testCompatibilityVector() throws {
        XCTAssertEqual(try PersonalIdentity.identityID(phrase), "36a9900ad2acddb5903c2974e3656f042cc524e85b7830e4d8fb006ec19303e1")
        XCTAssertEqual(try PersonalIdentity.identityID("  " + phrase.uppercased() + "\n"), try PersonalIdentity.identityID(phrase))
        let device = try Curve25519.Signing.PrivateKey(rawRepresentation: Data((0..<32).map { UInt8($0) }))
        let record = try PersonalIdentity.makeCredential(phrase, role: .kelvin, device: device)
        XCTAssertEqual(hex(record.certificate.signature), "f91a1aaa313d789bd94b73900ea4da4d9d6d17ec4491dafb20a5c0cf86c6f27c1a80a541ecd2c10e461865392a5688117c9260d88cd8861157bb019cf2f4cc03")
        XCTAssertEqual(hex(record.vaultRecoveryKey), "1299f3460fdd29536de259feb705da80fb88645105ff567eacf45e97b815337a")
        XCTAssertEqual(hex(try XCTUnwrap(record.memoryRecoveryKey)), "d0907e172830f3c13fb15f2b0bddc4994bb0de80f8685fb321d0a0326fcfe9fd")
        XCTAssertTrue(record.certificate.verify())
        try record.validate(role: .kelvin)
        XCTAssertThrowsError(try record.validate(role: .wallet))
        let wallet = try PersonalIdentity.makeCredential(phrase, role: .wallet, device: device)
        XCTAssertNil(wallet.memoryRecoveryKey)
        XCTAssertEqual(wallet.certificate.identityID, record.certificate.identityID)
        XCTAssertNotEqual(wallet.certificate.signature, record.certificate.signature)
        XCTAssertNotEqual(record.vaultRecoveryKey, try XCTUnwrap(record.memoryRecoveryKey))
    }
    func testInvalidPhraseAndTampering() throws {
        XCTAssertThrowsError(try PersonalIdentity.identityID("abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"))
        XCTAssertThrowsError(try PersonalIdentity.identityID(Array(repeating: "abandon", count: 24).joined(separator: " ")))
        let cert = try PersonalIdentity.makeCredential(phrase, role: .kelvin).certificate
        let tampered = PersonalDeviceCertificate(version: 1, identityPublicKey: cert.identityPublicKey, devicePublicKey: cert.devicePublicKey, role: .wallet, signature: cert.signature)
        XCTAssertFalse(tampered.verify())
    }
    func testGeneratedPhrase() throws { XCTAssertEqual(try PersonalIdentity.generatePhrase().split(separator: " ").count, 24) }
    func testRegistryRevocationWins() throws {
        let certificate = try PersonalIdentity.makeCredential(phrase, role: .kelvin).certificate
        let revocation = try PersonalDeviceRevocation.sign(phrase: phrase, target: certificate, expectedIdentityID: certificate.identityID)
        var a = PersonalDeviceRegistry(identityPublicKey: certificate.identityPublicKey)
        var b = a
        try a.enroll(certificate)
        XCTAssertTrue(a.containsActive(certificate.devicePublicKey, role: .kelvin))
        try b.revoke(revocation)
        try a.merge(b); try b.merge(a); try a.enroll(certificate)
        XCTAssertFalse(a.containsActive(certificate.devicePublicKey, role: .kelvin))
        XCTAssertEqual(a.revocations, b.revocations)
        XCTAssertEqual(a.devices, b.devices)
    }
    func testPairingTransportRejectsWrongType() {
        XCTAssertFalse(PersonalPairingTransport.accepts("https://example.com", prefix: "SPP1-REQ:"))
        XCTAssertFalse(PersonalPairingTransport.accepts("SPP1-RES:YQ==", prefix: "SPP1-REQ:"))
        XCTAssertTrue(PersonalPairingTransport.accepts("SPP1-REQ:YQ==", prefix: "SPP1-REQ:"))
    }
    func testConsensusPairingProofVector() throws {
        let template = #"{"version":1,"chain_id":"spider-identity-devnet-1","genesis_hash":"abababababababababababababababababababababababababababababababab","identity_id":"36a9900ad2acddb5903c2974e3656f042cc524e85b7830e4d8fb006ec19303e1","sequence":1,"valid_from":2,"valid_until":130,"author_key":"8139770ea87d175f56a35466c34c7ecccb8d8a91b4ee37a25df60f5b8fc9b394","operation":{"kind":"device_enroll","device_key":"ed4928c628d1c2c6eae90338905995612959273a5c63f93636c14614ac8737d1","role":"wallet"}}"#
        let payload = try JSONDecoder().decode(IdentityConsensusPairing.Payload.self, from: Data(template.utf8))
        let proof = try IdentityConsensusPairing.proofBytes(payload, role: .wallet)
        XCTAssertEqual(hex(proof), "5350494445522f4944454e544954592f4b45592d50524f4f462f563100000000cd5350494445522f4944454e544954592f4f502f56310001000000187370696465722d6964656e746974792d6465766e65742d31abababababababababababababababababababababababababababababababab36a9900ad2acddb5903c2974e3656f042cc524e85b7830e4d8fb006ec19303e10000000000000001000000000000000200000000000000828139770ea87d175f56a35466c34c7ecccb8d8a91b4ee37a25df60f5b8fc9b39402ed4928c628d1c2c6eae90338905995612959273a5c63f93636c14614ac8737d101")
        XCTAssertThrowsError(try IdentityConsensusPairing.proofBytes(payload, role: .kelvin))
    }

}
