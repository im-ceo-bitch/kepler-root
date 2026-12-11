import Foundation
import CryptoKit

struct RootHealth: Decodable { let service: String; let version: Int; let server_id: String; var sessions: String? = nil }
struct ManagedRootSession: Decodable, Identifiable {
    let id: String; let label: String; let platform: String; let role: String
    let created: Int; let expires: Int; let last_seen: Int; let enrolled: Int?
    let last_action: String?; let last_action_at: Int?
    let current: Bool; let active: Bool
}
struct ManagedRootSessions: Decodable { let sessions: [ManagedRootSession] }
private struct ManagedRootSessionOpen: Decodable { let session_id: String; let expires: Int }
struct RootSessionLost: LocalizedError {
    var errorDescription: String? { "Сеанс завершён или истёк. Разблокируйте Root заново." }
}
struct RootManifest: Decodable {
    let chain_id: String; let genesis_hash: String; let treasury: String
    let supply_spd: String; let created_at: Int; let validator_keys: [String]; let network: String
}
struct RootChain: Decodable { let height: UInt64; let genesis_hash: String; let chain_id: String; let finality: String }
struct RootValidator: Decodable, Identifiable { let id: Int; let running: Bool; let exit_code: Int?; let pid: Int? }
struct RootPending: Decodable { let id: String; let sender: String; let nonce: UInt64; let expiry_height: UInt64 }
struct RootConsensus: Decodable {
    struct RPC: Decodable {
        let error: String?; let elapsed_ms: Int; let http_status: Int?
        var label: String {
            switch error {
            case "connection_refused": return "Порт недоступен"
            case "timeout": return "Таймаут RPC"
            case "http_error": return "HTTP \(http_status.map(String.init) ?? "—")"
            case "response_too_large": return "Ответ превышает лимит"
            case "invalid_json", "invalid_json_shape": return "Некорректный JSON"
            case nil: return "\(elapsed_ms) мс"
            default: return "Ошибка транспорта"
            }
        }
    }
    struct Node: Decodable, Identifiable {
        let id: Int; let height: UInt64?; let state: String
        let status_rpc: RPC?; let block_rpc: RPC?
    }
    let state: String; let common_height: UInt64?; let block_hash: String?; let nodes: [Node]
    var agreed: Bool { state == "agreed" && nodes.count == 4 && Set(nodes.map(\.id)) == Set(0..<4) && nodes.allSatisfy { $0.state == "responding" && $0.height != nil } && (common_height ?? 0) > 0 && block_hash?.count == 64 }
    var label: String {
        switch state {
        case "agreed": return agreed ? "4/4 совпадают" : "Некорректные данные"
        case "mismatch": return "Расхождение — переводы заблокированы"
        case "waiting": return "Ожидание первого блока"
        case "catching_up": return "Синхронизация — переводы заблокированы"
        case "unconfigured": return "Сеть не создана"
        default: return "Недостаточно данных"
        }
    }
}
struct RootNotificationStatus: Decodable {
    let configured: Bool; let subscriptions: Int?; let queued: Int?; let last_error: String?; let accepted_this_run: Int
}
struct RootResourceSample: Decodable, Identifiable {
    let name: String; let pid: Int; let cpu_pct: Double; let rss_bytes: UInt64
    var id: String { name }
}
struct RootMainnetReadiness: Decodable {
    let schema: Int
    let status: String
    let monetary_policy: String
    let controller_network: String
    let live_issuance_authorized: Bool
    let blockers: [String]

    var isRecognizedBlocked: Bool {
        schema == 1 && status == "blocked" && monetary_policy == "M-01" &&
        controller_network == "DEVNET" && !live_issuance_authorized && !blockers.isEmpty
    }
}
struct RootStatus: Decodable {
    let consensus: RootConsensus?
    let pending: RootPending?
    let server_id: String; let configured: Bool; let manifest: RootManifest?; let chain: RootChain?
    let validators: [RootValidator]; let gateway_running: Bool; let desired_running: Bool; let free_bytes: UInt64
    var mainnet_readiness: RootMainnetReadiness? = nil
    var notifications: RootNotificationStatus? = nil
    var resources: [RootResourceSample]? = nil
    var lifecycle_version: Int? = nil
    var lifecycle: String? = nil
    var auto_start: Bool? = nil
    var restart_pending: Bool? = nil
    var lifecycle_error: String? = nil
    var stop_seconds: Int? = nil
}
struct RootAudit: Decodable {
    struct Entry: Decodable, Identifiable { let id: Int; let at: Int; let action: String; let result: String }
    let entries: [Entry]
}
struct RootAccount: Decodable { let address: String; let nonce: UInt64; let balances: [String: UInt64]; let height: UInt64 }
struct RootTreasury: Decodable {
    let account: RootAccount?
    let history: RootTreasuryHistory?
    private enum CodingKeys: String, CodingKey { case account, history }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        account = try container.decodeIfPresent(RootAccount.self, forKey: .account)
        // Older or invalid history payloads must not invalidate a usable account response.
        history = try? container.decode(RootTreasuryHistory.self, forKey: .history)
    }
}
struct RootWalletAccess: Decodable { let token: String; let genesis_hash: String }
struct RootAck: Decodable { let status: String; let id: String? }
struct RootTreasuryProof: Decodable { let status: String; let address: String }

// Refuse any controller that is not EXACTLY the pinned Devnet (see TrustedDevnet).
// Never auto-accept server-provided network parameters. Admin authority is
// checked here; treasury key ownership is a separate authority (RootAuthority.swift).
// Process liveness is not proof of consensus finality; never infer it here.
enum RootNetworkTrust {
    static func verifyServer(_ serverID: String, trusted: TrustedDevnet) throws {
        guard serverID == trusted.serverID else {
            throw RootFailure.message("Идентификатор сервера Root не совпадает с доверенным. Подключение отклонено.")
        }
    }
    static func verify(_ status: RootStatus, serverID: String, trusted: TrustedDevnet) throws {
        try verifyServer(serverID, trusted: trusted)
        try verifyServer(status.server_id, trusted: trusted)
        guard status.configured, let manifest = status.manifest else {
            throw RootFailure.message("На сервере нет доверенной Devnet. Подключение отклонено.")
        }
        guard manifest.genesis_hash == trusted.genesisHash else {
            throw RootFailure.message("Genesis hash не совпадает с доверенной Devnet. Подключение отклонено.")
        }
        guard manifest.chain_id == trusted.chainID, manifest.network == trusted.network else {
            throw RootFailure.message("Chain ID или тип сети не совпадает с доверенной Devnet. Подключение отклонено.")
        }
        guard manifest.treasury == trusted.treasury, manifest.supply_spd == trusted.supplySPD,
              manifest.validator_keys == trusted.validatorKeys else {
            throw RootFailure.message("Казначейство, эмиссия или валидаторы не совпадают с доверенной Devnet. Подключение отклонено.")
        }
        if let chain = status.chain {
            guard chain.chain_id == trusted.chainID,
                  chain.genesis_hash == trusted.genesisHash,
                  chain.finality == "verified_bft_evidence_research" else {
                throw RootFailure.message("RPC не подтверждает доверенную Devnet.")
            }
        }
    }
}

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
    private(set) var managedSessionID: String?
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
    func openSessionIfSupported(_ health: RootHealth, key: Curve25519.Signing.PrivateKey, label: String, platform: String) async throws {
        guard let capability = health.sessions else { return }
        guard capability == "supported" || capability == "required" else {
            throw RootFailure.message("Сервер использует неизвестный режим сеансов.")
        }
        let body = try JSONEncoder().encode(["label": label, "platform": platform])
        let opened: ManagedRootSessionOpen = try await request(path: "/admin/sessions/open", method: "POST", body: body, key: key, serverID: health.server_id)
        guard TrustedDevnet.isHex(opened.session_id, 64), Double(opened.expires) > Date().timeIntervalSince1970 else {
            throw RootFailure.message("Сервер не подтвердил новый сеанс.")
        }
        managedSessionID = opened.session_id
    }
    func request<T: Decodable>(path: String, method: String = "GET", body: Data = Data(),
                               key: Curve25519.Signing.PrivateKey? = nil, serverID: String = "") async throws -> T {
        guard path.hasPrefix("/admin/") || path == "/health" || (path == "/pair/claim" && method == "POST" && key != nil) else { throw RootFailure.message("Некорректный маршрут.") }
        var req = URLRequest(url: origin.appendingPathComponent(String(path.dropFirst())))
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if method != "GET" { req.httpBody = body; req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let key {
            let stamp = String(Int(Date().timeIntervalSince1970))
            let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            let sid = path.hasPrefix("/admin/") && path != "/admin/sessions/open" ? managedSessionID : nil
            let signed = RootIdentity.requestBytes(serverID: serverID, time: stamp, nonce: nonce, method: method, path: path, body: body, session: sid)
            if let sid { req.setValue(sid, forHTTPHeaderField: "X-Root-Session") }
            req.setValue(RootIdentity.publicKey(key), forHTTPHeaderField: "X-Root-Key")
            req.setValue(stamp, forHTTPHeaderField: "X-Root-Time")
            req.setValue(nonce, forHTTPHeaderField: "X-Root-Nonce")
            req.setValue(RootIdentity.hex(try key.signature(for: signed)), forHTTPHeaderField: "X-Root-Signature")
        }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, data.count <= 2_000_000 else { throw RootFailure.message("Некорректный ответ сервера.") }
        guard (200..<300).contains(http.statusCode) else {
            let fault = (try? JSONDecoder().decode(RootHTTPFault.self, from: data).error) ?? "request_failed"
            if http.statusCode == 401 && ((managedSessionID != nil && path.hasPrefix("/admin/")) || fault == "session_required") {
                throw RootSessionLost()
            }
            throw RootFailure.message("Сервер: \(fault) (HTTP \(http.statusCode)).")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

// Block 05: read-only, bounded explorer response from the authenticated controller.
struct RootExplorerResponse: Decodable {
    struct Block: Decodable {
        struct Transaction: Decodable, Identifiable {
            let id: String
            let payload: RootTreasuryHistory.Entry.Signed.Payload
        }
        let height: UInt64
        let hash: String
        let prev_hash: String
        let state_root: String
        let transactions_root: String
        let timestamp_ms: UInt64
        let transactions: [Transaction]
    }
    let chain_id: String
    let genesis_hash: String
    let checkpoint: UInt64
    let finality: String
    let block: Block?
    let account: RootAccount?
    let history: RootTreasuryHistory?
    let not_found: Bool?
}
struct RootAuditPage: Decodable {
    let entries: [RootAudit.Entry]
    let next_before_id: Int?
}
