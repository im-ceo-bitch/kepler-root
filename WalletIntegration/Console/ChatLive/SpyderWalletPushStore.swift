import Foundation
import Combine
import Security
import UIKit
import UserNotifications

// Independent, device-scoped read-only subscriptions. The credential is NOT a wallet key.
private enum WalletPushCredential {
    static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.spyder.wallet.notifications.v1", kSecAttrAccount as String: "installation"]
    static func loadOrCreate() throws -> String {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecSuccess, let bytes = item as? Data, let value = String(data: bytes, encoding: .utf8) { return value }
        guard status == errSecItemNotFound else { throw URLError(.userAuthenticationRequired) }
        var bytes = [UInt8](repeating: 0, count: 32)
        let result = bytes.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!) }
        guard result == errSecSuccess else { throw URLError(.userAuthenticationRequired) }
        let secret = bytes.map { String(format: "%02x", $0) }.joined()
        let value = UUID().uuidString.lowercased() + "." + secret
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { throw URLError(.userAuthenticationRequired) }
        return value
    }
}
private final class WalletPushNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
struct SpyderPushWatch: Codable, Hashable, Identifiable {
    let network: String
    let address: String
    var genesis: String? = nil
    var id: String { network + ":" + address + ":" + (genesis ?? "") }
    var title: String {
        switch network { case "btc": return "Bitcoin"; case "eth": return "Ethereum"; case "erc20": return "USDT / USDC · Ethereum"; case "sol": return "Solana"; case "sepolia": return "Ethereum · Sepolia"; case "spd": return "SPD · Devnet"; default: return network }
    }
    var shortAddress: String { String(address.prefix(10)) + "…" + String(address.suffix(6)) }
}
struct SpyderWalletPushEvent: Decodable, Identifiable {
    let id: String
    let network: String
    let hash: String
    let direction: String
    let symbol: String
    let state: String
    let created_at: Double
    let delivery: String
    let amount: String?
    let address: String?
    var title: String { state == "failed" ? "Операция не выполнена" : direction == "incoming" ? "Получено" : "Отправлено" }
    var date: Date { Date(timeIntervalSince1970: created_at / 1000) }
    var explorer: URL? {
        switch network {
        case "btc": return URL(string: "https://mempool.space/tx/" + hash)
        case "eth", "erc20": return URL(string: "https://etherscan.io/tx/" + hash)
        case "sepolia": return URL(string: "https://sepolia.etherscan.io/tx/" + hash)
        case "sol": return URL(string: "https://solscan.io/tx/" + hash)
        default: return nil
        }
    }
}
struct SpyderPushWatchStatus: Decodable {
    let network: String
    let address: String
    let genesis: String?
    let status: String
    var watch: SpyderPushWatch { .init(network: network, address: address, genesis: genesis) }
}
struct SpyderWalletPushStatus: Decodable {
    let enabled: Bool
    let spd_ready: Bool
    let registered: Bool
    let watches: [SpyderPushWatchStatus]
    let last_apns_status: Int?
    let last_poll: Double?
}
@MainActor
final class SpyderWalletPushStore: ObservableObject {
    private static let key = "spyder.wallet.push.watches.v1"
    private static let revokeKey = "spyder.wallet.push.revoke.pending"
    @Published private(set) var watches: [SpyderPushWatch] = []
    @Published private(set) var status: SpyderWalletPushStatus?
    @Published private(set) var events: [SpyderWalletPushEvent] = []
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    @Published private(set) var revokePending = UserDefaults.standard.bool(forKey: revokeKey)
    private var token: String?
    private var syncAgain = false
    private var refreshAgain = false
    private var viewEpoch = 0
    private let session = URLSession(configuration: .ephemeral, delegate: WalletPushNoRedirect(), delegateQueue: nil)
    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key) {
            watches = (try? JSONDecoder().decode([SpyderPushWatch].self, from: data)) ?? []
        }
    }
    var needsToken: Bool { !watches.isEmpty }
    private struct Ack: Decodable { let ok: Bool }
    private struct TestResult: Decodable { let ok: Bool; let status: Int }
    private struct Inbox: Decodable { let events: [SpyderWalletPushEvent] }
    private struct Subscription: Encodable { let token: String; let tone: String; let watches: [SpyderPushWatch] }
    private struct HTTPFailure: LocalizedError { let status: Int; var errorDescription: String? { "Сервис уведомлений: HTTP \(status)" } }
    private func call<T: Decodable>(_ path: String, method: String = "GET", data: Data? = nil) async throws -> T {
        guard let url = URL(string: SpyderChatEndpoint.production + "/wallet-push/v1/" + path) else { throw URLError(.badURL) }
        var req = URLRequest(url: url); req.httpMethod = method; req.timeoutInterval = 25; req.httpBody = data
        req.setValue("Bearer " + (try WalletPushCredential.loadOrCreate()), forHTTPHeaderField: "Authorization")
        if data != nil { req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (body, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode), body.count < 500_000 else { throw HTTPFailure(status: http.statusCode) }
        return try JSONDecoder().decode(T.self, from: body)
    }
    private func save(_ next: [SpyderPushWatch]) {
        if watches != next { clearEvents() }
        watches = next
        UserDefaults.standard.set(try? JSONEncoder().encode(next), forKey: Self.key)
    }
    func add(_ next: [SpyderPushWatch]) async {
        guard !busy else { return }
        var merged = watches
        for w in next where !merged.contains(w) { merged.append(w) }
        guard !next.isEmpty, merged.count <= 12 else { message = "Открой адреса кошелька; максимум 12 подписок на устройство."; return }
        busy = true
        do {
            let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            guard allowed else { busy = false; message = "Разреши уведомления в настройках iPhone."; return }
            save(merged); revokePending = false; UserDefaults.standard.set(false, forKey: Self.revokeKey)
            UIApplication.shared.registerForRemoteNotifications()
            busy = false
            await sync()
        } catch { busy = false; message = error.localizedDescription }
    }
    func remove(_ watch: SpyderPushWatch) async {
        guard !busy else { return }
        save(watches.filter { $0 != watch })
        if watches.isEmpty { await disable() } else { await sync() }
    }
    func disable() async {
        guard !busy else { return }
        save([]); events = []; revokePending = true; UserDefaults.standard.set(true, forKey: Self.revokeKey)
        await sync()
    }
    func receiveToken(_ data: Data) async {
        token = data.map { String(format: "%02x", $0) }.joined()
        guard needsToken || revokePending else { return }
        await sync()
    }
    func reportFailure(_ failure: String) { if needsToken { message = failure } }
    func sync() async {
        if busy { syncAgain = true; return }
        busy = true
        defer {
            busy = false
            if syncAgain { syncAgain = false; Task { await self.sync() } }
            else if refreshAgain { refreshAgain = false; Task { await self.refresh() } }
        }
        do {
            if revokePending {
                let ack: Ack = try await call("subscription", method: "DELETE")
                guard ack.ok else { throw URLError(.badServerResponse) }
                revokePending = false; UserDefaults.standard.set(false, forKey: Self.revokeKey)
                status = nil; message = "Подписка удалена на сервере."; return
            }
            guard !watches.isEmpty else { return }
            guard let token else { message = "Ожидание APNs-токена устройства."; return }
            let tone = UserDefaults.standard.string(forKey: "spyder.chat.sound.preference") ?? "pulse"
            let payload = try JSONEncoder().encode(Subscription(token: token, tone: tone, watches: watches))
            let ack: Ack = try await call("subscription", method: "PUT", data: payload)
            guard ack.ok else { throw URLError(.badServerResponse) }
            status = try await call("status")
            message = "Подписка зарегистрирована. Ожидается проверка сети."
        } catch { status = nil; message = revokePending ? "Удаление ещё не подтверждено сервером. Повторим при подключении." : "Изменение подписок не подтверждено сервером: " + error.localizedDescription }
    }
    func test() async {
        guard !busy else { return }
        busy = true; defer {
            busy = false
            if syncAgain { syncAgain = false; Task { await self.sync() } }
            else if refreshAgain { refreshAgain = false; Task { await self.refresh() } }
        }
        do {
            let result: TestResult = try await call("test", method: "POST")
            message = result.ok ? "Тест принят APNs. Проверь баннер iOS." : "APNs: HTTP \(result.status)"
        } catch { message = error.localizedDescription }
    }
    func clearEvents() { viewEpoch += 1; events = []; refreshAgain = false }
    func refresh() async {
        if busy { refreshAgain = true; return }
        let epoch = viewEpoch
        busy = true; defer {
            busy = false
            if syncAgain { syncAgain = false; Task { await self.sync() } }
            else if refreshAgain { refreshAgain = false; Task { await self.refresh() } }
        }
        do {
            status = try await call("status")
            if status?.registered == true {
                let inbox: Inbox = try await call("events"); if epoch == viewEpoch { events = inbox.events }
            } else { events = [] }
        } catch { message = error.localizedDescription }
    }
}
