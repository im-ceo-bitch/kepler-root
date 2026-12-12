import SwiftUI
import UIKit

@MainActor
struct WalletNativeTransferView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var access: WalletAccess
    @AppStorage("spyder.wallet.privacyHidden") private var privacyHidden = false
    @State private var kind: WalletNativeKind
    @State private var sender: String?
    @State private var walletID: String?
    @State private var recipient = ""
    @State private var amount = ""
    @State private var mint = ""
    @State private var quote: WalletNativeQuote?
    @State private var records: [WalletNativeRecord] = []
    @State private var visible = false
    @State private var busy = false
    @State private var error: String?
    @State private var confirm = false
    @State private var showQR = false
    @State private var generation = UUID()
    init(kind: WalletNativeKind) { _kind = State(initialValue: kind) }
    private var ready: Bool { visible && access.unlocked && access.financialServiceReady && scenePhase == .active }
    private var scoped: Bool { ready && walletID == access.activeWalletID && sender != nil }
    private var pending: Bool { records.contains { !$0.state.terminal } }
    private var target: String? { WalletNativeBytes.recipient(recipient, kind: kind) }
    private func validScope(_ id: String, _ token: UUID, sender address: String? = nil) -> Bool {
        ready && access.activeWalletID == id && generation == token && (address == nil || (sender == address && walletID == id))
    }
    private func reset() {
        generation = UUID(); sender = nil; walletID = nil; quote = nil; records = []; recipient = ""; amount = ""; mint = ""; confirm = false; showQR = false; busy = false; error = nil
    }
    private func open() {
        guard ready, !busy else { return }
        let id = access.activeWalletID, token = generation, selected = kind
        busy = true; error = nil
        Task {
            defer { if generation == token { busy = false } }
            do {
                let address = try await Task.detached(priority: .userInitiated) { try WalletNativeSigning.address(walletID: id, kind: selected) }.value
                guard validScope(id, token) else { return }
                let saved = try WalletNativeJournal.local().read(address, kind: selected)
                sender = address; walletID = id; records = saved
            } catch { if validScope(id, token) { self.error = error.localizedDescription } }
        }
    }
    private func refresh() {
        guard scoped, !busy, let address = sender, let id = walletID else { return }
        let token = generation, selected = kind
        busy = true; error = nil; quote = nil
        Task {
            defer { if generation == token { busy = false } }
            do {
                let journal = try WalletNativeJournal.local()
                for record in try journal.read(address, kind: selected) where !record.state.terminal {
                    let state = try await WalletNativeRPC().status(record)
                    if state != record.state { try journal.update(record, state: state) }
                }
                guard validScope(id, token, sender: address) else { return }
                records = try journal.read(address, kind: selected)
            } catch { if validScope(id, token, sender: address) { self.error = "Статус не подтверждён. Не повторяйте перевод. " + error.localizedDescription } }
        }
    }
    private func prepare() {
        guard scoped, !busy, !pending, let address = sender, let id = walletID, let dest = target, address != dest else { return }
        let token = generation, selected = kind, entered = amount, selectedMint = mint.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = true; error = nil; quote = nil
        Task {
            defer { if generation == token { busy = false } }
            do {
                guard try WalletNativeJournal.local().read(address, kind: selected).allSatisfy({ $0.state.terminal }) else { throw WalletNativeError.pending }
                let result = try await WalletNativeRPC().quote(kind: selected, sender: address, recipient: dest, entered: entered, mint: selectedMint)
                guard validScope(id, token, sender: address), target == dest, amount == entered, kind == selected, mint.trimmingCharacters(in: .whitespacesAndNewlines) == selectedMint else { return }
                try result.fresh(); quote = result
            } catch { if validScope(id, token, sender: address) { self.error = error.localizedDescription } }
        }
    }
    private func send() {
        guard scoped, !busy, !pending, let approved = quote, let id = walletID, approved.sender == sender, approved.recipient == target, approved.kind == kind,
              (try? WalletNativeBytes.amount(amount, decimals: approved.decimals)) == approved.amount,
              approved.kind != .spl || approved.mint == mint.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        let token = generation
        busy = true; error = nil; quote = nil
        Task {
            defer { if generation == token { busy = false } }
            do {
                try approved.fresh()
                let journal = try WalletNativeJournal.local()
                guard try journal.read(approved.sender, kind: approved.kind).allSatisfy({ $0.state.terminal }) else { throw WalletNativeError.pending }
                // Revalidate using UNSIGNED bytes, before requesting signing authorization.
                try await WalletNativeRPC().revalidate(approved)
                guard validScope(id, token, sender: approved.sender) else { return }
                let signed = try await Task.detached(priority: .userInitiated) { try WalletNativeSigning.sign(approved, walletID: id) }.value
                guard validScope(id, token, sender: approved.sender), !Task.isCancelled else { return }
                // No signed payload leaves the device before the durable reservation.
                let record = try journal.reserve(approved, signed: signed)
                records = try journal.read(approved.sender, kind: approved.kind)
                do {
                    try await WalletNativeRPC().publish(signed, kind: approved.kind)
                    try journal.update(record, state: .submitted)
                } catch {
                    if validScope(id, token, sender: approved.sender) { self.error = "Результат отправки неизвестен. Не повторяйте перевод; проверьте идентификатор в истории." }
                }
                guard validScope(id, token, sender: approved.sender) else { return }
                records = try journal.read(approved.sender, kind: approved.kind)
                amount = ""; recipient = ""
            } catch { if validScope(id, token, sender: approved.sender) { self.error = error.localizedDescription } }
        }
    }
    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(LocalizedStringKey(title)).spyderPrimaryButton() }.buttonStyle(.plain)
    }
    private var review: some View {
        Group {
            if let q = quote {
                WalletCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Проверка реквизитов").font(.headline)
                        Text(WalletNativeBytes.display(q.amount, decimals: q.decimals) + " " + q.kind.rawValue).font(.title2.weight(.semibold))
                        Text("Получатель").font(.caption).foregroundStyle(WalletTheme.secondary)
                        Text(q.recipient).font(.footnote.monospaced()).textSelection(.enabled)
                        if let mint = q.mint { Text("Mint: " + mint).font(.footnote.monospaced()).textSelection(.enabled) }
                        if let dest = q.sol?.destination { Text("Token account: " + dest.account).font(.footnote.monospaced()).textSelection(.enabled) }
                        Text("Комиссия: " + WalletNativeBytes.display(q.fee, decimals: q.kind.feeDecimals) + " " + q.kind.feeTicker)
                        if let btc = q.btc { Text("UTXO: \(btc.inputs.count) · Сдача: \(WalletNativeBytes.display(btc.change, decimals: 8)) BTC").font(.subheadline); Text("Сдача возвращается на текущий адрес отправителя.").font(.caption).foregroundStyle(WalletTheme.secondary) }
                        Text("Перевод необратим. Сверьте полный адрес, сеть и сумму. Расчёт ограничен по времени.").font(.footnote).foregroundStyle(WalletTheme.secondary)
                        primary("Подтвердить перевод") { confirm = true }.disabled(busy || pending)
                        Button("Изменить") { quote = nil }.frame(minHeight: 44)
                    }
                }
            }
        }
    }
    private var form: some View {
        WalletCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Реквизиты").font(.headline)
                TextField("Адрес получателя", text: $recipient).font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled().onChange(of: recipient) { _, _ in quote = nil }
                #if canImport(VisionKit) && os(iOS) && !targetEnvironment(macCatalyst)
                if SpyderPayCameraScanner.supported { Button { showQR = true } label: { Label("Сканировать адрес", systemImage: "qrcode.viewfinder") }.frame(minHeight: 44) }
                #endif
                if kind == .spl {
                    TextField("Mint SPL-токена", text: $mint).font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled().onChange(of: mint) { _, _ in quote = nil }
                    Text("Обычный SPL Token Program. У получателя уже должен быть один активный токен-аккаунт для этого mint. Символ токена не удостоверяет его подлинность.").font(.footnote).foregroundStyle(WalletTheme.secondary)
                }
                TextField("Сумма", text: $amount).keyboardType(.decimalPad).font(.title2.monospacedDigit()).onChange(of: amount) { _, _ in quote = nil }
                primary("Рассчитать комиссию", action: prepare).disabled(busy || pending || target == nil || target == sender || amount.isEmpty || (kind == .spl && WalletNativeBytes.recipient(mint.trimmingCharacters(in: .whitespacesAndNewlines), kind: .sol) == nil))
            }
        }
    }
    private var history: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Исходящие переводы").font(.headline)
            Button("Проверить статусы", action: refresh).frame(minHeight: 44).disabled(busy)
            if records.isEmpty { Text("Нет локальных записей.").font(.footnote).foregroundStyle(WalletTheme.secondary) }
            ForEach(records) { record in
                WalletCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(privacyHidden ? "•••• " + record.kind.rawValue : WalletNativeBytes.display(record.amount, decimals: record.decimals) + " " + record.kind.rawValue).font(.headline)
                        Text(record.state.label).font(.subheadline)
                        if let mint = record.mint { Text("Mint: " + mint).font(.caption.monospaced()).textSelection(.enabled) }
                        Text(record.id).font(.caption.monospaced()).textSelection(.enabled)
                        if let url = URL(string: (record.kind == .btc ? "https://mempool.space/tx/" : "https://explorer.solana.com/tx/") + record.id) { Link("Открыть в обозревателе", destination: url).frame(minHeight: 44) }
                    }
                }
            }
        }
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Picker("Актив", selection: $kind) { ForEach(WalletNativeKind.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).disabled(busy)
                    Text(kind.network + " Mainnet").font(.title2.weight(.semibold))
                    Text(kind == .btc ? "Только подтверждённые UTXO. Адреса Legacy, SegWit и Taproot. Не Lightning." : "Переводы SOL и обычных SPL-токенов. Не Token-2022.").font(.subheadline).foregroundStyle(WalletTheme.secondary)
                    if busy { ProgressView("Проверка…") }
                    if let error { Label(error, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(WalletTheme.accentText) }
                    if !scoped { primary("Открыть кошелёк", action: open).disabled(busy || !ready) }
                    else {
                        if let sender { Text("Отправитель: " + sender).font(.footnote.monospaced()).textSelection(.enabled) }
                        if pending { Label("Предыдущая операция не подтверждена. Новый перевод заблокирован.", systemImage: "clock").font(.subheadline) }
                        else if quote == nil { form.disabled(busy) } else { review }
                        history
                    }
                }.padding(WalletTheme.pageInset).frame(maxWidth: 700).frame(maxWidth: .infinity)
            }.background(WalletTheme.canvas).navigationTitle("Перевод").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { visible = false; dismiss() } } }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false; reset() }
        .onChange(of: kind) { _, _ in reset() }
        .onChange(of: access.activeWalletID) { _, _ in visible = false; reset(); dismiss() }
        .onChange(of: access.unlocked) { _, unlocked in if !unlocked { visible = false; reset(); dismiss() } }
        .onChange(of: access.financialServiceReady) { _, ready in if !ready { visible = false; reset(); dismiss() } }
        .onChange(of: scenePhase) { _, phase in if phase == .background { visible = false; reset(); dismiss() } }
        .confirmationDialog("Отправить в основной сети?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Подтвердить через Face ID / код", action: send)
            Button("Отмена", role: .cancel) {}
        } message: { if let q = quote { Text("\(WalletNativeBytes.display(q.amount, decimals: q.decimals)) \(q.kind.rawValue) → \(q.recipient)\nКомиссия: \(WalletNativeBytes.display(q.fee, decimals: q.kind.feeDecimals)) \(q.kind.feeTicker)") } }
        #if canImport(VisionKit) && os(iOS) && !targetEnvironment(macCatalyst)
        .sheet(isPresented: $showQR) {
            NavigationStack {
                SpyderPayCameraScanner(onToken: { value in recipient = value; quote = nil; showQR = false }, onFailure: { error = "Камера недоступна. Вставьте адрес вручную."; showQR = false }, accept: { WalletNativeBytes.recipient($0, kind: kind) })
                    .navigationTitle("Адрес получателя").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { showQR = false } } }
            }.spyderNativeSheetChrome()
        }
        #endif
    }
}
