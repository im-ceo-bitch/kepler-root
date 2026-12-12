import Foundation
import CryptoKit
import Security
import LocalAuthentication

/// App-private, non-synchronizable Keychain. No cross-app access group and no wallet keys.
/// An authenticated local credential does not imply network registration or data restoration.
public enum PersonalIdentityStore {
    private static func query(_ role: PersonalRole) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.spyder.personal.identity.v1." + role.rawValue,
            kSecAttrAccount as String: "device-credential", kSecAttrSynchronizable as String: false]
        #if os(macOS)
        q[kSecUseDataProtectionKeychain as String] = true
        #endif
        return q
    }
    /// Returns nil only for an actual missing item; denial/corruption never acts as absence.
    public static func unlock(role: PersonalRole, context supplied: LAContext? = nil) throws -> PersonalDeviceCertificate? {
        let context = supplied ?? LAContext()
        context.localizedReason = "Unlock Spyder ID"
        defer { if supplied == nil { context.invalidate() } }
        var q = query(role)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        q[kSecUseAuthenticationContext as String] = context
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw PersonalIdentityError.keychain(status) }
        guard let credential = try? JSONDecoder().decode(PersonalLocalCredential.self, from: data) else { throw PersonalIdentityError.invalidCredential }
        try credential.validate(role: role)
        return credential.certificate
    }
    /// Add-only, no replacement, no migration of existing local data. Caller must explicitly confirm enrollment.
    public static func enroll(phrase: String, role: PersonalRole) async throws -> PersonalDeviceCertificate {
        let credential = try PersonalIdentity.makeCredential(phrase, role: role)
        return try await install(credential, role: role)
    }
    static func install(_ credential: PersonalLocalCredential, role: PersonalRole, expires: UInt64? = nil) async throws -> PersonalDeviceCertificate {
        try credential.validate(role: role)
        let context = LAContext()
        defer { context.invalidate() }
        guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Connect Spyder ID to this app") else { throw PersonalIdentityError.unavailable }
        try Task.checkCancellation()
        if let expires, Date().timeIntervalSince1970 >= Double(expires) { throw PersonalPairingError.expired }
        var error: Unmanaged<CFError>?
        #if os(macOS)
        let protection = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #else
        let protection = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        #endif
        guard let access = SecAccessControlCreateWithFlags(nil, protection, .userPresence, &error) else { throw PersonalIdentityError.unavailable }
        var q = query(role)
        q[kSecAttrAccessControl as String] = access
        q[kSecValueData as String] = try JSONEncoder().encode(credential)
        let status = SecItemAdd(q as CFDictionary, nil)
        if status == errSecDuplicateItem { throw PersonalIdentityError.alreadyEnrolled }
        guard status == errSecSuccess else { throw PersonalIdentityError.keychain(status) }
        return credential.certificate
    }
}

/// Nonfinancial consensus enrollment request. Only the app's own authenticated
/// device key may sign; no seed, financial key or private credential is exported.
public enum IdentityConsensusPairing {
    public struct Enrollment: Codable {
        let kind: String; let device_key: String; let role: String
    }
    public struct Payload: Codable {
        let version: UInt8; let chain_id: String; let genesis_hash: String
        let identity_id: String; let sequence: UInt64; let valid_from: UInt64; let valid_until: UInt64
        let author_key: String; let operation: Enrollment
    }
    struct Request: Codable { let payload: Payload; let key_proof: String }
    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
    static func bytes(_ text: String) throws -> Data {
        let chars = Array(text.utf8)
        guard chars.count == 64, chars.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw PersonalIdentityError.invalidCredential }
        var data = Data(); for i in stride(from: 0, to: chars.count, by: 2) {
            func nibble(_ c: UInt8) -> UInt8 { c <= 57 ? c - 48 : c - 87 }
            data.append(nibble(chars[i]) * 16 + nibble(chars[i+1]))
        }; return data
    }
    static func number(_ x: UInt64) -> Data { withUnsafeBytes(of: x.bigEndian) { Data($0) } }
    static func field(_ data: Data) -> Data { withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) } + data }
    static func proofBytes(_ p: Payload, role: PersonalRole) throws -> Data {
        guard p.version == 1, p.chain_id == "spider-identity-devnet-1", p.operation.kind == "device_enroll", p.operation.role == role.rawValue, p.sequence > 0, p.sequence < UInt64.max, p.valid_until >= p.valid_from, p.valid_until - p.valid_from <= 256 else { throw PersonalIdentityError.invalidCredential }
        var m = Data("SPIDER/IDENTITY/OP/V1\0".utf8); m.append(p.version); m.append(field(Data(p.chain_id.utf8)))
        for value in [p.genesis_hash, p.identity_id] { m.append(try bytes(value)) }
        for value in [p.sequence, p.valid_from, p.valid_until] { m.append(number(value)) }
        m.append(try bytes(p.author_key)); m.append(2); m.append(try bytes(p.operation.device_key)); m.append(role.code)
        return Data("SPIDER/IDENTITY/KEY-PROOF/V1\0".utf8) + field(m)
    }
    public static func deviceKey(_ certificate: PersonalDeviceCertificate) -> String { hex(certificate.devicePublicKey) }
}

extension PersonalIdentityStore {
    /// Caller must independently compare the genesis and controller key shown on
    /// the trusted Root device. This signs a pairing request, NOT a finality proof.
    public static func consensusPairingRequest(role: PersonalRole, template: String, expectedGenesis: String, expectedController: String, expectedIdentity: String) async throws -> String {
        guard template.utf8.count <= 4096 else { throw PersonalIdentityError.invalidCredential }
        let p = try JSONDecoder().decode(IdentityConsensusPairing.Payload.self, from: Data(template.utf8))
        guard p.genesis_hash == expectedGenesis, p.author_key == expectedController, p.identity_id == expectedIdentity, p.author_key != p.identity_id, p.author_key != p.operation.device_key else { throw PersonalIdentityError.invalidCredential }
        let proof = try IdentityConsensusPairing.proofBytes(p, role: role)
        let context = LAContext(); defer { context.invalidate() }
        guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Approve nonfinancial Spyder device pairing") else { throw PersonalIdentityError.unavailable }
        try Task.checkCancellation()
        var q = query(role); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne; q[kSecUseAuthenticationContext as String] = context
        var result: CFTypeRef?; let status = SecItemCopyMatching(q as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { throw PersonalIdentityError.keychain(status) }
        let credential = try JSONDecoder().decode(PersonalLocalCredential.self, from: data); try credential.validate(role: role)
        guard credential.certificate.identityID == expectedIdentity, IdentityConsensusPairing.deviceKey(credential.certificate) == p.operation.device_key else { throw PersonalIdentityError.invalidCredential }
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: credential.devicePrivateKey)
        let request = IdentityConsensusPairing.Request(payload: p, key_proof: IdentityConsensusPairing.hex(try key.signature(for: proof)))
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(request), as: UTF8.self)
    }
}

extension PersonalIdentityStore {
    /// Sign ONLY the fixed messenger binding domain with the existing device key.
    /// Caller must supply independently pinned chain/genesis, and the public keys
    /// of its locally generated messenger-only keypairs. No seed, wallet key,
    /// credential export, or arbitrary-data signing API is exposed.
    public static func signCommunicationBinding(_ binding: CommunicationDeviceBinding,
                                                 expectedChainID: String, expectedGenesis: String,
                                                 expectedIdentity: String) async throws -> SignedCommunicationDeviceBinding {
        guard binding.chain_id == expectedChainID, binding.genesis_hash == expectedGenesis,
              binding.identity_id == expectedIdentity else { throw PersonalIdentityError.invalidCredential }
        let message = try binding.signingBytes()
        let context = LAContext(); defer { context.invalidate() }
        guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Authorize Spyder messenger device") else { throw PersonalIdentityError.unavailable }
        try Task.checkCancellation()
        var q = query(.wallet); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        q[kSecUseAuthenticationContext as String] = context
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { throw PersonalIdentityError.keychain(status) }
        let credential = try JSONDecoder().decode(PersonalLocalCredential.self, from: data)
        try credential.validate(role: .wallet)
        guard credential.certificate.identityID == expectedIdentity,
              IdentityConsensusPairing.deviceKey(credential.certificate) == binding.device_key else { throw PersonalIdentityError.invalidCredential }
        let now = Date().timeIntervalSince1970 * 1000
        guard now.isFinite, now >= 0, now >= Double(binding.issued_ms), now < Double(binding.expires_ms) else { throw PersonalIdentityError.invalidCredential }
        try Task.checkCancellation()
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: credential.devicePrivateKey)
        return SignedCommunicationDeviceBinding(binding: binding, signature: CommunicationDeviceBinding.hex(try key.signature(for: message)))
    }
}

extension PersonalIdentityStore {
    /// Deterministically separate the initial controller from recovery and wallet keys.
    public static func networkController(phrase: String) throws -> String {
        let canonical = try PersonalIdentity.canonicalPhrase(phrase)
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: PersonalIdentity.derive(canonical, purpose: "network-controller.names.v1").withUnsafeBytes { Data($0) })
        return IdentityNetworkOperation.hex(key.publicKey.rawRepresentation)
    }
    /// Caller must independently verify the payload via Light Node and obtain
    /// user presence before revealing the root. Only the three setup mutations
    /// are supported. No seed or private key crosses this API or the wire.
    public static func signNetworkSetup(phrase: String, payload: IdentityNetworkOperation,
                                        expectedGenesis: String, expectedIdentity: String, expectedDevice: String,
                                        expectedName: String?, height: UInt64, context: LAContext) throws -> Data {
        let canonical = try PersonalIdentity.canonicalPhrase(phrase)
        let root = try PersonalIdentity.root(canonical)
        guard IdentityNetworkOperation.hex(root.publicKey.rawRepresentation) == expectedIdentity else { throw PersonalIdentityError.invalidCredential }
        let controller = try Curve25519.Signing.PrivateKey(rawRepresentation: PersonalIdentity.derive(canonical, purpose: "network-controller.names.v1").withUnsafeBytes { Data($0) })
        let bytes = try payload.signingBytes(expectedGenesis: expectedGenesis, expectedIdentity: expectedIdentity, expectedDevice: expectedDevice,
            expectedController: IdentityNetworkOperation.hex(controller.publicKey.rawRepresentation), expectedName: expectedName, height: height)
        var q = query(.wallet); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne; q[kSecUseAuthenticationContext as String] = context
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { throw PersonalIdentityError.keychain(status) }
        let credential = try JSONDecoder().decode(PersonalLocalCredential.self, from: data)
        try credential.validate(role: .wallet)
        guard credential.certificate.identityID == expectedIdentity, IdentityConsensusPairing.deviceKey(credential.certificate) == expectedDevice else { throw PersonalIdentityError.invalidCredential }
        var proof: String?
        switch payload.operation.kind {
        case "identity_register": proof = IdentityNetworkOperation.hex(try controller.signature(for: IdentityNetworkOperation.proofBytes(bytes)))
        case "device_enroll":
            let device = try Curve25519.Signing.PrivateKey(rawRepresentation: credential.devicePrivateKey)
            proof = IdentityNetworkOperation.hex(try device.signature(for: IdentityNetworkOperation.proofBytes(bytes)))
        case "name_claim": proof = nil
        default: throw PersonalIdentityError.invalidCredential
        }
        struct Envelope: Encodable { let payload: IdentityNetworkOperation; let signature: String; let key_proof: String? }
        let envelope = Envelope(payload: payload, signature: IdentityNetworkOperation.hex(try root.signature(for: bytes)), key_proof: proof)
        let wire = try JSONEncoder().encode(envelope)
        guard wire.count <= 4096 else { throw PersonalIdentityError.invalidCredential }
        return wire
    }
}
