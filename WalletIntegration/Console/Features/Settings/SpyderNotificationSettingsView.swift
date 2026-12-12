import SwiftUI
import UserNotifications

private enum SpyderAlertTone: String, CaseIterable, Identifiable {
    case pulse, system, mute
    var id: String { rawValue }
    var label: String {
        switch self {
        case .pulse: "Spyder Pulse"
        case .system: "Системный звук"
        case .mute: "Без звука"
        }
    }
}

/// The APNs path is diagnosed in three separate layers; 'queued' is NOT proof of delivery.
struct SpyderNotificationSettingsView: View {
    @EnvironmentObject private var chat: SpyderChatStore
    @AppStorage("spyder.chat.sound.preference") private var tone = "pulse"
    @AppStorage("spyder.chat.sound.sent.enabled") private var sendingSound = true
    @State private var permission = "Проверяем…"
    @State private var checking = false

    @EnvironmentObject private var walletPush: SpyderWalletPushStore

    var body: some View {
        List {
            SpyderWalletPushSettingsSection()
            Section {
                Toggle("Сообщения и приглашения", isOn: Binding(
                    get: { chat.pushEnabled },
                    set: { enabled in Task {
                        if enabled { await chat.enablePush() } else { await chat.disablePush() }
                        await reloadDiagnostics()
                    }})).disabled(!chat.hasIdentity)
            } header: { Text("Чаты") } footer: {
                Text("Push мессенджера не содержит текст сообщения. Финансовые подписки не требуют личности чата.")
            }
            Section("Звуки") {
                Picker("Звук входящих", selection: $tone) {
                    ForEach(SpyderAlertTone.allCases) { option in Text(option.label).tag(option.rawValue) }
                }
                .onChange(of: tone) { _, selected in Task { await chat.updatePushSound(selected); await walletPush.sync() } }
                Button { SpyderSonicPlayer.shared.preview("spyder_receive") } label: { Label("Прослушать Spyder Pulse", systemImage: "play.circle") }
                Toggle("Звук отправки сообщения", isOn: $sendingSound)
                Button { SpyderSonicPlayer.shared.preview("spyder_sent") } label: { Label("Прослушать звук отправки", systemImage: "play.circle") }
            }
            Section("Диагностика доставки") {
                LabeledContent("Разрешение iOS", value: permission)
                LabeledContent("Cloudflare → APNs", value: chat.pushProviderReady.map { $0 ? "Настроено" : "Не настроено" } ?? "Не проверено")
                LabeledContent("Подписка чатов", value: chat.pushRegisteredOnServer.map { $0 ? "Зарегистрирована" : "Нет" } ?? "Не проверена")
                if let serverTone = chat.pushSoundOnServer { LabeledContent("Звук на сервере", value: SpyderAlertTone(rawValue: serverTone)?.label ?? serverTone) }
                if let status = chat.lastAPNsResponse { LabeledContent("Последний ответ Apple", value: status == 200 ? "200 · принято APNs" : "HTTP \(status)") }
                if let attempted = chat.lastAPNsAttempt { Text("Последняя попытка: " + attempted).font(.caption).foregroundStyle(.secondary) }
                if let pushStatus = chat.pushStatus { Text(pushStatus).font(.footnote).foregroundStyle(.secondary) }
                Button(checking ? "Проверяем…" : "Проверить подключение") { Task { await reloadDiagnostics(); await walletPush.refresh() } }.disabled(checking)
                Button("Отправить тестовое уведомление чата") { Task { await chat.sendTestPush() } }.disabled(!chat.pushEnabled || chat.pushRegisteredOnServer != true)
            }
            Section { Text("Принятие запроса APNs не гарантирует появление баннера. Показ и звук зависят от настроек iOS и Фокусирования.").font(.footnote).foregroundStyle(.secondary) }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Уведомления и звуки")
        .navigationBarTitleDisplayMode(.large)
        .task { await reloadDiagnostics(); await walletPush.refresh() }
    }

    private func reloadDiagnostics() async {
        guard !checking else { return }
        checking = true
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized: permission = "Разрешено"
        case .provisional: permission = "Тихие уведомления"
        case .denied: permission = "Запрещено — открой настройки iPhone"
        case .notDetermined: permission = "Не запрошено"
        case .ephemeral: permission = "Временное"
        @unknown default: permission = "Неизвестно"
        }
        await chat.refreshPushDiagnostics()
        checking = false
    }
}
