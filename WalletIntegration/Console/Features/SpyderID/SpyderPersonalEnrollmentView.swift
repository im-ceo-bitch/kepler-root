import SwiftUI
import SpyderCore
import LocalAuthentication

/// Opens the automatically provisioned personal identity and manages device pairing.
/// Changing the active financial account does not silently replace the personal identity.
struct SpyderPersonalEnrollmentView: View {
    @EnvironmentObject private var wallet: WalletAccess
    @Environment(\.scenePhase) private var scenePhase
    @State private var certificate: PersonalDeviceCertificate?
    @State private var status = ""
    @State private var busy = false
    @State private var testOnly = false
    @State private var pairingRequest = ""
    @State private var pairingCheck = ""
    @State private var pairingOffer: PersonalPairingOffer?
    @State private var job: Task<Void, Never>?
    @State private var authContext: LAContext?
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 20) {
            Label("Spyder ID", systemImage: "fingerprint").font(.title2.bold())
            Text("Один аккаунт для Spyder Wallet и Kelvin. Данные пока остаются локальными; сетевое восстановление ещё не подключено.").foregroundStyle(WalletTheme.secondary)
            if let certificate {
                Text("Локальная личность подтверждена").font(.headline)
                Text(certificate.identityID).font(.footnote.monospaced()).textSelection(.enabled)
                if wallet.unlocked {
                    Divider()
                    if testOnly { SpyderLegacyWalletMigrationView(identity: certificate) }
                    Divider()
                    Text("Подключить Kelvin").font(.headline)
                    Text("Создайте запрос в Kelvin. Перенесите сюда код запроса и вручную введите проверочный код, показанный в Kelvin. Сравните его на доверенном экране.").font(.footnote)
                    PersonalPairingImportView(prefix: "SPP1-REQ:") { pairingRequest = $0 }
                    TextField("SPP1-REQ:…", text: $pairingRequest, axis: .vertical).textFieldStyle(.roundedBorder).autocorrectionDisabled().textInputAutocapitalization(.never)
                        .onChange(of: pairingRequest) { _, _ in pairingCheck = ""; pairingOffer = nil }
                    TextField("Проверочный код из Kelvin", text: $pairingCheck).textFieldStyle(.roundedBorder).autocorrectionDisabled().textInputAutocapitalization(.characters)
                    Button("Подтвердить и создать ответ") { issuePairing(certificate) }.buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(busy || pairingRequest.isEmpty || pairingCheck.count != 16 || !testOnly)
                    if let offer = pairingOffer {
                        Text("Передайте зашифрованный ответ в Kelvin. Код действует в пределах пяти минут от создания запроса.").font(.footnote)
                        PersonalPairingCodeView(code: offer.code)
                        Text(offer.confirmationCode).font(.title3.monospaced()).textSelection(.enabled)
                        Button("Очистить ответ") { self.pairingOffer = nil; pairingRequest = ""; pairingCheck = "" }
                    }
                }
            }
            if busy { ProgressView() }
            else if certificate == nil { Button("Открыть Spyder ID") { unlock() }.buttonStyle(SpyderActionButtonStyle()) }
            Toggle("Только тестовый кошелёк без реальных средств (для тестирования Kelvin)", isOn: $testOnly)
            Text("Spyder ID и Vault не меняются при выборе другого финансового кошелька.").font(.footnote).foregroundStyle(WalletTheme.secondary)
            if !status.isEmpty { Text(status).font(.footnote) }
        }.padding(WalletTheme.pageInset).frame(maxWidth: 620).frame(maxWidth: .infinity) }
        .background(WalletTheme.canvas).navigationTitle("Spyder ID").privacySensitive().modifier(SIDPrivacyShield())
        .onDisappear { reset() }.onChange(of: scenePhase) { _, value in if value == .background { reset() } }
        
        .onChange(of: wallet.unlocked) { _, value in if !value { reset() } }
    }
    private func reset() { job?.cancel(); authContext?.invalidate(); authContext = nil; job = nil; busy = false; testOnly = false; certificate = nil; status = ""; pairingRequest = ""; pairingCheck = ""; pairingOffer = nil }
    private func unlock() {
        guard wallet.unlocked, !busy else { return }
        let accounts = wallet.accounts.map(\.id)
        let context = LAContext(); authContext = context
        busy = true; status = ""
        job = Task { @MainActor in
            defer { context.invalidate(); if !Task.isCancelled { busy = false; authContext = nil } }
            do {
                let prepared = try await SpyderPersonalSetup.shared.prepare(accounts: accounts, context: context)
                guard !Task.isCancelled, wallet.unlocked else { return }
                wallet.refreshIdentityBinding()
                certificate = prepared.certificate
            } catch { if !Task.isCancelled { status = error.localizedDescription } }
        }
    }
    private func issuePairing(_ bound: PersonalDeviceCertificate) {
        guard wallet.unlocked, testOnly, certificate == bound else { return }
        guard let binding = SpyderPersonalBinding.saved, binding.identityID == bound.identityID, wallet.accounts.contains(where: { $0.id == binding.accountID }) else { return }
        let account = binding.accountID
        let request = pairingRequest, check = pairingCheck.uppercased()
        busy = true; status = ""; pairingOffer = nil
        job = Task { @MainActor in
            defer { if !Task.isCancelled { busy = false } }
            do {
                guard try PersonalPairingIssuer.verificationCode(for: request) == check else { throw PersonalPairingError.mismatch }
                let offer = try await Task.detached {
                    try SpyderSeedRecovery.withWallet(account) { phrase in
                        try PersonalPairingIssuer.issue(requestCode: request, confirmedCode: check, phrase: phrase, expectedIdentityID: bound.identityID)
                    }
                }.value
                guard !Task.isCancelled, testOnly, wallet.unlocked, SpyderPersonalBinding.saved == binding, certificate == bound, pairingRequest == request, pairingCheck.uppercased() == check else { return }
                pairingOffer = offer; status = "Ответ создан. Проверьте код на экране Kelvin."
            } catch { if !Task.isCancelled { status = error.localizedDescription } }
        }
    }
}
