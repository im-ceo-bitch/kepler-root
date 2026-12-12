import SwiftUI
import UniformTypeIdentifiers

#if SPYDER_PASS_ICLOUD
struct PassCloudView: View {
    @EnvironmentObject private var store: SpyderIDStore
    @State private var recovery = ""
    @State private var known = false
    @State private var generated = false
    @State private var confirmed = false
    @State private var busy = false
    @State private var message: String?
    @State private var lastSync: Date?
    @State private var autoSync = false
    @State private var job: Task<Void, Never>?
    var body: some View {
        SIDPage {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: "icloud").font(.largeTitle).foregroundStyle(WalletTheme.accentText)
                Text("iCloud Sync").font(.largeTitle.bold())
                Text(sidText("Содержимое шифруется на устройстве до отправки. Apple Account не является ключом расшифровки.", "Content is encrypted on device before upload. Your Apple Account is not the decryption key.")).font(.subheadline)
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(WalletTheme.onInk).background(WalletTheme.ink, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
            if let lastSync { Label(lastSync.formatted(date: .abbreviated, time: .shortened), systemImage: "clock"); Text(sidText("Последняя подтверждённая синхронизация, не текущий статус.", "Last confirmed sync, not current status.")).font(.caption).foregroundStyle(WalletTheme.secondary) }
            if !known {
                Text(sidText("На первом устройстве создай ключ. На другом введи тот же ключ. Сохрани его отдельно.", "Create a key on the first device. Enter the same key on another device. Store it separately."))
                Button(sidText("Создать ключ синхронизации", "Create sync key")) { recovery = PassPortable.newKey(); generated = true; confirmed = false }.buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(busy)
                if generated {
                    Text(recovery).font(.body.monospaced()).textSelection(.disabled).privacySensitive()
                    Toggle(sidText("Ключ сохранён отдельно", "Key stored separately"), isOn: $confirmed)
                } else {
                    SecureField(sidText("Существующий ключ", "Existing key"), text: $recovery).textInputAutocapitalization(.never).autocorrectionDisabled().padding(16).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 18)).disabled(busy)
                }
            }
            if known, lastSync != nil {
                Toggle(sidText("Автоматически в открытом сейфе", "Automatically while unlocked"), isOn: Binding(get: { autoSync }, set: { value in
                    do { try store.setPassAutoSync(value); autoSync = value } catch { message = sidText("Настройка не сохранена.", "Setting not saved.") }
                })).disabled(busy)
                if let status = store.passAutoStatus { Text(status).font(.caption).foregroundStyle(WalletTheme.secondary) }
            }
            Text(sidText("Двусторонняя синхронизация по запросу. Удаления могут перейти на другое устройство. При конфликте ни одна версия не перезаписывается; создай отдельные резервные копии.", "Two-way on-demand sync. Deletions may propagate. Conflicting versions are never overwritten; make separate backups.")).font(.footnote).foregroundStyle(WalletTheme.secondary)
            Button(sidText("Синхронизировать", "Sync now")) { start() }.buttonStyle(SpyderActionButtonStyle(.primary)).disabled(busy || (!known && ((try? PassPortable.key(recovery)) == nil || (generated && !confirmed))))
            if busy { ProgressView(sidText("Проверка и синхронизация", "Checking and syncing")) }
            if let message { Text(message).font(.subheadline) }
        }.navigationTitle("iCloud Sync").navigationBarTitleDisplayMode(.inline)
        .onAppear { load() }.onDisappear { clear() }
        .onChange(of: store.passAutoStatus) { _, _ in if store.unlocked { load() } }
        .onChange(of: store.unlocked) { _, value in if !value { clear() } }
        .privacySensitive().modifier(SIDPrivacyShield())
    }
    private func load() {
        do { if let state = try store.readPassCloudState() { known = true; lastSync = state.lastSync; autoSync = state.autoSync == true } }
        catch { message = sidText("Не удалось прочитать настройки синхронизации. Данные не изменены.", "Could not read sync settings. Data was not changed.") }
    }
    private func start() {
        guard !busy else { return }; busy = true; message = nil
        job = Task { @MainActor in
            defer { busy = false }
            do {
                let secret = try store.readPassCloudState()?.recovery ?? recovery
                let result = try await PassCloud.sync(store: store, recovery: secret)
                guard !Task.isCancelled, store.unlocked else { return }
                switch result {
                case .equal, .upload, .download:
                    message = sidText("Синхронизация завершена.", "Synchronization completed."); recovery = ""; generated = false; confirmed = false; load()
                case .conflict: message = sidText("Конфликт версий. Ни одна версия не заменена. Сохрани копии с обоих устройств.", "Version conflict. Neither version was replaced. Back up both devices.")
                }
            } catch { if !Task.isCancelled { message = sidText("Синхронизация не подтверждена. Проверь iCloud, ключ, Spyder ID и настройку CloudKit. Локальная копия остаётся доступной.", "Sync not confirmed. Check iCloud, key, Spyder ID and CloudKit configuration. Local copy remains available.") } }
        }
    }
    private func clear() { job?.cancel(); job = nil; recovery = ""; generated = false; confirmed = false; busy = false; known = false; lastSync = nil; autoSync = false; message = nil }
}

#else
struct PassCloudView: View {
    var body: some View {
        SIDPage {
            Image(systemName: "icloud.slash").font(.largeTitle).foregroundStyle(WalletTheme.secondary)
            Text("iCloud Sync").font(.largeTitle.bold())
            Text(sidText("Временно недоступно", "Temporarily unavailable")).font(.title2.bold())
            Text(sidText("Облачная синхронизация отключена в этой версии. Локальное хранилище, экспорт и резервное копирование на USB доступны. Существующие облачные копии не удаляются.", "Cloud sync is disabled in this version. Local storage, export and USB backups remain available. Existing cloud copies are not deleted.")).font(.subheadline).foregroundStyle(WalletTheme.secondary)
        }.navigationTitle("iCloud Sync").navigationBarTitleDisplayMode(.inline)
        .privacySensitive().modifier(SIDPrivacyShield())
    }
}
#endif

struct PassDriveView: View {
    @EnvironmentObject private var store: SpyderIDStore
    @State private var key = ""
    @State private var generated = false
    @State private var confirmed = false
    @State private var picker = false
    @State private var busy = false
    @State private var reading = false
    @State private var message: String?
    @State private var versions: [URL] = []
    @State private var root: URL?
    @State private var preview: [SpyderIDRecord]?
    @State private var query = ""
    @State private var selected: SpyderIDRecord?
    @State private var job: Task<Void, Never>?
    @Environment(\.scenePhase) private var phase
    var body: some View {
        SIDPage {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: "externaldrive").font(.largeTitle).foregroundStyle(WalletTheme.accentText)
                Text("Vault Drive").font(.largeTitle.bold())
                Text(sidText("Твоя физическая резервная копия. Только изменённые записи записываются повторно; предыдущие версии сохраняются.", "Your physical backup. Only changed records are written again; earlier versions are kept."))
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(WalletTheme.onInk).background(WalletTheme.ink, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
            Button(sidText("Новый ключ накопителя", "New drive key")) { key = PassPortable.newKey(); generated = true; confirmed = false }.buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(busy || root != nil)
            if generated { Text(key).font(.body.monospaced()).privacySensitive(); Toggle(sidText("Ключ сохранён отдельно", "Key stored separately"), isOn: $confirmed) }
            else { SecureField(sidText("Ключ накопителя", "Drive key"), text: $key).textInputAutocapitalization(.never).autocorrectionDisabled().padding(16).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 18)).disabled(busy || root != nil) }
            Button(sidText("Выбрать папку и обновить копию", "Choose folder and update backup")) { reading = false; picker = true }.buttonStyle(SpyderActionButtonStyle(.primary)).disabled(!ready)
            Button(sidText("Открыть историю копий", "Open backup history")) { reading = true; picker = true }.buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(!ready)
            Text(sidText("Выбери корневую папку накопителя в системных Файлах. Не отсоединяй его до проверки. История не удаляется автоматически.", "Choose the drive's root folder in system Files. Do not unplug before verification. History is not automatically deleted.")).font(.footnote).foregroundStyle(WalletTheme.secondary)
            if !versions.isEmpty {
                Text(sidText("История версий", "Backup history")).font(.title2.bold())
                ForEach(versions, id: \.self) { url in
                    Button { openVersion(url) } label: { Label(versionTitle(url), systemImage: "clock.arrow.circlepath").frame(minHeight: 44) }.disabled(busy)
                }
            }
            if let preview {
                Text(sidText("Только просмотр", "Read only") + " · \(preview.count)").font(.headline)
                SpyderVaultSearchField(query: $query, prompt: sidText("Поиск", "Search"), clearAccessibilityLabel: sidText("Очистить поиск", "Clear search"))
                ForEach((query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? preview : PassSearch.results(preview, query: query))) { item in
                    Button { selected = item } label: { Label(item.title, systemImage: item.kind.symbol).frame(minHeight: 44) }
                }
                Button(sidText("Добавить записи без замены", "Import without replacing")) { run { try await store.authorizeSensitiveAccess(); _ = try store.mergePortable(preview); self.preview = nil; message = sidText("Записи добавлены.", "Records imported.") } }.buttonStyle(SpyderActionButtonStyle(.primary)).disabled(busy)
            }
            if busy { ProgressView() }
            if let message { Text(message).font(.subheadline) }
        }.navigationTitle("Vault Drive").navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picker, allowedContentTypes: [.folder]) { result in
            guard store.unlocked else { return }
            run {
                try await store.authorizeSensitiveAccess()
                let url = try result.get(); let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
                let crypto = try PassPortable.key(key)
                if reading {
                    versions = try PassDrive.manifests(url.appendingPathComponent("SpyderPass", isDirectory: true)); root = url
                    message = versions.isEmpty ? sidText("Копии не найдены.", "No backups found.") : nil
                } else {
                    let records = try store.latestPassRecords()
                    // External I/O and encryption are off the main actor. A cancelled task must not publish success.
                    let worker = Task.detached(priority: .userInitiated) { try PassDrive.write(records, root: url, key: crypto) }
                    let receipt = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                    guard store.unlocked, !Task.isCancelled else { throw SpyderIDFailure.locked }
                    message = sidText("Копия проверена. Новых: ", "Backup verified. New: ") + "\(receipt.written) · " + sidText("повторно использовано: ", "reused: ") + "\(receipt.reused)"
                }
            }
        }
        .sheet(item: $selected) { item in NavigationStack { PassBackupRecordView(item: item).environmentObject(store) } }
        .onChange(of: phase) { _, value in if value == .background { clear() } }
        .onChange(of: store.unlocked) { _, value in if !value { clear() } }.onDisappear { clear() }
        .privacySensitive().modifier(SIDPrivacyShield())
    }
    private func versionTitle(_ url: URL) -> String {
        if let millis = Double(url.lastPathComponent.prefix(20)) { return Date(timeIntervalSince1970: millis / 1000).formatted(date: .abbreviated, time: .shortened) }
        return sidText("Резервная копия", "Backup")
    }
    private var ready: Bool { !busy && root == nil && (try? PassPortable.key(key)) != nil && (!generated || confirmed) }
    private func openVersion(_ url: URL) {
        guard let root else { return }
        run {
            try await store.authorizeSensitiveAccess()
            let access = root.startAccessingSecurityScopedResource(); defer { if access { root.stopAccessingSecurityScopedResource() } }
            let crypto = try PassPortable.key(key)
            let worker = Task.detached(priority: .userInitiated) { try PassDrive.readManifest(url, key: crypto) }
            let records = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
            guard store.unlocked, !Task.isCancelled else { throw SpyderIDFailure.locked }
            preview = records; query = ""
        }
    }
    private func run(_ action: @escaping @MainActor () async throws -> Void) { guard !busy else { return }; busy = true; message = nil; job = Task { @MainActor in defer { busy = false }; do { try await action() } catch { if !Task.isCancelled { message = sidText("Операция не завершена. Проверь накопитель и ключ. Предыдущие копии не удаляются.", "Operation incomplete. Check the drive and key. Prior backups are not deleted.") } } } }
    private func clear() { job?.cancel(); job = nil; busy = false; key = ""; generated = false; confirmed = false; versions = []; root = nil; preview = nil; query = ""; selected = nil; message = nil }
}

struct PassMigrationView: View {
    @EnvironmentObject private var store: SpyderIDStore
    var body: some View {
        SIDPage {
            Image(systemName: "iphone.and.arrow.forward").font(.largeTitle).foregroundStyle(WalletTheme.accentText)
            Text(sidText("Новый iPhone", "New iPhone")).font(.largeTitle.bold())
            Text(sidText("Не стирай старое устройство, пока не откроешь копию на другом доверенном устройстве.", "Do not erase the old device until you open the backup on another trusted device.")).font(.subheadline)
            #if SPYDER_PASS_ICLOUD
            NavigationLink { PassCloudView().environmentObject(store) } label: { Label(sidText("Проверить iCloud Sync", "Check iCloud Sync"), systemImage: "icloud") }.buttonStyle(SpyderActionButtonStyle(.secondary))
            #endif
            NavigationLink { PassTransferView().environmentObject(store) } label: { Label(sidText("Создать полную копию и открыть её", "Create and reopen full backup"), systemImage: "lock.doc") }.buttonStyle(SpyderActionButtonStyle(.primary))
            NavigationLink { PassDriveView().environmentObject(store) } label: { Label(sidText("Сохранить независимую копию", "Save independent backup"), systemImage: "externaldrive") }.buttonStyle(SpyderActionButtonStyle(.secondary))
            Text(sidText("Сохрани ключи отдельно. На новом устройстве восстанови существующий Spyder ID и проверь несколько записей и документов. Сейф не является резервной копией кошелька: его финансовый ключ нужно сохранить отдельно по правилам кошелька.", "Keep keys separately. On your new device restore your existing Spyder ID and check several records and documents. The vault is not a wallet backup: retain the wallet recovery key separately according to wallet recovery rules.")).font(.footnote).foregroundStyle(WalletTheme.secondary)
        }.navigationTitle(sidText("Перенос", "Migration")).privacySensitive().modifier(SIDPrivacyShield())
    }
}
