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
    private var key: Curve25519.Signing.PrivateKey?
    private var api: RootAPI?
    private var serverID = ""
    private var refreshInProgress = false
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
            if !endpoint.isEmpty { await connect() }
        } catch { self.error = error.localizedDescription }
    }
    func lock() {
        epoch += 1; key = nil; api = nil; unlocked = false; connected = false
        access = nil; account = nil; status = nil; audit = []; serverID = ""
    }
    func connect() async {
        epoch += 1
        api = nil; connected = false; access = nil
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
        guard !refreshInProgress, let api, let key else { return }
        refreshInProgress = true; let sessionEpoch = epoch
        defer { refreshInProgress = false }
        do {
            let snapshot: RootStatus = try await api.request(path: "/admin/status", key: key, serverID: serverID)
            try RootNetworkTrust.verify(snapshot, serverID: serverID, treasuryAddress: treasuryAddress)
            let history: RootAudit = try await api.request(path: "/admin/audit", key: key, serverID: serverID)
            var balance: RootAccount?
            if snapshot.configured {
                let treasury: RootTreasury = try await api.request(path: "/admin/treasury", key: key, serverID: serverID)
                if let account = treasury.account {
                    guard account.address == treasuryAddress,
                          account.height >= (snapshot.consensus?.common_height ?? 0) else {
                        throw RootFailure.message("Казначейский счёт не соответствует выбранной сети.")
                    }
                }
                balance = treasury.account
            }
            guard epoch == sessionEpoch else { return }
            status = snapshot; audit = history.entries; account = balance; connected = true; lastRefresh = Date()
        } catch { if epoch == sessionEpoch { connected = false; notice = "Нет свежих данных: " + error.localizedDescription } }
    }
    func command(_ path: String, payload: [String: String] = [:]) async {
        guard !busy, let api, let key else { return }
        busy = true; let sessionEpoch = epoch; defer { busy = false }
        do {
            let body = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
            let response: RootAck = try await api.request(path: path, method: "POST", body: body, key: key, serverID: serverID)
            guard epoch == sessionEpoch else { return }
            notice = response.status == "starting" ? "Запуск запрошен. Подтверждение сети появится после подключения узлов." : "Операция выполнена: " + response.status
            await refresh()
        } catch { if epoch == sessionEpoch { self.error = error.localizedDescription } }
    }
    func sendSPD(to recipient: String, amount: String) async {
        guard !busy, let api, let key else { return }
        busy = true; let sessionEpoch = epoch; defer { busy = false }
        do {
            let destination = recipient.trimmingCharacters(in: .whitespacesAndNewlines)
            let units = try SpiderProtocolV1.amountUnits(amount)
            guard units > 0, SpiderDevnetSigner.isValidAddress(destination), destination != treasuryAddress else {
                throw RootFailure.message("Проверь адрес получателя и сумму SPD.")
            }
            let latest: RootStatus = try await api.request(path: "/admin/status", key: key, serverID: serverID)
            try RootNetworkTrust.verify(latest, serverID: serverID, treasuryAddress: treasuryAddress)
            guard latest.pending == nil, latest.consensus?.agreed == true, let chain = latest.chain, latest.manifest?.treasury == treasuryAddress else {
                throw RootFailure.message("Сеть недоступна, есть ожидающая транзакция или ключ не совпадает с казначейством.")
            }
            let treasury: RootTreasury = try await api.request(path: "/admin/treasury", key: key, serverID: serverID)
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
        } catch { if sessionEpoch == epoch { self.error = error.localizedDescription }; await refresh() }
    }
    func revealWalletAccess() async {
        guard let api, let key else { return }; let sessionEpoch = epoch
        do {
            // Separate local presence check before exposing the devnet gateway credential.
            _ = try RootVault.read()
            let result: RootWalletAccess = try await api.request(path: "/admin/wallet-access", method: "POST", body: Data("{}".utf8), key: key, serverID: serverID)
            guard epoch == sessionEpoch else { return }; access = result
        } catch { self.error = error.localizedDescription }
    }
}
