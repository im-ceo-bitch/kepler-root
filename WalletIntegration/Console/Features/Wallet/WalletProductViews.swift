import SwiftUI
import UIKit

/// Non-custodial account management. Only display names are persisted in preferences.
/// Each account's BIP-39 phrase is stored independently in access-controlled Keychain.
struct WalletAccountsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var access: WalletAccess
    @EnvironmentObject private var chains: WalletChainStore
    @EnvironmentObject private var assets: WalletPublicAssetsStore
    @EnvironmentObject private var history: WalletActivityStore
    @State private var rename = ""
    @State private var showingRename = false
    @State private var showingNew = false
    @State private var previewID: String?
    @AppStorage("spyder.wallet.privacyHidden") private var privacyHidden = false
    var embedded = false

    init(embedded: Bool = false) { self.embedded = embedded }

    var body: some View {
        Group {
            if embedded { accountsContent }
            else { NavigationStack { accountsContent } }
        }
        .fullScreenCover(isPresented: $showingNew) {
            WalletOnboardingView(isAddingAccount: true, onComplete: {
                showingNew = false
                chains.selectAccount(access.activeWalletID)
                assets.resetForAccountChange()
                history.clear()
                previewID = access.activeWalletID
            })
            .environmentObject(access)
        }
    }

    private var accountsContent: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text("Мои кошельки").font(.title2.bold())
                        Spacer()
                        Button { showingNew = true } label: {
                            Label("Добавить", systemImage: "plus").font(.subheadline.weight(.semibold))
                                .frame(minHeight: 44)
                        }.buttonStyle(.plain).foregroundStyle(WalletTheme.ink)
                            .padding(.horizontal, 12).spyderControlGlass()
                    }
                    SpyderPreviewCarousel(previewID: $previewID) {
                            ForEach(Array(access.accounts.enumerated()), id: \.element.id) { index, account in
                                Button { previewID = account.id } label: {
                                    VStack(alignment: .leading, spacing: 9) {
                                        HStack {
                                            Image("SpyderBrandText").resizable().renderingMode(.template).scaledToFit().frame(width: 90, height: 25)
                                            Spacer()
                                            Image(systemName: "fingerprint").font(.title2)
                                        }
                                        Spacer(minLength: 0)
                                        Text("SELF-CUSTODY WALLET").font(.caption2).tracking(1).foregroundStyle(.white.opacity(0.8))
                                        Text(account.name).font(.title3.weight(.semibold)).lineLimit(2)
                                        Spacer(minLength: 0)
                                        HStack {
                                            Text(account.id == access.activeWalletID ? "Активный" : "Кошелёк").font(.caption)
                                            Spacer()
                                            Text("\(index + 1) / \(access.accounts.count)").font(.caption.monospacedDigit())
                                        }
                                    }
                                    .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                                    .modifier(SpyderFinancialAspect())
                                    .foregroundStyle(.white)
                                    .background(index % 3 == 1 ? Color(red: 0.55, green: 0.10, blue: 0.13) : index % 3 == 2 ? Color(white: 0.27) : Color(white: 0.09), in: RoundedRectangle(cornerRadius: WalletTheme.financialCardRadius))
                                    .overlay(RoundedRectangle(cornerRadius: WalletTheme.financialCardRadius).strokeBorder(previewID == account.id ? WalletTheme.accentText : .clear, lineWidth: 2))
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(account.id == access.activeWalletID ? .isSelected : [])
                                .modifier(SpyderPreviewCardWidth())
                                .id(account.id)
                            }
                    }
                    if let previewID, previewID != access.activeWalletID, let account = access.accounts.first(where: { $0.id == previewID }) {
                        Button("Выбрать: " + account.name) {
                            guard access.unlocked else { return }
                            // Clear the old account's financial snapshot before changing the visible identity.
                            assets.resetForAccountChange()
                            history.clear()
                            chains.selectAccount(account.id)
                            access.switchAccount(account.id)
                        }.buttonStyle(SpyderActionButtonStyle()).disabled(!access.unlocked)
                        Text("Карточка в предпросмотре. Данные ниже относятся к активному кошельку.").font(.footnote).foregroundStyle(WalletTheme.secondary)
                    }
                    HStack {
                        Label("Активный: " + access.activeAccountName, systemImage: "checkmark.circle").font(.headline)
                        Spacer()
                        Button { rename = access.activeAccountName; showingRename = true } label: {
                            Image(systemName: "pencil").frame(width: 44, height: 44)
                        }.buttonStyle(.plain).spyderControlGlass().accessibilityLabel("Переименовать активный кошелёк")
                    }
                    Text("Адреса сетей").font(.title3.bold())
                    WalletCard {
                        VStack(alignment: .leading, spacing: 12) {
                            if chains.verifiedForReceiving && chains.verifiedWalletID == access.activeWalletID {
                                ForEach(chains.addresses) { address in
                                    HStack {
                                        Label(address.chain.name, systemImage: address.chain.symbol)
                                        Spacer()
                                        Text(address.shortened).font(.caption.monospaced()).foregroundStyle(WalletTheme.secondary)
                                    }
                                }
                            } else {
                                Text("Проверьте адреса активного кошелька перед использованием.").font(.footnote).foregroundStyle(WalletTheme.secondary)
                                Button("Проверить адреса") { chains.activate() }.buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(chains.isLoading || !access.unlocked)
                                if chains.isLoading { ProgressView() }
                                if let error = chains.errorMessage { Text(error).font(.footnote).foregroundStyle(WalletTheme.secondary) }
                            }
                        }
                    }
                    Text("Безопасность и восстановление").font(.title3.bold())
                    WalletCard {
                        VStack(alignment: .leading, spacing: 12) {
                            NavigationLink { WalletSecurityCenterView(showsRecoveryLink: false) } label: { Label("Защита операций", systemImage: "lock.shield").frame(minHeight: 44) }
                            Divider()
                            NavigationLink { WalletSettingsView(centerSecurityOnly: true) } label: { Label("Фраза восстановления и iCloud Keychain", systemImage: "key.horizontal").frame(minHeight: 44) }
                            Divider()
                            Toggle(isOn: Binding(get: { access.appLockEnabled }, set: { access.setAppLockEnabled($0) })) { Label("Блокировка приложения", systemImage: "faceid") }
                            Toggle(isOn: $privacyHidden) { Label("Скрывать баланс", systemImage: "eye.slash") }
                        }.tint(WalletTheme.ink)
                    }
                    WalletCard {
                        NavigationLink { WalletAddressBookView() } label: { Label("Адресная книга", systemImage: "person.crop.rectangle.stack").frame(minHeight: 44) }
                    }
                    Button { showingNew = true } label: { Label("Создать или импортировать кошелёк", systemImage: "plus.circle") }
                        .buttonStyle(SpyderActionButtonStyle())
                    Text("Новые кошельки хранятся в локальном Keychain. Резервная копия одного кошелька не восстанавливает другие.")
                        .font(.footnote).foregroundStyle(WalletTheme.secondary)
                }
                .padding(WalletTheme.pageInset)
                .frame(maxWidth: 700).frame(maxWidth: .infinity)
            }
            .foregroundStyle(WalletTheme.ink)
            .background(WalletTheme.canvas.ignoresSafeArea())
            .onAppear { previewID = access.activeWalletID }
            .onChange(of: access.activeWalletID) { _, id in previewID = id }
            .navigationTitle("Мои кошельки").navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { if !embedded { Button("Готово") { dismiss() } } } }
            .alert("Название кошелька", isPresented: $showingRename) {
                TextField("Название", text: $rename)
                Button("Сохранить") { access.renameActive(rename) }
                Button("Отмена", role: .cancel) { }
            } message: { Text("Название видно только на этом устройстве.") }
    }
}

/// Official CoinGecko coin images for an explicit allowlist of asset IDs.
/// No dynamic token-symbol lookup; unknown/offline assets retain a local glyph.
struct WalletAssetMark: View {
    let symbol: String
    let ticker: String
    @EnvironmentObject private var market: WalletMarketStore

    private var fallback: some View {
        Group {
            if ticker == "BTC" { Text("₿").font(.system(size: 29, weight: .medium)) }
            else if ticker == "USDT" { Text("₮").font(.system(size: 27, weight: .medium)) }
            else if ticker == "USDC" { Text("$").font(.system(size: 25, weight: .medium)) }
            else { Image(systemName: symbol).font(.system(size: 22, weight: .medium)) }
        }
        .foregroundStyle(WalletTheme.ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var body: some View {
        Group {
            if let url = market.quote(ticker)?.imageURL {
                AsyncImage(url: url, transaction: Transaction(animation: .easeInOut(duration: 0.18))) { phase in
                    switch phase {
                    case .success(let image): image.resizable().scaledToFit().padding(7)
                    case .empty, .failure: fallback
                    @unknown default: fallback
                    }
                }
            } else { fallback }
        }
        .frame(width: 47, height: 47)
        .background(WalletTheme.canvas, in: Circle())
        .accessibilityLabel(ticker)
    }
}

struct WalletAssetDetailView: View {
    @AppStorage("spyder.wallet.privacyHidden") private var privacyHidden = false
    let chain: SpyderChain
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let onSend: (SpyderChain) -> Void
    let onReceive: () -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var chains: WalletChainStore
    @EnvironmentObject private var access: WalletAccess
    @EnvironmentObject private var assets: WalletPublicAssetsStore
    @EnvironmentObject private var history: WalletActivityStore

    private var address: String { (chains.verifiedForReceiving && chains.verifiedWalletID == access.activeWalletID) ? (chains.address(for: chain) ?? "") : "" }
    private var balance: Decimal? { assets.balances[chain] }
    private var explorer: URL? {
        let prefix: String
        switch chain {
        case .ethereum: prefix = "https://etherscan.io/address/"
        case .solana: prefix = "https://solscan.io/account/"
        case .bitcoin: prefix = "https://blockstream.info/address/"
        }
        guard !address.isEmpty else { return nil }
        return URL(string: prefix + address)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(spacing: 10) {
                        WalletAssetMark(symbol: chain.symbol, ticker: chain.ticker)
                        Text(chain.name).font(.title2.weight(.semibold))
                        Text(chain.ticker + " · Mainnet").font(.subheadline).foregroundStyle(WalletTheme.secondary)
                        VStack(spacing: 8) {
                            Text("Баланс")
                                .font(.footnote)
                                .foregroundStyle(WalletTheme.secondary)
                            Text(privacyHidden ? "••••" : (balance.map {
                                WalletPublicAssetsStore.formatted($0) + " " + chain.ticker
                            } ?? "— " + chain.ticker))
                                .font(.largeTitle.weight(.semibold))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .lineLimit(1)
                                .minimumScaleFactor(0.6).privacySensitive()
                            Text(privacyHidden ? "••••" : usdBalance)
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(WalletTheme.secondary)
                            if chain == .bitcoin, let confirmed = assets.bitcoinConfirmed {
                                Divider()
                                HStack {
                                    Text("Подтверждено")
                                    Spacer()
                                    Text(privacyHidden ? "••••" : WalletPublicAssetsStore.formatted(confirmed) + " BTC")
                                        .monospacedDigit()
                                }
                                .font(.footnote)
                                .foregroundStyle(WalletTheme.secondary)
                                if let pending = assets.bitcoinPendingDelta, pending != .zero {
                                    HStack {
                                        Text("Изменение в mempool")
                                        Spacer()
                                        Text(privacyHidden ? "••••" : WalletPublicAssetsStore.formatted(pending) + " BTC")
                                            .monospacedDigit()
                                    }
                                    .font(.footnote)
                                    .foregroundStyle(WalletTheme.secondary)
                                }
                            }
                            if let failure = assets.failures[chain] {
                                Label("Баланс не удалось обновить: " + failure, systemImage: "wifi.exclamationmark")
                                    .font(.footnote)
                                    .foregroundStyle(WalletTheme.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
                    layout {
                        action("Проверить перевод", symbol: "arrow.up.right", primary: true) { onSend(chain) }
                        action("Получить", symbol: "arrow.down.left", primary: false) { onReceive() }
                    }
                    WalletMarketPanel(ticker: chain.ticker)
                    WalletCard {
                        VStack(alignment: .leading, spacing: 13) {
                            HStack {
                                Text("Адрес кошелька")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Image(systemName: "qrcode")
                                    .foregroundStyle(WalletTheme.secondary)
                            }
                            Text(address.isEmpty ? "Проверьте адрес через «Получить»" : address)
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundStyle(WalletTheme.secondary)
                                .textSelection(.enabled)
                                .privacySensitive()
                                .fixedSize(horizontal: false, vertical: true)
                            Button {
                                UIPasteboard.general.setItems([["public.utf8-plain-text": address]], options: [
                                    .localOnly: true,
                                    .expirationDate: Date().addingTimeInterval(120)
                                ])
                                UINotificationFeedbackGenerator().notificationOccurred(.success)
                            } label: {
                                Label("Копировать адрес", systemImage: "doc.on.doc")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .disabled(address.isEmpty)
                        }
                    }
                    activityCard
                    Label(LocalizedStringKey(chain.warning), systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(WalletTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(WalletTheme.ink)
        .navigationTitle(chain.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    guard !address.isEmpty else { return }
                    Task {
                        await assets.refresh(addresses: chains.addresses)
                        await history.refresh(addresses: [SpyderAddress(chain: chain, value: address)])
                    }
                } label: { Image(systemName: "arrow.clockwise") }
                .disabled(assets.loading || address.isEmpty).accessibilityLabel("Обновить")
            }
        }
        .background(WalletTheme.canvas.ignoresSafeArea())
        .task(id: address) {
            guard !address.isEmpty else { return }
            await history.refresh(addresses: [SpyderAddress(chain: chain, value: address)])
        }
    }

    private var usdBalance: String {
        guard let balance, let price = assets.prices[chain] else { return "Курс USD недоступен" }
        return "≈ $" + WalletPublicAssetsStore.formatted(balance * price, fractionDigits: 2)
    }

    private func action(_ title: String, symbol: String, primary: Bool, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(LocalizedStringKey(title), systemImage: symbol).multilineTextAlignment(.center)
        }.buttonStyle(SpyderActionButtonStyle(primary ? .primary : .secondary))
    }

    private var activityCard: some View {
        WalletCard {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Text("История операций")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if history.loading.contains(chain) { ProgressView() }
                }
                let items = Array((history.activity[chain] ?? []).prefix(5))
                if items.isEmpty && !history.loading.contains(chain) {
                    Text(history.errors[chain] == nil ? "Нет загруженных операций" : "Не удалось загрузить историю")
                        .font(.footnote)
                        .foregroundStyle(WalletTheme.secondary)
                }
                ForEach(items) { item in
                    Link(destination: item.explorerURL) {
                        HStack(spacing: 11) {
                            Image(systemName: item.state == .confirmed ? "checkmark.circle" : item.state == .pending ? "clock" : "exclamationmark.circle")
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.direction + " · " + item.symbol)
                                    .font(.subheadline.weight(.medium))
                                Text(item.timestamp?.formatted(date: .abbreviated, time: .shortened) ?? "Дата неизвестна")
                                    .font(.footnote)
                                    .foregroundStyle(WalletTheme.secondary)
                            }
                            Spacer()
                            Text(privacyHidden ? "••••" : (item.amount.map {
                                WalletPublicAssetsStore.formatted($0, fractionDigits: 6) + " " + item.symbol
                            } ?? "—"))
                                .font(.subheadline.weight(.medium))
                        }
                        .foregroundStyle(WalletTheme.ink)
                    }
                    if item.id != items.last?.id { Divider() }
                }
                if let explorer {
                    Divider()
                    Link(destination: explorer) {
                        Label("Открыть в обозревателе", systemImage: "arrow.up.right.square")
                            .font(.subheadline.weight(.semibold))
                    }
                }
            }
        }
    }
}

/// A token is identified by both chain and contract; only verified ERC-20 entries
/// can open this screen. It never implies that token signing is available.
struct WalletTokenDetailView: View {
    @AppStorage("spyder.wallet.privacyHidden") private var privacyHidden = false
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var chains: WalletChainStore
    @EnvironmentObject private var access: WalletAccess
    @EnvironmentObject private var assets: WalletPublicAssetsStore
    @EnvironmentObject private var spider: SpiderDevnetStore
    @State private var showingReceive = false
    @State private var showingSend = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var history: WalletActivityStore
    let token: WalletVerifiedToken

    private var address: String { (chains.verifiedForReceiving && chains.verifiedWalletID == access.activeWalletID) ? (chains.address(for: .ethereum) ?? "") : "" }
    private var balance: Decimal? { assets.stablecoins[token.ticker] }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(spacing: 10) {
                        WalletAssetMark(symbol: "dollarsign", ticker: token.ticker)
                        VStack(spacing: 3) {
                            Text(token.name).font(.title2.weight(.semibold))
                            Text(token.ticker + " · Ethereum ERC-20")
                                .font(.footnote)
                                .foregroundStyle(WalletTheme.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    VStack(spacing: 8) {
                        VStack(spacing: 8) {
                            Text("Баланс").font(.footnote).foregroundStyle(WalletTheme.secondary)
                            Text(privacyHidden ? "••••" : (balance.map {
                                WalletPublicAssetsStore.formatted($0, fractionDigits: 6) + " " + token.ticker
                            } ?? "— " + token.ticker))
                                .font(.largeTitle.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.65).monospacedDigit().privacySensitive()
                            if let amount = balance, let price = assets.stablecoinPrices[token.ticker] {
                                Text(privacyHidden ? "••••" : "≈ $" + WalletPublicAssetsStore.formatted(amount * price, fractionDigits: 2))
                                    .foregroundStyle(WalletTheme.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        if WalletEVMAsset(rawValue: token.ticker) != nil {
                            Button { showingSend = true } label: {
                                Label("Проверить перевод", systemImage: "arrow.up.right")
                            }.buttonStyle(SpyderActionButtonStyle(.primary))
                        }
                        Button { showingReceive = true } label: {
                            Label("Получить", systemImage: "arrow.down.left")
                        }.buttonStyle(SpyderActionButtonStyle(.secondary))
                    }
                    WalletMarketPanel(ticker: token.ticker)
                    WalletCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Сеть получения").font(.subheadline.weight(.semibold))
                            Text("Ethereum Mainnet · ERC-20")
                                .font(.footnote).foregroundStyle(WalletTheme.secondary)
                            Divider()
                            Text("Контракт токена").font(.subheadline.weight(.semibold))
                            Text(token.contract)
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundStyle(WalletTheme.secondary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Адрес получения").font(.subheadline.weight(.semibold))
                            Text(address.isEmpty ? "Проверьте адрес через «Получить»" : address)
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundStyle(WalletTheme.secondary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .privacySensitive()
                        }
                    }
                    WalletCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("История операций")
                                .font(.subheadline.weight(.semibold))
                            let entries = Array((history.activity[.ethereum] ?? [])
                                .filter { $0.symbol == token.ticker }.prefix(5))
                            if entries.isEmpty {
                                Text("Нет загруженных операций. История токена может быть неполной.")
                                    .font(.footnote)
                                    .foregroundStyle(WalletTheme.secondary)
                            }
                            ForEach(entries) { item in
                                Link(destination: item.explorerURL) {
                                    HStack {
                                        Image(systemName: "arrow.left.arrow.right")
                                        Text(item.direction)
                                            .font(.subheadline.weight(.medium))
                                        Spacer()
                                        Text(privacyHidden ? "••••" : (item.amount.map {
                                            WalletPublicAssetsStore.formatted($0, fractionDigits: 6) + " " + token.ticker
                                        } ?? "—"))
                                            .font(.subheadline.weight(.medium))
                                            .monospacedDigit()
                                    }
                                    .foregroundStyle(WalletTheme.ink)
                                }
                            }
                        }
                    }
                    Label("Принимай только " + token.ticker + " в сети Ethereum ERC-20. Для будущей отправки понадобится ETH на комиссию.", systemImage: "exclamationmark.shield")
                        .font(.footnote)
                        .foregroundStyle(WalletTheme.secondary)
                }
                .foregroundStyle(WalletTheme.ink)
                .padding(20)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
            .background(WalletTheme.canvas.ignoresSafeArea())
            .navigationTitle(token.ticker)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Готово") { dismiss() } } }
        }
        .sheet(isPresented: $showingSend) {
            if let asset = WalletEVMAsset(rawValue: token.ticker) {
                WalletSendFlowView(preselected: .ethereum, preselectedAsset: asset)
            }
        }
        .sheet(isPresented: $showingReceive) {
            WalletReceiveView(preselected: .ethereum, tokenTicker: token.ticker)
                .environmentObject(chains)
                .environmentObject(spider)
        }
    }
}
