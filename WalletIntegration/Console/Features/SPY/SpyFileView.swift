#if SPY_EXPERIMENTAL
import SwiftUI
import UniformTypeIdentifiers
import Security
import Darwin

struct SpyIncomingFile: Identifiable {
    let id = UUID()
    let url: URL
}
private extension UTType { static let spyProtected = UTType(exportedAs: "com.spyder.file.spy", conformingTo: .data) }
private struct SpyExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.spyProtected] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { throw SpyError.unsupported }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
private enum SpyFileIO {
    static func read(_ url: URL, cap: Int) throws -> Data {
        let scope = url.startAccessingSecurityScopedResource()
        defer { if scope { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize, size >= 0, size <= cap else { throw SpyError.io }
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw SpyError.io }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true); defer { try? handle.close() }
        var statInfo = stat()
        guard fstat(fd, &statInfo) == 0, (statInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              statInfo.st_size >= 0, statInfo.st_size <= Int64(cap) else { throw SpyError.io }
        var bytes = Data()
        while bytes.count <= cap {
            try Task.checkCancellation()
            let chunk = try handle.read(upToCount: min(65536, cap+1-bytes.count)) ?? Data()
            if chunk.isEmpty { break }; bytes.append(chunk)
        }
        guard bytes.count <= cap else { throw SpyError.malformed }; return bytes
    }
    static func worker<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
        let task = Task.detached { try operation() }
        return try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
    }
    static func entries(_ urls: [URL]) throws -> [SpyEntry] {
        guard (1...128).contains(urls.count) else { throw SpyError.malformed }
        var entries: [SpyEntry] = [], remaining = SpyCodec.maxPlain-2
        for url in urls {
            let name = url.lastPathComponent
            let candidate = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType?.lowercased() ?? "application/octet-stream"
            let mime = candidate.range(of: #"^[a-z0-9!#$&^_.+\-]+/[a-z0-9!#$&^_.+\-]+$"#, options: .regularExpression) != nil && candidate.utf8.count <= 127 ? candidate : "application/octet-stream"
            remaining -= 12+name.utf8.count+mime.utf8.count
            guard remaining >= 0 else { throw SpyError.malformed }
            let data = try read(url, cap: remaining); remaining -= data.count
            entries.append(SpyEntry(name: name, mediaType: mime, data: data))
        }
        return entries
    }
}

@MainActor struct SpyFileView: View {
    let incoming: URL?
    init(incoming: URL? = nil) { self.incoming = incoming }
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var wallet: WalletAccess
    @Environment(\.dismiss) private var dismiss
    @State private var mode = 0
    @State private var protection = SpyCodec.Profile.password
    @State private var recipientCard = ""
    @State private var recipientID = ""
    @State private var ownCard: SpyRecipientCard?
    private var identityBinding: SpyderPersonalBinding? {
        guard wallet.sessionReady, wallet.unlocked, let binding = SpyderPersonalBinding.saved,
              wallet.accounts.contains(where: { $0.id == binding.accountID }) else { return nil }
        return binding
    }
    @State private var password = ""
    @State private var confirmation = ""
    @State private var urls: [URL] = []
    @State private var entries: [SpyEntry] = []
    @State private var export: SpyExportDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var busy = false
    @State private var operation: Task<Void,Never>?
    @State private var generation = UUID()
    @State private var message: String?
    @State private var preview: String?
    @State private var generated = false
    private var opening: Bool { incoming != nil || mode == 1 }
    private var valid: Bool {
        guard !urls.isEmpty else { return false }
        if protection == .identity {
            return opening ? identityBinding != nil : (recipientCard.trimmingCharacters(in: .whitespacesAndNewlines).utf8.count == 184 && recipientID.trimmingCharacters(in: .whitespacesAndNewlines).utf8.count == 64)
        }
        return !password.isEmpty && password.utf8.count <= 1024 && (opening || (password.utf8.count >= 16 && password.utf8.elementsEqual(confirmation.utf8)))
    }
    var body: some View {
        SIDPage {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "doc.badge.lock").font(.largeTitle)
                Text("SPY").font(.largeTitle.weight(.semibold))
                Text(sidText("Защищённые файлы · экспериментальная версия", "Protected files · experimental version")).foregroundStyle(WalletTheme.secondary)
                Text(sidText("Не используйте для реальных секретов до аудита безопасности.", "Do not use real secrets before security review.")).font(.footnote).foregroundStyle(WalletTheme.secondary)
            }
            if incoming == nil {
                Picker(sidText("Действие", "Action"), selection: $mode) {
                    Text(sidText("Создать", "Create")).tag(0); Text(sidText("Открыть", "Open")).tag(1)
                }.pickerStyle(.segmented).disabled(busy).onChange(of: mode) { _, _ in clear(); urls = [] }
                Button { importing = true } label: { Label(sidText("Выбрать файлы", "Choose files"), systemImage: "folder") }.buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(busy)
            }
            if !urls.isEmpty { Text(urls.map(\.lastPathComponent).joined(separator: "\n")).font(.footnote).lineLimit(4) }
            Picker(sidText("Защита", "Protection"), selection: $protection) {
                Text(sidText("Пароль", "Password")).tag(SpyCodec.Profile.password)
                Text("Spyder ID").tag(SpyCodec.Profile.identity)
            }.pickerStyle(.segmented).disabled(busy).onChange(of: protection) { _, _ in clear() }
            if protection == .identity {
                if opening {
                    Text(sidText("Открытие ключом привязанного Spyder ID. Требуется подтверждение владельца устройства.", "Open with your bound Spyder ID key. Device owner authentication is required.")).font(.footnote)
                    if identityBinding == nil { Text(sidText("Разблокируйте Wallet с привязанным Spyder ID и повторно откройте файл.", "Unlock Wallet with a bound Spyder ID, then reopen the file.")).font(.footnote) }
                } else {
                    TextField(sidText("Подписанная карточка получателя", "Signed recipient card"), text: $recipientCard)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().padding(14).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius)).disabled(busy)
                    TextField(sidText("Проверенный Spyder ID (64 hex)", "Verified Spyder ID (64 hex)"), text: $recipientID)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().padding(14).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius)).disabled(busy)
                    Text(sidText("Сверьте полный ID с другом по независимому каналу. Подпись карточки сама по себе не подтверждает личность друга.", "Verify the full ID with your friend through an independent channel. A signed card alone does not establish who your friend is.")).font(.footnote)
                    if identityBinding != nil {
                        Button(sidText("Моя публичная карточка", "My public recipient card")) { makeCard() }.buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(busy)
                    }
                    if let ownCard {
                        Text(ownCard.identityID).font(.footnote.monospaced()).textSelection(.enabled)
                        ShareLink(item: ownCard.text) { Label(sidText("Поделиться публичной карточкой", "Share public card"), systemImage: "square.and.arrow.up") }
                    }
                }
            } else {
            SecureField(sidText("Пароль файла", "File password"), text: $password).textContentType(.none).autocorrectionDisabled().textInputAutocapitalization(.never).padding(14).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 16)).disabled(busy)
            if !opening {
                SecureField(sidText("Повторите пароль", "Confirm password"), text: $confirmation).textContentType(.none).autocorrectionDisabled().textInputAutocapitalization(.never).padding(14).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 16)).disabled(busy)
                Button(sidText("Сгенерировать надёжный пароль", "Generate strong password")) { generatePassword() }.disabled(busy)
                if generated { Text(password).font(.body.monospaced()).textSelection(.enabled).privacySensitive(); Text(sidText("Сохраните пароль отдельно. Без него файл не восстановить.", "Save the password separately. It cannot be recovered.")).font(.footnote) }
                Text(sidText("Не менее 16 байт; лучше использовать случайный пароль. Передавайте пароль отдельным доверенным каналом.", "At least 16 bytes; use a random password. Share it through a separate trusted channel.")).font(.footnote).foregroundStyle(WalletTheme.secondary)
            }
            }
            Button { execute() } label: {
                if busy { ProgressView().tint(WalletTheme.contrast) }
                else { Text(opening ? sidText("Расшифровать", "Decrypt") : sidText("Создать SPY", "Create SPY")) }
            }.buttonStyle(SpyderActionButtonStyle(.primary)).disabled(!valid || busy)
            if let message { Text(message).font(.footnote).foregroundStyle(WalletTheme.secondary) }
            if export != nil && !busy { Button(sidText("Сохранить зашифрованный файл", "Save encrypted file")) { exporting = true }.buttonStyle(SpyderActionButtonStyle(.secondary)) }
            if !entries.isEmpty {
                Text(sidText("Содержимое", "Contents")).font(.headline)
                ForEach(entries.indices, id: \.self) { index in
                    let entry = entries[index]
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.name).font(.headline)
                        Text("\(entry.mediaType) · \(entry.data.count) B").font(.caption).foregroundStyle(WalletTheme.secondary)
                        if entry.mediaType == "text/plain", entry.data.count <= 65536 {
                            Button(sidText("Показать текст", "Show text")) { preview = String(data: entry.data, encoding: .utf8) ?? sidText("Не UTF-8", "Not UTF-8") }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(14).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
                }
                if let preview { ScrollView { Text(verbatim: preview).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 300) }
                Text(sidText("Просмотр вложений кроме обычного текста пока не поддерживается.", "Only plain-text preview is supported in this build.")).font(.footnote)
                Button(sidText("Закрыть содержимое", "Close contents")) { clear() }.buttonStyle(SpyderActionButtonStyle(.secondary))
            }
        }.navigationTitle("SPY").navigationBarTitleDisplayMode(.inline)
            .fileImporter(isPresented: $importing, allowedContentTypes: opening ? [.spyProtected, .data] : [.item], allowsMultipleSelection: !opening) { result in
                do { let selected = try result.get(); clear(); urls = selected }
                catch { message = sidText("Не удалось выбрать файл.", "Could not select file.") }
            }
            .fileExporter(isPresented: $exporting, document: export, contentType: .spyProtected, defaultFilename: "Protected.spy") { result in
                switch result { case .success: message = sidText("Зашифрованный файл сохранён.", "Encrypted file saved."); case .failure: message = sidText("Файл не сохранён.", "File was not saved.") }
            }
            .onAppear { if let incoming { urls = [incoming]; mode = 1 } }
            .onChange(of: phase) { _, value in if value == .background { clear(); urls = []; if incoming != nil { dismiss() } } }
            .onChange(of: wallet.unlocked) { _, unlocked in if !unlocked { clear() } }
            .onDisappear { clear() }.privacySensitive().modifier(SIDPrivacyShield())
    }
    private func generatePassword() {
        var random = [UInt8](repeating: 0, count: 24)
        let status = random.withUnsafeMutableBytes { bytes in SecRandomCopyBytes(kSecRandomDefault, bytes.count, bytes.baseAddress!) }
        guard status == errSecSuccess else { message = sidText("Ошибка генератора.", "Random generator failed."); return }
        password = Data(random).base64EncodedString(); confirmation = password; generated = true
        // Explicit selection only; never automatically copy secrets to the pasteboard.
    }
    private func clear() {
        generation = UUID(); operation?.cancel(); operation = nil; password = ""; confirmation = ""; generated = false
        entries = []; preview = nil; export = nil; busy = false; message = nil
        recipientCard = ""; recipientID = ""; ownCard = nil
    }
    private func makeCard() {
        guard !busy, phase == .active, let binding = identityBinding else { return }
        let id = UUID(); generation = id; busy = true; ownCard = nil; message = nil
        let account = binding.accountID, identity = binding.identityID
        operation = Task {
            do {
                let card = try await SpyFileIO.worker { try SpyIdentityAdapter.card(SpyderPersonalBinding(accountID: account, identityID: identity)) }
                guard !Task.isCancelled, generation == id else { return }
                if phase == .active, identityBinding == binding { ownCard = card }
            } catch { if !Task.isCancelled, generation == id { message = sidText("Не удалось создать публичную карточку.", "Could not create public card.") } }
            if generation == id { busy = false; operation = nil }
        }
    }
    private func execute() {
        guard valid, !busy, phase == .active else { return }
        let current = UUID(); generation = current; busy = true; message = nil; entries = []; preview = nil; export = nil
        let selected = urls, secret = password, isOpen = opening, profile = protection
        let cardText = recipientCard, expectedID = recipientID, binding = identityBinding
        password = ""; confirmation = ""; generated = false
        operation = Task {
            do {
                if isOpen {
                    guard selected.count == 1 else { throw SpyError.malformed }
                    let data = try await SpyFileIO.worker { try SpyFileIO.read(selected[0], cap: SpyCodec.maxFile) }
                    try Task.checkCancellation()
                    guard generation == current else { return }
                    let actual = try SpyCodec.inspect(data)
                    guard actual == profile else {
                        message = actual == .identity ? sidText("Этот файл защищён Spyder ID. Выберите режим Spyder ID.", "This file uses Spyder ID. Select Spyder ID.") : sidText("Этот файл защищён паролем. Выберите режим пароля.", "This file uses a password. Select Password.")
                        busy = false; operation = nil; return
                    }
                    let opened: [SpyEntry]
                    if profile == .identity {
                        guard let binding, identityBinding == binding else { throw SpyError.authentication }
                        let account = binding.accountID, id = binding.identityID
                        var key = try await SpyFileIO.worker { try SpyIdentityAdapter.privateKey(SpyderPersonalBinding(accountID: account, identityID: id)) }
                        defer { key.resetBytes(in: 0..<key.count) }
                        try Task.checkCancellation()
                        guard identityBinding == binding else { throw SpyError.authentication }
                        opened = try await SpyBridge.shared.openRecipient(data, privateKey: key)
                        guard identityBinding == binding else { throw SpyError.authentication }
                    } else { opened = try await SpyBridge.shared.open(data, password: secret) }
                    guard !Task.isCancelled, generation == current else { return }
                    if phase == .active { entries = opened }
                } else {
                    let input = try await SpyFileIO.worker { try SpyFileIO.entries(selected) }
                    try Task.checkCancellation()
                    let encrypted: Data
                    if profile == .identity {
                        let card = try SpyRecipientCard.parse(cardText, expectedID: expectedID)
                        encrypted = try await SpyBridge.shared.sealRecipient(input, verifiedPublicKey: card.encryptionKey)
                    } else { encrypted = try await SpyBridge.shared.seal(input, password: secret) }
                    guard !Task.isCancelled, generation == current else { return }
                    if phase == .active { export = SpyExportDocument(data: encrypted) }
                }
                guard phase == .active else { if generation == current { busy = false; operation = nil }; return }
                message = isOpen ? sidText("Целостность проверена. Автор не удостоверен.", "Integrity verified. Sender not authenticated.") : sidText("SPY создан. Сохраните файл.", "SPY created. Save the file.")
            } catch {
                guard !Task.isCancelled, generation == current else { return }
                message = error.localizedDescription
            }
            if generation == current { busy = false; operation = nil }
        }
    }
}
#endif
