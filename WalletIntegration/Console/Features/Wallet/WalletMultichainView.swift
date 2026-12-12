import SwiftUI
import LocalAuthentication
import UIKit

@MainActor
struct WalletMultichainView: View {
    let address: String
    let walletID: String
    @EnvironmentObject private var access: WalletAccess
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("spyder.wallet.privacyHidden") private var privacyHidden = false
    @AppStorage("spyder.wallet.multichain.tokens.v1") private var registry = Data()
    @State private var network = WalletEVMNetwork.bnb
    @State private var asset = WalletNetworkAsset.native(.bnb)
    @State private var recipient = ""
    @State private var amount = ""
    @State private var contract = ""
    @State private var custom: [WalletNetworkAsset] = []
    @State private var snapshots: [String: WalletTokenSnapshot] = [:]
    @State private var records: [WalletMultiRecord] = []
    @State private var quote: WalletMultiQuote?
    @State private var error: String?
    @State private var busy = false
    @State private var visible = false
    @State private var showReceive = false
    @State private var confirm = false
    @State private var scanning = false
    @State private var generation = UUID()
    @State private var auth: LAContext?
    private var sender: String { address.lowercased() }
    private var ready: Bool { visible && access.unlocked && access.financialServiceReady && access.activeWalletID == walletID && scenePhase == .active }
    private var candidates: [WalletNetworkAsset] {
        let known = WalletNetworkAsset.quoteAssets.filter { $0.network == network }
        return known + custom.filter { $0.network == network && !known.map(\.id).contains($0.id) }
    }
    private var pending: Bool { records.contains { !$0.state.terminal } }
    private var validRecipient: Bool { WalletAddressValidator.check(recipient,for:.ethereum) == .valid && recipient.lowercased() != sender }
    private func scope(_ token: UUID) -> Bool { ready && generation == token && !Task.isCancelled }
    private func clear() { generation = UUID(); auth?.invalidate(); auth = nil; busy = false; quote = nil; confirm = false; showReceive = false; scanning = false; snapshots = [:]; records = []; error = nil; recipient = ""; amount = ""; contract = "" }
    private func loadRegistry() {
        guard registry.count <= 64_000, let rows = try? JSONDecoder().decode([WalletNetworkAsset].self,from:registry), rows.count <= 64,
              rows.allSatisfy({ $0.multiValid && !$0.isNative }), Set(rows.map(\.id)).count == rows.count else { custom = []; return }
        custom = rows
    }
    private func reload() {
        guard ready, !busy else { return }
        let token = generation, selected = network, assets = candidates
        busy = true; error = nil; quote = nil
        Task {
            defer { if generation == token { busy = false } }
            do {
                if selected != .ethereum {
                    let journal = try WalletMultiJournal.local()
                    for record in try journal.read(selected,sender) where !record.state.terminal {
                        let state = try await WalletMultiRPC().status(record)
                        if state != record.state { try journal.update(record,state:state) }
                    }
                    guard scope(token) else { return }; records = try journal.read(selected,sender)
                }
            } catch { if scope(token) { self.error = error.localizedDescription } }
            // Native + known/custom contracts only; no indexer, no blind trust in an external token list.
            for item in assets {
                guard scope(token) else { return }
                let row = try? await WalletMultiRPC().snapshot(item,owner:sender)
                guard scope(token) else { return }; snapshots[item.id] = row
            }
        }
    }
    private func addToken() {
        guard ready, !busy, custom.count < 64, WalletAddressValidator.check(contract,for:.ethereum) == .valid else { return }
        let token = generation, selected = network, entered = contract
        busy = true; error = nil; quote = nil
        Task {
            defer { if generation == token { busy = false } }
            do {
                let item = try await WalletMultiRPC().readToken(selected,contract:entered)
                let snapshot = try await WalletMultiRPC().snapshot(item,owner:sender)
                guard scope(token), selected == network else { return }
                if !WalletNetworkAsset.quoteAssets.map(\.id).contains(item.id) {
                    var next = custom.filter { $0.id != item.id }; next.append(item)
                    registry = try JSONEncoder().encode(next); custom = next
                }
                snapshots[item.id] = snapshot; asset = item; contract = ""
            } catch { if scope(token) { self.error = error.localizedDescription } }
        }
    }
    private func prepare() {
        guard ready, !busy, network != .ethereum, !pending, validRecipient, !amount.isEmpty else { return }
        let token = generation, selected = asset, dest = recipient, entered = amount.replacingOccurrences(of:",",with:".")
        busy = true; quote = nil; error = nil
        Task {
            defer { if generation == token { busy = false } }
            do {
                guard try WalletMultiJournal.local().read(selected.network,sender).allSatisfy({$0.state.terminal}) else { throw WalletMultiError.pending }
                let result = try await WalletMultiRPC().prepare(asset:selected,sender:sender,recipient:dest,amount:entered)
                guard scope(token), selected == asset, dest == recipient, entered == amount.replacingOccurrences(of:",",with:".") else { return }
                quote = result
            } catch { if scope(token) { self.error = error.localizedDescription } }
        }
    }
    private func send() {
        guard ready, !busy, !pending, let approved = quote, approved.asset == asset, approved.sender == sender,
              approved.recipient == recipient.lowercased(), (try? WalletExactAmount.parse(amount.replacingOccurrences(of:",",with:"."),decimals:asset.decimals)) == approved.units else { return }
        let token = generation
        busy = true; quote = nil; error = nil
        Task {
            defer { if generation == token { busy = false; auth = nil } }
            do {
                let journal = try WalletMultiJournal.local(), rpc = WalletMultiRPC()
                guard try journal.read(approved.asset.network,sender).allSatisfy({$0.state.terminal}) else { throw WalletMultiError.pending }
                try await rpc.revalidate(approved)
                guard scope(token) else { return }
                let context = LAContext(); context.touchIDAuthenticationAllowableReuseDuration = 0; auth = context
                let id = walletID
                let signed = try await Task.detached(priority:.userInitiated) { try WalletMultiSigning.sign(approved,walletID:id,context:context) }.value
                // Allow transient Face ID inactivity, never a lock/background/account switch.
                for _ in 0..<20 { if scope(token) { break }; guard generation == token else { return }; try await Task.sleep(for:.milliseconds(50)) }
                guard scope(token) else { return }
                try await rpc.verify(approved.asset.network,approved.endpoint)
                guard scope(token) else { return }
                let row = try journal.reserve(approved,signed:signed)
                records = try journal.read(approved.asset.network,sender)
                do { try await rpc.publish(signed,record:row,endpoint:approved.endpoint); try journal.update(row,state:.submitted) }
                catch { if scope(token) { self.error = "Результат отправки неизвестен. Не повторяйте перевод; проверьте его в истории." } }
                guard scope(token) else { return }
                records = try journal.read(approved.asset.network,sender); recipient = ""; amount = ""; snapshots = [:]
            } catch { if scope(token) { self.error = error.localizedDescription } }
        }
    }
    var body: some View {
        List {
            if !ready { Text("Кошелёк заблокирован или финансовые операции недоступны.") }
            else {
                Section("Сеть") {
                    Picker("Сеть",selection:$network) { ForEach(WalletEVMNetwork.allCases) { item in Text(item.name).tag(item) } }.disabled(busy)
                    Text("Chain ID: \(network.id)").font(.caption).foregroundStyle(WalletTheme.secondary)
                    Button("Показать адрес получения") { showReceive = true }.frame(minHeight:44).disabled(busy)
                }
                Section("Активы") {
                    ForEach(candidates) { item in
                        VStack(alignment:.leading,spacing:4) {
                            HStack { Text(item.ticker).font(.headline); Spacer(); if privacyHidden { Text("••••") } else if let row = snapshots[item.id], row.matches(asset:item,owner:sender) { Text(row.amount).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5) } else { Text("—") } }
                            if !item.isNative { Text(item.contract).font(.caption.monospaced()).textSelection(.enabled); if !WalletNetworkAsset.tokens.contains(item) { Text("Пользовательский токен · подлинность не проверена").font(.caption).foregroundStyle(WalletTheme.secondary) } }
                        }.privacySensitive()
                    }
                    Button("Обновить активы и статусы",action:reload).frame(minHeight:44).disabled(busy)
                    Text("Проверяются известные контракты и добавленные вручную. Полный поиск всех токенов сети не выполняется.").font(.footnote).foregroundStyle(WalletTheme.secondary)
                }
                Section("Добавить токен") {
                    TextField("Адрес контракта",text:$contract).textInputAutocapitalization(.never).autocorrectionDisabled().disabled(busy)
                    Button("Проверить и добавить",action:addToken).frame(minHeight:44).disabled(busy || custom.count >= 64 || WalletAddressValidator.check(contract,for:.ethereum) != .valid)
                    Text("Символ и decimals сверяются через два RPC. Это не подтверждает подлинность или безопасность контракта.").font(.footnote).foregroundStyle(WalletTheme.secondary)
                }
                if network == .ethereum { Section("Отправка") { Text("ETH, USDT и USDC отправляются через основной Ethereum-модуль. Пользовательские Ethereum-токены пока доступны только для чтения: требуется общий журнал nonce.").font(.footnote) } }
                else {
                    Section("Отправка") {
                        Picker("Актив",selection:$asset) { ForEach(candidates) { item in Text(item.ticker + (item.isNative ? "" : " · " + String(item.contract.suffix(8)))).tag(item) } }.disabled(busy)
                        TextField("Адрес получателя",text:$recipient).textInputAutocapitalization(.never).autocorrectionDisabled().disabled(busy)
                        #if canImport(VisionKit) && os(iOS) && !targetEnvironment(macCatalyst)
                        if SpyderPayCameraScanner.supported { Button("Сканировать QR") { scanning = true }.frame(minHeight:44).disabled(busy) }
                        #endif
                        TextField("Сумма",text:$amount).keyboardType(.decimalPad).disabled(busy)
                        if pending { Text("Есть незавершённая операция. Обновите статусы; не повторяйте перевод.").foregroundStyle(WalletTheme.secondary) }
                        Button(action:prepare) { Text("Рассчитать комиссию").spyderPrimaryButton() }.buttonStyle(.plain).disabled(busy || pending || !validRecipient || amount.isEmpty)
                        if let q = quote {
                            TimelineView(.periodic(from:.now,by:1)) { time in
                                if (try? q.fresh(now:time.date)) != nil {
                                    VStack(alignment:.leading,spacing:8) {
                                        Text(q.asset.network.name + " · " + q.asset.ticker).font(.headline)
                                        Text(WalletExactAmount.display(q.units,decimals:q.asset.decimals)).font(.title2.monospacedDigit())
                                        Text(q.recipient).font(.footnote.monospaced()).textSelection(.enabled)
                                        if !q.asset.isNative { Text(q.asset.contract).font(.footnote.monospaced()).textSelection(.enabled) }
                                        Text("Резерв комиссии: " + WalletExactAmount.display((try? q.fee) ?? "",decimals:18) + " " + q.asset.network.ticker)
                                        if q.asset.network == .base || q.asset.network == .optimism { Text("Включены расчёт L1 data fee и operator fee с резервом. Фактическая комиссия может измениться.").font(.caption).foregroundStyle(WalletTheme.secondary) }
                                        Text("Перевод необратим. Сверьте сеть, адрес и сумму.").font(.footnote)
                                        Button("Подтвердить перевод") { confirm = true }.buttonStyle(.borderedProminent).disabled(busy)
                                    }.privacySensitive()
                                } else { Text("Расчёт истёк. Повторите проверку.") }
                            }
                        }
                    }
                    Section("Исходящие переводы") {
                        if records.isEmpty { Text("Нет локальных записей") }
                        ForEach(records) { row in
                            VStack(alignment:.leading,spacing:4) {
                                Text(row.asset.ticker + " · " + (privacyHidden ? "••••" : WalletExactAmount.display(row.units,decimals:row.asset.decimals)))
                                Text(row.state == .confirmed ? "Подтверждено" : row.state == .failed ? "Ошибка исполнения" : row.state == .submitted ? "Принято RPC · ожидание" : "Результат неизвестен").font(.caption)
                                Text(row.id).font(.caption.monospaced()).textSelection(.enabled)
                            }.privacySensitive()
                        }
                    }
                }
                if busy { ProgressView() }
                if let error { Text(error).font(.footnote).foregroundStyle(WalletTheme.secondary) }
            }
        }
        .scrollContentBackground(.hidden).background(WalletTheme.canvas).navigationTitle("Multichain").navigationBarTitleDisplayMode(.inline)
        .onAppear { visible = true; loadRegistry(); reload() }
        .onDisappear { visible = false; clear() }
        .onChange(of:network) { _, next in clear(); asset = .native(next); reload() }
        .onChange(of:asset) { _, _ in quote = nil }
        .onChange(of:recipient) { _, _ in quote = nil }
        .onChange(of:amount) { _, _ in quote = nil }
        .onChange(of:access.activeWalletID) { _, _ in clear() }
        .onChange(of:access.unlocked) { _, unlocked in if !unlocked { clear() } }
        .onChange(of:scenePhase) { _, phase in if phase == .background || (phase == .inactive && auth == nil) { clear() } }
        .alert("Необратимый перевод",isPresented:$confirm) { Button("Отмена",role:.cancel) {} ; Button("Подписать и отправить",role:.destructive,action:send) } message: { Text("Подтвердите отправку в выбранной сети. Отменить опубликованную транзакцию нельзя.") }
        .sheet(isPresented:$showReceive) {
            if ready {
                VStack(spacing:16) {
                    Text(network.name).font(.title2.bold()); Text("Только выбранная сеть · Chain ID \(network.id)")
                    SpyderQRView(address:"ethereum:" + address + "@" + String(network.id)).frame(maxWidth:240)
                    Text(address).font(.footnote.monospaced()).textSelection(.enabled)
                    Button("Скопировать адрес") { UIPasteboard.general.string = address }.frame(minHeight:44)
                    Text("QR содержит идентификатор сети EIP-681. Если отправитель его не поддерживает, скопируйте адрес и выберите сеть вручную.").font(.footnote)
                    Button("Готово") { showReceive = false }.frame(minHeight:44)
                }.padding(WalletTheme.pageInset).privacySensitive()
            }
        }
        #if canImport(VisionKit) && os(iOS) && !targetEnvironment(macCatalyst)
        .sheet(isPresented:$scanning) {
            SpyderPayCameraScanner(onToken:{ value in recipient = value; scanning = false },onFailure:{ error = "Камера недоступна"; scanning = false },accept:{ value in
                if WalletAddressValidator.check(value,for:.ethereum) == .valid { return value }
                let prefix = "ethereum:", suffix = "@" + String(network.id)
                guard value.hasPrefix(prefix), value.hasSuffix(suffix) else { return nil }
                let candidate = String(value.dropFirst(prefix.count).dropLast(suffix.count))
                return WalletAddressValidator.check(candidate,for:.ethereum) == .valid ? candidate : nil
            })
        }
        #endif
    }
}
