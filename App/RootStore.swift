import SwiftUI
import CryptoKit

@MainActor final class RootStore: ObservableObject {
    @Published var hasIdentity = RootVault.exists
    @Published var unlocked = false
    @Published var busy = false
    @Published var connected = false
    @Published var error: String?
    @Published var notice: String?
    @Published var endpoint = ""
    @Published var publicKey = ""
    @Published var treasuryAddress = ""
    @Published var status: RootStatus?
    @Published var audit: [RootAudit.Entry] = []
    @Published var account: RootAccount?
    @Published var access: RootWalletAccess?
    @Published var lastRefresh: Date?
    @Published var balanceNotice: String?
    @Published private(set) var refreshing = false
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
        #endif
    }
    func enter(_ phrase: String? = nil) async {
        guard !busy else { return }; busy = true; defer { busy = false }
        let sessionEpoch = epoch
        do {
            let value: String
            if let phrase { value = try RootIdentity.normalize(phrase); try RootVault.save(value) }
            else { value = try RootVault.read() }
            let resolvedKey = try RootIdentity.key(value)
            let treasury = try SpiderProtocolV1.account(mnemonic: value).address
            guard epoch == sessionEpoch else { return }
            key = resolvedKey; publicKey = RootIdentity.publicKey(resolvedKey); treasuryAddress = treasury
            hasIdentity = true; unlocked = true
            if !endpoint.isEmpty { await connect(); await refresh() }
        } catch { self.error = error.localizedDescription }
    }
    func lock() {
        epoch += 1; key = nil; api = nil; unlocked = false; connected = false
        access = nil; account = nil; status = nil; audit = []; serverID = ""
        lastRefresh = nil; notice = nil; balanceNotice = nil; error = nil; refreshing = false; refreshEpoch = nil
    }
    func connect() async {
        epoch += 1
        api = nil; connected = false; access = nil
        status = nil; account = nil; audit = []; lastRefresh = nil; notice = nil; balanceNotice = nil
        serverID = ""; refreshing = false; refreshEpoch = nil
        let sessionEpoch = epoch
        do {
            guard let key else { return }
            let candidate = try RootAPI(origin: endpoint)
            let health = try await candidate.health()
            let snapshot: RootStatus = try await candidate.request(path: "/admin/status", key: key, serverID: health.server_id)
            guard epoch == sessionEpoch else { return }
            try RootNetworkTrust.verify(snapshot, serverID: health.server_id, treasuryAddress: treasuryAddress)
            api = candidate; serverID = health.server_id; status = snapshot; connected = true
            endpoint = candidate.origin.absoluteString
            UserDefaults.standard.set(endpoint, forKey: "root.endpoint"); lastRefresh = Date()
        } catch { if epoch == sessionEpoch { connected = false; self.error = error.localizedDescription } }
    }
    func refresh() async {
        guard refreshEpoch == nil, let api, let key else { return }
        let sessionEpoch = epoch
        refreshEpoch = sessionEpoch; refreshing = true
        defer { if refreshEpoch == sessionEpoch { refreshEpoch = nil; refreshing = false } }
        do {
            let snapshot: RootStatus = try await api.request(path: "/admin/status", key: key, serverID: serverID)
            guard epoch == sessionEpoch else { return }
            try RootNetworkTrust.verify(snapshot, serverID: serverID, treasuryAddress: treasuryAddress)
            // Publish the network result even if the independent treasury/audit routes fail.
            if status?.manifest?.genesis_hash != snapshot.manifest?.genesis_hash || snapshot.consensus?.agreed != true { account = nil }
            status = snapshot; connected = true; lastRefresh = Date()
            balanceNotice = snapshot.configured ? "Получаем баланс…" : nil
            if snapshot.configured && snapshot.consensus?.agreed == true && snapshot.chain != nil {
                do {
                    let treasury: RootTreasury = try await api.request(path: "/admin/treasury", key: key, serverID: serverID)
                    guard epoch == sessionEpoch else { return }
                    if let value = treasury.account, value.address == treasuryAddress,
                       value.height >= (snapshot.consensus?.common_height ?? 0) {
                        account = value; balanceNotice = nil
                    } else { account = nil; balanceNotice = "Баланс не подтверждён текущим RPC." }
                } catch { if epoch == sessionEpoch { account = nil; balanceNotice = "Не удалось получить баланс. Повтори обновление." } }
            } else { account = nil; if snapshot.configured { balanceNotice = "Баланс доступен после согласования сети." } }
            guard epoch == sessionEpoch else { return }
            if let history: RootAudit = try? await api.request(path: "/admin/audit", key: key, serverID: serverID) {
                guard epoch == sessionEpoch else { return }
                audit = history.entries
            } else if epoch == sessionEpoch { audit = [] }
        } catch { if epoch == sessionEpoch { connected = false; account = nil; balanceNotice = "Нет свежих данных"; notice = "Нет свежих данных: " + error.localizedDescription } }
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
        guard !busy, connected, let api, let key else { return }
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
            try RootNetworkTrust.verify(latest, serverID: serverID, treasuryAddress: treasuryAddress)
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
            let signingKey = try SpiderProtocolV1.devnetSigningKey(mnemonic: RootVault.read())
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
