import SwiftUI
import SpyderCore
import LocalAuthentication

@MainActor
struct WalletQRReceiveView: View {
    @EnvironmentObject private var access: WalletAccess
    @Environment(\.scenePhase) private var phase
    @State private var session: WalletQRTransfer.Session?
    @State private var response = ""
    @State private var confirmation = ""
    @State private var failure: String?
    @State private var consent = false
    let onRecovered: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Восстановление по QR").font(.largeTitle.bold())
            Text("На старом iPhone открой Безопасность → Перенос кошелька. Оба устройства должны находиться рядом. Сверь коды на двух экранах, не через сообщения.")
                .foregroundStyle(WalletTheme.secondary)
            Text("Перенос по QR пока не прошёл аудит безопасности. Не используйте его для кошельков с реальными средствами.").font(.footnote.weight(.semibold))
            Button { consent.toggle() } label: {
                Label("Подтверждаю: кошелёк без реальных средств", systemImage: consent ? "checkmark.square.fill" : "square")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }.buttonStyle(.plain).accessibilityValue(consent ? "Подтверждено" : "Не подтверждено")
            if let current = session {
                requestContent(current)
            }
            Button(session == nil ? "Создать запрос" : "Начать заново") { begin() }
                .buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(!consent)
            if let failure { Text(failure).font(.footnote).foregroundStyle(WalletTheme.secondary) }
        }.foregroundStyle(WalletTheme.ink).privacySensitive()
            .onChange(of: consent) { _, value in if !value { reset() } }
            .onChange(of: phase) { _, value in if value == .background { reset() } }
            .onDisappear { reset() }
    }

    private func requestContent(_ current: WalletQRTransfer.Session) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            PersonalPairingCodeView(code: current.code)
            Text("Код запроса (введи на старом iPhone)").font(.footnote)
            Text(current.verification).font(.title3.monospaced())
            Text("Затем считай ответ со старого iPhone. Запрос действителен пять минут.").font(.footnote)
            PersonalPairingImportView(prefix: WalletQRTransfer.responsePrefix) { value in response = value; confirmation = "" }
            TextField("Код зашифрованного ответа", text: $response, axis: .vertical)
                .textFieldStyle(.roundedBorder).autocorrectionDisabled().textInputAutocapitalization(.never)
                .onChange(of: response) { _, _ in confirmation = "" }
            TextField("Проверочный код со старого iPhone", text: $confirmation)
                .textFieldStyle(.roundedBorder).autocorrectionDisabled().textInputAutocapitalization(.characters)
            Button("Восстановить кошелёк") { recover(current) }
                .buttonStyle(SpyderActionButtonStyle()).disabled(!consent || response.isEmpty || confirmation.count != 16)
        }
    }

    private func begin() {
        reset()
        do { session = try WalletQRTransfer.Session() }
        catch { failure = error.localizedDescription }
    }
    private func recover(_ current: WalletQRTransfer.Session) {
        guard consent, phase == .active else { return }
        do {
            let phrase = try current.recover(responseCode: response, confirmation: confirmation)
            if access.savePhrase(phrase) {
                let identityCandidate = phrase.split(separator: " ").count == 24
                reset(); onRecovered(identityCandidate)
            } else { reset() }
        } catch { failure = error.localizedDescription }
    }
    private func reset() { session = nil; response = ""; confirmation = ""; failure = nil }
}

@MainActor
struct WalletQRSendView: View {
    @EnvironmentObject private var access: WalletAccess
    @Environment(\.scenePhase) private var phase
    @State private var requestCode = ""
    @State private var confirmation = ""
    @State private var consent = false
    @State private var offer: WalletQRTransfer.Offer?
    @State private var failure: String?
    @State private var context: LAContext?
    @State private var attempt: UUID?
    @State private var job: Task<Void, Never>?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Перенос кошелька").font(.title.bold())
                Text("На новом iPhone создай QR-запрос. Сверь проверочный код лично. Ответ содержит зашифрованную фразу восстановления, которую может открыть только новое устройство.")
                Text("Перенос даёт новому устройству полный доступ к средствам. Не подтверждай чужой запрос.").font(.footnote.weight(.semibold))
                Text("Перенос по QR пока не прошёл аудит безопасности. Не используйте его для кошельков с реальными средствами.").font(.footnote.weight(.semibold))
                Button { consent.toggle() } label: {
                    Label("Подтверждаю: кошелёк без реальных средств", systemImage: consent ? "checkmark.square.fill" : "square")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }.buttonStyle(.plain).accessibilityValue(consent ? "Подтверждено" : "Не подтверждено")
                PersonalPairingImportView(prefix: WalletQRTransfer.requestPrefix) { value in requestCode = value }
                TextField("Код запроса", text: $requestCode, axis: .vertical).textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                TextField("Проверочный код с нового iPhone", text: $confirmation).textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled().textInputAutocapitalization(.characters)
                Button(attempt == nil ? "Подтвердить Face ID и создать ответ" : "Авторизация…") { issue() }
                    .buttonStyle(SpyderActionButtonStyle()).disabled(!consent || !access.unlocked || attempt != nil || requestCode.isEmpty || confirmation.count != 16)
                if let result = offer { offerContent(result) }
                if let failure { Text(failure).font(.footnote).foregroundStyle(WalletTheme.secondary) }
            }.padding(WalletTheme.pageInset).foregroundStyle(WalletTheme.ink)
        }.background(WalletTheme.canvas).privacySensitive()
            .onChange(of: requestCode) { _, _ in cancel(); confirmation = "" }
            .onChange(of: confirmation) { _, _ in cancel() }
            .onChange(of: consent) { _, value in if !value { cancel() } }
            .onChange(of: access.activeWalletID) { _, _ in reset() }
            .onChange(of: access.unlocked) { _, value in if !value { reset() } }
            .onChange(of: phase) { _, value in if value == .background { reset() } }
            .onDisappear { reset() }
    }
    private func offerContent(_ result: WalletQRTransfer.Offer) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            PersonalPairingCodeView(code: result.code)
            Text("Код ответа (введи на новом iPhone)").font(.footnote)
            Text(result.confirmation).font(.title3.monospaced())
            Button("Завершить и очистить") { reset() }.buttonStyle(SpyderActionButtonStyle(.secondary))
        }
    }
    private func issue() {
        guard consent, access.sessionReady, access.unlocked, attempt == nil else { return }
        do {
            let request = try WalletQRTransfer.validateRequest(requestCode, confirmation: confirmation)
            let id = access.activeWalletID
            let token = UUID()
            let auth = LAContext()
            attempt = token; context = auth; failure = nil; offer = nil
            job = Task { @MainActor in
                defer { if attempt == token { attempt = nil; context = nil; job = nil } }
                do {
                    let result = try await Task.detached(priority: .userInitiated) {
                        let words = try WalletVault.revealForSigning(id: id, reason: "Разрешить перенос кошелька на другое устройство", context: auth)
                        return try WalletQRTransfer.issue(request: request, phrase: words.joined(separator: " "))
                    }.value
                    guard !Task.isCancelled, attempt == token, access.unlocked, access.activeWalletID == id, consent else { return }
                    offer = result
                } catch { if !Task.isCancelled, attempt == token { failure = error.localizedDescription } }
            }
        } catch { failure = error.localizedDescription }
    }
    private func cancel() { job?.cancel(); job = nil; context?.invalidate(); context = nil; attempt = nil; offer = nil; failure = nil }
    private func reset() { cancel(); requestCode = ""; confirmation = ""; consent = false }
}
