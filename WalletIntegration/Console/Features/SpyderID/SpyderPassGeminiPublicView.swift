import SwiftUI
import UniformTypeIdentifiers
import NativeComposerKit

/// Deliberately disconnected from the vault store, its history and the capture engine.
/// User manually supplies PUBLIC input and confirms each cloud request.
@MainActor struct PassGeminiPublicView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var draft = ""
    @State private var media: Data?
    @State private var mime: String?
    @State private var filename: String?
    @State private var importer = false
    @State private var consent = false
    @State private var busy = false
    @State private var reply: String?
    @State private var job: Task<Void, Never>?
    var body: some View {
        SIDPage {
            Text(sidText("Публичный анализ", "Public analysis")).font(.largeTitle.bold())
            Label(sidText("Отдельный облачный режим. Google получит выбранный текст и файл. Не отправляйте личные документы, пароли или конфиденциальные сведения.", "Separate cloud mode. Google receives the selected text and file. Never submit personal documents, passwords or confidential data."), systemImage: "exclamationmark.shield").foregroundStyle(WalletTheme.secondary)
            NativePrivateField(sidText("Публичное описание", "Public description"), text: $draft)
            if let filename {
                HStack { Text(filename).lineLimit(1); Spacer(); Button(sidText("Убрать", "Remove")) { media = nil; mime = nil; self.filename = nil } }
            }
            Button(sidText("Выбрать публичный файл", "Select public file")) { importer = true }.disabled(busy)
            Button(sidText("Отправить в Gemini", "Send to Gemini")) { consent = true }.buttonStyle(SpyderActionButtonStyle(.primary)).disabled(busy || (draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && media == nil))
            if busy { ProgressView() }
            if let reply { Text(reply).textSelection(.enabled) }
        }.navigationTitle("Gemini").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(sidText("Закрыть", "Close")) { dismiss() } } }
        .fileImporter(isPresented: $importer, allowedContentTypes: [.image, .pdf, .movie]) { result in
            guard case .success(let url) = result else { return }
            importFile(url)
        }
        .confirmationDialog(sidText("Подтвердите: данные публичные и могут быть переданы Google.", "Confirm that this content is public and may be sent to Google."), isPresented: $consent, titleVisibility: .visible) {
            Button(sidText("Да, отправить публичный контент", "Yes, send public content")) { send() }
            Button(sidText("Отмена", "Cancel"), role: .cancel) {}
        }
        .onChange(of: phase) { _, value in if value == .background { clear(); dismiss() } }.onDisappear { clear() }
        .privacySensitive().modifier(SIDPrivacyShield())
    }
    private func importFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let attributes = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .contentTypeKey])
            let allowed = ["image/jpeg", "image/png", "image/webp", "application/pdf", "video/mp4", "video/quicktime"]
            guard attributes.isRegularFile == true, let size = attributes.fileSize, size > 0, size <= 8 * 1024 * 1024, let type = attributes.contentType?.preferredMIMEType, allowed.contains(type) else { throw SpyderIDFailure.invalidRecord }
            let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
            let data = try handle.read(upToCount: 8 * 1024 * 1024 + 1) ?? Data()
            guard !data.isEmpty, data.count <= 8 * 1024 * 1024 else { throw SpyderIDFailure.tooLarge }
            media = data; mime = type; filename = url.lastPathComponent; reply = nil
        } catch { reply = sidText("Файл не поддерживается или превышает 8 МБ.", "Unsupported file or larger than 8 MB.") }
    }
    private func send() {
        guard phase == .active, !busy, !PassIntelligencePolicy.containsSecretHint(draft) else { reply = sidText("Запрос с секретными данными запрещён.", "A request containing secret data is blocked."); return }
        busy = true; let text = draft; let bytes = media; let type = mime
        job = Task { @MainActor in
            defer { busy = false }
            let result = await PassGeminiClient.analyzePublic(text: text, media: bytes, mime: type)
            guard !Task.isCancelled, phase == .active else { return }
            reply = result ?? sidText("Gemini не ответил. Проверь API-ключ и модель.", "Gemini did not answer. Check your API key and model.")
        }
    }
    private func clear() { job?.cancel(); job = nil; busy = false; draft = ""; media = nil; mime = nil; filename = nil; reply = nil; consent = false }
}
