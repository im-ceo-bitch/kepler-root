import SwiftUI

private struct PayLanguageKey: EnvironmentKey { static let defaultValue = SpyderPayLanguage.ru }
extension EnvironmentValues {
    var spyderPayLanguage: SpyderPayLanguage {
        get { self[PayLanguageKey.self] }
        set { self[PayLanguageKey.self] = newValue }
    }
}

/// This is a diagnostic/onboarding view, not a simulator. No credentials,
/// privileged operator endpoints, or fabricated financial data are shown.
@MainActor
struct SpyderPaySandboxView: View {
    @ObservedObject var model: SpyderPayModel
    @Environment(\.spyderPayLanguage) private var language
    @State private var requestedSlot: SpyderPayTestSlot?

    private var healthTitle: String {
        switch model.health {
        case .unchecked: return language.text("Не проверен", "Tekshirilmagan", "Not checked")
        case .checking: return language.text("Проверяем…", "Tekshirilmoqda…", "Checking…")
        case .compatible: return language.text("API v3 · тестовый", "API v3 · sinov", "API v3 · test only")
        case .unavailable: return language.text("Сервер недоступен", "Server mavjud emas", "Server unavailable")
        case .incompatible: return language.text("Несовместимый сервер", "Mos kelmaydigan server", "Incompatible server")
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Sandbox Center").font(.title3.bold())
            Label(language.text("Реальные деньги запрещены", "Haqiqiy pul taqiqlangan", "Real money disabled"), systemImage: "lock.shield").font(.subheadline.weight(.medium))
            VStack(alignment: .leading, spacing: 8) {
                Text(language.text("Сервер", "Server", "Server")).font(.caption).foregroundStyle(WalletTheme.secondary)
                if let host = model.configuration?.origin.host { Text(host).font(.subheadline.monospaced()).textSelection(.enabled) }
                else { Text(language.text("Не настроен в сборке", "Yig‘ilmada sozlanmagan", "Not configured in build")).font(.subheadline) }
                Label(healthTitle, systemImage: model.health == .compatible ? "checkmark.shield" : "network").font(.subheadline)
                if let checked = model.lastHealthCheck { Text(checked.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(WalletTheme.secondary) }
                Text(language.text("Проверка доступности не гарантирует готовность банка или проведение платежей.", "Mavjudlik tekshiruvi bank tayyorligini yoki to‘lov bajarilishini kafolatlamaydi.", "Liveness does not prove bank readiness or payment completion.")).font(.caption).foregroundStyle(WalletTheme.secondary)
            }
            Button(language.text("Проверить сервер", "Serverni tekshirish", "Check server")) { model.checkServer() }
                .buttonStyle(SpyderPayActionStyle(false)).disabled(!model.configured || model.busy)
            Divider()
            Text(language.text("Тестовые пользователи", "Sinov foydalanuvchilari", "Test users")).font(.headline)
            ForEach(SpyderPayTestSlot.allCases) { slot in
                Button { if slot != model.testSlot { requestedSlot = slot } } label: {
                    HStack(spacing: 12) {
                        Text(slot == .merchant ? "BIZ" : slot.label).font(.headline).frame(width: 44, height: 44).background(WalletTheme.canvas, in: Circle())
                        VStack(alignment: .leading, spacing: 4) {
                            Text(language.text("Профиль", "Profil", "Profile") + " " + slot.label).font(.subheadline.weight(.medium))
                            Text(slot == model.testSlot && model.connected ? language.text("Сессия активна", "Seans faol", "Session active") : model.slots.bindings[slot] != nil ? language.text("Требуется повторный вход", "Qayta kirish kerak", "Sign in again") : language.text("Не авторизован", "Kirilmagan", "Not signed in")).font(.caption).foregroundStyle(WalletTheme.secondary)
                        }
                        Spacer()
                        if slot == model.testSlot { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                        else { Image(systemName: "chevron.right").font(.caption).foregroundStyle(WalletTheme.secondary) }
                    }.frame(minHeight: 48).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(model.busy || slot == model.testSlot)
                .accessibilityAddTraits(slot == model.testSlot ? .isSelected : [])
            }
            Text(language.text("Для каждого профиля используйте отдельного пользователя тестового OIDC. При смене профиля предыдущая сессия закрывается.", "Har bir profil uchun alohida sinov OIDC foydalanuvchisidan foydalaning. Profil almashtirilganda avvalgi seans yopiladi.", "Use a different test OIDC user for each profile. Switching closes the previous session.")).font(.caption).foregroundStyle(WalletTheme.secondary)
            if model.connected {
                Button(language.text("Выйти из платёжной сессии", "To‘lov seansidan chiqish", "Sign out of Pay")) { model.lock(); model.open(.profile) }
                    .buttonStyle(SpyderPayActionStyle(false)).disabled(model.busy)
                if model.pendingOperation != nil || model.pendingElsewhere || model.storageBlocked {
                    Label(language.text("Есть незавершённые операции. Проверьте их в исходном профиле.", "Yakunlanmagan amallar bor. Ularni asl profilda tekshiring.", "Unresolved operations. Check them in the original profile."), systemImage: "exclamationmark.shield").font(.caption)
                }
            } else {
                Button(language.text("Войти в профиль", "Profilga kirish", "Sign in to profile") + " " + model.testSlot.label) { model.login() }
                    .buttonStyle(SpyderPayActionStyle()).disabled(!model.configured || model.busy)
            }
            if let notice = model.notice { Label(notice, systemImage: "info.circle").font(.footnote).foregroundStyle(WalletTheme.secondary) }
            if model.busy { ProgressView().frame(maxWidth: .infinity) }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .confirmationDialog(language.text("Сменить тестовый профиль?", "Sinov profilini almashtirasizmi?", "Switch test profile?"), isPresented: Binding(get: { requestedSlot != nil }, set: { if !$0 { requestedSlot = nil } }), titleVisibility: .visible, presenting: requestedSlot) { slot in
            Button(language.text("Переключить", "Almashtirish", "Switch")) { model.switchTestSlot(slot); requestedSlot = nil }
            Button(language.text("Отмена", "Bekor qilish", "Cancel"), role: .cancel) { requestedSlot = nil }
        } message: { _ in
            Text(language.text("Текущая сессия будет закрыта. Незавершённые операции сохраняются для проверки.", "Joriy seans yopiladi. Yakunlanmagan amallar tekshirish uchun saqlanadi.", "The current session will close. Unresolved operations remain available for recovery."))
        }
    }
}
