import SwiftUI
import UIKit
import Combine
import LocalAuthentication

/// Short-lived directory of locally verified PUBLIC recipient addresses. No seeds,
/// private keys, credentials or balances cross the two wallet profiles.
@MainActor
final class WalletPeerDirectory: ObservableObject {
    @Published private(set) var addresses: [WalletProfile: WalletPeerAddress] = [:]
    func remember(_ store: SpiderDevnetStore) {
        guard let address = store.address, let genesis = store.configuration?.genesisHash,
              WalletSpiderDevnetSigner.isValidAddress(address) else { return }
        addresses[store.profile] = WalletPeerAddress(address: address, genesis: genesis)
    }
    func forget(_ profile: WalletProfile) { addresses.removeValue(forKey: profile) }
    func clear() { addresses.removeAll() }
    func recipient(for store: SpiderDevnetStore) -> WalletPeerAddress? {
        guard let peer = addresses[store.profile.other],
              peer.matches(genesis: store.configuration?.genesisHash, sender: store.address) else { return nil }
        return peer
    }
}

/// One Wallet tab, two distinct storage/authorization contexts. The Root console
/// and treasury are not passed into either wallet.
@MainActor
struct RootWalletWorkspace: View {
    @State private var profile: WalletProfile = .rootTesting
    @StateObject private var peers = WalletPeerDirectory()
    @ObservedObject private var personal = WalletAccess.rootShared
    @ObservedObject private var rootSPD = SpiderDevnetStore.rootTestingShared
    @ObservedObject private var personalSPD = SpiderDevnetStore.personalShared
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(spacing: 0) {
            Picker("Кошелёк", selection: $profile) {
                ForEach(WalletProfile.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .disabled(rootSPD.sending || personalSPD.sending || rootSPD.configuring || personalSPD.configuring || rootSPD.busy || personalSPD.busy)
            if profile == .rootTesting {
                RootTestingWalletView(peers: peers)
            } else {
                PersonalWalletWorkspace(peers: peers)
            }
        }
        .background(WalletTheme.canvas)
        .onChange(of: personal.activeWalletID) { _, _ in peers.forget(.personal) }
        .onChange(of: rootSPD.configuration?.genesisHash) { _, _ in peers.forget(.rootTesting); peers.remember(rootSPD) }
        .onChange(of: personalSPD.configuration?.genesisHash) { _, _ in peers.forget(.personal); peers.remember(personalSPD) }
        .onChange(of: phase) { _, value in if value == .background { peers.clear(); rootSPD.clear(); personalSPD.clear() } }
        .onDisappear { peers.clear(); rootSPD.clear(); personalSPD.clear() }
    }
}

@MainActor
private struct RootTestingWalletView: View {
    @ObservedObject private var store = SpiderDevnetStore.rootTestingShared
    @ObservedObject var peers: WalletPeerDirectory
    init(peers: WalletPeerDirectory) { self.peers = peers }
    @Environment(\.scenePhase) private var phase
    @State private var exists = false
    @State private var setup: RootSeedMode?
    @State private var error: String?
    @State private var backup = ""
    @State private var backupContext: LAContext?
    @State private var backupAttempt: UUID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Root Wallet").font(.largeTitle.bold())
                Text("Независимый кошелёк SPD · Devnet").font(.subheadline).foregroundStyle(.secondary)
                if exists {
                    WalletSPDPanel(store: store, peers: peers)
                    Button { store.clear(); peers.forget(.rootTesting) } label: {
                        Label("Закрыть доступ к адресу", systemImage: "lock")
                    }.disabled(store.sending || store.busy || store.address == nil)
                    Button { revealBackup() } label: { Label("Резервная фраза", systemImage: "key") }
                        .disabled(backupAttempt != nil || store.sending || store.busy)
                    if !backup.isEmpty {
                        WalletCard {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("Никому не передавайте эти слова.").font(.headline)
                                Text(backup).font(.body.monospaced()).privacySensitive()
                                Button("Скрыть") { backup = "" }
                            }
                        }
                    }
                } else {
                    WalletCard {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Создай или восстанови кошелёк").font(.title2.bold())
                            Text("Новый ключ не связан с административным ключом, казначейством или Spider Wallet.").font(.footnote).foregroundStyle(.secondary)
                            Button("Создать кошелёк") { setup = .create }.buttonStyle(SpyderActionButtonStyle())
                            Button("Восстановить · 12 или 24 слова") { setup = .restore }.buttonStyle(SpyderActionButtonStyle(.secondary))
                        }
                    }
                }
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                Text("Только тестовые SPD. Это не баланс казначейства и не реальные средства.").font(.footnote).foregroundStyle(.secondary)
            }.padding(WalletTheme.pageInset).frame(maxWidth: 650).frame(maxWidth: .infinity, alignment: .center)
        }
        .onAppear { exists = WalletVault.exists(profile: .rootTesting) }
        .sheet(item: $setup) { mode in
            RootSeedSetupView(mode: mode) { exists = true; setup = nil }
                .spyderNativeSheetChrome()
        }
        .task(id: phase == .active) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                if store.address != nil && store.hasConfiguration { await store.refresh() }
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
            }
        }
        .onChange(of: phase) { _, next in if next == .background { redact(); setup = nil; store.clear() } }
        .onDisappear { redact(); store.clear() }
        .overlay { if phase != .active { WalletTheme.canvas.ignoresSafeArea().accessibilityHidden(true) } }
    }
    private func redact() { backup = ""; backupAttempt = nil; backupContext?.invalidate(); backupContext = nil }
    private func revealBackup() {
        let context = LAContext(), attempt = UUID()
        backupContext = context; backupAttempt = attempt; error = nil
        Task {
            defer { if backupAttempt == attempt { backupAttempt = nil; backupContext = nil } }
            do {
                let words = try await Task.detached(priority: .userInitiated) {
                    try WalletVault.revealForSigning(id: WalletVault.legacyID, reason: "Резервная фраза Root Wallet", context: context, profile: .rootTesting)
                }.value
                guard backupAttempt == attempt else { return }
                backup = words.joined(separator: " ")
            } catch { if backupAttempt == attempt { self.error = error.localizedDescription } }
        }
    }
}

private enum RootSeedMode: String, Identifiable { case create, restore; var id: String { rawValue } }

@MainActor
private struct RootSeedSetupView: View {
    let mode: RootSeedMode
    let onSaved: () -> Void
    init(mode: RootSeedMode, onSaved: @escaping () -> Void) { self.mode = mode; self.onSaved = onSaved }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var phrase = ""
    @State private var confirmation = ""
    @State private var positions: [Int] = []
    @State private var verifying = false
    @State private var issue: String?
    @State private var wordCount = 24
    private var words: [String] { RecoveryInputModel.tokens(phrase) }
    private var confirmed: Bool {
        positions.count == 3 && positions.allSatisfy(words.indices.contains) &&
        positions.map { words[$0] } == RecoveryInputModel.tokens(confirmation)
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Root Wallet · только Devnet").font(.headline)
                    Text("Не используйте фразу от кошелька с реальными средствами. Ключ сохраняется только на этом устройстве.").font(.footnote).foregroundStyle(.secondary)
                    if mode == .restore {
                        SecureField("12 или 24 английских слова", text: $phrase)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive().textFieldStyle(.roundedBorder)
                        Button("Восстановить") { save() }.buttonStyle(SpyderActionButtonStyle()).disabled((try? WalletVault.canonicalPhrase(phrase)) == nil)
                    } else if phrase.isEmpty {
                        Picker("Количество слов", selection: $wordCount) { Text("12 слов").tag(12); Text("24 слова").tag(24) }.pickerStyle(.segmented)
                        Button("Создать секретную фразу") {
                            do { phrase = try WalletVault.makeNewPhrase(wordCount: wordCount); positions = Array(words.indices.shuffled().prefix(3)).sorted() }
                            catch { issue = error.localizedDescription }
                        }.buttonStyle(SpyderActionButtonStyle())
                    } else if !verifying {
                        Text("Запишите слова в указанном порядке.").font(.headline)
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 12) {
                            ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                                Text("\(index + 1). \(word)").font(.subheadline.monospaced()).privacySensitive()
                            }
                        }
                        Button("Я записал фразу") { verifying = true }.buttonStyle(SpyderActionButtonStyle())
                    } else {
                        Text("Введите слова № \(positions.map { String($0 + 1) }.joined(separator: ", ")) по порядку через пробел.").font(.headline)
                        SecureField("Три слова", text: $confirmation).textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive().textFieldStyle(.roundedBorder)
                        Button("Сохранить кошелёк") { save() }.buttonStyle(SpyderActionButtonStyle()).disabled(!confirmed)
                        Button("Посмотреть слова ещё раз") { confirmation = ""; verifying = false }
                    }
                    if let issue { Text(issue).font(.footnote).foregroundStyle(.red) }
                }.padding(20)
            }.navigationTitle(mode == .create ? "Создать кошелёк" : "Восстановить кошелёк").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
        }
        .onChange(of: phase) { _, next in if next == .background { wipe(); dismiss() } }
        .onDisappear { wipe() }
        .overlay { if phase != .active { WalletTheme.canvas.ignoresSafeArea().accessibilityHidden(true) } }
    }
    private func wipe() { phrase = ""; confirmation = ""; positions = [] }
    private func save() {
        guard phase == .active, mode == .restore || confirmed else { return }
        do {
            try WalletVault.save(phrase, profile: .rootTesting)
            wipe(); onSaved(); dismiss()
        } catch { issue = error.localizedDescription }
    }
}

/// Shared SPD UI. Both profiles use the same certified client and signer.
@MainActor
struct WalletSPDPanel: View {
    @ObservedObject var store: SpiderDevnetStore
    @ObservedObject var peers: WalletPeerDirectory
    init(store: SpiderDevnetStore, peers: WalletPeerDirectory) { self.store = store; self.peers = peers }
    @State private var sheet: Route?
    @State private var issue: String?
    @State private var copied = false
    @AppStorage("spyder.wallet.privacyHidden") private var privacyHidden = false
    private enum Route: String, Identifiable { case settings, send, peer, receive; var id: String { rawValue } }
    private var peer: WalletPeerAddress? { peers.recipient(for: store) }
    private var canSend: Bool { store.connected && store.address != nil && store.pending == nil && !store.pendingUnreadable && !store.sending && !store.configuring }
    var body: some View {
        WalletCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("SPD · Devnet", systemImage: "network").font(.headline)
                    Spacer()
                    Button { sheet = .settings } label: { Image(systemName: "gearshape").frame(width: 44, height: 44) }.accessibilityLabel("Настройки Devnet")
                        .disabled(store.sending || store.configuring)
                }
                Text(privacyHidden ? "•••• SPD" : (store.connected ? store.balanceText + " SPD" : "— SPD"))
                    .font(.largeTitle.bold().monospacedDigit()).privacySensitive()
                Text(store.connected ? "Тестовые монеты · сеть проверена" : "Тестовые монеты · нет подтверждённого баланса").font(.caption).foregroundStyle(.secondary)
                if !store.hasConfiguration {
                    Button("Подключить Devnet") { sheet = .settings }.buttonStyle(SpyderActionButtonStyle())
                }
                if store.otherProfileConfigured && store.otherProfileNetworkDiffers {
                        Button("Использовать сеть второго кошелька") {
                            Task { do { try await store.connectLikeOtherProfile(); if store.address != nil { await store.refresh() } } catch { issue = error.localizedDescription } }
                        }.buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(store.configuring || store.sending || store.pending != nil || store.pendingUnreadable)
                }
                if store.address == nil {
                    Button("Открыть SPD-адрес") { store.deriveAddress() }.buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(store.busy || store.configuring)
                } else {
                    HStack {
                        Button("Отправить") { sheet = .send }.buttonStyle(SpyderActionButtonStyle()).disabled(!canSend)
                        Button("Получить") { sheet = .receive }.buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(!store.hasConfiguration)
                    }
                    if peer != nil {
                        Button("Перевести в \(store.profile.other.title)") { sheet = .peer }
                            .buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(!canSend)
                    } else {
                        Text("Для быстрого перевода открой SPD-адрес второго кошелька в этой же сети. Также можно ввести адрес вручную.").font(.caption).foregroundStyle(.secondary)
                    }
                    if let same = peers.addresses[store.profile.other], same.address == store.address {
                        Label("У обоих профилей один SPD-адрес. Для тестов нужны разные секретные фразы.", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                    }
                    Button { Task { await store.refresh() } } label: { Label("Обновить", systemImage: "arrow.clockwise") }.disabled(!store.hasConfiguration || store.refreshing || store.configuring)
                }
                if store.busy || store.configuring || store.refreshing { ProgressView().accessibilityLabel("Обновление кошелька") }
                if store.pendingUnreadable { Text("Журнал ожидающей транзакции недоступен. Отправка заблокирована.").font(.footnote).foregroundStyle(.red) }
                if let pending = store.pendingForAddress {
                    Label(pending.queued ? "Ожидает финализации" : "Статус отправки неизвестен", systemImage: "clock").font(.subheadline.bold())
                    Text(pending.id).font(.caption.monospaced()).textSelection(.enabled)
                    if pending.signed != nil {
                        Button("Повторить доставку той же транзакции") { Task { do { try await store.retryPending() } catch { issue = error.localizedDescription } } }.disabled(store.sending || store.configuring)
                    }
                } else if store.pending != nil {
                    Text("Открой исходный аккаунт или сеть незавершённого перевода.").font(.footnote).foregroundStyle(.orange)
                } else if let confirmed = store.latestConfirmed {
                    Label("Финализировано · блок \(confirmed.height)", systemImage: "checkmark.seal").font(.footnote)
                } else if store.latestExpired != nil { Text("Срок транзакции истёк. Не подтверждена.").font(.footnote) }
                if let issue = issue ?? store.error { Text(issue).font(.footnote).foregroundStyle(.red) }
                if !store.activities.isEmpty {
                    Divider()
                    DisclosureGroup("Подтверждённые операции") {
                        ForEach(store.activities.prefix(15)) { entry in
                            let outgoing = entry.transaction.payload.sender == store.address
                            HStack { Text(outgoing ? "Отправлено" : "Получено"); Spacer(); Text(privacyHidden ? "••••" : SpiderDevnetStore.displayAmount(entry.transaction.payload.amount) + " SPD") }.font(.footnote)
                            Text("Блок \(entry.height)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }.foregroundStyle(WalletTheme.ink)
        }
        .onAppear { peers.remember(store) }
        .onChange(of: store.address) { _, _ in peers.remember(store) }
        .onChange(of: store.configuration?.genesisHash) { _, _ in peers.remember(store) }
        .sheet(item: $sheet) { route in
            switch route {
            case .settings: SpiderDevnetSettingsView().environmentObject(store).spyderNativeSheetChrome()
            case .send: WalletSPDTransferSheet(store: store, peer: nil).spyderNativeSheetChrome()
            case .peer:
                if let peer { WalletSPDTransferSheet(store: store, peer: peer).spyderNativeSheetChrome() }
                else { Text("Адрес второго кошелька больше не доступен.").padding() }
            case .receive:
                NavigationStack {
                    VStack(spacing: 20) {
                        Text("SPD · Devnet").font(.title2.bold())
                        if let address = store.address {
                            SpyderQRView(address: address).frame(maxWidth: 200).privacySensitive()
                            Text(address).font(.body.monospaced()).textSelection(.enabled).privacySensitive()
                            if let genesis = store.configuration?.genesisHash { Text("Genesis: \(genesis.prefix(12))…").font(.caption.monospaced()).foregroundStyle(.secondary) }
                            Button(copied ? "Скопировано" : "Скопировать адрес") { UIPasteboard.general.string = address; copied = true }.buttonStyle(SpyderActionButtonStyle())
                        } else { Text("Открой адрес повторно.") }
                        Text("Используй только Spider Devnet с тем же genesis.").font(.footnote).foregroundStyle(.secondary)
                        if store.profile == .rootTesting { Text("Для первого пополнения можно отправить тестовые SPD из казначейства Devnet вручную.").font(.footnote).foregroundStyle(.secondary) }
                    }.padding(24).navigationTitle("Получить SPD").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { sheet = nil } } }
                }.onAppear { copied = false }.spyderNativeSheetChrome()
            }
        }
        .onChange(of: store.address) { _, value in if value == nil && sheet != .settings { sheet = nil } }
    }
}

@MainActor
private struct WalletSPDTransferSheet: View {
    @ObservedObject var store: SpiderDevnetStore
    let peer: WalletPeerAddress?
    init(store: SpiderDevnetStore, peer: WalletPeerAddress?) { self.store = store; self.peer = peer }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var recipient = ""
    @State private var amount = ""
    @State private var reviewing = false
    @State private var attempted = false
    @State private var submitted = false
    @State private var working = false
    @State private var issue: String?
    @State private var genesis: String?
    @State private var sender: String?
    @State private var ownerID: String?
    private var valid: Bool {
        guard phase == .active, let genesis, genesis == store.configuration?.genesisHash,
              let sender, sender == store.address, ownerID == store.walletID, store.connected, !store.sending, !store.configuring,
              store.pending == nil, !store.pendingUnreadable,
              let units = try? WalletSpiderProtocolV1.amountUnits(amount), units > 0,
              let balance = store.balanceAtomic else { return false }
        let target = recipient.trimmingCharacters(in: .whitespacesAndNewlines)
        let (total, overflow) = units.addingReportingOverflow(WalletSpiderDevnetSigner.baseGas * WalletSpiderDevnetSigner.defaultGasPrice)
        return WalletSpiderDevnetSigner.isValidAddress(target) && target != sender && !overflow && total <= balance && (peer == nil || peer?.matches(genesis: genesis, sender: sender) == true)
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Из \(store.profile.title) · тестовые SPD").font(.headline)
                    if let peer { Text("Получатель: \(store.profile.other.title)").font(.subheadline); Text(peer.address).font(.footnote.monospaced()).textSelection(.enabled) }
                    else { TextField("Адрес spider1…", text: $recipient).textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder).disabled(reviewing || attempted) }
                    TextField("Сумма SPD", text: $amount).keyboardType(.decimalPad).textFieldStyle(.roundedBorder).disabled(reviewing || attempted)
                    Text("Комиссия: \(SpiderDevnetStore.displayAmount(WalletSpiderDevnetSigner.baseGas * WalletSpiderDevnetSigner.defaultGasPrice)) SPD").font(.footnote)
                    if reviewing { Text("Проверь сумму и адрес. Подпись выполняется ключом выбранного кошелька после системной авторизации.").font(.footnote).foregroundStyle(.secondary) }
                    if let issue { Text(issue).font(.footnote).foregroundStyle(.red) }
                    if attempted && !working {
                        Text(submitted ? "Отправка принята. Проверь финализацию и баланс в кошельке." : "Результат отправки не подтверждён. Проверь журнал; не отправляй повторно вслепую.").font(.subheadline)
                        Button("Готово") { dismiss() }.buttonStyle(SpyderActionButtonStyle())
                    } else {
                        Button(reviewing ? "Подписать и отправить" : "Проверить перевод") {
                            guard valid else { return }
                            if !reviewing { reviewing = true; return }
                            attempted = true; working = true
                            Task {
                                defer { working = false }
                                do { try await store.send(to: recipient, amountText: amount); submitted = true }
                                catch { issue = error.localizedDescription }
                            }
                        }.buttonStyle(SpyderActionButtonStyle()).disabled(!valid || attempted)
                        if reviewing && !attempted { Button("Изменить") { reviewing = false } }
                        if working { ProgressView() }
                    }
                }.padding(20)
            }.navigationTitle("Перевод SPD").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() }.disabled(working) } }
        }
        .onAppear { genesis = store.configuration?.genesisHash; sender = store.address; ownerID = store.walletID; if let peer { recipient = peer.address } }
        .onChange(of: store.address) { _, next in if next != sender { dismiss() } }
        .onChange(of: store.configuration?.genesisHash) { _, next in if next != genesis { dismiss() } }
        .onChange(of: phase) { _, next in if next == .background { dismiss() } }
        .interactiveDismissDisabled(working)
    }
}
