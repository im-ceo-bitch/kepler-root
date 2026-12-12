import SwiftUI
import CoreImage.CIFilterBuiltins

/// Canonical identity navigation. Messaging credentials remain independent of wallet keys.
struct SpyderIdentityHubView: View {
    @EnvironmentObject private var chat: SpyderChatStore
    @EnvironmentObject private var wallet: WalletAccess
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showingViewer = false
    @State private var showingAvatarEditor = false
    @State private var showingQR = false
    private let onOpenVault: (() -> Void)?
    private let onOpenCards: (() -> Void)?
    private let onRootAvailability: ((Bool) -> Void)?
    init(onOpenVault: (() -> Void)? = nil, onOpenCards: (() -> Void)? = nil, onRootAvailability: ((Bool) -> Void)? = nil) {
        self.onOpenVault = onOpenVault; self.onOpenCards = onOpenCards; self.onRootAvailability = onRootAvailability
    }
    @AppStorage(SpyderMotionKeys.enabled) private var motionEnabled = true


    var body: some View {
        WalletSettingsView(identitySections: AnyView(identitySections), onOpenCards: onOpenCards, onRootAvailability: onRootAvailability)
        .navigationDestination(isPresented: $showingAvatarEditor) { SpyderPersonaStyleView().toolbar(.hidden, for: .tabBar) }
        .navigationDestination(isPresented: $showingQR) { SpyderIdentityQRView().toolbar(.hidden, for: .tabBar) }
        .fullScreenCover(isPresented: $showingViewer) { SpyderIdentityViewer() }
        .onChange(of: chat.activePersonaID) { _, _ in showingViewer = false; showingAvatarEditor = false; showingQR = false }
        .task {
            if chat.hasIdentity {
                await chat.refresh()
                await chat.loadInviteSettings()
            }
        }
        .alert("Spyder ID", isPresented: Binding(
            get: { chat.errorMessage != nil }, set: { if !$0 { chat.errorMessage = nil } }
        )) { Button("Понятно", role: .cancel) { chat.errorMessage = nil } }
            message: { Text(chat.errorMessage ?? "") }
    }

    private var identitySections: some View {
        Group {
            Section {
                identityHeader
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                if chat.hasIdentity && !chat.inviteCode.isEmpty {
                    shareActions
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 6, trailing: 0))
                        .listRowBackground(Color.clear).listRowSeparator(.hidden)
                } else if !chat.hasIdentity { noIdentityHint }
            }.listRowBackground(Color.clear)
            Section {
                profileGroup
            } header: { Text("Учётная запись") } footer: {
                Text(sidText("Профиль переписки и криптографический ID кошелька пока имеют независимые ключи.", "Messaging profile and cryptographic wallet ID currently use independent keys."))
            }.listRowBackground(WalletTheme.surface)
            Section("Кошельки и личности") {
                NavigationLink { WalletAccountsView(embedded: true) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Мои кошельки", systemImage: "wallet.bifold")
                        Text(wallet.activeAccountName).font(.caption).foregroundStyle(WalletTheme.secondary)
                    }
                }
                NavigationLink { SpyderPersonasView().toolbar(.hidden, for: .tabBar) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Мои личности", systemImage: "person.2.crop.square.stack")
                        Text(chat.hasIdentity ? (chat.myName.isEmpty ? "Spyder ID" : chat.myName) : "Профиль чата не создан")
                            .font(.caption).foregroundStyle(WalletTheme.secondary)
                    }
                }
            }.listRowBackground(WalletTheme.surface)
            Section("Сервисы Spyder") { servicesGroup }.listRowBackground(WalletTheme.surface)
            Section("Общение и приватность") { preferencesGroup }.listRowBackground(WalletTheme.surface)
        }
    }

    private var identityHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image("SpyderBrandText").resizable().renderingMode(.template).scaledToFit()
                    .frame(width: 88, height: 26).accessibilityLabel("Spyder")
                Spacer(minLength: 8)
                Text("DIGITAL ID").font(.caption2.weight(.medium)).tracking(1.5)
                    .foregroundStyle(Color.white.opacity(0.75))
            }
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 12) { avatarButton; identityDetails }
            } else {
                HStack(alignment: .center, spacing: 14) { avatarButton; identityDetails }
            }
            if chat.hasIdentity {
                if !chat.myBio.isEmpty { Text(chat.myBio).font(.subheadline).fixedSize(horizontal: false, vertical: true) }
                if !chat.myStatus.isEmpty { Text(chat.myStatus).font(.caption).foregroundStyle(Color.white.opacity(0.78)) }
                Divider().overlay(Color.white.opacity(0.16))
                Label(chat.connected ? "Сеть доступна" : "Соединение восстанавливается",
                      systemImage: chat.connected ? "checkmark.shield" : "wifi.slash")
                    .font(.footnote).foregroundStyle(Color.white.opacity(0.78))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Color.white)
        .background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
    }

    private var avatarButton: some View {
        // A Button avoids List's automatic disclosure indicator and row-wide link style.
        Button { showingAvatarEditor = true } label: {
            SpyderProfileAvatarView(motion: chat.myAvatar?.motion ?? .pulse,
                accent: chat.myAvatar?.color ?? .blue, diameter: 108,
                animate: motionEnabled && !reduceMotion, seed: chat.myAvatar?.seed ?? "",
                cornerRadius: 54, ringStyle: chat.personaStyle.ring)
        }.buttonStyle(.plain).disabled(!chat.hasIdentity)
            .accessibilityLabel("Настроить аватар")
    }

    private var identityDetails: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(chat.hasIdentity ? (chat.myName.isEmpty ? "Spyder ID" : chat.myName) : "Твой Spyder ID")
                .font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
            Text(chat.myUsername.isEmpty ? "Только по приглашению" : "@" + chat.myUsername)
                .font(.subheadline).foregroundStyle(Color.white.opacity(0.78))
                .fixedSize(horizontal: false, vertical: true)
            if chat.hasIdentity {
                Label(chat.personaPrivacy.title, systemImage: chat.personaPrivacy.symbol)
                    .font(.caption.weight(.medium)).foregroundStyle(Color.white.opacity(0.78))
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var shareActions: some View {
        SpyderNativeControlGroup(spacing: 8) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 8) { shareQR; shareInvite }
            } else {
                HStack(spacing: 8) { shareQR; shareInvite }
            }
        }
        .labelStyle(.titleAndIcon)
    }

    private func compactAction(_ title: LocalizedStringKey, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.body.weight(.medium))
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 64 : 48)
        .spyderControlGlass()
        .contentShape(Capsule())
        .foregroundStyle(WalletTheme.ink)
    }

    private var shareQR: some View {
        Button { showingQR = true } label: { compactAction("Мой QR", symbol: "qrcode") }
            .buttonStyle(.plain)
    }

    private var shareInvite: some View {
        ShareLink(item: SpyderInviteLink.url(code: chat.inviteCode)?.absoluteString ?? chat.inviteCode) {
            compactAction("Поделиться", symbol: "square.and.arrow.up")
        }.buttonStyle(.plain)
    }

    private var noIdentityHint: some View {
        WalletCard {
            Text(sidText("Профиль чата нужен только для приглашений и публичного имени. Ваш Spyder ID не зависит от него.", "A chat profile is only for invitations and a public name. Your Spyder ID is independent of it."))
                .font(.subheadline).foregroundStyle(WalletTheme.secondary)
        }
    }

    private var profileGroup: some View {
        Group {
            NavigationLink { SpyderProfileEditView() } label: { Label("Личные данные", systemImage: "person.crop.circle") }.disabled(!chat.hasIdentity)
            NavigationLink { SpyderPersonaStyleView() } label: { Label("Аватар", systemImage: "paintpalette") }.disabled(!chat.hasIdentity)
            
            Button { showingViewer = true } label: { Label("Карточка личности", systemImage: "person.text.rectangle") }.disabled(!chat.hasIdentity)
            NavigationLink { SpyderIdentityPrivacyView().toolbar(.hidden, for: .tabBar) } label: { Label("Приватность", systemImage: "eye.slash") }.disabled(!chat.hasIdentity)
        }
    }

    private var servicesGroup: some View {
        Group {
            NavigationLink { SpyderPersonalEnrollmentView().toolbar(.hidden, for: .tabBar) } label: { Label("Мой Spyder ID и устройства", systemImage: "fingerprint") }
            NavigationLink { SpyderStorageStatusView(onOpenVault: onOpenVault).toolbar(.hidden, for: .tabBar) } label: { Label("Spyder Storage", systemImage: "externaldrive") }
            NavigationLink { SpyderConnectedAccountsView().toolbar(.hidden, for: .tabBar) } label: { Label("Подключённые аккаунты", systemImage: "link") }
        }
    }

    private var preferencesGroup: some View {
        Group {
            NavigationLink { SpyderNotificationSettingsView().toolbar(.hidden, for: .tabBar) } label: { Label("Уведомления и звуки", systemImage: "bell.badge") }
            NavigationLink { SpyderChatConnectionSettingsView().toolbar(.hidden, for: .tabBar) } label: { Label("Сеть и диагностика", systemImage: "network") }
        }
    }

}

private struct SpyderIdentityPrivacyView: View {
    @EnvironmentObject private var chat: SpyderChatStore
    @State private var savingPrivacy = false
    @State private var savingInvites = false
    private var accent: Color { WalletTheme.accentText }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(spacing: 10) {
                    Image(systemName: chat.personaPrivacy.symbol).font(.system(size: 48, weight: .light))
                    Text("Твоя приватность").font(.title2.bold())
                    Text("Кто может найти тебя и начать общение").font(.subheadline).foregroundStyle(WalletTheme.secondary)
                }.frame(maxWidth: .infinity).padding(.vertical, 16)
                Text("Приватность и приглашения").font(.headline)
                Toggle(isOn: Binding(
                    get: { chat.limitUnknownContacts },
                    set: { enabled in
                        savingInvites = true
                        Task {
                            await chat.setLimitUnknownContacts(enabled)
                            savingInvites = false
                        }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Только по приглашению").font(.subheadline.weight(.medium))
                        Text("Новые контакты подключаются по коду, ссылке или QR.")
                            .font(.caption)
                            .foregroundStyle(WalletTheme.secondary)
                    }
                }
                .tint(WalletTheme.ink)
                .disabled(!chat.hasIdentity || savingInvites || savingPrivacy)
                if savingInvites { ProgressView("Сохраняем настройку…") }
                Divider()
                Text("Видимость профиля")
                    .font(.subheadline.weight(.semibold))
                ForEach(SpyderPersonaPrivacy.allCases) { mode in
                    Button {
                        savingPrivacy = true
                        Task { _ = await chat.setPersonaPrivacy(mode); savingPrivacy = false }
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: mode.symbol).frame(width: 24)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(mode.title).font(.subheadline.bold())
                                Text(mode.explanation).font(.caption).foregroundStyle(WalletTheme.secondary)
                            }
                            Spacer(minLength: 0)
                            if chat.personaPrivacy == mode { Image(systemName: "checkmark.circle.fill").foregroundStyle(accent) }
                        }.foregroundStyle(WalletTheme.ink).padding(12)
                            .frame(minHeight: 60)
                    }
                    .buttonStyle(SpyderChoiceButtonStyle(selected: chat.personaPrivacy == mode))
                    .disabled(!chat.hasIdentity || savingPrivacy || savingInvites)
                    .accessibilityAddTraits(chat.personaPrivacy == mode ? .isSelected : [])
                }
                if savingPrivacy { ProgressView() }
                Text("Для Public нужен @username. Hidden не удаляет старые чаты и не делает личность анонимной перед сервером. Личности, созданные приватными, по-прежнему не передают APNs-токен.")
                    .font(.footnote).foregroundStyle(WalletTheme.secondary)
            }
            .padding(WalletTheme.pageInset)
        }
            .background(WalletTheme.canvas)
            .navigationTitle(sidText("Приватность", "Privacy"))
            .task { if chat.hasIdentity { await chat.loadInviteSettings() } }
            .alert("Spyder ID", isPresented: Binding(get: { chat.errorMessage != nil }, set: { if !$0 { chat.errorMessage = nil } })) {
                Button(sidText("Закрыть", "Close")) { chat.errorMessage = nil }
            } message: { Text(chat.errorMessage ?? "") }
    }
}

private struct SpyderProfileEditView: View {
    @EnvironmentObject private var chat: SpyderChatStore
    @Environment(\.dismiss) private var dismiss
    @State private var displayName = ""
    @State private var username = ""
    @State private var bio = ""
    @State private var status = ""
    @State private var loadedPersona: String?
    @State private var saving = false
    @State private var result: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(spacing: 8) {
                    SpyderProfileAvatarView(motion: chat.myAvatar?.motion ?? .pulse,
                        accent: chat.myAvatar?.color ?? .blue, diameter: 96, animate: false,
                        seed: chat.myAvatar?.seed ?? "", ringStyle: chat.personaStyle.ring)
                    Text(displayName.isEmpty ? "Spyder ID" : displayName).font(.title2.bold())
                    if !username.isEmpty { Text("@" + username).font(.subheadline).foregroundStyle(WalletTheme.secondary) }
                    NavigationLink { SpyderPersonaStyleView() } label: {
                        Text("Настроить аватар").font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16).frame(minHeight: 44)
                            .background(WalletTheme.surface, in: Capsule())
                    }.buttonStyle(.plain).disabled(saving)
                }.frame(maxWidth: .infinity).padding(.vertical, 4)
                Text("Личные данные").font(.headline)
                WalletCard {
                    VStack(alignment: .leading, spacing: 12) {
                        fieldLabel("Имя профиля")
                        TextField("Имя профиля", text: $displayName).textContentType(.nickname).autocorrectionDisabled()
                        Divider()
                        fieldLabel("Username")
                        HStack(spacing: 4) {
                            Text("@").foregroundStyle(WalletTheme.secondary)
                            TextField("username", text: $username).textInputAutocapitalization(.never).autocorrectionDisabled()
                        }
                    }
                }.disabled(saving)
                Text("О себе").font(.headline)
                WalletCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack { fieldLabel("Биография"); Spacer(); Text("\(bio.count)/160").font(.caption).foregroundStyle(WalletTheme.secondary) }
                        TextField("О себе", text: $bio, axis: .vertical).lineLimit(2...5)
                        Divider()
                        HStack { fieldLabel("Статус"); Spacer(); Text("\(status.count)/64").font(.caption).foregroundStyle(WalletTheme.secondary) }
                        TextField("Статус", text: $status)
                    }
                }.disabled(saving)
                Text("Username уникален в сети: 3–20 латинских букв, цифр и _. Видимость зависит от приватности.")
                    .font(.footnote).foregroundStyle(WalletTheme.secondary)
                Button(saving ? "Сохраняем…" : "Сохранить профиль") { saveProfile() }
                    .buttonStyle(SpyderActionButtonStyle()).disabled(saving || !chat.hasIdentity)
                if let result { Text(result).font(.footnote).foregroundStyle(WalletTheme.secondary).accessibilityLabel(result) }
            }
            .padding(WalletTheme.pageInset)
            .frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(WalletTheme.canvas)
        .foregroundStyle(WalletTheme.ink)
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle("Личные данные")
        .toolbar(.hidden, for: .tabBar)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Готово") { saveProfile(closeOnSuccess: true) }.disabled(saving) } }
        .onAppear { if loadedPersona != chat.activePersonaID { load() } }
        .onChange(of: chat.activePersonaID) { _, _ in dismiss() }
    }

    private func fieldLabel(_ title: LocalizedStringKey) -> some View {
        Text(title).font(.caption.weight(.medium)).foregroundStyle(WalletTheme.secondary)
    }

    private func load() {
        loadedPersona = chat.activePersonaID
        displayName = chat.myName; username = chat.myUsername; bio = chat.myBio; status = chat.myStatus
    }

    // Use only the existing three profile endpoints. They are not a single atomic transaction.
    private func saveProfile(closeOnSuccess: Bool = false) {
        guard !saving, chat.hasIdentity, loadedPersona == chat.activePersonaID else { return }
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let handle = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "@", with: "")
        let newBio = bio, newStatus = status
        guard !name.isEmpty, name.count <= 36, newBio.count <= 160, newStatus.count <= 64 else {
            result = "Проверь имя (1–36), биографию (до 160) и статус (до 64 символов)."; return
        }
        guard handle == chat.myUsername || handle.range(of: "^[a-z0-9_]{3,20}$", options: .regularExpression) != nil else {
            result = "Проверь username: 3–20 латинских букв, цифр и _."; return
        }
        saving = true; result = nil
        let persona = chat.activePersonaID
        Task { @MainActor in
            defer { saving = false }
            var failures: [String] = []
            if name != chat.myName {
                if !(await chat.updateDisplayName(name)) { failures.append("имя") }
            }
            guard persona == chat.activePersonaID else { return }
            if newBio != chat.myBio || newStatus != chat.myStatus {
                if !(await chat.updateProfile(bio: newBio, status: newStatus,
                    motion: chat.myAvatar?.motion ?? .pulse, accent: chat.myAvatar?.color ?? .blue)) { failures.append("о себе") }
            }
            guard persona == chat.activePersonaID else { return }
            if handle != chat.myUsername {
                if !(await chat.claimUsername(handle)) { failures.append("username") }
            }
            guard persona == chat.activePersonaID else { return }
            if failures.isEmpty {
                load(); result = "Профиль сохранён"
                if closeOnSuccess { dismiss() }
            } else { result = "Не сохранены: " + failures.joined(separator: ", ") + ". Остальные изменения могли сохраниться. Повтори попытку." }
        }
    }
}

struct SpyderIdentityQRView: View {
    @EnvironmentObject private var chat: SpyderChatStore
    @Environment(\.dismiss) private var dismiss
    private var qrValue: String { SpyderInviteLink.url(code: chat.inviteCode)?.absoluteString ?? "" }

    var body: some View {
        VStack(spacing: 20) {
                Text("Мой Spyder QR").font(.title2.bold())
                if let image = qrCode(qrValue) {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable().scaledToFit()
                        .frame(width: 220, height: 220)
                        .padding(17).background(Color.white, in: RoundedRectangle(cornerRadius: 24))
                        .accessibilityLabel("QR-код профиля")
                }
                Text(qrValue).font(.headline.monospaced()).textSelection(.enabled)
                ShareLink(item: qrValue) { Label("Поделиться", systemImage: "square.and.arrow.up") }
                Text("QR содержит код подключения этой личности. Отправляй его тем, с кем хочешь общаться. Hidden блокирует новые подключения даже по QR. Ключи и адреса кошелька не передаются.")
                    .font(.footnote).foregroundStyle(WalletTheme.secondary).multilineTextAlignment(.center)
            }
            .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(WalletTheme.canvas.ignoresSafeArea())
            .navigationTitle("Мой QR")
    }

    private func qrCode(_ value: String) -> UIImage? {
        guard !value.isEmpty else { return nil }
        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data(value.utf8)
        generator.correctionLevel = "M"
        let context = CIContext()
        guard let output = generator.outputImage,
              let cg = context.createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

