import Foundation

/// Restricted root-authorized nonfinancial operations for the reviewed names network.
/// Canonical bytes match identity/mod.rs; no generic signing API is exposed.
public struct IdentityNetworkOperation: Codable, Sendable, Equatable {
    public struct Operation: Codable, Sendable, Equatable {
        public let kind: String
        public let controller_key: String?
        public let device_key: String?
        public let role: String?
        public let name: String?
    }
    public let version: UInt8
    public let chain_id: String
    public let genesis_hash: String
    public let identity_id: String
    public let sequence: UInt64
    public let valid_from: UInt64
    public let valid_until: UInt64
    public let author_key: String
    public let operation: Operation
    public enum Failure: Error { case invalid }
    public static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
    public static func key(_ value: String) throws -> Data {
        let chars = Array(value.utf8)
        guard chars.count == 64, chars.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw Failure.invalid }
        func nibble(_ c: UInt8) -> UInt8 { c <= 57 ? c - 48 : c - 87 }
        return Data(stride(from: 0, to: 64, by: 2).map { nibble(chars[$0]) * 16 + nibble(chars[$0 + 1]) })
    }
    private static func field(_ data: Data) -> Data { withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) } + data }
    public static func label(_ input: String) throws -> String {
        guard input.utf8.count <= 64, input.utf8.allSatisfy({ $0 < 128 }) else { throw Failure.invalid }
        var label = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if label.hasSuffix(".spyder") { label.removeLast(7) }
        let reserved = ["admin","api","root","wallet","support","spyder","spider","system","security","official","messenger","vault","network","status","www","dns","postmaster"]
        guard (3...32).contains(label.utf8.count), label.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }), !label.hasPrefix("-"), !label.hasSuffix("-"), !label.hasPrefix("xn--"), !reserved.contains(label) else { throw Failure.invalid }
        return label
    }
    public func signingBytes(expectedGenesis: String, expectedIdentity: String, expectedDevice: String, expectedController: String, expectedName: String?, height: UInt64) throws -> Data {
        guard version == 1, chain_id == "spider-names-devnet-1", genesis_hash == expectedGenesis, identity_id == expectedIdentity, author_key == expectedIdentity,
              height < UInt64.max - 33, valid_from == height + 1, valid_until == valid_from + 32, sequence < UInt64.max,
              expectedIdentity != expectedDevice, expectedController != expectedIdentity, expectedController != expectedDevice else { throw Failure.invalid }
        _ = try Self.key(expectedDevice); _ = try Self.key(expectedController)
        var m = Data("SPIDER/IDENTITY/OP/V1\0".utf8); m.append(version); m.append(Self.field(Data(chain_id.utf8)))
        for value in [genesis_hash, identity_id] { m.append(try Self.key(value)) }
        for value in [sequence, valid_from, valid_until] { m.append(withUnsafeBytes(of: value.bigEndian) { Data($0) }) }
        m.append(try Self.key(author_key))
        switch operation.kind {
        case "identity_register":
            guard sequence == 0, operation.controller_key == expectedController, operation.device_key == nil, operation.role == nil, operation.name == nil else { throw Failure.invalid }
            m.append(1); m.append(try Self.key(expectedController))
        case "device_enroll":
            guard sequence > 0, operation.device_key == expectedDevice, operation.role == "wallet", operation.controller_key == nil, operation.name == nil else { throw Failure.invalid }
            m.append(2); m.append(try Self.key(expectedDevice)); m.append(1)
        case "name_claim":
            guard sequence > 0, let expectedName, let name = operation.name, name == expectedName, try Self.label(name) == name, operation.controller_key == nil, operation.device_key == nil, operation.role == nil else { throw Failure.invalid }
            m.append(6); m.append(Self.field(Data(name.utf8)))
        default: throw Failure.invalid
        }
        return m
    }
    public static func proofBytes(_ bytes: Data) -> Data { Data("SPIDER/IDENTITY/KEY-PROOF/V1\0".utf8) + field(bytes) }
}
