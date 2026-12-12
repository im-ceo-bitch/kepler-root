import Foundation

/// Public, domain-separated messenger device binding. Exact Rust v1 encoding.
/// This is NOT a consensus enrollment and never proves finality by itself.
public struct CommunicationDeviceBinding: Codable, Equatable, Sendable {
    public let chain_id: String
    public let genesis_hash: String
    public let identity_id: String
    public let device_key: String
    public let transport_public_key: String
    public let signal_identity: String
    public let issued_ms: UInt64
    public let expires_ms: UInt64
    public let suite: String
    public enum Failure: Error { case invalid }
    public init(chainID: String, genesisHash: String, identityID: String, deviceKey: String,
                transportPublicKey: String, signalIdentity: String, issuedMS: UInt64, expiresMS: UInt64) {
        chain_id = chainID; genesis_hash = genesisHash; identity_id = identityID; device_key = deviceKey
        transport_public_key = transportPublicKey; signal_identity = signalIdentity; issued_ms = issuedMS; expires_ms = expiresMS
        suite = "signal-pqxdh-ratchet-v1"
    }
    private static func hex(_ s: String, count: Int) -> Bool {
        s.utf8.count == count && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    public static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
    public func signingBytes() throws -> Data {
        guard !chain_id.isEmpty, chain_id.utf8.count <= 128, chain_id.utf8.allSatisfy({ $0 < 128 }),
              [genesis_hash, identity_id, device_key, transport_public_key].allSatisfy({ Self.hex($0, count: 64) }),
              Self.hex(signal_identity, count: 66), signal_identity.hasPrefix("05"), signal_identity.dropFirst(2).contains(where: { $0 != "0" }),
              transport_public_key != identity_id, transport_public_key != device_key,
              suite == "signal-pqxdh-ratchet-v1", expires_ms > issued_ms, expires_ms - issued_ms <= 86_400_000 else { throw Failure.invalid }
        var data = Data("SPYDER-COMM-BINDING-V1\0".utf8)
        for field in [chain_id, genesis_hash, identity_id, device_key, transport_public_key, signal_identity, suite] {
            data.append(contentsOf: withUnsafeBytes(of: UInt16(field.utf8.count).bigEndian) { Array($0) })
            data.append(contentsOf: field.utf8)
        }
        for value in [issued_ms, expires_ms] { data.append(contentsOf: withUnsafeBytes(of: value.bigEndian) { Array($0) }) }
        return data
    }
}
public struct SignedCommunicationDeviceBinding: Codable, Sendable {
    public let binding: CommunicationDeviceBinding
    public let signature: String
}
