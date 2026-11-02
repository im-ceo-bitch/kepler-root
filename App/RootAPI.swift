import Foundation
import CryptoKit

struct RootHealth: Decodable { let service: String; let version: Int; let server_id: String }
struct RootManifest: Decodable {
    let chain_id: String; let genesis_hash: String; let treasury: String
    let supply_spd: String; let created_at: Int; let validator_keys: [String]; let network: String
}
struct RootChain: Decodable { let height: UInt64; let genesis_hash: String; let chain_id: String; let finality: String }
struct RootValidator: Decodable, Identifiable { let id: Int; let running: Bool }
struct RootPending: Decodable { let id: String; let sender: String; let nonce: UInt64; let expiry_height: UInt64 }
struct RootStatus: Decodable {
    let pending: RootPending?
    let server_id: String; let configured: Bool; let manifest: RootManifest?; let chain: RootChain?
    let validators: [RootValidator]; let gateway_running: Bool; let desired_running: Bool; let free_bytes: UInt64
}
struct RootAudit: Decodable {
    struct Entry: Decodable, Identifiable { let id: Int; let at: Int; let action: String; let result: String }
    let entries: [Entry]
}
struct RootAccount: Decodable { let address: String; let nonce: UInt64; let balances: [String: UInt64]; let height: UInt64 }
struct RootTreasury: Decodable { let account: RootAccount? }
struct RootWalletAccess: Decodable { let token: String; let genesis_hash: String }
struct RootAck: Decodable { let status: String }

// File-scoped because Swift does not allow types nested inside generic functions.
// Keep the wire format unchanged: {"error": "..."}.
private struct RootHTTPFault: Decodable {
    let error: String
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

final class RootAPI {
    let origin: URL
    private let session: URLSession
    init(origin: String) throws {
        let text = origin.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: text), url.host != nil, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil, url.path.isEmpty else { throw RootFailure.message("Введи адрес сервера без пути и параметров.") }
        var allowed = url.scheme == "https"
        #if os(macOS)
        allowed = allowed || (url.scheme == "http" && url.host == "127.0.0.1" && url.port == 29100)
        #endif
        guard allowed else { throw RootFailure.message("Требуется HTTPS. Локальный доступ разрешён только на Mac.") }
        self.origin = url
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        self.session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    }
    func health() async throws -> RootHealth {
        let value: RootHealth = try await request(path: "/health")
        guard value.service == "spyder-root", value.version == 1,
              value.server_id.range(of: "^[a-f0-9]{32}$", options: .regularExpression) != nil else {
            throw RootFailure.message("Этот адрес не является сервером Spyder Root v1.")
        }
        return value
    }
    func request<T: Decodable>(path: String, method: String = "GET", body: Data = Data(),
                               key: Curve25519.Signing.PrivateKey? = nil, serverID: String = "") async throws -> T {
        guard path.hasPrefix("/admin/") || path == "/health" else { throw RootFailure.message("Некорректный маршрут.") }
        var req = URLRequest(url: origin.appendingPathComponent(String(path.dropFirst())))
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if method != "GET" { req.httpBody = body; req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let key {
            let stamp = String(Int(Date().timeIntervalSince1970))
            let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            let signed = RootIdentity.requestBytes(serverID: serverID, time: stamp, nonce: nonce, method: method, path: path, body: body)
            req.setValue(RootIdentity.publicKey(key), forHTTPHeaderField: "X-Root-Key")
            req.setValue(stamp, forHTTPHeaderField: "X-Root-Time")
            req.setValue(nonce, forHTTPHeaderField: "X-Root-Nonce")
            req.setValue(RootIdentity.hex(try key.signature(for: signed)), forHTTPHeaderField: "X-Root-Signature")
        }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, data.count <= 2_000_000 else { throw RootFailure.message("Некорректный ответ сервера.") }
        guard (200..<300).contains(http.statusCode) else {
            let fault = (try? JSONDecoder().decode(RootHTTPFault.self, from: data).error) ?? "request_failed"
            throw RootFailure.message("Сервер: \(fault) (HTTP \(http.statusCode)).")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
