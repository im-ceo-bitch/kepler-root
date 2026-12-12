import Foundation
import CoreFoundation

/// Independent untrusted public directory mirrors. They supply address hints
/// and a signed device binding only. No prekeys, private keys or mailbox tokens.
/// The native Light Node still has to validate the binding and name owner.
struct SpyderPeerDirectory: Sendable {
    typealias Fetch = @Sendable (URL, Int) async throws -> Data
    private let origins: [URL]
    private let fetch: Fetch
    private static let limit = 16 * 1024
    init(origins: [URL], fetch: @escaping Fetch = { url, limit in try await SpyderBoundedProofHTTP.fetch(url, limit) }) throws {
        var hosts = Set<String>()
        guard (1...8).contains(origins.count), origins.allSatisfy({ origin in
            guard let c = URLComponents(url: origin, resolvingAgainstBaseURL: false),
                  c.scheme == "https", let host = c.host, !host.isEmpty,
                  c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
                  c.path.isEmpty || c.path == "/" else { return false }
            return hosts.insert(host.lowercased()).inserted
        }) else { throw SpyderMessengerCutoverPolicy.Failure.unavailable }
        self.origins = origins; self.fetch = fetch
    }
    private static func hex(_ text: String, bytes: Int) -> Bool {
        text.utf8.count == bytes * 2 && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    /// Public directory protocol v1; strict shape, no unauthenticated key bundle.
    static func decode(_ data: Data, identity: String) throws -> SpyderNativePeerPlan {
        let failure = SpyderMessengerCutoverPolicy.Failure.unavailable
        guard hex(identity, bytes: 32), !data.isEmpty, data.count <= limit,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(object.keys) == ["version", "signed", "addresses"],
              let version = object["version"] as? NSNumber, version.stringValue == "1", CFGetTypeID(version) != CFBooleanGetTypeID(),
              let signed = object["signed"] as? [String: Any], Set(signed.keys) == ["binding", "signature"],
              let signature = signed["signature"] as? String, hex(signature, bytes: 64),
              let binding = signed["binding"] as? [String: Any],
              Set(binding.keys) == ["chain_id", "genesis_hash", "identity_id", "device_key", "transport_public_key", "signal_identity", "issued_ms", "expires_ms", "suite"],
              binding["identity_id"] as? String == identity,
              let addresses = object["addresses"] as? [String], addresses.count <= 16,
              Set(addresses).count == addresses.count,
              addresses.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 512 && $0.hasPrefix("/") && $0.utf8.allSatisfy { (33...126).contains($0) } }) else { throw failure }
        return .init(signedBinding: try JSONSerialization.data(withJSONObject: signed), addresses: addresses)
    }
    func lookup(name: String, identity: String) async throws -> SpyderNativePeerPlan {
        _ = try SpyderMessengerCutoverPolicy.name(name, prefix: false)
        guard Self.hex(identity, bytes: 32) else { throw SpyderMessengerCutoverPolicy.Failure.invalidName }
        for origin in origins {
            try Task.checkCancellation()
            do {
                let url = origin.appendingPathComponent("v1").appendingPathComponent("messenger").appendingPathComponent("devices").appendingPathComponent(identity)
                let result = try Self.decode(await fetch(url, Self.limit), identity: identity)
                try Task.checkCancellation(); return result
            } catch is CancellationError { throw CancellationError() }
            catch { try Task.checkCancellation(); continue }
        }
        throw SpyderMessengerCutoverPolicy.Failure.unavailable
    }
}

/// Bounded, cancellable UI wait for the native authenticated exchange.
/// Native state is authoritative; the directory never returns session status.
struct SpyderPrekeyWait {
    @MainActor static func untilReady(attempts: Int = 80, interval: Duration = .milliseconds(250),
                           status: () async throws -> String) async throws {
        guard (1...120).contains(attempts) else { throw SpyderMessengerCutoverPolicy.Failure.unavailable }
        for i in 0..<attempts {
            try Task.checkCancellation()
            let result = try await status()
            try Task.checkCancellation()
            switch result {
            case "ready": return
            case "pending": if i + 1 < attempts { try await Task.sleep(for: interval) }
            default: throw SpyderMessengerCutoverPolicy.Failure.unavailable
            }
        }
        throw SpyderMessengerCutoverPolicy.Failure.unavailable
    }
}
