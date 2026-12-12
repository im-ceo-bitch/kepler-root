import SwiftUI
import UniformTypeIdentifiers

struct SpyderSeedBackupView: View {
    @EnvironmentObject private var store: SpyderIDStore
    @EnvironmentObject private var wallet: WalletAccess
    @Environment(\.scenePhase) private var phase
    @State private var doc: SIDTransferDocument?
    @State private var exportIDs: [UUID] = []
    @State private var exporting = false
    @State private var importing = false
    @State private var confirm = false
    @State private var pending: Data?
    @State private var message: String?
    @State private var exportAccount: String?
    @State private var exportSession: UUID?
    @State private var importSession: UUID?
    var body: some View {
        Form {
            Section("Spyder ID") {
                Label("Spyder ID", systemImage: "fingerprint")
                Text(sidText("Копия защищена 24 словами вашего Spyder ID, независимо от выбранного финансового кошелька. Никому не передавайте эти слова.", "The backup is protected by your Spyder ID’s 24 words, regardless of the selected financial account. Never share these words."))
                Text(sidText("Нужны и файл, и seed-фраза. Автоматическая синхронизация со Storage Nodes пока недоступна.", "Both the file and seed phrase are required. Automatic Storage Node sync is not available yet."))
            }
            Section(sidText("Экспорт", "Export")) {
                Button(sidText("Подготовить зашифрованную копию", "Prepare encrypted backup")) { confirm = true }
                    .disabled(!store.unlocked || !wallet.unlocked || store.binding == nil)
                if doc != nil {
                    Button(sidText("Сохранить файл", "Save file")) { exporting = true }
                        .disabled(!store.unlocked || exportAccount != store.binding?.accountID || exportSession != store.passSession)
                }
            }
            Section(sidText("Восстановление", "Restore")) {
                Text(sidText("Сначала восстановите Spyder ID с той же seed-фразой. Записи из файла добавляются в текущий сейф, а не заменяют его.", "Restore Spyder ID with the same seed phrase first. File items are merged into the current vault, not replaced."))
                Button(sidText("Выбрать файл", "Choose file")) { importSession = store.passSession; importing = true }.disabled(!store.unlocked || !wallet.unlocked || store.binding == nil)
                if pending != nil {
                    Button(sidText("Восстановить через Spyder ID", "Restore with Spyder ID")) {
                        guard let data = pending, store.unlocked, wallet.unlocked, importSession == store.passSession else { return }
                        do { let count = try store.seedRestore(data); pending = nil; message = "\(count) " + sidText("записей прочитано", "items read") }
                        catch { message = sidText("Неверная фраза или повреждённый файл. Сейф не изменён.", "Wrong phrase or damaged file. Vault unchanged.") }
                    }
                }
            }
            if let message { Section { Text(message) } }
        }
        .navigationTitle(sidText("Seed-восстановление", "Seed recovery"))
        .confirmationDialog(sidText("Защитить копию вашим Spyder ID?", "Protect backup with your Spyder ID?"), isPresented: $confirm, titleVisibility: .visible) {
            Button(sidText("Подтвердить", "Confirm")) {
                guard store.unlocked, wallet.unlocked else { return }
                do {
                    let result = try store.seedBackup()
                    doc = SIDTransferDocument(data: result.data); exportIDs = result.passkeyIDs; exportAccount = store.binding?.accountID; exportSession = store.passSession; message = nil
                } catch { message = error.localizedDescription }
            }
            Button(sidText("Отмена", "Cancel"), role: .cancel) {}
        }
        .fileExporter(isPresented: $exporting, document: doc, contentType: .data, defaultFilename: "Spyder-Vault-seed-v1.spyderid") { result in
            switch result {
            case .success(let url):
                guard store.unlocked, wallet.unlocked, exportSession == store.passSession,
                      exportAccount == store.binding?.accountID, let expected = doc?.data else { reset(); return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }
                    let actual = try file.read(upToCount: expected.count + 1) ?? Data()
                    guard actual == expected else { throw SpyderIDFailure.storage }
                    try store.markPasskeysBackedUp(exportIDs)
                    message = sidText("Файл записан и проверен. Пробное восстановление ещё не выполнено.", "File written and verified. A recovery test has not been performed.")
                } catch {
                    message = sidText("Не удалось подтвердить копию. Не удаляйте исходный сейф.", "Could not verify backup. Keep the original vault.")
                }
            case .failure(let error): message = error.localizedDescription
            }
            doc = nil; exportIDs = []; exportAccount = nil; exportSession = nil
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            guard store.unlocked, wallet.unlocked, importSession == store.passSession else { return }
            do {
                let url = try result.get(); let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }
                let bytes = try file.read(upToCount: 31 * 1024 * 1024 + 1) ?? Data()
                guard bytes.count <= 31 * 1024 * 1024 else { throw SpyderIDFailure.tooLarge }
                pending = bytes; message = nil
            } catch { pending = nil; message = error.localizedDescription }
        }
        .privacySensitive().modifier(SIDPrivacyShield())
        .onChange(of: store.binding?.accountID) { _, _ in reset() }
        .onChange(of: store.unlocked) { _, open in if !open { reset() } }
        .onChange(of: phase) { _, value in if value == .background { reset() } }
        .onChange(of: store.passSession) { _, _ in reset() }
        .onDisappear { reset() }
    }
    private func reset() { doc = nil; pending = nil; exportIDs = []; exportAccount = nil; exportSession = nil; importSession = nil; confirm = false; exporting = false; importing = false; message = nil }
}
