import SwiftUI

/// Local identity mode keeps the same service tabs but never mounts financial
/// or legacy chat controllers. The root seed remains in the existing protected
/// vault so future financial activation cannot change its derivation or address.
@MainActor struct SpyderIdentityOnlyRootView: View {
    @EnvironmentObject private var access: WalletAccess
    @Environment(\.scenePhase) private var phase
    @StateObject private var passStore = SpyderIDStore()
    @State private var selected: WalletTab = .identity
    @State private var activationJob: Task<Void, Never>?
    @ObservedObject private var passRouter = PassQuickRouter.shared
    @State private var passRequest: PassQuickRouter.Request?

    var body: some View {
        TabView(selection: $selected) {
            NavigationStack { activationPage }
                .tabItem { Label("Кошелёк", systemImage: "wallet.pass") }.tag(WalletTab.wallet)
            Group {
                if SpyderMessengerCutoverPolicy.candidate { SpyderCandidateChatsRoot(isActive: selected == .chats) }
                else { NavigationStack { messagingPage } }
            }
                .tabItem { Label("Чаты", systemImage: "message") }.tag(WalletTab.chats)
            ZStack {
                if selected == .vault { SpyderIDVisualPreview(tabRoot: true, quickRequest: passRequest, store: passStore) }
                else { Color.clear }
            }.tabItem { Label("Pass", systemImage: "lock.shield") }.tag(WalletTab.vault)
            NavigationStack { SpyderUnifiedIdentityView() }
                .tabItem { Label("Spyder ID", systemImage: "person.crop.circle") }.tag(WalletTab.identity)
        }
        .tint(WalletTheme.ink)
        .onAppear { openPassShortcut() }
        .onChange(of: passRouter.request) { _, request in if request != nil { openPassShortcut() } }
        .onChange(of: phase) { _, value in if value == .background { activationJob?.cancel(); access.cancelFinancialActivation(); passStore.lock() } }
        .onChange(of: access.unlocked) { _, value in if !value { activationJob?.cancel(); access.cancelFinancialActivation(); passStore.lock() } }
        .onChange(of: selected) { _, value in if value != .vault { passRequest = nil; passStore.lock() }; if value != .wallet { activationJob?.cancel(); access.cancelFinancialActivation() } }
        .onDisappear { activationJob?.cancel(); access.cancelFinancialActivation(); passStore.lock() }
        .alert("Не удалось активировать кошелёк", isPresented: Binding(get: { access.errorMessage != nil }, set: { if !$0 { access.errorMessage = nil } })) {
            Button("Понятно", role: .cancel) { access.errorMessage = nil }
        } message: { Text(access.errorMessage ?? "") }
    }

    private func openPassShortcut() {
        guard access.sessionReady, access.unlocked, let request = passRouter.take() else { return }
        passRequest = request; selected = .vault
    }

    private var activationPage: some View {
        SIDPage {
            Label("Кошелёк не активирован", systemImage: "wallet.pass").font(.title2.bold())
            Text("Используй Spyder ID и Spider Pass без финансовых операций. При активации будет использована существующая фраза восстановления.")
                .foregroundStyle(WalletTheme.secondary)
            if !access.canActivateFinancialService && !access.activatingFinancialService {
                Text("Сначала подтвердите локальный Spyder ID. При несовпадении данных восстановите исходную личность; существующие ключи не удалены.")
                    .font(.footnote).foregroundStyle(WalletTheme.secondary)
            }
            Button {
                activationJob?.cancel()
                activationJob = Task { await access.activateFinancialService() }
            } label: {
                if access.activatingFinancialService { ProgressView().tint(WalletTheme.contrast) }
                else { Text("Активировать кошелёк") }
            }.buttonStyle(SpyderActionButtonStyle()).disabled(access.activatingFinancialService || !access.canActivateFinancialService)
        }.navigationTitle("Кошелёк")
    }

    private var messagingPage: some View {
        SIDPage {
            Label("Spider Messenger", systemImage: "message").font(.title2.bold())
            Text("Новый мессенджер ещё не готов к использованию в режиме без кошелька. Старый сервер чатов не подключается в этом режиме.")
                .foregroundStyle(WalletTheme.secondary)
        }.navigationTitle("Чаты")
    }
}
