import SwiftUI
import UIKit

/// Wallet-only presentation. All financial values come from verified store responses;
/// absent balances and prices are never replaced with plausible sample numbers.
private enum WalletHomeSection: String {
    case assets, cryptocurrencies
}

private struct WalletMarketSelection: Identifiable {
    let ticker: String
    var id: String { ticker }
}

struct WalletHomeView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .largeTitle) private var balanceSize: CGFloat = 48
    @EnvironmentObject private var chains: WalletChainStore
    @EnvironmentObject private var access: WalletAccess
    @EnvironmentObject private var publicAssets: WalletPublicAssetsStore
    @EnvironmentObject private var market: WalletMarketStore
    @EnvironmentObject private var live: WalletLiveMarketStore
    @EnvironmentObject private var history: WalletActivityStore
    @EnvironmentObject private var spider: SpiderDevnetStore
    @AppStorage("spyder.wallet.privacyHidden") private var privacyHidden = false
    @StateObject private var catalog = WalletCatalogStore()
    @State private var selectedSection = WalletHomeSection.assets.rawValue
    @State private var selectedToken: WalletVerifiedToken?
    @State private var expandedMarket: WalletMarketSelection?
    @State private var spdSheet: SPDWalletSheet?
    @State private var spdDetailAction: SPDWalletSheet?
    @State private var chooseSendAsset = false
    @State private var chooseReceiveAsset = false
    @State private var tronSheet: WalletTronView.Mode?
    @State private var nativeSheet: WalletNativeKind?
    @State private var pendingNetworkWallet: String?
    @State private var networkPreviewFirst = false
    private enum SPDWalletSheet: String, Identifiable {
        case settings, details, receive, send
        var id: String { rawValue }
    }
    @State private var showNetworkPortfolio = false
    let onAction: (WalletModal) -> Void
    let onActivity: () -> Void
    let onAsset: (SpyderChain) -> Void
    var onCards: (() -> Void)? = nil
    var isActive = true
    var peerDirectory: WalletPeerDirectory? = nil

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    if let peerDirectory {
                        WalletSPDPanel(store: spider, peers: peerDirectory)
                    }
                    portfolioCard
                    quickActions
                    Picker("Каталог", selection: $selectedSection) {
                        Text("Активы").tag(WalletHomeSection.assets.rawValue)
                        Text("Криптовалюты").tag(WalletHomeSection.cryptocurrencies.rawValue)
                    }.pickerStyle(.segmented)
                    if selectedSection == WalletHomeSection.cryptocurrencies.rawValue {
                        Text("Котировки · не баланс кошелька").font(.footnote).foregroundStyle(WalletTheme.secondary)
                        marketStrip
                        WalletCatalogSection(catalog: catalog)
                            .environmentObject(market)
                            .environmentObject(live)
                    } else {
                        assetsSection
                        recentSection
                    }

                }
                .padding(.horizontal, WalletTheme.pageInset)
                .padding(.top, 8)
                .padding(.bottom, 18)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
            .refreshable {
                if selectedSection == WalletHomeSection.cryptocurrencies.rawValue {
                    await catalog.refresh(force: true)
                } else {
                    await refreshWallet()
                }
            }
        }
        // Keep scrolling content below the actual iOS status-bar safe area.
        // The system navigation title belongs to WalletRootView.
        .background(WalletTheme.canvas.ignoresSafeArea())
        .fullScreenCover(item: $expandedMarket) { selection in
            WalletLiveStageView(ticker: selection.ticker)
                .environmentObject(market)
                .environmentObject(live)
        }
        .confirmationDialog("Выбрать актив для перевода", isPresented: $chooseSendAsset, titleVisibility: .visible) {
            Button("SPD · тестовая сеть") { spdSheet = spider.hasConfiguration ? .send : .settings }
            Button("TRX / USDT · TRON") { tronSheet = .send }
            Button("Bitcoin · BTC") { nativeSheet = .btc }
            Button("Solana · SOL / SPL") { nativeSheet = .sol }
            Button("Ethereum · ETH / ERC-20") { onAction(.send) }
            Button("BNB / Polygon / Arbitrum / Optimism / Base") { openNetworks() }
            Button("Отмена", role: .cancel) {}
        }
        .confirmationDialog("Выбрать сеть получения", isPresented: $chooseReceiveAsset, titleVisibility: .visible) {
            Button("SPD · тестовая сеть") { spdSheet = spider.hasConfiguration ? .receive : .settings }
            Button("TRX / USDT · TRON") { tronSheet = .receive }
            Button("Bitcoin / Ethereum / Solana") { onAction(.receive) }
            Button("Другие EVM-сети") { openNetworks() }
            Button("Отмена", role: .cancel) {}
        }
        .sheet(item: $nativeSheet) { kind in
            WalletNativeTransferView(kind: kind).environmentObject(access).spyderNativeSheetChrome()
        }
        .sheet(item: $tronSheet) { mode in
            WalletTronView(mode: mode).environmentObject(access).spyderNativeSheetChrome()
        }
        .sheet(item: $spdSheet) { route in
            Group {
            switch route {
            case .settings: SpiderDevnetSettingsView()
            case .details: spdDetails
            case .receive: WalletReceiveView(spd: true)
            case .send: WalletTransferView(isRequest: false, contact: WalletContact(id: "", name: "", handle: "", letter: "", preview: "", time: ""))
            }
            }.spyderNativeSheetChrome()
        }
        .sheet(isPresented: $showNetworkPortfolio) {
            if access.unlocked, let address = chains.address(for: .ethereum), chains.verifiedForReceiving,
               chains.verifiedWalletID == access.activeWalletID {
                WalletNetworkPortfolioView(address: address, privacyHidden: privacyHidden, walletID: access.activeWalletID, solanaAddress: chains.address(for: .solana), bitcoinAddress: chains.address(for: .bitcoin), initialRoutePreview: networkPreviewFirst)
                    .id(access.activeWalletID)
                    .environmentObject(access)
                    .spyderNativeSheetChrome()
            }
        }
        .sheet(item: $selectedToken) { token in
            WalletTokenDetailView(token: token)
                .environmentObject(chains)
                .environmentObject(publicAssets)
                .environmentObject(history)
                .environmentObject(spider)
                .spyderNativeSheetChrome()
        }
        .task(id: isActive && scenePhase == .active) {
            // The wallet stays mounted behind the other tabs; do not poll while hidden.
            guard isActive && scenePhase == .active else { return }
            await market.refreshQuotes()
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 90_000_000_000) }
                catch { break }
                guard !Task.isCancelled, isActive, scenePhase == .active else { break }
                await market.refreshQuotes()
            }
        }
        .task(id: access.activeWalletID) {
            chains.selectAccount(access.activeWalletID)
        }
        .onChange(of: access.activeWalletID) { _, _ in
            history.clear()
            nativeSheet = nil; tronSheet = nil
            spdSheet = nil
            spdDetailAction = nil
            selectedToken = nil
            showNetworkPortfolio = false
            pendingNetworkWallet = nil
        }
        .onChange(of: access.unlocked) { _, unlocked in
            if !unlocked { nativeSheet = nil; tronSheet = nil; showNetworkPortfolio = false; spdSheet = nil; spdDetailAction = nil; selectedToken = nil; pendingNetworkWallet = nil }
        }
        .onChange(of: chains.verifiedForReceiving) { _, verified in
            if !verified { showNetworkPortfolio = false }
        }
        .onChange(of: chains.verifiedWalletID) { _, verifiedID in
            if WalletNetworkPresentation.canOpen(requestedWalletID: pendingNetworkWallet,
                activeWalletID: access.activeWalletID, verifiedWalletID: verifiedID,
                verified: chains.verifiedForReceiving, unlocked: access.unlocked, visible: isActive) {
                pendingNetworkWallet = nil
                showNetworkPortfolio = true
            }
        }
        .onChange(of: chains.isLoading) { _, loading in
            if !loading && !chains.verifiedForReceiving { pendingNetworkWallet = nil }
        }
        .onChange(of: isActive) { _, active in
            if !active { nativeSheet = nil; tronSheet = nil; pendingNetworkWallet = nil; showNetworkPortfolio = false }
        }
        .onDisappear { pendingNetworkWallet = nil }
        .task(id: chains.addresses) {
            if !chains.addresses.isEmpty {
                await refreshWallet()
            }
        }
        .alert("Не удалось создать адреса", isPresented: Binding(
            get: { isActive && chains.errorMessage != nil },
            set: { if !$0 { chains.errorMessage = nil } }
        )) {
            Button("Понятно", role: .cancel) { chains.errorMessage = nil }
        } message: { Text(chains.errorMessage ?? "") }
    }

    private func refreshWallet() async {
        guard !Task.isCancelled, access.unlocked, scenePhase == .active, isActive else { return }
        let walletID = access.activeWalletID
        if spider.address != nil && spider.hasConfiguration { await spider.refresh() }
        guard !Task.isCancelled, access.unlocked, scenePhase == .active, isActive,
              walletID == access.activeWalletID, chains.publicAddressWalletID == walletID, !chains.addresses.isEmpty else { return }
        let addresses = chains.addresses
        let balanceGeneration = publicAssets.snapshotGeneration
        let activityGeneration = history.snapshotGeneration
        async let balances: Void = publicAssets.refresh(addresses: addresses, expectedGeneration: balanceGeneration)
        async let activity: Void = history.refresh(addresses: addresses, expectedGeneration: activityGeneration)
        _ = await (balances, activity)
    }

    private var portfolioCard: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                portfolioCardContent.padding(16)
            } else {
                portfolioCardContent.padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .aspectRatio(WalletTheme.financialCardAspect, contentMode: .fit)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.07, green: 0.07, blue: 0.08), in: RoundedRectangle(cornerRadius: WalletTheme.financialCardRadius, style: .continuous))
        .foregroundStyle(.white)
    }

    private var portfolioCardContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image("SpyderBrandText").resizable().renderingMode(.template).scaledToFit()
                    .frame(width: 80, height: 25).accessibilityLabel("Spyder")
                Spacer()
                Button { privacyHidden.toggle() } label: {
                    Image(systemName: privacyHidden ? "eye.slash" : "eye").frame(width: 44, height: 44)
                }.buttonStyle(.plain).accessibilityLabel(privacyHidden ? "Показать баланс" : "Скрыть баланс")
                Button { onAction(.accounts) } label: {
                    Image(systemName: "chevron.down").frame(width: 44, height: 44)
                }.buttonStyle(.plain).accessibilityLabel("Выбрать кошелёк")
            }
            Spacer(minLength: 0)
            Text("Общий баланс · USD").font(.caption).foregroundStyle(.white.opacity(0.78))
            Text(privacyHidden ? "••••••" : (publicAssets.totalUSD.map { "$" + WalletPublicAssetsStore.formatted($0, fractionDigits: 2) } ?? "—"))
                .font(.system(size: dynamicTypeSize.isAccessibilitySize ? balanceSize : min(balanceSize, 36), weight: .semibold)).monospacedDigit()
                .minimumScaleFactor(0.45).lineLimit(1).privacySensitive()
            HStack(spacing: 5) {
                if publicAssets.loading { ProgressView().tint(.white).controlSize(.mini) }
                Text(publicAssets.totalUSD == nil ? "Ожидаем данные из сетей" : publicAssets.isPartialEstimate ? "Неполная оценка портфеля" : "Оценка по текущим котировкам")
                    .font(.caption2).foregroundStyle(.white.opacity(0.78)).lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
            }
            Spacer(minLength: 0)
            HStack {
                Text(access.activeAccountName).font(.caption.weight(.medium)).lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                Spacer(minLength: 4)
                if let address = chains.address(for: .ethereum) {
                    Text(privacyHidden ? "••••" : "ETH · ••" + String(address.suffix(4))).font(.caption2.monospaced()).privacySensitive()
                } else { Text("Адрес не загружен").font(.caption2) }
            }
        }
    }

    // The route is opened only for the same authenticated wallet, including after derivation.
    private func openNetworks(preview: Bool = false) {
        guard isActive, access.unlocked, !chains.isLoading else { return }
        networkPreviewFirst = preview
        if access.unlocked && chains.verifiedForReceiving && chains.verifiedWalletID == access.activeWalletID {
            showNetworkPortfolio = true
        } else {
            pendingNetworkWallet = access.activeWalletID
            chains.activate()
        }
    }

    private var marketStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Рынок")
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                Text(live.ticks.values.contains(where: { $0.isFresh() })
                     ? NSLocalizedString("LIVE · Coinbase / CoinGecko 24ч", comment: "")
                     : NSLocalizedString("CoinGecko · USD", comment: ""))
                    .font(.footnote)
                    .foregroundStyle(WalletTheme.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 9) {
                    ForEach([SpyderChain.bitcoin, .ethereum, .solana]) { chain in
                        Button { expandedMarket = WalletMarketSelection(ticker: chain.ticker) } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(chain.ticker)
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(WalletTheme.secondary)
                                Text(live.tick(chain.ticker).map { WalletMarketFormatting.price($0.usdPrice) } ?? market.quote(chain.ticker).flatMap { $0.isStale() ? nil : WalletMarketFormatting.price($0.usdPrice) } ?? "—")
                                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(WalletTheme.ink)
                                WalletMarketChangeView(ticker: chain.ticker)
                            }
                            .frame(minWidth: 110, alignment: .leading)
                            .padding(14)
                            .background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Открыть live-график " + chain.name)
                    }
                }
            }
            if let error = market.quoteError {
                Label(error, systemImage: "wifi.exclamationmark")
                    .font(.footnote)
                    .foregroundStyle(WalletTheme.secondary)
            }
        }
    }

    private var quickActions: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: dynamicTypeSize.isAccessibilitySize ? 2 : 4)
        return SpyderNativeControlGroup(spacing: 8) {
            LazyVGrid(columns: columns, spacing: 14) {
                actionButton("Отправить", symbol: "arrow.up.right", primary: true) { chooseSendAsset = true }
                actionButton("Получить", symbol: "arrow.down.left", primary: false) { chooseReceiveAsset = true }
                actionButton("Обмен · расчёт", symbol: "arrow.left.arrow.right", primary: false) { openNetworks(preview: true) }
                    .disabled(chains.isLoading)
                    .accessibilityHint("Только расчёт маршрута, без отправки средств")
                actionButton("История", symbol: "clock.arrow.circlepath", primary: false, action: onActivity)
            }
        }
    }

    private func actionButton(_ title: String, symbol: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                if primary {
                    Image(systemName: symbol)
                        .font(.title3.weight(.medium))
                        .frame(width: 50, height: 50)
                        .foregroundStyle(WalletTheme.contrast)
                        .background(WalletTheme.accent, in: Circle())
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: symbol)
                        .font(.title3.weight(.medium))
                        .frame(width: 50, height: 50)
                        .foregroundStyle(WalletTheme.ink)
                        .spyderControlGlass()
                        .accessibilityHidden(true)
                }
                Text(LocalizedStringKey(title)).font(.caption.weight(.medium))
                    .foregroundStyle(WalletTheme.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .top)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var assetsSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Мои активы").font(.headline)
                Spacer()
                Button { openNetworks() } label: {
                    Label("Сети", systemImage: "slider.horizontal.3")
                        .font(.subheadline).foregroundStyle(WalletTheme.accentText)
                        .frame(minHeight: 44)
                }.buttonStyle(.plain).disabled(chains.isLoading)
            }
            if peerDirectory == nil { spdAssetEntry; assetDivider }
            Button { tronSheet = .portfolio } label: {
                HStack(spacing: 12) {
                    Image(systemName: "circle.hexagongrid").font(.title2).frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("TRON").font(.headline)
                        Text("TRX · USDT TRC-20 · отдельные балансы").font(.caption).foregroundStyle(WalletTheme.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(WalletTheme.secondary)
                }.foregroundStyle(WalletTheme.ink).frame(minHeight: 56)
            }.buttonStyle(.plain)
            assetDivider
            if chains.addresses.isEmpty {
                WalletCard {
                    VStack(alignment: .leading, spacing: 14) {
                        Label("Открыть адреса кошелька", systemImage: "key.horizontal")
                            .font(.system(size: 16, weight: .semibold))
                        Text("Подтверди Face ID или код устройства, чтобы показать адреса и загрузить балансы.")
                            .font(.footnote)
                            .foregroundStyle(WalletTheme.secondary)
                        Button { chains.activate() } label: {
                            HStack {
                                if chains.isLoading { ProgressView().tint(WalletTheme.contrast) }
                                Text(chains.isLoading ? "Открываем…" : "Открыть адреса")
                            }.spyderPrimaryButton()
                        }
                        .disabled(chains.isLoading)
                    }
                }
            }
            VStack(spacing: 0) {
                    ForEach([SpyderChain.bitcoin, .ethereum, .solana]) { chain in
                        Button { onAsset(chain) } label: { nativeRow(chain) }
                            .buttonStyle(.plain)
                        assetDivider
                    }
                    ForEach(WalletTokenCatalog.ethereumERC20) { token in
                        Button { selectedToken = token } label: { tokenRow(token) }
                            .buttonStyle(.plain)
                        if token.id != WalletTokenCatalog.ethereumERC20.last?.id { assetDivider }
                    }
                }
                if publicAssets.updatedAt != nil && (publicAssets.isPartialEstimate || !publicAssets.failures.isEmpty || !publicAssets.stablecoinFailures.isEmpty) {
                    Label("Часть балансов или курсов пока недоступна. Пустое значение не означает ноль.", systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(WalletTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
        }
    }

    private var assetDivider: some View {
        Divider().padding(.leading, 59)
    }

    private func nativeRow(_ chain: SpyderChain) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            WalletAssetMark(symbol: chain.symbol, ticker: chain.ticker)
            VStack(alignment: .leading, spacing: 3) {
                Text(chain.name)
                    .font(.subheadline.weight(.semibold))
                HStack(spacing: 5) {
                    Text(chain.ticker)
                        .font(.footnote)
                        .foregroundStyle(WalletTheme.secondary)
                    WalletMarketChangeView(ticker: chain.ticker)
                }
            }
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 4) }
            VStack(alignment: .trailing, spacing: 4) {
                Text(privacyHidden ? "••••" : nativeUSD(chain))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                Text(privacyHidden ? "••••" : (publicAssets.balances[chain].map {
                    WalletPublicAssetsStore.formatted($0, fractionDigits: 7) + " " + chain.ticker
                } ?? "— " + chain.ticker))
                    .font(.footnote)
                    .foregroundStyle(WalletTheme.secondary)
                    .monospacedDigit()
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(WalletTheme.secondary)
        }
        .foregroundStyle(WalletTheme.ink)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func tokenRow(_ token: WalletVerifiedToken) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            WalletAssetMark(symbol: "dollarsign", ticker: token.ticker)
            VStack(alignment: .leading, spacing: 3) {
                Text(token.name).font(.subheadline.weight(.semibold))
                HStack(spacing: 5) {
                    Text("ERC-20")
                        .font(.footnote).foregroundStyle(WalletTheme.secondary)
                    WalletMarketChangeView(ticker: token.ticker)
                }
            }
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 4) }
            VStack(alignment: .trailing, spacing: 4) {
                Text(privacyHidden ? "••••" : tokenUSD(token.ticker))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                Text(privacyHidden ? "••••" : (publicAssets.stablecoins[token.ticker].map {
                    WalletPublicAssetsStore.formatted($0, fractionDigits: 6) + " " + token.ticker
                } ?? "— " + token.ticker))
                    .font(.footnote)
                    .foregroundStyle(WalletTheme.secondary)
                    .monospacedDigit()
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(WalletTheme.secondary)
        }
        .foregroundStyle(WalletTheme.ink)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func chainNetwork(_ chain: SpyderChain) -> String {
        switch chain {
        case .ethereum: "Ethereum"
        case .solana: "Solana"
        case .bitcoin: "Bitcoin"
        }
    }

    private func nativeUSD(_ chain: SpyderChain) -> String {
        guard let balance = publicAssets.balances[chain], let price = publicAssets.prices[chain] else { return "—" }
        return "$" + WalletPublicAssetsStore.formatted(balance * price, fractionDigits: 2)
    }

    private func tokenUSD(_ ticker: String) -> String {
        guard let balance = publicAssets.stablecoins[ticker], let price = publicAssets.stablecoinPrices[ticker] else { return "—" }
        return "$" + WalletPublicAssetsStore.formatted(balance * price, fractionDigits: 2)
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Последние операции")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("Все") { onActivity() }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(WalletTheme.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("Открыть всю историю операций")
            }
            .foregroundStyle(WalletTheme.ink)
            WalletCard {
                if history.recent.isEmpty {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 19))
                            .foregroundStyle(WalletTheme.secondary)
                            .frame(width: 43, height: 43)
                            .background(WalletTheme.canvas, in: Circle())
                        VStack(alignment: .leading, spacing: 5) {
                            Text(history.loading.isEmpty ? "Нет загруженных операций" : "Обновляем историю…")
                                .font(.system(size: 15, weight: .semibold))
                            Text(history.loading.isEmpty ? "Открой историю для проверки сетей и статуса загрузки." : "Получаем последние подтверждения из сетей.")
                                .font(.footnote)
                                .foregroundStyle(WalletTheme.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(spacing: 0) {
                        if !history.errors.isEmpty {
                            Label("Часть истории может быть устаревшей", systemImage: "wifi.exclamationmark")
                                .font(.caption).foregroundStyle(WalletTheme.secondary)
                        }
                        ForEach(Array(history.recent.prefix(3))) { item in
                            Link(destination: item.explorerURL) {
                                HStack(spacing: 12) {
                                    Image(systemName: item.state == .confirmed ? "checkmark" : item.state == .pending ? "clock" : "exclamationmark.circle")
                                        .font(.system(size: 16, weight: .semibold))
                                        .frame(width: 42, height: 42)
                                        .background(WalletTheme.canvas, in: Circle())
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.direction + " · " + item.symbol)
                                            .font(.subheadline.weight(.semibold))
                                        Text(item.state == .confirmed ? "Подтверждено" : item.state == .pending ? "Ожидание" : "Ошибка")
                                            .font(.caption).foregroundStyle(WalletTheme.secondary)
                                        Text(item.timestamp?.formatted(date: .abbreviated, time: .shortened) ?? "Дата неизвестна")
                                            .font(.footnote)
                                            .foregroundStyle(WalletTheme.secondary)
                                    }
                                    Spacer(minLength: 3)
                                    Text(privacyHidden ? "••••" : (item.amount.map {
                                        WalletPublicAssetsStore.formatted($0, fractionDigits: 6) + " " + item.symbol
                                    } ?? "—"))
                                        .font(.footnote.weight(.semibold))
                                        .monospacedDigit()
                                }
                                .foregroundStyle(WalletTheme.ink)
                                .padding(.vertical, 8)
                            }.accessibilityHint("Открыть в обозревателе")
                            if item.id != history.recent.prefix(3).last?.id { Divider() }
                        }
                    }
                }
            }
        }
    }

    private var spdAssetEntry: some View {
        Button { spdSheet = spider.hasConfiguration ? .details : .settings } label: {
            HStack(spacing: 12) {
                Image("SpyderLaunchLogo").resizable().scaledToFit().padding(7)
                    .frame(width: 40, height: 40).background(WalletTheme.surface, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Spyder Network").font(.subheadline.weight(.semibold))
                    Text("SPD · тестовая сеть").font(.footnote).foregroundStyle(WalletTheme.secondary)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(privacyHidden ? "••••" : (spider.connected ? spider.balanceText + " SPD" : "— SPD"))
                        .font(.subheadline.weight(.semibold).monospacedDigit()).privacySensitive()
                    Text(spider.pendingForAddress != nil ? "Есть перевод в ожидании" :
                         (spider.connected ? "Подключено" : (spider.hasConfiguration ? "Не проверено" : "Подключить SPD")))
                        .font(.caption).foregroundStyle(WalletTheme.secondary)
                }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(WalletTheme.secondary)
            }
            .foregroundStyle(WalletTheme.ink).frame(minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityHint("Открыть тестовый актив Spyder Network")
    }

    private var spdDetails: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    spdBalanceAndActions
                    spdPendingStatus
                    spdActivitySection
                    Text("Тестовые SPD не имеют денежной стоимости.").font(.footnote).foregroundStyle(WalletTheme.secondary)
                }.padding(WalletTheme.pageInset).foregroundStyle(WalletTheme.ink)
            }.background(WalletTheme.canvas)
                .navigationTitle("SPD · Devnet").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Готово") { spdSheet = nil } } }
        }
        .sheet(item: $spdDetailAction) { action in
            switch action {
            case .send: WalletTransferView(isRequest: false, contact: WalletContact(id: "", name: "", handle: "", letter: "", preview: "", time: ""))
            case .receive: WalletReceiveView(spd: true)
            case .settings: SpiderDevnetSettingsView()
            case .details: EmptyView()
            }
        }
        .onDisappear { spdDetailAction = nil }
    }

    @ViewBuilder private var spdBalanceAndActions: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Тестовый баланс").font(.subheadline).foregroundStyle(WalletTheme.secondary)
            Text(privacyHidden ? "•••• SPD" : (spider.connected ? spider.balanceText + " SPD" : "— SPD"))
                .font(.largeTitle.bold()).monospacedDigit().privacySensitive()
            Label(spider.connected ? "Блок \(spider.certifiedHeight ?? 0) · подтверждено шлюзом" : "Нет свежего подтверждения", systemImage: spider.connected ? "checkmark.seal" : "wifi.exclamationmark")
                .font(.footnote).foregroundStyle(WalletTheme.secondary)
            if let date = spider.refreshedAt { Text("Обновлено: \(date.formatted(date: .omitted, time: .standard))").font(.caption).foregroundStyle(WalletTheme.secondary) }
            if let address = spider.address {
                Text(address).font(.footnote.monospaced()).textSelection(.enabled).privacySensitive()
            }
        }
        Button {
            if spider.address == nil { spider.selectAccount(access.activeWalletID); spider.deriveAddress() }
            else { Task { await spider.refresh() } }
        } label: {
            HStack {
                if spider.refreshing || spider.busy { ProgressView() }
                Text(spider.address == nil ? "Открыть адрес" : "Обновить баланс")
            }
        }.buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(spider.refreshing || spider.busy)
        if spider.address != nil {
            let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Button { spdDetailAction = .send } label: {
                    Label("Отправить", systemImage: "arrow.up.right")
                }.buttonStyle(SpyderActionButtonStyle(.primary))
                Button { spdDetailAction = .receive } label: {
                    Label("Получить", systemImage: "arrow.down.left")
                }.buttonStyle(SpyderActionButtonStyle(.secondary))
            }
        }
        Button { spdDetailAction = .settings } label: {
            Label("Настройки сети", systemImage: "gearshape").frame(minHeight: 44)
        }.buttonStyle(.plain)
    }

    @ViewBuilder private var spdPendingStatus: some View {
        if let pending = spider.pendingForAddress {
            WalletCard {
                VStack(alignment: .leading, spacing: 10) {
                    Label(pending.queued ? "Ожидает финализации" : "Статус отправки неизвестен", systemImage: "clock").font(.headline)
                    Text(privacyHidden ? "•••• SPD" : SpiderDevnetStore.displayAmount(pending.amountAtomic) + " SPD")
                    Text(pending.id).font(.caption.monospaced()).textSelection(.enabled)
                    if pending.signed != nil {
                        Button("Повторить доставку той же транзакции") {
                            Task { do { try await spider.retryPending() } catch { spider.error = error.localizedDescription } }
                        }.buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(spider.sending || spider.refreshing || !spider.connected)
                    }
                    Text("Не создавай новый перевод, пока этот не разрешён.").font(.footnote).foregroundStyle(WalletTheme.secondary)
                }
            }
        } else if spider.latestExpired != nil {
            Label("Срок перевода истёк. Транзакция не подтверждена.", systemImage: "clock.badge.exclamationmark").foregroundStyle(WalletTheme.secondary)
        } else if let confirmed = spider.latestConfirmed {
            Label("Перевод подтверждён в блоке \(confirmed.height)", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
        }
        if let error = spider.error { Text(error).font(.footnote).foregroundStyle(.red) }
    }

    @ViewBuilder private var spdActivitySection: some View {
        Text("Операции").font(.title2.bold())
        if !spider.connected { Text("История может быть устаревшей.").font(.footnote).foregroundStyle(WalletTheme.secondary) }
        if spider.activities.isEmpty { Text(spider.connected ? "Подтверждённых переводов пока нет" : "Подключи сеть и обнови данные").foregroundStyle(WalletTheme.secondary) }
        ForEach(spider.activities) { entry in
            let outgoing = entry.transaction.payload.sender == spider.address
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label(outgoing ? "Отправлено" : "Получено", systemImage: outgoing ? "arrow.up.right" : "arrow.down.left")
                    Spacer()
                    Text(privacyHidden ? "••••" : SpiderDevnetStore.displayAmount(entry.transaction.payload.amount) + " SPD").monospacedDigit()
                }.font(.subheadline.weight(.semibold))
                Text("Блок \(entry.height) · \(entry.id)").font(.caption.monospaced()).foregroundStyle(WalletTheme.secondary).textSelection(.enabled)
                Divider()
            }
        }
    }

}

struct WalletActivityView: View {
    @AppStorage("spyder.wallet.privacyHidden") private var privacyHidden = false
    @EnvironmentObject private var history: WalletActivityStore
    @EnvironmentObject private var transfers: WalletUSDTTransferStore
    @EnvironmentObject private var access: WalletAccess
    @EnvironmentObject private var chains: WalletChainStore
    @EnvironmentObject private var spider: SpiderDevnetStore
    @State private var chainFilter = "all"
    @State private var statusFilter = "all"
    @State private var selectedActivity: WalletChainActivity?
    @Environment(\.scenePhase) private var activityScenePhase
    let onBack: () -> Void

    private var selectedChains: [SpyderChain] {
        SpyderChain.allCases.filter { chainFilter == "all" || $0.rawValue == chainFilter }
    }

    private func visibleEntries(_ chain: SpyderChain) -> [WalletChainActivity] {
        (history.activity[chain] ?? [])
            .filter { statusFilter == "all" || $0.state.rawValue == statusFilter }
            .sorted { ($0.timestamp ?? .distantPast) > ($1.timestamp ?? .distantPast) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("История операций")
                        .font(.largeTitle.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    DisclosureGroup("Источники и полнота истории") {
                        Text("Mainnet: публичные API могут показывать неполную историю. Для Solana суммы неизвестны, пока не обработаны изменения балансов транзакций.")
                            .font(.footnote).foregroundStyle(WalletTheme.secondary)
                    }.font(.footnote).foregroundStyle(WalletTheme.secondary)
                }
                HStack {
                    Picker("Сеть", selection: $chainFilter) {
                        Text("Все сети").tag("all")
                        Text("SPD · Devnet").tag("spd")
                        ForEach(SpyderChain.allCases) { chain in
                            Text(chain.name).tag(chain.rawValue)
                        }
                    }
                    Divider().frame(height: 20)
                    Picker("Статус", selection: $statusFilter) {
                        Text("Все операции").tag("all")
                        Text("Подтверждено").tag(WalletChainActivity.State.confirmed.rawValue)
                        Text("Ожидание").tag(WalletChainActivity.State.pending.rawValue)
                        Text("Ошибка").tag(WalletChainActivity.State.failed.rawValue)
                    }
                }
                .pickerStyle(.menu)
                .font(.subheadline)
                .frame(minHeight: 44)
                if (chainFilter == "all" || chainFilter == SpyderChain.ethereum.rawValue), access.unlocked {
                    let local = transfers.records.filter { record in
                        guard record.isStandalone, record.walletID == access.activeWalletID, record.stage != .prepared else { return false }
                        if statusFilter == "all" { return true }
                        if statusFilter == WalletChainActivity.State.confirmed.rawValue { return record.stage == .confirmed && record.final }
                        if statusFilter == WalletChainActivity.State.failed.rawValue { return record.permitsRetry }
                        return !record.final
                    }.sorted { $0.submittedAt > $1.submittedAt }
                    if !local.isEmpty {
                        Text("Локальный журнал отправки · Ethereum").font(.headline)
                        Text("Записи могут также отображаться в истории провайдера.").font(.caption).foregroundStyle(WalletTheme.secondary)
                        ForEach(local) { record in
                            WalletDirectTransferStatusView(record: record, privacyHidden: privacyHidden)
                            Divider()
                        }
                    }
                }
                ForEach(selectedChains) { chain in
                    VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text(chain.name).font(.headline)
                                Spacer()
                                if let date = history.updatedAt[chain] {
                                    Text(date.formatted(date: .omitted, time: .shortened))
                                        .font(.caption).foregroundStyle(WalletTheme.secondary)
                                }
                            }
                            if let error = history.errors[chain] {
                                Label("Провайдер недоступен: " + error, systemImage: "wifi.exclamationmark")
                                    .font(.footnote).foregroundStyle(WalletTheme.secondary)
                            }
                            if history.loading.contains(chain) { HStack { ProgressView().controlSize(.small); Text("Загрузка…").font(.footnote) } }
                            let entries = visibleEntries(chain)
                            if entries.isEmpty && !history.loading.contains(chain) {
                                Text(history.errors[chain] != nil ? "Данные могут быть устаревшими" :
                                     (statusFilter == "all" ? "Нет записей в доступном диапазоне" : "По выбранному статусу операций нет"))
                                    .font(.footnote).foregroundStyle(WalletTheme.secondary)
                            }
                            ForEach(entries) { item in
                                Button { selectedActivity = item } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: item.state == .confirmed ? "checkmark.circle" : item.state == .pending ? "clock" : "exclamationmark.circle")
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(item.direction).font(.subheadline.weight(.semibold))
                                            Text(item.timestamp?.formatted(date: .abbreviated, time: .shortened) ?? "Дата неизвестна")
                                                .font(.caption).foregroundStyle(WalletTheme.secondary)
                                        }
                                        Spacer()
                                        Text(privacyHidden ? "••••" : (item.amount.map { WalletPublicAssetsStore.formatted($0, fractionDigits: 6) + " " + item.symbol } ?? "—"))
                                            .font(.caption.monospacedDigit())
                                        Image(systemName: "chevron.right").font(.caption)
                                    }.frame(minHeight: 50).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Divider()
                            }
                        }
                        .padding(.vertical, 8)
                }
                if chainFilter == "all" || chainFilter == "spd" {
                    Text("Spider Chain · Devnet").font(.headline)
                    VStack(alignment: .leading, spacing: 10) {
                            if !spider.connected { Text("Нет свежего подтверждения SPD").font(.footnote).foregroundStyle(WalletTheme.secondary) }
                            if statusFilter == "all" || statusFilter == WalletChainActivity.State.pending.rawValue, let pending = spider.pendingForAddress {
                                Label("В ожидании · " + (privacyHidden ? "••••" : SpiderDevnetStore.displayAmount(pending.amountAtomic) + " SPD"), systemImage: "clock")
                            }
                            if statusFilter == "all" || statusFilter == WalletChainActivity.State.confirmed.rawValue {
                                if spider.activities.isEmpty { Text("Нет загруженных подтверждённых операций SPD.").font(.footnote) }
                                ForEach(spider.activities) { entry in
                                    let outgoing = entry.transaction.payload.sender == spider.address
                                    Label((outgoing ? "Отправлено · " : "Получено · ") + (privacyHidden ? "••••" : SpiderDevnetStore.displayAmount(entry.transaction.payload.amount) + " SPD"), systemImage: outgoing ? "arrow.up.right" : "arrow.down.left")
                                        .font(.subheadline)
                                    Text("Блок \(entry.height) · \(entry.id.prefix(14))…").font(.caption.monospaced())
                                }
                            }
                        }
                        .padding(.vertical, 8)
                }
            }
            .foregroundStyle(WalletTheme.ink).padding(20)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .sheet(item: $selectedActivity) { item in
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        VStack(spacing: 12) {
                            Image(systemName: item.state == .confirmed ? "checkmark.circle" : item.state == .pending ? "clock" : "exclamationmark.circle")
                                .font(.system(size: 52, weight: .light)).foregroundStyle(item.state == .confirmed ? Color.green : WalletTheme.ink)
                            Text(privacyHidden ? "••••" : (item.amount.map { WalletPublicAssetsStore.formatted($0, fractionDigits: 6) + " " + item.symbol } ?? "—"))
                                .font(.largeTitle.weight(.semibold)).monospacedDigit().privacySensitive()
                            Text(item.state == .confirmed ? "Подтверждено" : item.state == .pending ? "Ожидание" : "Ошибка").font(.headline)
                        }.frame(maxWidth: .infinity).padding(.vertical, 20)
                        WalletCard {
                            VStack(alignment: .leading, spacing: 14) {
                                LabeledContent("Сеть", value: item.chain.name)
                                Divider()
                                LabeledContent("Тип", value: item.direction)
                                Divider()
                                LabeledContent("Дата", value: item.timestamp?.formatted(date: .abbreviated, time: .shortened) ?? "Неизвестна")
                                Divider()
                                Text("Хеш операции").font(.caption).foregroundStyle(WalletTheme.secondary)
                                Text(item.hash).font(.footnote.monospaced()).textSelection(.enabled).privacySensitive()
                            }
                        }
                        Link(destination: item.explorerURL) { Label("Открыть в обозревателе сети", systemImage: "arrow.up.right.square") }
                            .buttonStyle(SpyderActionButtonStyle(.secondary))
                        Text("Статус получен из публичного источника истории; данные могут быть неполными или устаревшими.").font(.footnote).foregroundStyle(WalletTheme.secondary)
                    }.padding(WalletTheme.pageInset).frame(maxWidth: 620).frame(maxWidth: .infinity)
                }.background(WalletTheme.canvas).foregroundStyle(WalletTheme.ink)
                    .navigationTitle("Транзакция").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { selectedActivity = nil } } }
            }.privacySensitive().modifier(SIDPrivacyShield())
        }
        .onChange(of: chains.addresses) { _, _ in selectedActivity = nil }
        .onChange(of: activityScenePhase) { _, phase in if phase == .background { selectedActivity = nil } }
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: onBack) {
                    Image(systemName: "chevron.backward")
                }
                .accessibilityLabel("Назад")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await history.refresh(addresses: chains.addresses); await spider.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("Обновить")
                .disabled(!history.loading.isEmpty)
            }
        }
        .background(WalletTheme.canvas.ignoresSafeArea())
        .refreshable { await history.refresh(addresses: chains.addresses); await spider.refresh() }
        .task(id: chains.addresses) { await history.refresh(addresses: chains.addresses) }
    }
}
