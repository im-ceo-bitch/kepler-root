import SwiftUI

struct WalletSettingsView: View {
    @AppStorage("spyder.wallet.appearance") private var appearance = WalletAppearance.system.rawValue
    @AppStorage("spyder.wallet.language") private var language = "ru"
    @AppStorage("spyder.wallet.privacyHidden") private var privacyHidden = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var recoveryRequest = WalletUnlockGate()
    @State private var recoveryBusy = false
    @State private var backupWords: [String] = []
    @State private var showBackup = false
    @State private var backupCloudSuccess = false
    @State private var backupCloudBusy = false
    @State private var confirmingCloudBackup = false
    @State private var showDevnetSettings = false
    @State private var vaultError: String?
    @EnvironmentObject private var access: WalletAccess

    private let identitySections: AnyView?
    private let onOpenCards: (() -> Void)?
    private let centerSecurityOnly: Bool

    private let onRootAvailability: ((Bool) -> Void)?
    init(identitySections: AnyView? = nil, onOpenCards: (() -> Void)? = nil, centerSecurityOnly: Bool = false, onRootAvailability: ((Bool) -> Void)? = nil) {
        self.identitySections = identitySections; self.onOpenCards = onOpenCards; self.centerSecurityOnly = centerSecurityOnly; self.onRootAvailability = onRootAvailability
    }

    var body: some View {
        List {
            if let identitySections { identitySections }
            if !centerSecurityOnly { Section {
                if identitySections == nil {
                    NavigationLink { WalletAccountsView(embedded: true) } label: { Label("Управление кошельками", systemImage: "wallet.bifold") }
                }
                NavigationLink { WalletSecurityCenterView(showsRecoveryLink: false).toolbar(.hidden, for: .tabBar) } label: { Label("Защита операций", systemImage: "lock.shield") }
                if identitySections != nil {
                    NavigationLink { WalletSettingsView(centerSecurityOnly: true).toolbar(.hidden, for: .tabBar) } label: {
                        Label("Восстановление и резервные копии", systemImage: "key.horizontal")
                    }
                }
                NavigationLink { WalletAddressBookView().toolbar(.hidden, for: .tabBar) } label: { Label("Адресная книга", systemImage: "person.crop.rectangle.stack") }
                if let onOpenCards {
                    Button(action: onOpenCards) { Label("SpyderPay · тестовые карты", systemImage: "creditcard") }
                }
                Toggle(isOn: Binding(get: { access.appLockEnabled }, set: { access.setAppLockEnabled($0) })) {
                    Label("Блокировка приложения", systemImage: "faceid")
                }
                Text("По умолчанию выключена. Доступ к секретной фразе и подпись операций остаются защищены.")
                    .font(.footnote).foregroundStyle(WalletTheme.secondary)
            } header: {
                Text("Кошелёк и безопасность")
            }.listRowBackground(WalletTheme.surface) }

            if identitySections == nil { Section {
                Button { revealRecovery() } label: {
                    Label("Показать фразу восстановления", systemImage: "key.horizontal")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .disabled(recoveryBusy || backupCloudBusy)
                Button { confirmingCloudBackup = true } label: {
                    HStack(spacing: 10) {
                        Label(
                            LocalizedStringKey(backupCloudSuccess ? "Копия в iCloud Keychain добавлена" : "Сохранить в iCloud Keychain (необязательно)"),
                            systemImage: backupCloudSuccess ? "checkmark.circle" : "icloud.and.arrow.up"
                        )
                        if backupCloudBusy {
                            Spacer()
                            ProgressView()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .disabled(backupCloudBusy || backupCloudSuccess || recoveryBusy)
            } header: {
                Text("Фраза восстановления")
            } footer: {
                Text("Запиши фразу офлайн. Не сохраняй её в фото, заметки и обычные облачные файлы. Дополнительная копия в iCloud Keychain — отдельная защищённая опция с рисками доступа к Apple Account.")
            }.listRowBackground(WalletTheme.surface) }

            if !centerSecurityOnly { Section {
                Toggle(isOn: $privacyHidden) {
                    Label("Скрывать суммы на экранах кошелька", systemImage: "eye.slash")
                }
                .tint(WalletTheme.ink)
                Picker("Оформление", selection: $appearance) {
                    ForEach(WalletAppearance.allCases) { option in
                        Text(LocalizedStringKey(option.title)).tag(option.rawValue)
                    }
                }
                Picker(selection: $language) {
                    Text("Русский").tag("ru")
                    Text("English").tag("en")
                } label: {
                    Label("Язык интерфейса", systemImage: "globe")
                }
                .pickerStyle(.menu)
            } header: {
                Text("Настройки приложения")
            } footer: {
                Text("Оформление и язык применяются только к вкладке Wallet.")
            }.listRowBackground(WalletTheme.surface)

            Section {
                Button { showDevnetSettings = true } label: {
                    Label("Spyder Network · SPD", systemImage: "network")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                Text("Подключение к частной тестовой сети. SPD не имеет денежной стоимости.")
                    .font(.footnote).foregroundStyle(WalletTheme.secondary)
            } footer: {
                Text("Ethereum · Solana · Bitcoin: адреса в разделе Wallet")
            }.listRowBackground(WalletTheme.surface)
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 6, for: .scrollContent)
        .environment(\.defaultMinListRowHeight, 50)
        .environment(\.defaultMinListHeaderHeight, 24)
        .foregroundStyle(WalletTheme.ink)
        .tint(WalletTheme.ink)
        .headerProminence(.increased)
        .scrollContentBackground(.hidden)
        .background(WalletTheme.canvas.ignoresSafeArea())
        .navigationTitle(onRootAvailability != nil ? "" : (centerSecurityOnly ? "Восстановление" : identitySections == nil ? "Настройки кошелька" : "Spider ID"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if onRootAvailability != nil {
                ToolbarItem(placement: .topBarLeading) { SpyderRootHeader(title: "Spider ID") }
                ToolbarItem(placement: .topBarTrailing) { SpyderRootMark() }
            }
        }
        .onAppear { onRootAvailability?(true) }
        .onDisappear { onRootAvailability?(false) }
        .onChange(of: scenePhase) { _, phase in if phase == .background { clearRecovery() } }
        .onChange(of: access.activeWalletID) { _, _ in clearRecovery(); backupCloudSuccess = false }
        .onChange(of: access.unlocked) { _, open in if !open { clearRecovery() } }
        .onDisappear { clearRecovery() }
        .sheet(isPresented: $showDevnetSettings) {
            SpiderDevnetSettingsView()
                .spyderNativeSheetChrome()
        }
        .sheet(isPresented: $showBackup, onDismiss: { backupWords.removeAll() }) {
            WalletRecoverySheet(words: backupWords)
                .spyderNativeSheetChrome()
        }
        .confirmationDialog("Сохранить фразу в iCloud Keychain?", isPresented: $confirmingCloudBackup, titleVisibility: .visible) {
            Button("Сохранить в iCloud Keychain") { saveCloudBackup() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Это дополнительная синхронизируемая резервная копия в защищённом хранилище Apple, а не обычный облачный файл. Доступ к Apple Account и доверенным устройствам требует защиты. Сохрани отдельную офлайн-копию.")
        }
        .alert("Не удалось показать фразу", isPresented: Binding(
            get: { vaultError != nil },
            set: { if !$0 { vaultError = nil } }
        )) {
            Button("Понятно", role: .cancel) { vaultError = nil }
        } message: { Text(vaultError ?? "") }
    }

    private func saveCloudBackup() {
        guard scenePhase == .active, access.unlocked, !backupCloudBusy,
              let attempt = recoveryRequest.begin() else { return }
        backupCloudBusy = true
        let selectedID = access.activeWalletID
        Task.detached(priority: .userInitiated) {
            do {
                let words = try WalletVault.revealForBackup(id: selectedID)
                await MainActor.run {
                    guard recoveryRequest.finish(attempt) else { return }
                    backupCloudBusy = false
                    guard scenePhase == .active, access.unlocked, access.activeWalletID == selectedID else { return }
                    do {
                        try WalletICloudRecovery.saveWithConsent(words.joined(separator: " "))
                        backupCloudSuccess = true
                    } catch { vaultError = error.localizedDescription }
                }
            } catch {
                await MainActor.run {
                    guard recoveryRequest.finish(attempt) else { return }
                    backupCloudBusy = false
                    guard scenePhase == .active, access.unlocked, access.activeWalletID == selectedID else { return }
                    vaultError = error.localizedDescription
                }
            }
        }
    }

    private func clearRecovery() {
        recoveryRequest.cancel()
        recoveryBusy = false
        backupCloudBusy = false
        backupWords.removeAll()
        showBackup = false
        confirmingCloudBackup = false
    }

    private func revealRecovery() {
        guard scenePhase == .active, access.unlocked, !backupCloudBusy,
              let attempt = recoveryRequest.begin() else { return }
        recoveryBusy = true
        let selectedID = access.activeWalletID
        Task.detached(priority: .userInitiated) {
            do {
                let words = try WalletVault.revealForBackup(id: selectedID)
                await MainActor.run {
                    guard recoveryRequest.finish(attempt) else { return }
                    recoveryBusy = false
                    guard scenePhase == .active, access.unlocked, access.activeWalletID == selectedID else { return }
                    backupWords = words
                    showBackup = true
                }
            } catch {
                await MainActor.run {
                    guard recoveryRequest.finish(attempt) else { return }
                    recoveryBusy = false
                    guard scenePhase == .active, access.unlocked, access.activeWalletID == selectedID else { return }
                    vaultError = error.localizedDescription
                }
            }
        }
    }
}

private struct WalletRecoverySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let words: [String]
    @State private var revealed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                HStack {
                    Text("Фраза восстановления")
                        .font(.title2.bold())
                    Spacer()
                    SpyderNavigationButton(symbol: "xmark", label: "Закрыть") { dismiss() }
                }
                Text("Никому не показывай слова. Запиши их на бумаге. Не сохраняй скриншоты, заметки или обычные файлы в облаке. Копия iCloud Keychain — отдельная необязательная функция в настройках.")
                    .font(.subheadline)
                    .foregroundStyle(WalletTheme.secondary)
                if revealed {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
                        ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                            HStack {
                                Text("\(index + 1).").foregroundStyle(WalletTheme.secondary)
                                Text(word).fontWeight(.semibold)
                                Spacer()
                            }
                            .font(.body)
                            .padding(12)
                            .background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .privacySensitive()
                } else {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
                        ForEach(words.indices, id: \.self) { index in
                            HStack {
                                Text("\(index + 1).").foregroundStyle(WalletTheme.secondary)
                                Text("••••••").foregroundStyle(WalletTheme.secondary)
                                Spacer()
                            }.font(.body).padding(12).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }.accessibilityLabel("Фраза скрыта")
                }
                Button(revealed ? "Скрыть" : "Показать 12/24 слова") { revealed.toggle() }
                    .labelStyle(.titleOnly)
                    .spyderPrimaryButton()
                    .buttonStyle(.plain)
            }
            .foregroundStyle(WalletTheme.ink)
            .padding(23)
            .padding(.top, 12)
        }
        .background(WalletTheme.canvas.ignoresSafeArea())
        .privacySensitive().modifier(SIDPrivacyShield())
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { revealed = false }
            if phase == .background { dismiss() }
        }
    }
}
