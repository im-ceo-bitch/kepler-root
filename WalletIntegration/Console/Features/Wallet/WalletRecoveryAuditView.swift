import SwiftUI
import LocalAuthentication

/// Diagnostics only: no signing of financial transactions, no publication, no journal reset.
@MainActor
struct WalletRecoveryAuditView: View {
    @EnvironmentObject private var access: WalletAccess
    @EnvironmentObject private var transfers: WalletUSDTTransferStore
    @Environment(\.scenePhase) private var phase
    @State private var generation = UUID()
    @State private var auth: LAContext?
    @State private var snapshot: WalletRecoveryProbe?
    @State private var walletID: String?
    @State private var busy = false
    @State private var error: String?
    @State private var rows: [String: [String]] = [:]
    @State private var issues: [String: String] = [:]
    private var ready: Bool { access.unlocked && access.financialServiceReady && phase == .active }
    private var networks: [String] { ["Ethereum", "Bitcoin", "Solana", "TRON"] + WalletEVMNetwork.allCases.filter { $0 != .ethereum }.map(\.name) }
    private func valid(_ id: String, _ token: UUID) -> Bool { ready && access.activeWalletID == id && generation == token && !Task.isCancelled }
    private func clear() {
        generation = UUID(); auth?.invalidate(); auth = nil; snapshot = nil; walletID = nil; rows = [:]; issues = [:]; busy = false; error = nil
    }
    private func authenticate() {
        guard ready, !busy else { return }
        let id = access.activeWalletID, token = generation, context = LAContext()
        context.touchIDAuthenticationAllowableReuseDuration = 0
        auth = context; busy = true; error = nil
        Task {
            defer { if generation == token { busy = false; auth = nil } }
            do {
                let result = try await Task.detached(priority: .userInitiated) { try WalletRecoveryProbe.authenticated(walletID: id, context: context) }.value
                // System authentication may leave the scene inactive briefly.
                for _ in 0..<20 {
                    if valid(id, token) { break }
                    guard generation == token, access.activeWalletID == id, !Task.isCancelled else { return }
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard valid(id, token) else { return }
                snapshot = result; walletID = id
            } catch { if generation == token { self.error = "Проверка адресов не выполнена. " + error.localizedDescription } }
        }
    }
    private func check(_ name: String) {
        guard ready, !busy, let probe = snapshot, let id = walletID, access.activeWalletID == id else { return }
        let token = generation
        busy = true; issues[name] = nil; rows[name] = nil
        Task {
            defer { if generation == token { busy = false } }
            do {
                var pending: [String] = []
                if name == "Ethereum" {
                    // Addresses, not imported account identifiers, scope the same nonce journal.
                    await transfers.refresh(walletID: id, verifiedSender: probe.ethereum)
                    guard valid(id, token) else { return }
                    pending = try await transfers.recoveryRecords(verifiedSender: probe.ethereum).filter { !$0.final }.map(\.txHash)
                } else if name == "TRON" {
                    let journal = try WalletTronJournal.local()
                    for record in try journal.read(probe.tron) where !record.state.terminal {
                        let state = try await WalletTronRPC().status(record)
                        guard valid(id, token) else { return }
                        if state != record.state { try journal.update(record, state: state) }
                    }
                    pending = try journal.read(probe.tron).filter { !$0.state.terminal }.map(\.id)
                } else if name == "Bitcoin" || name == "Solana" {
                    let kind: WalletNativeKind = name == "Bitcoin" ? .btc : .sol
                    let sender = kind == .btc ? probe.bitcoin : probe.solana
                    let journal = try WalletNativeJournal.local()
                    for record in try journal.read(sender, kind: kind) where !record.state.terminal {
                        let state = try await WalletNativeRPC().status(record)
                        guard valid(id, token) else { return }
                        if state != record.state { try journal.update(record, state: state) }
                    }
                    pending = try journal.read(sender, kind: kind).filter { !$0.state.terminal }.map(\.id)
                } else if let network = WalletEVMNetwork.allCases.first(where: { $0 != .ethereum && $0.name == name }) {
                    let journal = try WalletMultiJournal.local()
                    for record in try journal.read(network, probe.ethereum) where !record.state.terminal {
                        let state = try await WalletMultiRPC().status(record)
                        guard valid(id, token) else { return }
                        if state != record.state { try journal.update(record, state: state) }
                    }
                    pending = try journal.read(network, probe.ethereum).filter { !$0.state.terminal }.map(\.id)
                } else { return }
                guard valid(id, token) else { return }
                rows[name] = pending
            } catch { if valid(id, token) { issues[name] = "Статус не подтверждён. Не повторяйте перевод. " + error.localizedDescription } }
        }
    }
    private func addressRow(_ name: String, _ address: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.caption)
            Text(address).font(.caption.monospaced()).textSelection(.enabled).privacySensitive()
        }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Проверка восстановления").font(.title2.bold())
                Text("Адреса вычисляются локально из защищённой фразы. Это не проверка восстановления на другом устройстве и не гарантия сохранности средств.").font(.footnote)
                if let snapshot, ready, walletID == access.activeWalletID {
                    WalletCard {
                        VStack(alignment: .leading, spacing: 12) {
                            addressRow("Ethereum / EVM", snapshot.ethereum)
                            addressRow("Bitcoin", snapshot.bitcoin)
                            addressRow("Solana", snapshot.solana)
                            addressRow("TRON", snapshot.tron)
                        }
                    }
                    Text("Незавершённые переводы").font(.headline)
                    Text("Проверяются только локальные журналы. Пустой журнал не означает отсутствие транзакций в сети или на другом устройстве. Не повторяйте неопределённые переводы.").font(.footnote)
                    ForEach(networks, id: \.self) { name in
                        WalletCard {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(name).font(.headline)
                                if let issue = issues[name] { Text(issue).font(.footnote) }
                                if let pending = rows[name] {
                                    Text(pending.isEmpty ? "В локальном журнале нет незавершённых записей" : "Ожидают проверки: \(pending.count)").font(.footnote)
                                    ForEach(pending, id: \.self) { hash in Text(hash).font(.caption.monospaced()).textSelection(.enabled).privacySensitive() }
                                }
                                Button { check(name) } label: { Text("Проверить журнал и статусы").frame(minHeight: 44) }.disabled(busy)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                } else {
                    Button { authenticate() } label: { Text("Проверить адреса через Face ID / код").spyderPrimaryButton() }.buttonStyle(.plain).disabled(busy || !ready)
                }
                if busy { ProgressView() }
                if let error { Text(error).font(.footnote) }
            }.padding(WalletTheme.pageInset).foregroundStyle(WalletTheme.ink)
        }
        .background(WalletTheme.canvas.ignoresSafeArea())
        .navigationTitle("Диагностика")
        .onDisappear { clear() }
        .onChange(of: access.activeWalletID) { _, _ in clear() }
        .onChange(of: access.unlocked) { _, value in if !value { clear() } }
        .onChange(of: access.financialServiceReady) { _, value in if !value { clear() } }
        .onChange(of: phase) { _, value in if value == .background { clear() } }
    }
}
