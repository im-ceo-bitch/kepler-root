import SwiftUI

/// Financial workspace has its own stores and authorization. RootStore, RootIdentity,
/// TreasuryVault and administrative API credentials are deliberately not injected.
@MainActor
struct PersonalWalletWorkspace: View {
    let peers: WalletPeerDirectory
    init(peers: WalletPeerDirectory) { self.peers = peers }
    private enum Page: Hashable { case profile, accounts, security, addressBook, activity, settings, asset(SpyderChain) }
    @ObservedObject private var access = WalletAccess.rootShared
    @StateObject private var chains = WalletChainStore()
    @StateObject private var assets = WalletPublicAssetsStore()
    @StateObject private var market = WalletMarketStore()
    @StateObject private var live = WalletLiveMarketStore()
    @ObservedObject private var transfers = WalletUSDTTransferStore.rootShared
    @StateObject private var history = WalletActivityStore()
    @StateObject private var addressBook = WalletAddressBookStore()
    @ObservedObject private var spider = SpiderDevnetStore.personalShared
    // Compatibility dependency for the existing ETH send view. The retired transport
    // is disabled by SpyderMessengerCutoverPolicy; never refresh or register chat.
    @StateObject private var chat = SpyderChatStore(persistsSelection: false)
    @Environment(\.scenePhase) private var phase
    @AppStorage("spyder.wallet.appearance") private var appearance = WalletAppearance.system.rawValue
    @AppStorage("spyder.wallet.language") private var language = "ru"
    @State private var path: [Page] = []
    @State private var modal: WalletModal?
    @State private var selectedChain: SpyderChain?
    private var ready: Bool { access.unlocked && access.financialServiceReady }
    private var taskKey: String { "\(phase == .active)-\(ready)-\(access.activeWalletID)" }

    var body: some View {
        content
            .environmentObject(access)
            .environmentObject(chains)
            .environmentObject(assets)
            .environmentObject(market)
            .environmentObject(live)
            .environmentObject(transfers)
            .environmentObject(history)
            .environmentObject(addressBook)
            .environmentObject(spider)
            .environmentObject(chat)
            .environment(\.locale, Locale(identifier: language))
            .preferredColorScheme((WalletAppearance(rawValue: appearance) ?? .system).colorScheme)
            .tint(WalletTheme.ink)
            .task(id: taskKey) {
                guard phase == .active, ready else { return }
                await live.run()
            }
            .task(id: taskKey) { await pollTransactions() }
            .onReceive(market.$quotes) { if ready { assets.applyMarketQuotes($0) } }
            .onChange(of: access.activeWalletID) { _, _ in resetSnapshots(); selectAccount(); modal = nil }
            .onChange(of: ready) { _, value in
                if value { selectAccount() }
                else { resetSnapshots(); modal = nil; path = [] }
            }
            .onChange(of: phase) { _, next in
                if next == .background {
                    access.suspendForBackground()
                    resetSnapshots(); modal = nil; path = []
                } else if next == .active {
                    access.resumeAfterBackground()
                    if ready { selectAccount() }
                }
            }
            .onAppear { if ready { selectAccount() } }
            .onDisappear {
                // The host unmounts the UI on tab change, not the session or
                // transaction coordinator. Honor the optional presentation lock;
                // always cancel pending authorization and redact stale snapshots.
                access.suspendForBackground()
                resetSnapshots(); modal = nil; path = []
            }
            .overlay {
                if phase != .active {
                    WalletTheme.canvas.ignoresSafeArea().overlay {
                        Label("Spyder Wallet", systemImage: "lock.shield").font(.headline)
                    }.accessibilityHidden(true)
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch WalletSessionPolicy.route(hasWallet: access.hasWallet, unlocked: access.unlocked, finishingSetup: access.finishingSetup) {
        case .onboarding: WalletOnboardingView()
        case .unlock: WalletUnlockView()
        case .home:
            if ready { walletNavigation }
            else {
                VStack(spacing: 16) {
                    Image(systemName: "lock.shield").font(.largeTitle)
                    Text("Финансовый доступ не активирован").font(.headline)
                    Text("Восстановите доступ отдельно. Административный ключ Root не заменяет ключ кошелька.")
                        .font(.footnote).multilineTextAlignment(.center)
                    if access.canActivateFinancialService {
                        Button("Активировать кошелёк") { Task { await access.activateFinancialService() } }
                            .buttonStyle(SpyderActionButtonStyle()).disabled(access.activatingFinancialService)
                    }
                    if let error = access.errorMessage { Text(error).font(.caption).foregroundStyle(.secondary) }
                    Button("Заблокировать") { access.lock() }
                }.padding(24)
            }
        }
    }

    private var walletNavigation: some View {
        NavigationStack(path: $path) {
            WalletHomeView(onAction: { action in
                selectedChain = nil
                switch action {
                case .send, .receive, .accounts, .security, .addressBook, .devnetTransfer: modal = action
                case .profile: path.append(.profile)
                case .touch, .request: break // no chat or demo request routes in Root
                }
            }, onActivity: { path.append(.activity) }, onAsset: { path.append(.asset($0)) }, isActive: path.isEmpty, peerDirectory: peers)
            .navigationTitle("Spider Wallet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { path.append(.profile) } label: { Image(systemName: "person.crop.circle") }
                        .accessibilityLabel("Управление кошельком")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { path.append(.settings) } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Настройки кошелька")
                    Button { access.lock() } label: { Image(systemName: "lock.fill") }
                        .accessibilityLabel("Заблокировать только кошелёк")
                }
            }
            .navigationDestination(for: Page.self) { page in
                destination(page).toolbar(.hidden, for: .tabBar).navigationBarTitleDisplayMode(.inline)
            }
        }
        .sheet(item: $modal) { action in
            modalContent(action).spyderNativeSheetChrome()
        }
    }

    @ViewBuilder private func destination(_ page: Page) -> some View {
        switch page {
        case .profile:
            SpyderWalletProfilePage(onAccounts: { path.append(.accounts) }, onSecurity: { path.append(.security) },
                onAddressBook: { path.append(.addressBook) }, onActivity: { path.append(.activity) },
                onSettings: { path.append(.settings) }, onReceive: { selectedChain = nil; modal = .receive })
        case .accounts: WalletAccountsView(embedded: true)
        case .security: WalletSecurityCenterView()
        case .addressBook: WalletAddressBookView()
        case .activity: WalletActivityView(onBack: { if !path.isEmpty { path.removeLast() } })
        case .settings: WalletSettingsView()
        case .asset(let chain):
            WalletAssetDetailView(chain: chain, onSend: { selectedChain = $0; modal = .send },
                                  onReceive: { selectedChain = chain; modal = .receive })
        }
    }

    @ViewBuilder private func modalContent(_ action: WalletModal) -> some View {
        switch action {
        case .send:
            if let selectedChain, selectedChain != .ethereum {
                WalletNativeTransferView(kind: selectedChain == .bitcoin ? .btc : .sol)
            } else { WalletSendFlowView(preselected: selectedChain) }
        case .receive:
            WalletReceiveView(preselected: selectedChain ?? .ethereum).presentationDetents([.medium, .large])
        case .accounts: WalletAccountsView()
        case .security: NavigationStack { WalletSecurityCenterView() }
        case .addressBook: NavigationStack { WalletAddressBookView() }
        case .devnetTransfer:
            WalletTransferView(isRequest: false, contact: WalletContact(id: "", name: "", handle: "", letter: "", preview: "", time: ""))
        case .profile, .request, .touch: EmptyView()
        }
    }

    private func selectAccount() {
        guard ready else { return }
        let id = access.activeWalletID
        chains.selectAccount(id); spider.selectAccount(id); addressBook.selectWallet(id)
    }
    private func resetSnapshots() {
        live.stop(); transfers.cancelAuthorization(); chains.clear()
        assets.resetForAccountChange(); history.clear(); spider.clear()
    }
    private func pollTransactions() async {
        guard phase == .active, ready else { return }
        let id = access.activeWalletID
        selectAccount()
        while !Task.isCancelled, phase == .active, ready, id == access.activeWalletID {
            let sender = chains.verifiedForReceiving && chains.verifiedWalletID == id ? chains.address(for: .ethereum) : nil
            await transfers.refresh(walletID: id, verifiedSender: sender)
            guard !Task.isCancelled, phase == .active, ready, id == access.activeWalletID else { return }
            if spider.hasConfiguration, spider.address != nil { await spider.refresh() }
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
        }
    }
}
