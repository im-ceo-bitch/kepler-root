import SwiftUI
import LocalAuthentication
import UserNotifications
import UIKit

@MainActor
struct SpyderPaySecurityView: View {
    @ObservedObject var model: SpyderPayModel
    @Environment(\.spyderPayLanguage) private var language
    @Environment(\.scenePhase) private var phase
    @AppStorage("spyder.pay.deviceAuth.v1") private var deviceAuth = false
    @AppStorage("spyder.pay.privacyHidden") private var hideAmounts = false
    @State private var authentication = false
    @State private var authMessage: String?
    @State private var notificationStatus: UNAuthorizationStatus?
    @State private var confirmation = false
    @State private var testMessage: String?
    @State private var testingSound = false
    private func t(_ ru: String, _ uz: String, _ en: String) -> String { language.text(ru, uz, en) }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(t("Профиль и безопасность", "Profil va xavfsizlik", "Profile and security")).font(.title3.bold())
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle").font(.system(size: 32))
                VStack(alignment: .leading, spacing: 4) {
                    Text(t("Тестовый профиль ", "Sinov profili ", "Test profile ") + model.testSlot.label).font(.headline)
                    Text(model.connected ? t("Серверная сессия активна", "Server seansi faol", "Server session active") : t("Нет активной сессии", "Faol seans yo‘q", "No active session")).font(.caption).foregroundStyle(WalletTheme.secondary)
                }
                Spacer(minLength: 0)
            }
            Divider()
            Toggle(isOn: Binding(get: { deviceAuth }, set: { value in changeAuthentication(value) })) {
                Label(t("Face ID / код устройства", "Face ID / qurilma kodi", "Face ID / device passcode"), systemImage: "faceid")
            }.disabled(authentication || model.busy)
            Text(t("Дополнительная локальная проверка перед входом. Не заменяет серверный OAuth, OTP или MFA. Код устройства допустим как резервный способ.", "Kirishdan oldin mahalliy tekshiruv. OAuth, OTP yoki MFA o‘rnini bosmaydi. Qurilma kodi zaxira usuli.", "Extra local check before sign-in. Does not replace server OAuth, OTP or MFA. Device passcode is a fallback.")).font(.caption).foregroundStyle(WalletTheme.secondary)
            if authentication { ProgressView() }
            if let authMessage { Text(authMessage).font(.caption).foregroundStyle(WalletTheme.secondary) }
            Toggle(isOn: $hideAmounts) { Label(t("Скрывать суммы", "Summalarni yashirish", "Hide amounts"), systemImage: "eye.slash") }
            Divider()
            Label(t("Уведомления", "Bildirishnomalar", "Notifications"), systemImage: "bell").font(.headline)
            Text(notificationLabel).font(.subheadline)
            Text(t("Разрешение относится ко всему приложению Wallet. Серверные Push Spyder Pay ещё не подключены; разрешение не включает платёжные уведомления автоматически.", "Ruxsat butun Wallet ilovasiga tegishli. Spyder Pay Push hali ulanmagan.", "Permission applies to the entire Wallet app. Spyder Pay server push is not connected; permission alone does not enable payment alerts.")).font(.caption).foregroundStyle(WalletTheme.secondary)
            Button { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } } label: { Label(t("Системные настройки", "Tizim sozlamalari", "System settings"), systemImage: "gearshape") }.buttonStyle(SpyderPayActionStyle(false))
            Button {
                testingSound = true; testMessage = nil
                Task { @MainActor in
                    defer { testingSound = false }
                    do {
                        try await SpyderPayNotifications.scheduleTest(title: "Spider Pay · Sandbox", body: t("Тестовое уведомление. Деньги не перемещались.", "Sinov bildirishnomasi. Pul o‘tkazilmadi.", "Test notification. No funds moved."))
                        testMessage = t("Запланировано через 2 секунды. Звук зависит от настроек iOS.", "2 soniyadan keyin. Ovoz iOS sozlamalariga bog‘liq.", "Scheduled in 2 seconds. Sound follows iOS settings.")
                    } catch { testMessage = t("Не удалось запланировать уведомление. Проверьте разрешения и звуковой ресурс.", "Bildirishnoma yuborilmadi. Ruxsatlarni tekshiring.", "Could not schedule notification. Check permissions and sound resource.") }
                    await refreshPermission()
                }
            } label: { Label(t("Тестовое уведомление", "Sinov bildirishnomasi", "Test notification"), systemImage: "speaker.wave.2") }.buttonStyle(SpyderPayActionStyle(false)).disabled(testingSound)
            if let testMessage { Text(testMessage).font(.caption).foregroundStyle(WalletTheme.secondary) }
            if model.connected {
                Button(role: .destructive) { confirmation = true } label: { Label(t("Завершить сессию", "Seansni tugatish", "End session"), systemImage: "lock") }.frame(minHeight: 44).disabled(model.busy)
            }
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 28))
        .task { await refreshPermission() }
        .onChange(of: phase) { _, value in if value == .active { Task { await refreshPermission() } } }
        .confirmationDialog(t("Завершить платёжную сессию?", "To‘lov seansini tugatish?", "End payment session?"), isPresented: $confirmation, titleVisibility: .visible) {
            Button(t("Завершить", "Tugatish", "End"), role: .destructive) { if !model.busy { model.lock() } }
        } message: { Text(t("Незавершённые операции останутся в защищённом хранилище. Для доступа потребуется повторный вход.", "Tugallanmagan amallar himoyalangan xotirada qoladi. Qayta kirish talab etiladi.", "Unresolved operations remain in secure storage. Sign in again to access them.")) }
    }
    private var notificationLabel: String {
        switch notificationStatus {
        case .authorized?: return t("Разрешены", "Ruxsat berilgan", "Authorized")
        case .denied?: return t("Запрещены", "Taqiqlangan", "Denied")
        case .notDetermined?: return t("Не запрошены", "So‘ralmagan", "Not requested")
        case .provisional?, .ephemeral?: return t("Ограниченное разрешение", "Cheklangan ruxsat", "Limited permission")
        default: return t("Статус неизвестен", "Holat noma’lum", "Unknown status")
        }
    }
    private func refreshPermission() async { notificationStatus = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus }
    private func changeAuthentication(_ value: Bool) {
        guard !authentication, !model.busy else { return }
        authentication = true; authMessage = nil
        Task { @MainActor in
            defer { authentication = false }
            let context = LAContext()
            var error: NSError?
            guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
                authMessage = t("Настройте код устройства в iOS.", "iOS qurilma kodini sozlang.", "Set a device passcode in iOS."); return
            }
            do {
                if try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: t("Изменить защиту Spider Pay", "Spider Pay himoyasini o‘zgartirish", "Change Spider Pay protection")) { deviceAuth = value }
            } catch { authMessage = t("Настройка не изменена.", "Sozlama o‘zgarmadi.", "Setting unchanged.") }
        }
    }
}
