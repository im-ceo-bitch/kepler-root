import SwiftUI
import CryptoKit
#if os(iOS)
import UIKit
#endif

@MainActor final class RootStore: ObservableObject {
    @Published var hasIdentity = RootVault.exists
    @Published var unlocked = false
    @Published var busy = false
    @Published var connected = false
    @Published var error: String?
    @Published var notice: String?
    @Published var endpoint = ""
    @Published var publicKey = ""
    /// Pinned treasury address (trust anchor), never derived from the admin phrase.
    @Published var treasuryAddress = ""
    @Published var trusted: TrustedDevnet?
    @Published var rootAuthority: RootAuthorityState = .locked
    @Published var treasuryAuthority: TreasuryAuthorityState = .notConnected
    @Published var status: RootStatus?
    @Published var audit: [RootAudit.Entry] = []
    @Published private(set) var auditLastRefresh: Date?
    @Published private(set) var devices: RootDeviceList?
    @Published private(set) var managedSessions: [ManagedRootSession]?
    @Published private(set) var supportsManagedSessions = false
    @Published var account: RootAccount?
    @Published private(set) var treasuryHistory: [RootTreasuryHistory.Entry]?
    @Published private(set) var treasuryHistoryHasMore = false
    @Published var access: RootWalletAccess?
    @Published var lastRefresh: Date?
    @Published var balanceNotice: String?
    @Published private(set) var refreshing = false
    @Published private(set) var dashboardHistory = RootDashboardHistory()
    @Published private(set) var nodeHistory = RootNodeHistory()
    private func recordDashboard(_ snapshot: RootStatus, at date: Date) {
        guard let manifest = snapshot.manifest, snapshot.configured else { dashboardHistory.reset(); nodeHistory.reset(); return }
        let nodes = snapshot.consensus?.nodes ?? []
        let rpc = Set(nodes.map(\.id)) == Set(0..<4) ? RootDashboardHistory.meanRPC(nodes.map { node in
            guard node.state == "responding", let rpc = node.status_rpc, rpc.error == nil else { return nil }
            return rpc.elapsed_ms
        }) : nil
        let height = snapshot.consensus?.agreed == true ? snapshot.consensus?.common_height : nil
        let identity = snapshot.server_id + ":" + manifest.genesis_hash
        dashboardHistory.append(.init(date: date, height: height, rpcMilliseconds: rpc), network: identity)
        var observations: [Int: RootNodeSample] = [:]
        for index in 0..<4 {
            let processes = snapshot.validators.filter { $0.id == index }
            guard processes.count == 1, let process = processes.first, process.running, let pid = process.pid, pid > 0 else { continue }
            let resources = (snapshot.resources ?? []).filter { $0.pid == pid && $0.name == "validator-\(index)" }
            let resource = resources.count == 1 ? resources.first : nil
            let matches = nodes.filter { $0.id == index }
            let node = matches.count == 1 ? matches.first : nil
            let rpc = node?.state == "responding" && node?.status_rpc?.error == nil ? node?.status_rpc?.elapsed_ms : nil
            observations[index] = .init(date: date, pid: pid,
                cpu: resource.flatMap { $0.cpu_pct.isFinite && $0.cpu_pct >= 0 ? $0.cpu_pct : nil },
                rss: resource?.rss_bytes, rpc: rpc.flatMap { $0 >= 0 ? $0 : nil })
        }
        nodeHistory.append(observations, at: date, network: identity)
    }
    private var key: Curve25519.Signing.PrivateKey?
    private var api: RootAPI?
    private var serverID = ""
    private var refreshEpoch: Int?
    private var epoch = 0
    init() {
        let bundled = Bundle.main.object(forInfoDictionaryKey: "SpyderRootServerURL") as? String ?? ""
        endpoint = UserDefaults.standard.string(forKey: "root.endpoint") ?? (bundled.hasPrefix("https://") ? bundled : "")
        #if os(macOS)
        if endpoint.isEmpty { endpoint = "http://127.0.0.1:29100" }
        #else
        // Upgrade the old Mac-only default on iPhone/iPad; preserve a valid custom HTTPS origin.
        if endpoint.isEmpty || endpoint == "http://127.0.0.1:29100" {
            endpoint = bundled.hasPrefix("https://") ? bundled : "https://root.spyder.ac"
        }
        #endif
        do { let pin = try TrustedDevnet.bundled(); trusted = pin; treasuryAddress = pin.treasury }
        catch { self.error = error.localizedDescription }
        treasuryAuthority = TreasuryVault.exists ? .connected : .notConnected
    }
    func enter(_ phrase: String? = nil) async {
        guard !busy else { return }; busy = true; defer { busy = false }
        let sessionEpoch = epoch
        do {
            let value: String
            if let phrase { value = try RootIdentity.normalize(phrase); try RootVault.save(value) }
            else { value = try RootVault.read() }
            // Root Authority only: the admin phrase is NOT treated as the treasury key.
            let resolvedKey = try RootIdentity.key(value)
            guard epoch == sessionEpoch else { return }
            key = resolvedKey; publicKey = RootIdentity.publicKey(resolvedKey)
            hasIdentity = true; unlocked = true; rootAuthority = .unverified
            treasuryAuthority = TreasuryVault.exists ? .connected : .notConnected
            if !endpoint.isEmpty { await connect(freshUnlock: true); await refresh() }
        } catch { self.error = error.localizedDescription }
    }
    func lock() {
        if let api, let key, let sid = api.managedSessionID {
            let id = serverID
            Task { try? await Self.end(api, key: key, serverID: id, sessionID: sid) }
        }
        devices = nil; managedSessions = nil; supportsManagedSessions = false
        epoch += 1; key = nil; api = nil; unlocked = false; connected = false
        access = nil; account = nil; treasuryHistory = nil; treasuryHistoryHasMore = false; status = nil; audit = []; auditLastRefresh = nil; serverID = ""
        dashboardHistory.reset(); nodeHistory.reset(); lastRefresh = nil; notice = nil; balanceNotice = nil; error = nil; refreshing = false; refreshEpoch = nil
        rootAuthority = .locked
        if treasuryAuthority == .verified { treasuryAuthority = .connected }
    }
    func connect(freshUnlock: Bool = false) async {
        if let api, api.managedSessionID != nil { lock(); return }
        devices = nil; managedSessions = nil; supportsManagedSessions = false
        epoch += 1
        api = nil; connected = false; access = nil
        status = nil; account = nil; treasuryHistory = nil; treasuryHistoryHasMore = false; audit = []; auditLastRefresh = nil; dashboardHistory.reset(); nodeHistory.reset(); lastRefresh = nil; notice = nil; balanceNotice = nil
        serverID = ""; refreshing = false; refreshEpoch = nil
        if key != nil { rootAuthority = .unverified }
        if treasuryAuthority == .verified { treasuryAuthority = .connected }
        let sessionEpoch = epoch
        do {
            guard let key else { return }
            guard let trusted else { throw RootFailure.message("Нет доверенной конфигурации Devnet. Подключение запрещено.") }
            let candidate = try RootAPI(origin: endpoint)
            let health = try await candidate.health()
            // Never sign anything for a server that is not the pinned one.
            try RootNetworkTrust.verifyServer(health.server_id, trusted: trusted)
            guard epoch == sessionEpoch else { return }
            if health.sessions != nil && !freshUnlock {
                let confirmed = try RootIdentity.key(RootVault.read())
                guard RootIdentity.publicKey(confirmed) == RootIdentity.publicKey(key) else { throw RootSessionLost() }
            }
            let snapshot = try await verifiedStatus(candidate, health: health, key: key, trusted: trusted, version: sessionEpoch)
            api = candidate; supportsManagedSessions = candidate.managedSessionID != nil; serverID = health.server_id; status = snapshot; connected = true; rootAuthority = .verified
            endpoint = candidate.origin.absoluteString
            UserDefaults.standard.set(endpoint, forKey: "root.endpoint"); let received = Date(); lastRefresh = received; recordDashboard(snapshot, at: received)
        } catch is RootSessionLost {
            if epoch == sessionEpoch { lock(); error = RootSessionLost().localizedDescription }
        } catch { if epoch == sessionEpoch { connected = false; self.error = error.localizedDescription } }
    }
    func refresh() async {
        guard refreshEpoch == nil, let api, let key, let trusted else { return }
        let sessionEpoch = epoch
        refreshEpoch = sessionEpoch; refreshing = true
        defer { if refreshEpoch == sessionEpoch { refreshEpoch = nil; refreshing = false } }
        do {
            let snapshot: RootStatus = try await api.request(path: "/admin/status", key: key, serverID: serverID)
            guard epoch == sessionEpoch else { return }
            try RootNetworkTrust.verify(snapshot, serverID: serverID, trusted: trusted)
            // Publish the network result even if the independent treasury/audit routes fail.
            if status?.manifest?.genesis_hash != snapshot.manifest?.genesis_hash || snapshot.consensus?.agreed != true { account = nil; treasuryHistory = nil; treasuryHistoryHasMore = false }
            status = snapshot; connected = true; let received = Date(); lastRefresh = received; recordDashboard(snapshot, at: received)
            balanceNotice = snapshot.configured ? "Получаем баланс…" : nil
            treasuryHistory = nil; treasuryHistoryHasMore = false
            if snapshot.configured && snapshot.consensus?.agreed == true && snapshot.chain != nil {
                do {
                    let treasury: RootTreasury = try await api.request(path: "/admin/treasury", key: key, serverID: serverID)
                    guard epoch == sessionEpoch else { return }
                    if let value = treasury.account, value.address == treasuryAddress,
                       value.height >= (snapshot.consensus?.common_height ?? 0) {
                        account = value; balanceNotice = nil
                        if let history = treasury.history, let manifest = snapshot.manifest, let height = snapshot.consensus?.common_height,
                           let page = history.confirmedPage(chain: manifest.chain_id, address: treasuryAddress, agreedHeight: height) {
                            treasuryHistory = page
                            treasuryHistoryHasMore = history.next_before_height != nil
                        }
                    } else { account = nil; treasuryHistory = nil; treasuryHistoryHasMore = false; balanceNotice = "Баланс не подтверждён текущим RPC." }
                } catch { if epoch == sessionEpoch { account = nil; treasuryHistory = nil; treasuryHistoryHasMore = false; balanceNotice = "Не удалось получить баланс. Повтори обновление." } }
            } else { account = nil; treasuryHistory = nil; treasuryHistoryHasMore = false; if snapshot.configured { balanceNotice = "Баланс доступен после согласования сети." } }
            guard epoch == sessionEpoch else { return }
            if let history: RootAudit = try? await api.request(path: "/admin/audit", key: key, serverID: serverID) {
                guard epoch == sessionEpoch else { return }
                audit = history.entries; auditLastRefresh = Date()
            } else if epoch == sessionEpoch { audit = []; auditLastRefresh = nil }
        } catch is RootSessionLost {
            if epoch == sessionEpoch { lock(); error = RootSessionLost().localizedDescription }
        } catch { if epoch == sessionEpoch { connected = false; dashboardHistory.reset(); nodeHistory.reset(); audit = []; auditLastRefresh = nil; account = nil; treasuryHistory = nil; treasuryHistoryHasMore = false; balanceNotice = "Нет свежих данных"; notice = "Нет свежих данных: " + error.localizedDescription } }
    }
    // Keep all Explorer/Audit requests on the pinned authenticated session.
    private func readAdministrative<T: Decodable>(_ path: String) async throws -> T {
        guard unlocked, connected, rootAuthority == .verified, let api, let key else { throw RootFailure.message("Нет подтверждённого сеанса Root.") }
        let version = epoch
        do {
            let result: T = try await api.request(path: path, key: key, serverID: serverID)
            guard version == epoch, connected, unlocked, !Task.isCancelled else { throw CancellationError() }
            return result
        } catch is RootSessionLost {
            if version == epoch { lock(); error = RootSessionLost().localizedDescription }
            throw RootSessionLost()
        }
    }
    func messengerStatus() async throws -> RootMessengerStatus {
        try await readAdministrative("/admin/messenger/status")
    }
    func messengerConfig() async throws -> RootMessengerConfig {
        try await readAdministrative("/admin/messenger/config")
    }
    func messengerAction(service: RootMessengerService, action: RootMessengerAction) async throws -> RootAck {
        guard unlocked, connected, rootAuthority == .verified, !busy, !refreshing,
              let api, api.managedSessionID != nil, let key else {
            throw RootFailure.message("Требуется активный сеанс Root. Дождись обновления данных.")
        }
        let version = epoch
        busy = true
        defer { busy = false }
        do {
            let body = try JSONEncoder().encode(RootMessengerCommand(service: service, action: action))
            let result: RootAck = try await api.request(path: "/admin/messenger/action", method: "POST", body: body, key: key, serverID: serverID)
            guard version == epoch, connected, unlocked, !Task.isCancelled else { throw CancellationError() }
            return result
        } catch is RootSessionLost {
            if version == epoch { busy = false; lock(); error = RootSessionLost().localizedDescription }
            throw RootSessionLost()
        }
    }
    func explorer(_ suffix: String) async throws -> RootExplorerResponse {
        guard let trusted, suffix.range(of: #"^(blocks/(latest|[1-9][0-9]{0,19})|transactions/[0-9a-f]{64}|accounts/spider1[023456789acdefghjklmnpqrstuvwxyz]{38}(/history/(latest|[1-9][0-9]{0,19}))?)$"#, options: .regularExpression) != nil else { throw RootFailure.message("Некорректный запрос Explorer.") }
        let result: RootExplorerResponse = try await readAdministrative("/admin/explorer/" + suffix)
        guard result.chain_id == trusted.chainID, result.genesis_hash == trusted.genesisHash,
              result.finality == "verified_bft_evidence_research", result.checkpoint > 0,
              status?.consensus?.agreed == true else { throw RootFailure.message("Данные не подтверждены доверенной Devnet.") }
        if let block = result.block {
            guard block.height > 0, block.height <= result.checkpoint, block.transactions.count <= 128,
                  Set(block.transactions.map(\.id)).count == block.transactions.count else { throw RootFailure.message("Некорректный блок.") }
        }
        if let account = result.account, account.height != result.checkpoint { throw RootFailure.message("Некорректная высота баланса.") }
        let parts = suffix.split(separator: "/").map(String.init)
        switch parts[0] {
        case "blocks":
            guard let block = result.block, block.height == (parts[1] == "latest" ? result.checkpoint : UInt64(parts[1])) else { throw RootFailure.message("Ответ относится к другому блоку.") }
        case "transactions":
            guard (result.not_found == true && result.block == nil) || result.block?.transactions.contains(where: { $0.id == parts[1] }) == true else { throw RootFailure.message("Ответ относится к другой транзакции.") }
        default:
            if parts.count == 2 {
                guard result.account?.address == parts[1] else { throw RootFailure.message("Ответ относится к другому адресу.") }
            } else {
                guard let history = result.history, history.confirmedPage(chain: trusted.chainID, address: parts[1], agreedHeight: result.checkpoint) != nil,
                      let before = parts[3] == "latest" ? result.checkpoint : UInt64(parts[3]), before > 0, before <= result.checkpoint,
                      history.transactions.allSatisfy({ $0.height <= before && before - $0.height < 20 }),
                      history.next_before_height == (before > 20 ? before - 20 : nil) else { throw RootFailure.message("Некорректная страница истории.") }
            }
        }
        return result
    }
    func auditPage(before: Int? = nil) async throws -> RootAuditPage {
        let path = before.map { "/admin/audit/before/" + String($0) } ?? "/admin/audit"
        let result: RootAuditPage = try await readAdministrative(path)
        guard result.entries.count <= 100, Set(result.entries.map(\.id)).count == result.entries.count,
              result.entries.allSatisfy({ $0.id > 0 && (before == nil || $0.id < before!) }),
              result.next_before_id == nil || result.next_before_id == result.entries.last?.id else { throw RootFailure.message("Некорректная страница журнала.") }
        return result
    }
    private func verifiedStatus(_ candidate: RootAPI, health: RootHealth, key: Curve25519.Signing.PrivateKey,
                                trusted: TrustedDevnet, version: Int) async throws -> RootStatus {
        do {
            guard version == epoch, !Task.isCancelled else { throw CancellationError() }
            try await openManaged(candidate, health: health, key: key)
            guard version == epoch, !Task.isCancelled else { throw CancellationError() }
            let result: RootStatus = try await candidate.request(path: "/admin/status", key: key, serverID: health.server_id)
            try RootNetworkTrust.verify(result, serverID: health.server_id, trusted: trusted)
            guard version == epoch, !Task.isCancelled else { throw CancellationError() }
            return result
        } catch {
            if let sid = candidate.managedSessionID { Task { try? await Self.end(candidate, key: key, serverID: health.server_id, sessionID: sid) } }
            throw error
        }
    }
    private func openManaged(_ api: RootAPI, health: RootHealth, key: Curve25519.Signing.PrivateKey) async throws {
        #if os(macOS)
        let platform = "mac", system = "macOS", model = "Mac"
        #else
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let platform = isPad ? "ipad" : "iphone", system = isPad ? "iPadOS" : "iOS", model = isPad ? "iPad" : "iPhone"
        #endif
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let label = "\(model) · \(system) \(version.majorVersion).\(version.minorVersion)"
        try await api.openSessionIfSupported(health, key: key, label: label, platform: platform)
    }
    func loadSessions() async {
        guard connected, supportsManagedSessions, let api, let key else { managedSessions = nil; return }
        let version = epoch
        do {
            let result: ManagedRootSessions = try await api.request(path: "/admin/sessions", key: key, serverID: serverID)
            if version == epoch { managedSessions = result.sessions }
        } catch is RootSessionLost {
            if version == epoch { lock(); error = RootSessionLost().localizedDescription }
        } catch {
            if version == epoch { managedSessions = nil }
        }
    }
    private static func end(_ api: RootAPI, key: Curve25519.Signing.PrivateKey, serverID: String, sessionID: String) async throws {
        let body = try JSONEncoder().encode(["session_id": sessionID])
        let ack: RootAck = try await api.request(path: "/admin/sessions/end", method: "POST", body: body, key: key, serverID: serverID)
        guard ack.status == "session_ended" else { throw RootFailure.message("Сервер не подтвердил выход из сеанса.") }
    }
    func endSession(_ session: ManagedRootSession) async {
        guard !busy, connected, let api, api.managedSessionID != nil else { return }
        let version = epoch
        busy = true; defer { busy = false }
        do {
            let confirmed = try RootIdentity.key(RootVault.read())
            guard version == epoch, RootIdentity.publicKey(confirmed) == publicKey else { throw CancellationError() }
            try await Self.end(api, key: confirmed, serverID: serverID, sessionID: session.id)
            guard version == epoch else { return }
            if session.current { self.api = nil; lock() }
            else { await loadSessions() }
        } catch { if version == epoch { self.error = error.localizedDescription } }
    }
    struct PairInvitation: Codable, Equatable {
        let invitation: String
        let expires: Int
        let server_id: String
        var valid: Bool {
            let remaining = Double(expires) - Date().timeIntervalSince1970
            return TrustedDevnet.isHex(invitation, 64) && TrustedDevnet.isHex(server_id, 32) && remaining > 0 && remaining <= 210
        }
        var qr: String { (try? JSONEncoder().encode(self)).map { "spyder-root-pair-v1:" + $0.base64EncodedString() } ?? "" }
        init(qr: String) throws {
            let prefix = "spyder-root-pair-v1:"
            guard qr.utf8.count < 512, qr.hasPrefix(prefix), let data = Data(base64Encoded: String(qr.dropFirst(prefix.count))) else {
                throw RootFailure.message("Это не приглашение Spyder Root.")
            }
            self = try JSONDecoder().decode(Self.self, from: data)
            guard valid else { throw RootFailure.message("Приглашение истекло. Открой новый QR-код.") }
        }
        func comparison(_ key: String) -> String {
            let input = Data("SPYDER/ROOT/PAIR-COMPARE/V1\n\(server_id)\n\(invitation)\n\(key)".utf8)
            return String(RootIdentity.hex(Data(SHA256.hash(data: input))).prefix(8)).uppercased()
        }
    }
    private struct PairClaim: Decodable { let public_key: String? }
    private func pairBody(_ ticket: PairInvitation, target: String? = nil) throws -> Data {
        var fields = ["invitation": ticket.invitation]
        fields["public_key"] = target
        return try JSONEncoder().encode(fields)
    }
    func createPairInvitation() async throws -> PairInvitation {
        guard connected, let api, let key, devices?.owner == publicKey else { throw RootFailure.message("Приглашение может создать только владелец.") }
        let sessionEpoch = epoch
        let invitation: PairInvitation = try await api.request(path: "/admin/pair/create", method: "POST", body: Data("{}".utf8), key: key, serverID: serverID)
        guard epoch == sessionEpoch, invitation.valid, invitation.server_id == serverID else { throw RootFailure.message("Приглашение недействительно.") }
        return invitation
    }
    func pairingClaim(_ ticket: PairInvitation) async throws -> String? {
        guard ticket.valid, connected, let api, let key, devices?.owner == publicKey, ticket.server_id == serverID else { throw RootFailure.message("Приглашение недействительно.") }
        let sessionEpoch = epoch
        let result: PairClaim = try await api.request(path: "/admin/pair/status", method: "POST", body: pairBody(ticket), key: key, serverID: serverID)
        guard epoch == sessionEpoch else { throw CancellationError() }
        return result.public_key
    }
    func approvePairing(_ ticket: PairInvitation, target: String) async throws {
        guard ticket.valid, connected, let api, devices?.owner == publicKey, ticket.server_id == serverID else { throw RootFailure.message("Приглашение недействительно.") }
        let sessionEpoch = epoch
        let owner = try RootIdentity.key(RootVault.read()) // fresh system user presence
        guard epoch == sessionEpoch, ticket.valid, RootIdentity.publicKey(owner) == publicKey else { throw RootFailure.message("Не удалось подтвердить полномочия владельца.") }
        let result: RootAck = try await api.request(path: "/admin/pair/approve", method: "POST", body: pairBody(ticket, target: target), key: owner, serverID: serverID)
        guard epoch == sessionEpoch, result.status == "device_enrolled" else { throw RootFailure.message("Авторизация не подтверждена.") }
        await loadDevices()
    }
    func claimPairing(_ ticket: PairInvitation) async throws -> String {
        guard ticket.valid, let trusted, ticket.server_id == trusted.serverID else { throw RootFailure.message("QR не относится к доверенному серверу.") }
        // The QR cannot set an origin. Use only the existing local/bundled setting.
        let candidate = try RootAPI(origin: endpoint)
        let sessionEpoch = epoch
        let health = try await candidate.health()
        try RootNetworkTrust.verifyServer(health.server_id, trusted: trusted)
        guard sessionEpoch == epoch, !Task.isCancelled else { throw CancellationError() }
        let device: Curve25519.Signing.PrivateKey
        if let key { device = key }
        else {
            if !RootVault.exists { try RootVault.save(RootIdentity.generate()); hasIdentity = true }
            device = try RootIdentity.key(RootVault.read())
        }
        guard sessionEpoch == epoch, ticket.valid, !Task.isCancelled else { throw CancellationError() }
        let result: RootAck = try await candidate.request(path: "/pair/claim", method: "POST", body: pairBody(ticket), key: device, serverID: ticket.server_id)
        guard sessionEpoch == epoch, result.status == "awaiting_approval" else { throw RootFailure.message("Сервер не принял запрос.") }
        return ticket.comparison(RootIdentity.publicKey(device))
    }
    func finishPairing() async throws {
        guard !busy, let trusted else { throw RootFailure.message("Нет доверенной конфигурации.") }
        busy = true; defer { busy = false }
        let sessionEpoch = epoch
        let device = try RootIdentity.key(RootVault.read())
        let candidate = try RootAPI(origin: endpoint)
        let health = try await candidate.health()
        try RootNetworkTrust.verifyServer(health.server_id, trusted: trusted)
        guard epoch == sessionEpoch, !Task.isCancelled else { throw CancellationError() }
        let snapshot = try await verifiedStatus(candidate, health: health, key: device, trusted: trusted, version: sessionEpoch)
        epoch += 1; key = device; publicKey = RootIdentity.publicKey(device); hasIdentity = true
        api = candidate; supportsManagedSessions = candidate.managedSessionID != nil; serverID = health.server_id; status = snapshot; dashboardHistory.reset(); nodeHistory.reset(); let received = Date(); lastRefresh = received; recordDashboard(snapshot, at: received)
        endpoint = candidate.origin.absoluteString; UserDefaults.standard.set(endpoint, forKey: "root.endpoint")
        connected = true; unlocked = true; rootAuthority = .verified; error = nil
    }
    func deviceEnrollmentProof(owner: String) throws -> String {
        guard unlocked, let key, let trusted, TrustedDevnet.isHex(owner, 64), owner != publicKey else {
            throw RootFailure.message("Нужен полный публичный ключ другого устройства-владельца.")
        }
        let stamp = Int(Date().timeIntervalSince1970)
        let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let message = RootDeviceProof.message(server: trusted.serverID, owner: owner, device: publicKey, stamp: stamp, nonce: nonce)
        let proof = RootDeviceProof(public_key: publicKey, timestamp: stamp, nonce: nonce,
            signature: RootIdentity.hex(try key.signature(for: message)))
        return String(decoding: try JSONEncoder().encode(proof), as: UTF8.self)
    }
    func loadDevices() async {
        guard connected, let api, let key else { return }
        let sessionEpoch = epoch
        do {
            let list: RootDeviceList = try await api.request(path: "/admin/devices", key: key, serverID: serverID)
            if epoch == sessionEpoch, list.owner == publicKey { devices = list }
        } catch { if epoch == sessionEpoch { devices = nil; self.error = error.localizedDescription } }
    }
    func updateDevice(proof: RootDeviceProof? = nil, revoke: String? = nil) async {
        guard !busy, connected, let api, devices?.owner == publicKey else { return }
        let sessionEpoch = epoch
        busy = true; defer { busy = false }
        do {
            let owner = try RootIdentity.key(RootVault.read())
            guard RootIdentity.publicKey(owner) == publicKey else { throw RootFailure.message("Исходный ключ владельца изменился.") }
            let path: String
            let body: Data
            if let proof {
                path = "/admin/devices/enroll"; body = try JSONEncoder().encode(proof)
            } else if let revoke {
                path = "/admin/devices/revoke"; body = try JSONEncoder().encode(["public_key": revoke])
            } else { return }
            let response: RootAck = try await api.request(path: path, method: "POST", body: body, key: owner, serverID: serverID)
            guard epoch == sessionEpoch else { return }
            guard response.status == (proof != nil ? "device_enrolled" : "device_revoked") else {
                throw RootFailure.message("Сервер не подтвердил изменение доступа.")
            }
            notice = proof != nil ? "Устройство авторизовано." : "Доступ устройства отозван."
            await loadDevices()
        } catch { if epoch == sessionEpoch { self.error = error.localizedDescription } }
    }

    // MARK: Treasury Authority (separate key; never sent to the server, never logged)
    #if os(macOS)
    var canCopyLegacyTreasury: Bool {
        unlocked && publicKey == TreasuryAuthority.legacyMacAdminKey && trusted != nil && !TreasuryVault.exists
    }
    func copyLegacyTreasury() {
        guard !busy, canCopyLegacyTreasury, let trusted else { return }
        busy = true; defer { busy = false }
        do {
            try TreasuryAuthority.copyLegacy(expectedAdmin: TreasuryAuthority.legacyMacAdminKey,
                expectedTreasury: trusted.treasury, readLegacy: RootVault.read,
                addTreasury: { try TreasuryVault.save($0, expected: $1) })
            treasuryAuthority = .connected
            notice = "Ключ совпал с адресом казны и скопирован. Исходная запись не изменена. Требуется проверка на сервере."
        } catch { self.error = error.localizedDescription }
    }
    #endif
    func importTreasury(_ phrase: String) async {
        guard !busy, let trusted else { return }
        busy = true; defer { busy = false }
        do {
            _ = try TreasuryVault.save(phrase, expected: trusted.treasury)
            treasuryAuthority = .connected
            notice = "Ключ казначейства сохранён на устройстве. Выполни проверку на сервере."
        } catch {
            if (try? RootIdentity.normalize(phrase)) != nil, (try? TreasuryAuthority.derive(phrase, expected: trusted.treasury)) == nil {
                treasuryAuthority = TreasuryVault.exists ? .connected : .mismatch("Фраза принадлежит другому адресу")
            }
            self.error = error.localizedDescription
        }
    }
    func verifyTreasury() async {
        guard !busy, connected, let api, let key, let trusted else { return }
        busy = true; let sessionEpoch = epoch; defer { busy = false }
        do {
            let signingKey: Curve25519.Signing.PrivateKey
            let stored = try TreasuryVault.read()
            do { signingKey = try TreasuryAuthority.signingKey(stored, expected: trusted.treasury) }
            catch { treasuryAuthority = .mismatch("Сохранённый ключ не совпадает с казначейством"); throw error }
            let stamp = Int(Date().timeIntervalSince1970)
            let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            let message = TreasuryAuthority.proofMessage(serverID: serverID, chainID: trusted.chainID, genesisHash: trusted.genesisHash,
                treasury: trusted.treasury, adminKey: publicKey, timestamp: stamp, nonce: nonce)
            let body = try JSONSerialization.data(withJSONObject: [
                "public_key": RootIdentity.hex(signingKey.publicKey.rawRepresentation),
                "signature": RootIdentity.hex(try signingKey.signature(for: message)),
                "timestamp": stamp, "nonce": nonce] as [String: Any], options: [.sortedKeys])
            let proof: RootTreasuryProof = try await api.request(path: "/admin/treasury/authority", method: "POST", body: body, key: key, serverID: serverID)
            guard epoch == sessionEpoch else { return }
            guard proof.status == "treasury_verified", proof.address == trusted.treasury else {
                throw RootFailure.message("Сервер не подтвердил ключ казначейства.")
            }
            treasuryAuthority = .verified; notice = "Treasury Authority подтверждена сервером."
        } catch { if epoch == sessionEpoch { if treasuryAuthority == .verified { treasuryAuthority = .connected }; self.error = error.localizedDescription } }
    }
    func removeTreasury() {
        TreasuryVault.remove(); treasuryAuthority = .notConnected
        notice = "Ключ казначейства удалён с этого устройства."
    }
    func command(_ path: String, payload: [String: Any] = [:]) async {
        guard !busy, connected, let api, let key else { return }
        guard !refreshing else { self.error = "Дождись завершения обновления и повтори действие."; return }
        if ["/admin/network/start", "/admin/network/stop", "/admin/network/restart", "/admin/network/autostart"].contains(path), status?.lifecycle_version != 1 {
            self.error = "Обнови локальную службу Root для безопасного управления сетью."; return
        }
        busy = true; let sessionEpoch = epoch; defer { busy = false }
        do {
            let body = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
            let response: RootAck = try await api.request(path: path, method: "POST", body: body, key: key, serverID: serverID)
            guard epoch == sessionEpoch else { return }
            switch response.status {
            case "starting": notice = "Запуск запрошен. Дождись согласования блоков."
            case "stopped": notice = "Процессы остановлены."
            case "stopping": notice = "Остановка запрошена. Дожидаемся завершения процессов."
            case "restarting": notice = "Перезапуск запрошен. Сначала завершаем текущие процессы."
            case "autostart_enabled": notice = "Автозапуск при входе в macOS включён."
            case "autostart_disabled": notice = "Автозапуск выключен."
            case "created": notice = "Devnet создана. Теперь запусти сеть."
            case "queued_not_finalized": notice = "Повторно доставлена та же транзакция. Финализация ещё не подтверждена."
            default: notice = "Ответ сервера: " + response.status
            }
            await refresh()
        } catch { if epoch == sessionEpoch { self.error = error.localizedDescription; await refresh() } }
    }
    func sendSPD(to recipient: String, amount: String, expectedGenesis: String) async {
        guard !busy, connected, let api, let key, let trusted else { return }
        guard treasuryAuthority.isVerified else { self.error = "Финансовые операции доступны только после подтверждения Treasury Authority."; return }
        guard !refreshing else { self.error = "Дождись завершения обновления и повтори действие."; return }
        busy = true; let sessionEpoch = epoch; defer { busy = false }
        do {
            let destination = recipient.trimmingCharacters(in: .whitespacesAndNewlines)
            let units = try SpiderProtocolV1.amountUnits(amount)
            guard units > 0, SpiderDevnetSigner.isValidAddress(destination), destination != treasuryAddress else {
                throw RootFailure.message("Проверь адрес получателя и сумму SPD.")
            }
            let latest: RootStatus = try await api.request(path: "/admin/status", key: key, serverID: serverID)
            guard epoch == sessionEpoch else { return }
            try RootNetworkTrust.verify(latest, serverID: serverID, trusted: trusted)
            guard latest.pending == nil, latest.desired_running, latest.lifecycle != "stopping", latest.consensus?.agreed == true, let chain = latest.chain,
                  latest.manifest?.genesis_hash == expectedGenesis, latest.manifest?.treasury == treasuryAddress,
                  latest.validators.filter(\.running).count == 4, latest.gateway_running else {
                throw RootFailure.message("Сеть недоступна, есть ожидающая транзакция или ключ не совпадает с казначейством.")
            }
            let treasury: RootTreasury = try await api.request(path: "/admin/treasury", key: key, serverID: serverID)
            guard epoch == sessionEpoch else { return }
            guard let account = treasury.account, account.address == treasuryAddress,
                  account.height >= (latest.consensus?.common_height ?? 0) else {
                throw RootFailure.message("Нет подтверждённого баланса нужного казначейства.")
            }
            let (required, overflow) = units.addingReportingOverflow(SpiderDevnetSigner.baseGas * SpiderDevnetSigner.defaultGasPrice)
            guard !overflow, account.balances["SPD", default: 0] >= required else { throw RootFailure.message("Недостаточно SPD с учётом комиссии.") }
            // Treasury key only; the admin phrase can never sign a transfer.
            let signingKey = try TreasuryAuthority.signingKey(TreasuryVault.read(), expected: trusted.treasury)
            guard sessionEpoch == epoch else { return }
            let payload = try SpiderDevnetSigner.makeSPDTransfer(from: treasuryAddress, to: destination,
                amountAtomic: units, nonce: account.nonce, certifiedHeight: max(chain.height, account.height))
            let signed = try SpiderDevnetSigner.sign(payload, privateKey: signingKey)
            let receipt: RootAck = try await api.request(path: "/admin/treasury/transfer", method: "POST",
                body: JSONEncoder().encode(signed), key: key, serverID: serverID)
            guard sessionEpoch == epoch else { return }
            guard receipt.status == "queued_not_finalized", receipt.id == signed.id() else {
                throw RootFailure.message("Шлюз не подтвердил ID той же подписанной транзакции.")
            }
            notice = "Перевод поставлен в очередь. Ожидаем подтверждения блокчейна."
            await refresh()
        } catch { if sessionEpoch == epoch { self.error = error.localizedDescription; await refresh() } }
    }
    func revealWalletAccess() async {
        guard connected, !busy, let api, let key else { return }; let sessionEpoch = epoch
        busy = true; defer { busy = false }
        do {
            // Separate local presence check before exposing the devnet gateway credential.
            _ = try RootVault.read()
            guard epoch == sessionEpoch else { return }
            let result: RootWalletAccess = try await api.request(path: "/admin/wallet-access", method: "POST", body: Data("{}".utf8), key: key, serverID: serverID)
            guard epoch == sessionEpoch else { return }; access = result
        } catch { if epoch == sessionEpoch { self.error = error.localizedDescription } }
    }
}
