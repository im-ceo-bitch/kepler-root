#if SPYDER_MESSENGER_V2
import SwiftUI
import LocalAuthentication
import SpyderCore

/// Network status is independent of the local vault and finance service.
/// Never show a successful enrollment based on a submitted operation.
struct SpyderNetworkIdentityPanel: View {
    @EnvironmentObject private var wallet: WalletAccess
    @Environment(\.scenePhase) private var phase
    let identity: String
    let device: String
    @State private var status: SpyderAccountNetwork.Status?
    @State private var requestedName = ""
    @State private var notice: String?
    @State private var busy = false
    @State private var task: Task<Void, Never>?
    @State private var generation = UUID()
    @State private var submissionEnabled = false
    @State private var pending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            Label(sidText("Сетевой Spyder ID", "Network Spyder ID"), systemImage: "network").font(.headline)
            Text(sidText("Экспериментальная сеть · 0 SPD", "Experimental network · 0 SPD")).font(.footnote).foregroundStyle(WalletTheme.secondary)
            if let status {
                Text(stageTitle(status.stage)).font(.subheadline.weight(.medium))
                Text(sidText("Проверено на высоте \(status.height)", "Verified at height \(status.height)")).font(.footnote).foregroundStyle(WalletTheme.secondary)
                if let name = status.active_name { Text(name).font(.title3.weight(.semibold)).textSelection(.enabled) }
                if status.stage == "device_active", status.active_name == nil {
                    TextField(sidText("Публичное имя .spyder", "Public .spyder name"), text: $requestedName)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().disabled(busy || pending)
                    Text(sidText("3–32 латинских буквы, цифры или внутренний дефис. Имя публично.", "3–32 Latin letters, digits or interior hyphens. Your name is public.")).font(.footnote).foregroundStyle(WalletTheme.secondary)
                }
                if submissionEnabled, !pending, status.stage == "unregistered" || status.stage == "device_missing" || (status.stage == "device_active" && status.active_name == nil) {
                    Button(action: { start(write: true) }) {
                        Text(status.stage == "device_active" ? sidText("Зарегистрировать имя", "Register name") : sidText("Продолжить регистрацию", "Continue registration"))
                    }.buttonStyle(SpyderActionButtonStyle()).disabled(busy || (status.stage == "device_active" && (try? IdentityNetworkOperation.label(requestedName)) == nil))
                }
            }
            Button(action: { start(write: false) }) { Label(sidText("Проверить состояние сети", "Check network status"), systemImage: "arrow.clockwise") }
                .buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(busy)
            if busy { ProgressView().accessibilityLabel(sidText("Проверка сети", "Checking network")) }
            if let notice { Text(notice).font(.footnote).foregroundStyle(WalletTheme.secondary) }
        }
        .onAppear { start(write: false) }
        .onDisappear { reset() }
        .onChange(of: wallet.identitySessionEpoch) { _, _ in reset() }
        .onChange(of: phase) { _, value in if value == .background { reset() } }
        .onChange(of: wallet.unlocked) { _, value in if !value { reset() } }
    }
    private func stageTitle(_ stage: String) -> String {
        switch stage {
        case "unregistered": return sidText("ID не зарегистрирован на проверенной высоте", "ID not registered at the verified height")
        case "device_missing": return sidText("ID зарегистрирован, устройство не добавлено", "ID registered, device not enrolled")
        case "device_active": return sidText("ID и устройство подтверждены", "ID and device verified")
        case "device_blocked": return sidText("Устройство отозвано или имеет другую роль", "Device revoked or wrong role")
        default: return sidText("Состояние недоступно", "Status unavailable")
        }
    }
    private func reset() {
        generation = UUID(); task?.cancel(); task = nil; busy = false; status = nil; notice = nil; pending = false; submissionEnabled = false
    }
    private struct Pending: Codable {
        let stage: String; let until: UInt64
        func waiting(_ state: SpyderAccountNetwork.Status) -> Bool { stage == state.stage && state.height <= until && !(stage == "device_active" && state.active_name != nil) }
    }
    private func start(write: Bool) {
        guard !busy, let ticket = wallet.identityTicket, ticket.identityID == identity else { return }
        let token = UUID(); generation = token; busy = true; notice = nil; status = nil
        let nameInput = requestedName
        task = Task { @MainActor in
            let current: () -> Bool = { generation == token && !Task.isCancelled && wallet.isCurrentIdentity(ticket, active: phase != .background) }
            defer { if generation == token { busy = false; task = nil } }
            do {
                let network = try SpyderAccountNetwork()
                submissionEnabled = network.canSubmit
                let key = "spyder.identity.pending.v1.\(network.genesis).\(identity).\(device)"
                var state = try await network.status(identity: identity, device: device, controller: nil, name: nil, stillCurrent: current)
                guard current() else { return }
                status = state
                if let data = UserDefaults.standard.data(forKey: key), let previous = try? JSONDecoder().decode(Pending.self, from: data), previous.waiting(state) {
                    pending = true; notice = sidText("Операция ожидает финализации или окончания срока действия. Проверьте сеть позже.", "Operation awaits finality or expiry. Check network again."); return
                }
                pending = false; UserDefaults.standard.removeObject(forKey: key)
                guard write else {
                    if !network.canSubmit { notice = sidText("Отправка операций в этой сборке не настроена.", "Operation submission is not configured in this build.") }
                    return
                }
                guard network.canSubmit, state.stage != "device_blocked", !(state.stage == "device_active" && state.active_name != nil) else { return }
                let label = state.stage == "device_active" ? try IdentityNetworkOperation.label(nameInput) : nil
                // WalletVault invalidates the context passed to revealForSigning.
                // Never reuse that context for device-credential authentication.
                let controller: String? = try {
                    guard state.stage == "unregistered" else { return nil }
                    let rootContext = LAContext(); defer { rootContext.invalidate() }
                    let words = try WalletVault.revealForSigning(id: ticket.rootAccountID, reason: "Spyder ID", context: rootContext)
                    guard current() else { throw CancellationError() }
                    return try PersonalIdentityStore.networkController(phrase: words.joined(separator: " "))
                }()
                let initialStage = state.stage
                state = try await network.status(identity: identity, device: device, controller: controller, name: label, stillCurrent: current)
                guard current() else { return }
                status = state
                guard state.stage == initialStage else { notice = sidText("Состояние изменилось. Проверьте новый этап.", "State changed. Review the next step."); return }
                guard let payload = state.payload else { notice = sidText("Имя недоступно или операция не разрешена на проверенной высоте.", "Name unavailable or operation not allowed at the verified height."); return }
                let context = LAContext(); defer { context.invalidate() }
                guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: sidText("Подтвердите бесплатную регистрацию Spyder ID", "Approve free Spyder ID registration")), current() else { return }
                let signed: Data = try {
                    let rootContext = LAContext(); defer { rootContext.invalidate() }
                    let words = try WalletVault.revealForSigning(id: ticket.rootAccountID, reason: "Spyder ID", context: rootContext)
                    guard current() else { throw CancellationError() }
                    return try PersonalIdentityStore.signNetworkSetup(phrase: words.joined(separator: " "), payload: payload, expectedGenesis: network.genesis, expectedIdentity: identity, expectedDevice: device, expectedName: label, height: state.height, context: context)
                }()
                guard current() else { return }
                // Record only public operation metadata BEFORE POST. An ambiguous
                // network failure is never automatically retried.
                UserDefaults.standard.set(try JSONEncoder().encode(Pending(stage: state.stage, until: payload.valid_until)), forKey: key)
                pending = true
                try await network.submit(signed, stillCurrent: current)
                guard current() else { return }
                notice = sidText("Операция отправлена, но ещё не подтверждена. Проверьте сеть.", "Operation submitted, not yet finalized. Check network.")
            } catch {
                guard current() else { return }
                status = nil
                notice = sidText("Не удалось подтвердить состояние сети. Локальный аккаунт и данные сохранены. Повторите проверку.", "Could not verify network state. Local account and data are preserved. Check again.")
            }
        }
    }
}
#endif
