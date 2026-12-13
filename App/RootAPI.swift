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
    struct Wallet: Decodable {
        let status: String; let chain_id: String?
        let live_balance_available: Bool; let transfer_enabled: Bool
        var isBlocked: Bool { status == "blocked" && chain_id == nil && !live_balance_available && !transfer_enabled }
    }
    struct Economy: Decodable {
        let asset: String; let decimals: Int
        let max_supply_atomic: String; let planned_genesis_atomic: String
        let planned_reward_reserve_atomic: String; let live_issued_atomic: String?
        var matchesPolicy: Bool {
            asset == "SPD" && decimals == 9 && max_supply_atomic == "9999999999000000000" &&
            planned_genesis_atomic == "7499999999250000000" && planned_reward_reserve_atomic == "2499999999750000000" && live_issued_atomic == nil
        }
    }
    var wallet: Wallet? = nil
    var economy: Economy? = nil
    var hasVerifiedBlockedContract: Bool { isRecognizedBlocked && wallet?.isBlocked == true && economy?.matchesPolicy == true }

    var isRecognizedBlocked: Bool {
        schema == 1 && status == "blocked" && monetary_policy == "M-01" &&
        controller_network == "DEVNET" && !live_issuance_authorized && !blockers.isEmpty &&
        (wallet?.isBlocked ?? true) && (economy?.matchesPolicy ?? true)
    }
}
// This report is published by the trusted local operator, not a live RPC.
// Never pass its balance to RootAccount, transfer forms, or network controls.
struct RootOfflineAccountReview: Decodable {
    struct Checkpoint: Decodable {
        let chain_id: String; let genesis_hash: String; let height: UInt64
        let tip: String; let state_root: String
        var isValid: Bool {
            chain_id.hasPrefix("spider-mainnet-v1-") &&
            RootOfflineAccountReview.isHash(String(chain_id.dropFirst("spider-mainnet-v1-".count))) &&
            height <= 1024 && [genesis_hash, tip, state_root].allSatisfy(RootOfflineAccountReview.isHash)
        }
    }
    struct View: Decodable {
        let schema: Int; let status: String; let asset: String; let decimals: Int
        let checkpoint: Checkpoint; let address: String; let timestamp_ms: String
        let balance_atomic: String; let vesting_locked_atomic: String; let bonded_atomic: String
        let model_available_atomic: String; let nonce: String; let issued_atomic: String
        let unpaid_reward_pool_atomic: String; let max_supply_atomic: String
        let live_issuance_authorized: Bool; let transfer_enabled: Bool; let live_balance_available: Bool
        var isValid: Bool {
            guard schema == 1, ["OFFLINE_SECURED_REHEARSAL_ONLY", "OFFLINE_SIGNED_FUNDED_REHEARSAL_ONLY"].contains(status), asset == "SPD", decimals == 9,
                  !live_issuance_authorized, !transfer_enabled, !live_balance_available, checkpoint.isValid,
                  address.range(of: "^spider1[023456789acdefghjklmnpqrstuvwxyz]{38}$", options: .regularExpression) != nil,
                  let time = RootOfflineAccountReview.atomic(timestamp_ms), time > 0,
                  RootOfflineAccountReview.atomic(nonce) != nil,
                  let balance = RootOfflineAccountReview.atomic(balance_atomic),
                  let vesting = RootOfflineAccountReview.atomic(vesting_locked_atomic),
                  let bonded = RootOfflineAccountReview.atomic(bonded_atomic),
                  let available = RootOfflineAccountReview.atomic(model_available_atomic),
                  let issued = RootOfflineAccountReview.atomic(issued_atomic),
                  let reserve = RootOfflineAccountReview.atomic(unpaid_reward_pool_atomic),
                  max_supply_atomic == "9999999999000000000",
                  issued >= 7_499_999_999_250_000_000, issued <= 9_999_999_999_000_000_000,
                  reserve <= issued - 7_499_999_999_250_000_000,
                  balance <= issued - reserve, vesting <= balance, bonded <= balance - vesting else { return false }
            return available == balance - vesting - bonded
        }
    }
    let schema: Int; let mode: String; let published_at: UInt64; let verifier_sha256: String
    let input_sha256: [String: String]; let view: View
    static func isHash(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    static func atomic(_ value: String) -> UInt64? {
        guard !value.isEmpty, value.utf8.count <= 20, value.utf8.allSatisfy({ (48...57).contains($0) }),
              value == "0" || value.first != "0" else { return nil }
        return UInt64(value)
    }
    static func spd(_ value: String) -> String {
        guard let n = atomic(value) else { return "—" }
        let fraction = String(n % 1_000_000_000)
        let padded = String(repeating: "0", count: 9 - fraction.count) + fraction
        return String(n / 1_000_000_000) + "." + padded + " SPD"
    }
    var isValid: Bool {
        schema == 1 && ((mode == "LEGACY_SECURED_REHEARSAL_ONLY" && view.status == "OFFLINE_SECURED_REHEARSAL_ONLY") ||
                        (mode == "SIGNED_FUNDED_REHEARSAL_ONLY" && view.status == "OFFLINE_SIGNED_FUNDED_REHEARSAL_ONLY")) && published_at > 0 && published_at <= 9_007_199_254_740_991 &&
        Self.isHash(verifier_sha256) && Set(input_sha256.keys) == Set(["candidate", "proofs", "policy", "history", "checkpoint"]) &&
        input_sha256.values.allSatisfy(Self.isHash) && view.isValid
    }
}
struct RootStatus: Decodable {
    let consensus: RootConsensus?
    let pending: RootPending?
    let server_id: String; let configured: Bool; let manifest: RootManifest?; let chain: RootChain?
    let validators: [RootValidator]; let gateway_running: Bool; let desired_running: Bool; let free_bytes: UInt64
    var mainnet_readiness: RootMainnetReadiness? = nil
    var mainnet_account_review: RootOfflineAccountReview? = nil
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
struct RootTreasury: Decodable { let account: RootAccount?; var history: RootTreasuryHistory? = nil }
struct RootAuditPage: Decodable { let entries: [RootAudit.Entry]; let next_before_id: Int? }
struct RootExplorerResponse: Decodable {
    struct Block: Decodable {
        struct Transaction: Decodable, Identifiable {
            let id: String
            let payload: RootTreasuryHistory.Entry.Signed.Payload
        }
        let height: UInt64; let timestamp_ms: UInt64
        let hash: String; let prev_hash: String; let state_root: String; let transactions_root: String
        let transactions: [Transaction]
    }
    let chain_id: String; let genesis_hash: String; let finality: String; let checkpoint: UInt64
    let block: Block?; let account: RootAccount?; let history: RootTreasuryHistory?; let not_found: Bool?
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
