import SwiftUI
import UIKit

/// Separate network-scoped flow: never treats TRC-20 and ERC-20 as interchangeable.
@MainActor
struct WalletTronView: View {
    enum Mode: String, Identifiable { case portfolio, send, receive; var id: String { rawValue } }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var access: WalletAccess
    @AppStorage("spyder.wallet.privacyHidden") private var privacyHidden = false
    @State private var mode: Mode
    @State private var asset: WalletTronAsset = .trx
    @State private var sender: String?
    @State private var walletID: String?
    @State private var balance: WalletTronBalance?
    @State private var records: [WalletTronRecord] = []
    @State private var recipient = ""
    @State private var amount = ""
    @State private var quote: WalletTronQuote?
    @State private var busy = false
    @State private var visible = false
    @State private var generation = UUID()
    @State private var acknowledged = false
    @State private var confirm = false
    @State private var showQR = false
    @State private var error: String?
    init(mode: Mode) { _mode = State(initialValue: mode) }

    private var ready: Bool { visible && access.unlocked && access.financialServiceReady && scenePhase == .active }
    private var scoped: Bool { ready && walletID == access.activeWalletID && sender != nil }
    private var pending: Bool { records.contains { !$0.state.terminal } }
    private var normalized: String { recipient.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var units: UInt64? { try? WalletTronBytes.amount(amount) }
    private func validScope(_ id: String, _ address: String? = nil, token: UUID) -> Bool {
        generation == token && !Task.isCancelled && ready && access.activeWalletID == id && (address == nil || (walletID == id && sender == address))
    }
    private func clear() {
        generation = UUID(); busy = false; error = nil
        sender = nil; walletID = nil; balance = nil; records = []; quote = nil; acknowledged = false
        recipient = ""; amount = ""; confirm = false; showQR = false
    }
    private func openWallet() {
        guard ready, !busy else { return }
        let id = access.activeWalletID, token = generation
        busy = true; error = nil
        Task {
            defer { if generation == token { busy = false } }
            do {
                let address = try await Task.detached(priority: .userInitiated) { try WalletTronSigning.address(walletID: id) }.value
                guard validScope(id, token: token) else { return }
                // A corrupted journal cannot be silently discarded or bypassed.
                let list = try WalletTronJournal.local().read(address)
                sender = address; walletID = id; records = list
                await refreshData(id: id, address: address, token: token)
            } catch { if validScope(id, token: token) { self.error = error.localizedDescription } }
        }
    }
    private func refreshData(id: String, address: String, token: UUID) async {
        guard validScope(id, address, token: token) else { return }
        do {
            let journal = try WalletTronJournal.local()
            records = try journal.read(address)
            for record in records where !record.state.terminal {
                let status = try await WalletTronRPC().status(record)
                if status != record.state { try journal.update(record, state: status) }
            }
            guard validScope(id, address, token: token) else { return }
            records = try journal.read(address)
            let snapshot = try await WalletTronRPC().balance(address)
            guard validScope(id, address, token: token) else { return }
            balance = snapshot
        } catch {
            guard validScope(id, address, token: token) else { return }
            balance = nil; self.error = error.localizedDescription
        }
    }
    private func refresh() {
        guard scoped, !busy, let address = sender, let id = walletID else { return }
        let token = generation
        busy = true; error = nil; quote = nil
        Task { defer { if generation == token { busy = false } }; await refreshData(id: id, address: address, token: token) }
    }
    private func prepare() {
        guard scoped, !busy, !pending, let address = sender, let id = walletID, let units,
              WalletTronAddress.validRecipient(normalized), address != normalized else { return }
        let destination = normalized, selected = asset
        let token = generation
        busy = true; error = nil; quote = nil
        Task {
            defer { if generation == token { busy = false } }
            do {
                guard try WalletTronJournal.local().read(address).allSatisfy({ $0.state.terminal }) else { throw WalletTronError.pending }
                let result = try await WalletTronRPC().quote(asset: selected, sender: address, recipient: destination, amount: units)
                guard validScope(id, address, token: token), mode == .send, normalized == destination, asset == selected, self.units == units else { return }
                try result.ensureFresh(); quote = result
            } catch { if validScope(id, address, token: token) { self.error = error.localizedDescription } }
        }
    }
    private func send() {
        guard scoped, !busy, !pending, let approved = quote, let id = walletID,
              approved.sender == sender, approved.recipient == normalized, approved.asset == asset, approved.amount == units else { return }
        let token = generation
        busy = true; error = nil; quote = nil
        Task {
            defer { if generation == token { busy = false } }
            do {
                try approved.ensureFresh()
                let journal = try WalletTronJournal.local()
                guard try journal.read(approved.sender).allSatisfy({ $0.state.terminal }) else { throw WalletTronError.pending }
                let signed = try await Task.detached(priority: .userInitiated) { try WalletTronSigning.sign(approved, walletID: id) }.value
                guard validScope(id, approved.sender, token: token), mode == .send, !Task.isCancelled else { return }
                try approved.ensureFresh()
                // No await between checking the scope and durable reservation. Never retry with a new txID.
                let record = try journal.reserve(approved)
                records = try journal.read(approved.sender)
                do {
                    let accepted = try await WalletTronRPC().publish(signed: signed, txID: record.id)
                    if accepted { try journal.update(record, state: .submitted) }
                    else { throw WalletTronError.pending }
                } catch {
                    if validScope(id, approved.sender, token: token) { self.error = "Результат отправки неизвестен. Не повторяйте перевод; проверьте txID в истории." }
                }
                guard validScope(id, approved.sender, token: token) else { return }
                recipient = ""; amount = ""; mode = .portfolio
                await refreshData(id: id, address: approved.sender, token: token)
            } catch { if validScope(id, approved.sender, token: token) { self.error = error.localizedDescription } }
        }
    }
    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(LocalizedStringKey(title)).spyderPrimaryButton() }.buttonStyle(.plain)
    }
    private func line(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(LocalizedStringKey(title)).foregroundStyle(WalletTheme.secondary)
            Spacer(minLength: 12)
            Text(value).multilineTextAlignment(.trailing).monospacedDigit()
        }.font(.subheadline)
    }
    private var balanceCard: some View {
        WalletCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Балансы · TRON Mainnet").font(.headline)
                line("TRX", privacyHidden ? "••••" : balance.map { WalletTronBytes.display($0.trx) } ?? "—")
                line("USDT · TRC-20", privacyHidden ? "••••" : balance.map { WalletTronBytes.display($0.usdt) } ?? "—")
                line("Energy", balance.map { String($0.energy) } ?? "—")
                line("Bandwidth", balance.map { String($0.bandwidth) } ?? "—")
                if let balance, !balance.activated {
                    Text("Адрес ещё не активирован. Для отправки потребуется активировать его и иметь TRX для комиссии.")
                        .font(.footnote).foregroundStyle(WalletTheme.secondary)
                }
            }
        }
    }
    private var receiveCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Актив", selection: $asset) { ForEach(WalletTronAsset.allCases) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
            Text("Только TRON Mainnet. Не отправляйте ERC-20, BEP-20 или активы других сетей. Для вывода USDT может потребоваться TRX.")
                .font(.subheadline).foregroundStyle(WalletTheme.secondary)
            Toggle("Я проверил сеть отправителя", isOn: $acknowledged)
            if acknowledged, scoped, let sender {
                SpyderQRView(address: sender).frame(maxWidth: 240).frame(maxWidth: .infinity)
                Text(sender).font(.body.monospaced()).textSelection(.enabled)
                primary("Скопировать адрес") { UIPasteboard.general.string = sender }
            }
        }
    }
    private var sendCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            if pending { Label("Есть неподтверждённый перевод. Проверьте историю, прежде чем отправлять новый. Даже после истечения срока автоматической разблокировки нет.", systemImage: "clock").font(.subheadline) }
            if let quote {
                WalletCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Проверка перевода").font(.headline)
                        Text(quote.asset.label + " · Mainnet").font(.subheadline)
                        line("Сумма", WalletTronBytes.display(quote.amount) + " " + quote.asset.rawValue)
                        Text("Получатель").font(.caption).foregroundStyle(WalletTheme.secondary)
                        Text(quote.recipient).font(.body.monospaced()).textSelection(.enabled)
                        line("Energy · нужно / доступно", "\(quote.energy) / \(quote.energyAvailable)")
                        line("Bandwidth · нужно / доступно", "\(quote.bandwidth) / \(quote.bandwidthAvailable)")
                        line("Оценка комиссии", WalletTronBytes.display(quote.estimatedFee) + " TRX")
                        line("Резерв комиссии", WalletTronBytes.display(quote.reserve) + " TRX")
                        if quote.feeLimit > 0 { line("Лимит Energy", WalletTronBytes.display(quote.feeLimit) + " TRX") }
                        if quote.activationFee > 0 { line("Активация адреса", WalletTronBytes.display(quote.activationFee) + " TRX") }
                        Text("Резерв — консервативная оценка, не гарантированный максимум общей комиссии. Расчёт действителен 45 секунд. Перевод необратим.").font(.footnote).foregroundStyle(WalletTheme.secondary)
                    }
                }
                primary("Подтвердить и отправить") { confirm = true }.disabled(busy || pending || !scoped)
                Button("Изменить реквизиты") { self.quote = nil }.frame(minHeight: 44).disabled(busy)
            } else {
                Picker("Актив", selection: $asset) { ForEach(WalletTronAsset.allCases) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
                TextField("Адрес TRON (T…)", text: $recipient).textInputAutocapitalization(.never).autocorrectionDisabled().font(.body.monospaced()).padding(12).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                #if canImport(VisionKit) && os(iOS) && !targetEnvironment(macCatalyst)
                if SpyderPayCameraScanner.supported { Button { showQR = true } label: { Label("Сканировать QR", systemImage: "qrcode.viewfinder").frame(minHeight: 44) } }
                #endif
                TextField("Сумма", text: $amount).keyboardType(.decimalPad).padding(12).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                primary("Проверить реквизиты", action: prepare).disabled(busy || pending || !scoped || units == nil || !WalletTronAddress.validRecipient(normalized) || sender == normalized)
            }
        }
    }
    private var history: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Исходящие переводы TRON").font(.headline)
            if records.isEmpty { Text("Локальная история пока пуста.").font(.subheadline).foregroundStyle(WalletTheme.secondary) }
            ForEach(records) { item in
                WalletCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(privacyHidden ? "•••• " + item.asset.label : WalletTronBytes.display(item.amount) + " " + item.asset.label).font(.headline)
                        Text(item.state.label).font(.subheadline)
                        Text(item.id).font(.caption.monospaced()).textSelection(.enabled)
                        if let url = URL(string: "https://tronscan.org/#/transaction/" + item.id) { Link("Открыть в TRONSCAN", destination: url).frame(minHeight: 44) }
                    }
                }
            }
        }
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("TRON Mainnet").font(.title2.weight(.semibold))
                    Text("TRX и официальный USDT TRC-20. Отдельно от Ethereum и Spider.").font(.subheadline).foregroundStyle(WalletTheme.secondary)
                    if busy { ProgressView("Проверка…") }
                    if let error { Label(error, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(WalletTheme.accentText) }
                    if sender == nil {
                        primary("Открыть адрес TRON", action: openWallet).disabled(busy || !ready)
                    } else if scoped {
                        balanceCard
                        Picker("Действие", selection: $mode) { Text("Активы").tag(Mode.portfolio); Text("Отправить").tag(Mode.send); Text("Получить").tag(Mode.receive) }.pickerStyle(.segmented).disabled(busy)
                        if mode == .send { sendCard.disabled(busy) }
                        if mode == .receive { receiveCard.disabled(busy) }
                        Button("Обновить балансы и статусы", action: refresh).frame(minHeight: 44).disabled(busy)
                        history
                    }
                }.padding(WalletTheme.pageInset).frame(maxWidth: 700).frame(maxWidth: .infinity)
            }
            .background(WalletTheme.canvas)
            .navigationTitle("TRON")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { visible = false; dismiss() } } }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false; clear() }
        .onChange(of: access.activeWalletID) { _, _ in visible = false; clear(); dismiss() }
        .onChange(of: access.unlocked) { _, unlocked in if !unlocked { visible = false; clear(); dismiss() } }
        .onChange(of: access.financialServiceReady) { _, ready in if !ready { visible = false; clear(); dismiss() } }
        .onChange(of: scenePhase) { _, phase in if phase == .background { visible = false; clear(); dismiss() } }
        .onChange(of: mode) { _, _ in quote = nil; acknowledged = false }
        .onChange(of: asset) { _, _ in quote = nil; acknowledged = false; amount = "" }
        .confirmationDialog("Отправить в TRON Mainnet?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Подтвердить через Face ID / код", action: send)
            Button("Отмена", role: .cancel) {}
        } message: { if let quote { Text("\(WalletTronBytes.display(quote.amount)) \(quote.asset.rawValue) → \(quote.recipient)\nРезерв: \(WalletTronBytes.display(quote.reserve)) TRX") } }
        #if canImport(VisionKit) && os(iOS) && !targetEnvironment(macCatalyst)
        .sheet(isPresented: $showQR) {
            NavigationStack {
                SpyderPayCameraScanner(onToken: { value in recipient = value; quote = nil; showQR = false }, onFailure: { error = "Камера недоступна. Вставьте адрес вручную."; showQR = false }, accept: WalletTronAddress.qr)
                    .navigationTitle("Адрес TRON").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { showQR = false } } }
            }.spyderNativeSheetChrome()
        }
        #endif
    }
}
