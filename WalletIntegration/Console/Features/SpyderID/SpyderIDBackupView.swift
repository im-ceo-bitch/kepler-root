import SwiftUI
import UniformTypeIdentifiers

struct SIDTransferDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] + PassArchiveScope.allCases.map { UTType(exportedAs: "com.spyder.wallet.pass." + $0.rawValue, conformingTo: .data) } }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw SpyderIDFailure.invalidRecord }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct SIDBackupView: View {
    @EnvironmentObject private var store: SpyderIDStore
    @State private var document: SIDTransferDocument?
    @State private var recovery = ""
    @State private var exporting = false
    @State private var importing = false
    @State private var passkeyIDs: [UUID] = []
    @State private var restoreData: Data?
    @State private var importKey = ""
    @State private var confirmRestore = false
    @State private var message: String?
    @State private var preparing = false
    @State private var prepareJob: Task<Void, Never>?
    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: "externaldrive.badge.checkmark").font(.largeTitle).foregroundStyle(WalletTheme.accentText)
                    Text(sidText("Твои данные. Твой ключ.", "Your data. Your key.")).font(.title2.bold())
                    Text(sidText("Сохрани зашифрованную копию в Файлы, iCloud Drive или на совместимую USB-флешку.", "Save an encrypted copy to Files, iCloud Drive or a compatible USB drive.")).font(.subheadline)
                }.padding(.vertical, 12)
            }
            Section(sidText("Создать резервную копию", "Create backup")) {
                Text(sidText("Копия зашифрована отдельным случайным ключом. Для восстановления нужны и файл, и ключ. Храните их отдельно.", "The backup is encrypted with a separate random key. Both the file and key are required to restore. Keep them separately."))
                Button(sidText("Подготовить копию", "Prepare backup")) {
                    guard !preparing, store.unlocked else { return }
                    document = nil; recovery = ""; passkeyIDs = []; message = nil; preparing = true
                    prepareJob = Task { @MainActor in
                        defer { preparing = false }
                        do {
                            try await store.authorizeSensitiveAccess()
                            guard !Task.isCancelled, store.unlocked else { return }
                            let result = try store.backup()
                            passkeyIDs = result.passkeyIDs
                            document = SIDTransferDocument(data: result.data); recovery = result.recovery
                        } catch { if !Task.isCancelled { message = error.localizedDescription } }
                    }
                }.disabled(preparing || !store.unlocked)
                if preparing { ProgressView() }
                if !recovery.isEmpty {
                    Text(sidText("Ключ восстановления", "Recovery key")).font(.headline)
                    Text(recovery).font(.body.monospaced()).textSelection(.enabled)
                    Button(sidText("Ключ сохранён отдельно — экспортировать файл", "Key saved separately — export file")) { exporting = true }
                }
            }
            Section(sidText("Восстановить из файла", "Restore from file")) {
                Text(sidText("Записи будут добавлены. Существующие данные не перезаписываются. Повторные passkeys объединяются; повреждённые или противоречивые ключи отклоняются.", "Items will be added. Existing data is not overwritten. Duplicate passkeys are merged; inconsistent keys are rejected."))
                SecureField(sidText("Ключ восстановления", "Recovery key"), text: $importKey)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(sidText("Выбрать зашифрованную копию", "Choose encrypted backup")) { importing = true }
                    .disabled(importKey.isEmpty)
            }
            if let message { Section { Text(message) } }
        }
        .navigationTitle(sidText("Резервная копия", "Backup"))
        .privacySensitive().modifier(SIDPrivacyShield())
        .fileExporter(isPresented: $exporting, document: document, contentType: .data, defaultFilename: "Spyder-ID-backup.spyderid") { result in
            switch result {
            case .success(let url):
                // The picker reports a write, not a verified backup. Read back exactly
                // the encrypted payload when the destination grants read access.
                guard let expected = document?.data else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }
                    let actual = try file.read(upToCount: expected.count + 1) ?? Data()
                    guard actual == expected else { throw SpyderIDFailure.storage }
                    if store.unlocked { try store.markPasskeysBackedUp(passkeyIDs) }
                    message = sidText("Файл записан и проверен побайтно. Сохраните ключ отдельно; пробное восстановление ещё не выполнено.", "File written and verified byte-for-byte. Keep the key separately; a recovery test has not been performed.")
                } catch {
                    message = sidText("Файл экспортирован, но проверка не завершена. Не удаляйте исходный сейф.", "File exported, but verification is incomplete. Do not delete the original vault.")
                }
            case .failure(let error): message = error.localizedDescription
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            guard store.unlocked else { return }
            do {
                let url = try result.get(); let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
                let bytes = try handle.read(upToCount: 31 * 1024 * 1024 + 1) ?? Data()
                guard bytes.count <= 31 * 1024 * 1024 else { throw SpyderIDFailure.tooLarge }
                restoreData = bytes; confirmRestore = true
            } catch { message = error.localizedDescription }
        }
        .confirmationDialog(sidText("Добавить записи из резервной копии?", "Add items from this backup?"), isPresented: $confirmRestore, titleVisibility: .visible) {
            Button(sidText("Восстановить", "Restore")) {
                do {
                    guard let data = restoreData else { return }
                    let count = try store.restore(data, recovery: importKey)
                    message = sidText("Копия прочитана. Записей: ", "Backup read. Items: ") + String(count)
                    restoreData = nil; importKey = ""
                } catch { message = sidText("Не удалось восстановить: проверьте файл и ключ. Сейф не изменён.", "Restore failed: check the file and key. Vault was not changed.") }
            }
            Button(sidText("Отмена", "Cancel"), role: .cancel) { restoreData = nil }
        }
        .onChange(of: store.unlocked) { _, open in
            if !open { clear() }
        }
        .onDisappear { clear() }
    }
    private func clear() {
        prepareJob?.cancel(); prepareJob = nil; preparing = false
        document = nil; recovery = ""; importKey = ""; restoreData = nil
        passkeyIDs = []; exporting = false; importing = false; confirmRestore = false; message = nil
    }
}
