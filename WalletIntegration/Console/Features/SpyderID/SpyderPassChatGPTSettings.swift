import SwiftUI
import Security

@MainActor enum PassChatGPTKeychain {
    static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.spyder.wallet.pass.chatgpt.v1", kSecAttrAccount as String: "bridge-pair"]
    static func read() -> PassChatGPTConnection? {
        var q = query; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data, data.count <= 4096,
              let decoded = try? JSONDecoder().decode(PassChatGPTConnection.self, from: data),
              (try? decoded.endpoint()) != nil else { return nil }
        return decoded
    }
    static func save(_ connection: PassChatGPTConnection) throws {
        let data = try JSONEncoder().encode(connection)
        let attrs = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly] as [String: Any]
        let result = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if result == errSecItemNotFound {
            var q = query; attrs.forEach { q[$0.key] = $0.value }
            guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw PassChatGPTError(code: "KEYCHAIN_FAILURE") }
        } else if result != errSecSuccess { throw PassChatGPTError(code: "KEYCHAIN_FAILURE") }
    }
    static func remove() throws {
        let result = SecItemDelete(query as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw PassChatGPTError(code: "KEYCHAIN_FAILURE") }
    }
}

/// Local SIWC registration. The user authorizes Spyder Pass itself on OpenAI.
@MainActor struct PassChatGPTSettingsView: View {
    @EnvironmentObject private var store: SpyderIDStore
    @Environment(\.dismiss) private var dismiss
    @State private var job: Task<Void,Never>?
    @State private var generation = UUID()
    @State private var errorCode: String?
    @State private var diagnostic: String?
    @State private var confirmForget = false
    @State private var connected = false
    @State private var registered = false
    @State private var email: String?
    let connectionOnly: Bool
    init(connectionOnly: Bool = false) { self.connectionOnly = connectionOnly }
    var body: some View {
        ScrollView {
            VStack(spacing:24) {
                Image("PassChatGPTMark").resizable().renderingMode(.template).scaledToFit().frame(width:64,height:64).accessibilityHidden(true)
                Text(sidText("Подключить ChatGPT", "Connect ChatGPT")).font(.largeTitle.bold())
                Text(sidText("Войдите в свой аккаунт на официальной странице OpenAI. Поддерживаемые запросы используют ваш план ChatGPT. Данные сейфа остаются локально.", "Sign in on the official OpenAI page. Eligible requests use your ChatGPT plan. Your vault remains local.")).foregroundStyle(WalletTheme.secondary).multilineTextAlignment(.center)
                if connected,let email {Text(email).font(.subheadline).foregroundStyle(WalletTheme.secondary).privacySensitive()}
                if job != nil {
                    ProgressView(sidText("Подключаем ChatGPT…", "Connecting ChatGPT…"))
                    Button(sidText("Отменить", "Cancel"),action:stop).buttonStyle(SpyderActionButtonStyle(.secondary))
                } else {
                    Button(connected ? sidText("Проверить подключение", "Verify connection") : "Continue with ChatGPT") {connect()}
                        .font(.headline).foregroundStyle(Color.white).frame(maxWidth:.infinity,minHeight:52).background(Color.black,in:Capsule()).buttonStyle(.plain)
                    if connected || registered {
                        Button(sidText("Войти повторно", "Sign in again")) {connect(reauthorize:true)}.buttonStyle(SpyderActionButtonStyle(.secondary))
                        Button(sidText("Отключить аккаунт", "Disconnect account"),role:.destructive) {confirmForget=true}
                    }
                }
                if let code=errorCode {Text(explanation(code)).font(.footnote).foregroundStyle(WalletTheme.secondary).multilineTextAlignment(.center);Text(code).font(.caption.monospaced()).foregroundStyle(WalletTheme.secondary);if let diagnostic {Text(diagnostic).font(.caption.monospaced()).foregroundStyle(WalletTheme.secondary).textSelection(.enabled)}}
            }.frame(maxWidth:460).padding(WalletTheme.pageInset).frame(maxWidth:.infinity)
        }.background(WalletTheme.canvas).foregroundStyle(WalletTheme.ink)
        .navigationTitle("ChatGPT").navigationBarTitleDisplayMode(.inline)
        .toolbar {ToolbarItem(placement:.topBarTrailing) {Button(sidText("Готово", "Done")) {stop();dismiss()}}}
        .interactiveDismissDisabled(job != nil)
        .task {sync(); if connectionOnly && connected {connect()}}
        .confirmationDialog(sidText("Отключить аккаунт?", "Disconnect account?"),isPresented:$confirmForget) {
            Button(sidText("Отключить", "Disconnect"),role:.destructive) {forget()}
        }.privacySensitive().modifier(SIDPrivacyShield())
    }
    private func sync() {let account=PassSIWCAccount.shared;connected=account.connected;registered=account.hasRegistration;email=account.email}
    private func connect(reauthorize:Bool=false) {
        guard job==nil else{return};errorCode=nil;diagnostic=nil
        let id=UUID();generation=id;let account=PassSIWCAccount.shared
        job=Task { @MainActor in
            defer {if generation==id {job=nil;sync()}}
            do {
                let model:String
                if !account.connected || reauthorize {model=try await account.signIn()}
                else {model=try await account.verify(preferred:UserDefaults.standard.string(forKey:"spyder.pass.chatgpt.selected.v1"))}
                try Task.checkCancellation();guard generation==id else{return}
                UserDefaults.standard.set(model,forKey:"spyder.pass.chatgpt.selected.v1")
                store.setPassConnection(model)
                if connectionOnly { dismiss() }
            } catch is CancellationError {} catch {
                if generation==id,!Task.isCancelled {errorCode=(error as? PassChatGPTError)?.code ?? "NETWORK_FAILURE";diagnostic=(error as? PassChatGPTError)?.diagnostic;if !account.status().verified {store.setPassConnection(nil)}}
            }
        }
    }
    private func stop() {generation=UUID();job?.cancel();job=nil;PassSIWCAccount.shared.cancelLogin()}
    private func forget() {
        guard job==nil else{return};errorCode=nil;diagnostic=nil;let id=UUID();generation=id
        job=Task { @MainActor in
            defer {if generation==id {job=nil;sync()}}
            do {try await PassSIWCAccount.shared.signOut()}
            catch {errorCode=(error as? PassChatGPTError)?.code ?? "REVOCATION_UNCONFIRMED"}
            if !PassSIWCAccount.shared.connected {store.setPassConnection(nil);UserDefaults.standard.removeObject(forKey:"spyder.pass.chatgpt.selected.v1")}
        }
    }
    private func explanation(_ code:String)->String {
        switch code {
        case "AUTH_CODE_EXPIRED":return sidText("Код входа истёк. Повторите вход: регистрация сохранена.", "The authorization code expired. Sign in again; registration is saved.")
        case "AUTH_EXPIRED":return sidText("Сессия требует обновления. Проверьте подключение или войдите повторно.", "Session needs renewal. Verify the connection or sign in again.")
        case "AUTH_CANCELLED":return sidText("Вход отменён. Можно повторить.", "Sign-in was cancelled. Try again.")
        case "AUTH_TIMEOUT":return sidText("Не получен ответ авторизации. Повторите вход, не закрывая браузер.", "No authorization callback. Retry without closing the browser.")
        case "PLAN_ACCESS_DENIED":return sidText("OpenAI не предоставил разрешение использовать план ChatGPT. Проверьте доступ и согласие.", "OpenAI did not grant ChatGPT plan usage. Check eligibility and consent.")
        case "USAGE_LIMIT":return sidText("Достигнут лимит. Платный API не используется.", "Usage limited. No paid API fallback.")
        case "ACCOUNT_MISMATCH":return sidText("Выбран другой аккаунт. Сначала отключите сохранённый аккаунт.", "Different account selected. Disconnect the saved account first.")
        case "REVOCATION_UNCONFIRMED":return sidText("Локальная авторизация удалена; отзыв доступа в OpenAI не подтверждён. Проверьте подключённые приложения в ChatGPT.", "Local credentials removed; remote revocation not confirmed. Check connected apps in ChatGPT.")
        case "AUTH_LISTENER_FAILURE", "AUTH_BROWSER_UNAVAILABLE":return sidText("Не удалось открыть защищённый вход на этом устройстве. Повторите попытку.", "Could not start secure sign-in on this device. Try again.")
        default:return sidText("Подключение не подтверждено. Попробуйте снова.", "Connection not verified. Try again.")
        }
    }
}

/// Provider choice is independent of the encrypted vault and never opens it implicitly.
@MainActor struct PassProviderCards: View {
    let checking: Bool
    let connect: () -> Void
    let library: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(sidText("Подключите интеллект", "Connect intelligence")).font(.largeTitle.bold())
            Text(sidText("Выберите аккаунт для общения с Spider Pass.", "Choose an account to chat with Spider Pass.")).foregroundStyle(WalletTheme.secondary)
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image("PassChatGPTMark").resizable().renderingMode(.template).scaledToFit().frame(width: 40, height: 40).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) { Text("ChatGPT").font(.title2.bold()); Text("OpenAI").font(.subheadline).foregroundStyle(WalletTheme.secondary) }
                    Spacer()
                }
                if checking { ProgressView().frame(maxWidth: .infinity).accessibilityLabel(sidText("Проверяем подключение", "Checking connection")) }
                else { Button(sidText("Подключить ChatGPT", "Connect ChatGPT"), action: connect).buttonStyle(SpyderActionButtonStyle(.primary)) }
            }.padding(20).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "sparkle").font(.title)
                    VStack(alignment: .leading, spacing: 4) { Text("Claude").font(.title2.bold()); Text("Anthropic").font(.subheadline).foregroundStyle(WalletTheme.secondary) }
                    Spacer()
                }
                Text(sidText("Подключение пока недоступно в этой версии.", "Connection is not available in this version yet.")).font(.subheadline).foregroundStyle(WalletTheme.secondary)
            }.padding(20).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
            Button(action: library) { Label(sidText("Локальная библиотека", "Local library"), systemImage: "folder").frame(maxWidth: .infinity, minHeight: 44) }.buttonStyle(.plain)
            Label(sidText("Ваши данные хранятся локально", "Your data stays on this device"), systemImage: "lock.shield").font(.footnote).foregroundStyle(WalletTheme.secondary)
        }.foregroundStyle(WalletTheme.ink)
    }
}
