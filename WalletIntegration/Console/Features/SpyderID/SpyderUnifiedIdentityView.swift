import SpyderCore
import SwiftUI
import LocalAuthentication

/// Wallet-derived identity, separate from existing messaging credentials.
struct SpyderUnifiedIdentityView: View {
    var body: some View {
        ScrollView { SpyderWalletIdentityContent().padding(WalletTheme.pageInset).frame(maxWidth: 620).frame(maxWidth: .infinity) }
            .background(WalletTheme.canvas).navigationTitle("Spyder ID").navigationBarTitleDisplayMode(.inline)
    }
}

struct SpyderWalletIdentityContent: View {
    @EnvironmentObject private var wallet: WalletAccess
    @Environment(\.scenePhase) private var phase
    @State private var identity: String?
    @State private var pairingDeviceKey = ""
    @State private var pairingTemplate = ""
    @State private var pairingGenesis = ""
    @State private var pairingController = ""
    @State private var pairingResponse = ""
    @State private var pairingBusy = false
    @State private var nickname = ""
    @State private var status: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
                Label(sidText("Криптографическая личность", "Cryptographic identity"), systemImage: "fingerprint")
                    .font(.headline)
                Text("Spyder ID").font(.subheadline).foregroundStyle(WalletTheme.secondary)
                if let identity {
                    VStack(alignment: .leading, spacing: 12) {
                            Text(sidText("Криптографический ID", "Cryptographic ID")).font(.headline)
                            Text(identity).font(.footnote.monospaced()).textSelection(.enabled)
                            Divider()
                            TextField(sidText("Локальная метка", "Local label"), text: $nickname).textInputAutocapitalization(.never).autocorrectionDisabled()
                            Button(sidText("Сохранить метку", "Save label")) {
                                let value = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard value.range(of: "^[A-Za-z0-9_]{3,32}$", options: .regularExpression) != nil else { status = sidText("3–32 латинских символа, цифры или _", "3–32 letters, digits or _"); return }
                                UserDefaults.standard.set(value, forKey: "spyder.identity.localname.v1." + identity); nickname = value
                                status = sidText("Метка сохранена только на устройстве.", "Label saved on this device only.")
                            }.buttonStyle(SpyderActionButtonStyle(.secondary))
                    }
                    #if SPYDER_MESSENGER_V2
                    if !pairingDeviceKey.isEmpty {
                        SpyderNetworkIdentityPanel(identity: identity, device: pairingDeviceKey).id(identity + pairingDeviceKey)
                    }
                    #else
                    if !pairingDeviceKey.isEmpty {
                        DisclosureGroup("Identity Devnet · 0 SPD") {
                            Text("Test identities only. Compare the network genesis and controller key directly with your trusted Root device. This creates a signed request, not a confirmed registration.").font(.footnote)
                            Text(pairingDeviceKey).font(.footnote.monospaced()).textSelection(.enabled)
                            TextField("Trusted genesis hash", text: $pairingGenesis).textInputAutocapitalization(.never).autocorrectionDisabled()
                            TextField("Trusted controller key", text: $pairingController).textInputAutocapitalization(.never).autocorrectionDisabled()
                            TextField("Root pairing template JSON", text: $pairingTemplate, axis: .vertical).lineLimit(2...5).textInputAutocapitalization(.never).autocorrectionDisabled()
                            Button("Sign device request · free") { signPairing(identity) }.buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(pairingBusy || pairingGenesis.count != 64 || pairingController.count != 64 || pairingTemplate.isEmpty)
                            if !pairingResponse.isEmpty { Text(pairingResponse).font(.caption.monospaced()).textSelection(.enabled); ShareLink(item: pairingResponse) { Label("Share signed request", systemImage: "square.and.arrow.up") } }
                        }
                    }
                    #endif
                } else {
                    Button { unlock() } label: { Label(sidText("Показать ID", "Show ID"), systemImage: "faceid") }
                        .buttonStyle(SpyderActionButtonStyle()).disabled(!wallet.unlocked)
                }
                Text(sidText("ID восстанавливается из основной seed-фразы из 24 слов. Публичное имя в чатах пока принадлежит отдельной личности. Локальная метка не является глобальным username.", "The ID derives from the primary 24-word recovery phrase. The public chat name currently belongs to a separate identity. The local label is not a global username."))
                    .font(.footnote).foregroundStyle(WalletTheme.secondary)
                if let status { Text(status).font(.footnote).foregroundStyle(WalletTheme.secondary) }
        }.padding(18).modifier(SpyderCardSurface()).foregroundStyle(WalletTheme.ink)
        .onChange(of: wallet.identitySessionEpoch) { _, _ in if !wallet.unlocked || phase != .active { reset() } }
        .onChange(of: phase) { _, value in if value == .background { reset() } }
        .onChange(of: wallet.unlocked) { _, value in if !value { reset() } }
        .onDisappear { reset() }
        .privacySensitive().modifier(SIDPrivacyShield())
    }
    private func unlock() {
        guard wallet.unlocked else { return }
        let epoch = wallet.identitySessionEpoch
        Task { @MainActor in
            let context = LAContext(); defer { context.invalidate() }
            do {
                let prepared = try await SpyderPersonalSetup.shared.prepare(accounts: wallet.accounts.map(\.id), context: context)
                guard wallet.unlocked, phase == .active, wallet.identitySessionEpoch == epoch, !Task.isCancelled else { return }
                wallet.refreshIdentityBinding()
                let id = prepared.binding.identityID
                identity = id; pairingDeviceKey = IdentityConsensusPairing.deviceKey(prepared.certificate); nickname = UserDefaults.standard.string(forKey: "spyder.identity.localname.v1." + id) ?? ""; status = nil
            } catch { status = error.localizedDescription }
        }
    }

    private func signPairing(_ expected: String) {
        guard wallet.unlocked, !pairingBusy else { return }; pairingBusy = true
        let template = pairingTemplate, genesis = pairingGenesis, controller = pairingController
        Task { @MainActor in
            defer { pairingBusy = false }
            do {
                let response = try await PersonalIdentityStore.consensusPairingRequest(role: .wallet, template: template, expectedGenesis: genesis, expectedController: controller, expectedIdentity: expected)
                guard wallet.unlocked, phase == .active, identity == expected else { return }
                pairingResponse = response; status = "Signed request only. Approve on Root and verify certified state."
            } catch { if identity == expected { status = error.localizedDescription } }
        }
    }
    private func reset() { identity = nil; nickname = ""; status = nil; pairingDeviceKey = ""; pairingTemplate = ""; pairingGenesis = ""; pairingController = ""; pairingResponse = "" }
}

struct SpyderConnectedAccountsView: View {
    var body: some View {
        List {
            Section {
                ForEach(["Google", "Apple", "Microsoft"], id: \.self) { name in
                    HStack {
                        Image(systemName: "envelope").frame(width: 30)
                        Text(name)
                        Spacer(); Text(sidText("Не подключено", "Not connected")).font(.caption).foregroundStyle(WalletTheme.secondary)
                    }.accessibilityElement(children: .combine)
                }
            } footer: {
                Text(sidText("Почта не обязательна. Подключение внешних аккаунтов ещё не реализовано.", "Email is optional. External account connection is not implemented yet."))
            }
        }.navigationTitle(sidText("Подключённые аккаунты", "Connected accounts")).navigationBarTitleDisplayMode(.inline)
    }
}

struct SpyderStorageStatusView: View {
    @EnvironmentObject private var wallet: WalletAccess
    var onOpenVault: (() -> Void)? = nil
    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "externaldrive.connected.to.line.below").font(.system(size: 52)).foregroundStyle(WalletTheme.accentText)
                    .padding(.top, 16).accessibilityHidden(true)
                Text("Private Storage").font(.title2.weight(.semibold))
                Text(sidText("Сеть хранения ещё не запущена", "Storage network is not live yet")).foregroundStyle(WalletTheme.secondary)
                WalletCard {
                    VStack(alignment: .leading, spacing: 14) {
                        Label(sidText("Локальное зашифрованное хранилище", "Local encrypted vault"), systemImage: "iphone")
                        Divider()
                        Label(sidText("Сетевые копии недоступны", "Network backups unavailable"), systemImage: "wifi.slash")
                        Divider()
                        Label(sidText("Резервная копия через файл", "File-based backup"), systemImage: "doc.zipper")
                    }
                }
                Text(sidText("Для восстановления нужны экспортированный файл и соответствующий ключ или seed-фраза. Автоматическая синхронизация пока недоступна.", "Recovery requires the exported file and its matching key or recovery phrase. Automatic sync is not available.")).font(.footnote).foregroundStyle(WalletTheme.secondary)
                NavigationLink { PersonalStorageView(role: .wallet, domain: .vault, vaultExporter: {
                    let context = LAContext(); defer { context.invalidate() }
                    let accounts = await MainActor.run { wallet.accounts.map(\.id) }
                    let prepared = try await SpyderPersonalSetup.shared.prepare(accounts: accounts, context: context)
                    try Task.checkCancellation()
                    let records = prepared.records
                    return try records.compactMap { item in
                        guard item.passkey == nil, item.isDraft != true else { return nil }
                        switch item.kind {
                        case .passwords: return try PersonalVaultEntry(id: item.id, title: item.title, login: item.username, secret: item.password, website: item.website, note: item.note)
                        case .notes: return try PersonalVaultEntry(id: item.id, title: item.title, login: "", secret: item.note)
                        case .documents: guard let bytes = item.fileData, bytes.starts(with: Data("%PDF-".utf8)), bytes.count <= 3_000_000 else { return nil }; return try PersonalVaultEntry(id: item.id, title: item.title, login: "", secret: "", document: bytes, note: item.note)
                        }
                    }
                }) } label: { Label("Shared Vault · test", systemImage: "lock.shield") }
                if let onOpenVault {
                    Button(sidText("Открыть Vault", "Open Vault"), action: onOpenVault).buttonStyle(SpyderActionButtonStyle())
                }
            }.padding(WalletTheme.pageInset).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }.background(WalletTheme.canvas).navigationTitle("Spyder Storage").navigationBarTitleDisplayMode(.inline)
    }
}
