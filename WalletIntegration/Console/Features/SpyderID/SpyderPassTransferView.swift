import SwiftUI
import UniformTypeIdentifiers
import UIKit
import PDFKit
import CryptoKit

struct PassTransferView: View {
    @EnvironmentObject private var store: SpyderIDStore
    @State private var scope = PassArchiveScope.full
    @State private var key = ""
    @State private var importKey = ""
    @State private var document: SIDTransferDocument?
    @State private var export = false
    @State private var choose = false
    @State private var preview: [SpyderIDRecord]?
    @State private var verifiedFull = false
    @State private var query = ""
    @State private var message: String?
    @State private var busy = false
    @State private var confirmed = false
    @State private var job: Task<Void, Never>?
    @State private var selected: SpyderIDRecord?
    @Environment(\.scenePhase) private var phase
    private var type: UTType { UTType(exportedAs: "com.spyder.wallet.pass." + scope.rawValue, conformingTo: .data) }
    var body: some View {
        SIDPage {
            Label(sidText("Переносимый сейф", "Portable vault"), systemImage: "lock.doc").font(.largeTitle.bold())
            Text(sidText("Три формата. Один независимый ключ на каждую копию. Без открытых паролей в файле.", "Three formats. One independent key per backup. No plaintext passwords in the file.")).foregroundStyle(WalletTheme.secondary)
            Text(sidText("В текстовой копии описания документов восстанавливаются как заметки. Контентная копия содержит оригиналы и минимальные метаданные, без паролей и заметок. Для точного восстановления выбери весь сейф.", "Text backups restore document descriptions as notes. Content backups contain originals and minimal metadata without passwords or notes. Choose the entire vault for exact restoration.")).font(.footnote).foregroundStyle(WalletTheme.secondary)
            ForEach(PassArchiveScope.allCases) { choice in
                Button { scope = choice; document = nil; key = ""; confirmed = false } label: {
                    HStack { Image(systemName: choice == .assets ? "photo.on.rectangle" : "doc.badge.ellipsis").font(.title2); VStack(alignment: .leading) { Text(choice.title).font(.headline); Text("." + choice.suffix).font(.caption).foregroundStyle(WalletTheme.secondary) }; Spacer(); Image(systemName: scope == choice ? "checkmark.circle.fill" : "circle").foregroundStyle(WalletTheme.accentText) }.padding(20).frame(maxWidth: .infinity).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
                }.buttonStyle(.plain).disabled(busy).accessibilityAddTraits(scope == choice ? .isSelected : [])
            }
            Button(sidText("Подготовить зашифрованный экспорт", "Prepare encrypted export")) { prepare() }.buttonStyle(SpyderActionButtonStyle(.primary)).disabled(busy || !store.unlocked)
            if document != nil {
                Text(sidText("Сохрани ключ отдельно от файла. Без него восстановление невозможно.", "Keep this key separately from the file. Recovery is impossible without it.")).font(.headline)
                Text(key).font(.body.monospaced()).textSelection(.disabled).privacySensitive()
                Toggle(sidText("Ключ записан отдельно", "Key stored separately"), isOn: $confirmed)
                Button(sidText("Сохранить в Файлы / USB", "Save to Files / USB")) { export = true }.buttonStyle(SpyderActionButtonStyle(.primary)).disabled(!confirmed)
                if let document, confirmed {
                    // Only the encrypted payload is shared, never its key.
                    PassShareArchive(data: document.data, suffix: scope.suffix)
                }
            }
            Divider()
            Text(sidText("Открыть резервную копию", "Open a backup")).font(.title2.bold())
            SecureField(sidText("Ключ копии", "Backup key"), text: $importKey).textInputAutocapitalization(.never).autocorrectionDisabled().padding(16).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 18)).disabled(busy)
            Button(sidText("Выбрать файл", "Choose file")) { choose = true }.buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(busy || (try? PassPortable.key(importKey)) == nil)
            if let preview {
                Text(sidText("Только просмотр", "Read only") + " · \(preview.count)").font(.headline)
                if verifiedFull { Label(sidText("Полная копия совпадала с локальным сейфом при проверке", "Full backup matched local vault at verification"), systemImage: "checkmark.shield").font(.footnote) }
                SpyderVaultSearchField(query: $query, prompt: sidText("Поиск в копии", "Search backup"), clearAccessibilityLabel: sidText("Очистить поиск", "Clear search"))
                ForEach((query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? preview : PassSearch.results(preview, query: query))) { item in
                    Button { selected = item } label: { HStack { Image(systemName: item.kind.symbol); Text(item.title); Spacer(); Image(systemName: "chevron.right") }.frame(minHeight: 44).contentShape(Rectangle()) }.buttonStyle(.plain)
                }
                Button(sidText("Добавить записи без замены", "Import without replacing")) { importPreview() }.buttonStyle(SpyderActionButtonStyle(.primary)).disabled(busy)
            }
            if busy { ProgressView() }
            if let message { Text(message).font(.footnote).foregroundStyle(WalletTheme.secondary) }
            NavigationLink(sidText("Старые копии .spyderid", "Legacy .spyderid backups")) { SIDBackupView().environmentObject(store) }.frame(minHeight: 44)
        }.navigationTitle(sidText("Экспорт и импорт", "Export and import")).navigationBarTitleDisplayMode(.inline)
        .fileExporter(isPresented: $export, document: document, contentType: type, defaultFilename: "Spyder-Pass." + scope.suffix) { result in
            do {
                let url = try result.get(); let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
                guard let document, try PassPortable.readFile(url) == document.data else { throw SpyderIDFailure.storage }
                _ = try PassPortable.readArchive(document.data, key: PassPortable.key(key))
                message = sidText("Копия записана и расшифровка проверена. Храни ключ отдельно.", "Backup written and decryption verified. Keep the key separately.")
            } catch { message = sidText("Запись или проверка не завершена. Не удаляй исходный сейф.", "Write or verification incomplete. Keep the original vault.") }
        }
        .fileImporter(isPresented: $choose, allowedContentTypes: [.data]) { result in
            guard store.unlocked else { return }; let session = store.passSession; let recovery = importKey
            run {
                try await store.authorizeSensitiveAccess()
                let url = try result.get(); let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
                let bytes = try PassPortable.readFile(url)
                let crypto = try PassPortable.key(recovery)
                let archive = bytes.starts(with: PassPortable.magic) ? try PassPortable.readArchive(bytes, key: crypto) : nil
                let items = try archive?.materialize() ?? SpyderIDCodec.open(bytes, key: crypto)
                for item in items { try SpyderIDRepository.validate(item) }
                guard store.unlocked, session == store.passSession, !Task.isCancelled else { throw SpyderIDFailure.locked }
                let latest = try store.latestPassRecords()
                verifiedFull = archive?.scope == .full && latest == items
                preview = items; query = ""; importKey = ""; key = ""; document = nil; confirmed = false
            }
        }
        .sheet(item: $selected) { item in NavigationStack { PassBackupRecordView(item: item).environmentObject(store) } }
        .onChange(of: store.unlocked) { _, value in if !value { clear() } }
        .onChange(of: phase) { _, value in if value == .background { clear() } }
        .onDisappear { clear() }
        .privacySensitive().modifier(SIDPrivacyShield())
    }
    private func prepare() {
        let selectedScope = scope; let session = store.passSession
        run {
            try await store.authorizeSensitiveAccess()
            let records = try store.latestPassRecords()
            let recovery = PassPortable.newKey()
            let worker = Task.detached(priority: .userInitiated) {
                let crypto = try PassPortable.key(recovery)
                let bytes = try PassPortable.archive(records, scope: selectedScope, key: crypto)
                _ = try PassPortable.readArchive(bytes, key: crypto)
                return bytes
            }
            let bytes = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
            guard store.unlocked, session == store.passSession, !Task.isCancelled else { throw SpyderIDFailure.locked }
            document = SIDTransferDocument(data: bytes); key = recovery; confirmed = false
            preview = nil; verifiedFull = false
        }
    }
    private func importPreview() { guard let preview else { return }; run { try await store.authorizeSensitiveAccess(); _ = try store.mergePortable(preview); message = sidText("Импорт завершён без замены существующих записей.", "Import completed without replacing existing records."); self.preview = nil } }
    private func run(_ action: @escaping @MainActor () async throws -> Void) { guard !busy else { return }; busy = true; message = nil; job = Task { @MainActor in defer { busy = false }; do { try await action() } catch { if !Task.isCancelled { message = sidText("Операция не завершена. Проверь файл, ключ и доступ.", "Operation incomplete. Check the file, key and access.") } } } }
    private func clear() { job?.cancel(); job = nil; busy = false; key = ""; importKey = ""; document = nil; preview = nil; verifiedFull = false; selected = nil; query = ""; confirmed = false; message = nil }
}

private struct PassShareArchive: View {
    let data: Data; let suffix: String
    // Transferable DataRepresentation avoids a plaintext temporary file.
    var body: some View {
        ShareLink(item: PassShareItem(data: data, suffix: suffix), preview: SharePreview("Spyder Pass." + suffix)) { Label(sidText("Поделиться копией", "Share backup"), systemImage: "square.and.arrow.up") }.buttonStyle(SpyderActionButtonStyle(.secondary))
    }
}
import CoreTransferable
private struct PassShareItem: Transferable {
    let data: Data; let suffix: String
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .data) { $0.data }.suggestedFileName { "Spyder-Pass." + $0.suffix }
    }
}
struct PassBackupRecordView: View {
    let item: SpyderIDRecord
    @EnvironmentObject private var store: SpyderIDStore
    @Environment(\.scenePhase) private var phase
    @State private var reveal = false
    @State private var job: Task<Void, Never>?
    @State private var busy = false
    var body: some View {
        SIDPage {
            Text(item.title).font(.largeTitle.bold())
            if !item.website.isEmpty { Text(item.website) }
            if !item.username.isEmpty { Text(item.username) }
            if !item.password.isEmpty || !item.note.isEmpty || item.recognizedText != nil || item.fileData != nil {
                if reveal && store.unlocked {
                    if !item.password.isEmpty { Text(item.password).font(.body.monospaced()).privacySensitive() }
                    if !item.note.isEmpty { Text(item.note).privacySensitive() }
                    if let text = item.recognizedText { DisclosureGroup(sidText("Распознанный текст", "Recognized text")) { Text(text).privacySensitive() } }
                    if let data = item.fileData {
                        if let image = UIImage(data: data) { Image(uiImage: image).resizable().scaledToFit() }
                        else if PDFDocument(data: data) != nil { PassPDF(data: data).frame(minHeight: 420) }
                        else if PassVideoPreview.supports(item.fileName) { PassVideoPreview(data: data, name: item.fileName ?? "Original.mov") }
                        else { Text(item.fileName ?? sidText("Документ", "Document")) }
                    }
                } else { Button(sidText("Разблокировать просмотр", "Unlock preview")) { busy = true; job = Task { @MainActor in defer { busy = false }; do { try await store.authorizeSensitiveAccess(); if !Task.isCancelled { reveal = true } } catch {} } }.buttonStyle(SpyderActionButtonStyle(.primary)).disabled(busy) }
            }
            if item.passkey != nil { Label(sidText("Passkey — закрытый ключ не отображается", "Passkey — private key is not displayed"), systemImage: "key") }
        }.navigationTitle(sidText("Просмотр копии", "Backup preview")).privacySensitive().modifier(SIDPrivacyShield())
        .onChange(of: phase) { _, value in if value == .background { reveal = false; job?.cancel() } }
        .onDisappear { reveal = false; job?.cancel() }
    }
}
private struct PassPDF: UIViewRepresentable {
    let data: Data
    func makeUIView(context: Context) -> PDFView { let view = PDFView(); view.autoScales = true; view.document = PDFDocument(data: data); return view }
    func updateUIView(_ uiView: PDFView, context: Context) {}
}
