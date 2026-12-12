import Foundation
import Security
import SwiftUI

/// Fixed public vocabulary. No initializer accepting arbitrary prompt text or a vault record.
enum PassGeminiService: String {
    case google = "Google", github = "GitHub", cloudflare = "Cloudflare", telegram = "Telegram", apple = "Apple", instagram = "Instagram", facebook = "Facebook", gemini = "Gemini"
    init?(host: String) {
        switch host {
        case "accounts.google.com": self = .google
        case "github.com": self = .github
        case "cloudflare.com": self = .cloudflare
        case "telegram.org": self = .telegram
        case "apple.com": self = .apple
        case "instagram.com": self = .instagram
        case "facebook.com": self = .facebook
        case "ai.google.dev": self = .gemini
        default: return nil
        }
    }
}

private final class PassGeminiNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

@MainActor enum PassGeminiClient {
    nonisolated static let preference = "spyder.pass.gemini.publicTaxonomy.v1"
    private static let model = "gemini-3.8-flash"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: preference) }
    private static var keyQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.spyder.wallet.pass.gemini.v1", kSecAttrAccount as String: "api-key"]
    }
    private static func key() -> String? {
        var q = keyQuery; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static var configured: Bool { key() != nil }
    static func setKey(_ value: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 512, !trimmed.contains(where: { $0.isWhitespace || $0.isNewline }) else { throw SpyderIDFailure.invalidRecord }
        let data = Data(trimmed.utf8)
        let attributes: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(keyQuery as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var q = keyQuery; for (name, value) in attributes { q[name] = value }
            guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw SpyderIDFailure.storage }
        } else if status != errSecSuccess { throw SpyderIDFailure.storage }
    }
    static func remove() { UserDefaults.standard.set(false, forKey: preference); SecItemDelete(keyQuery as CFDictionary) }
    static func category(for service: PassGeminiService, test: Bool = false) async -> String? {
        guard (enabled || test), let key = key(), !Task.isCancelled,
              let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else { return nil }
        let categories = ["Personal", "Communication", "Development", "Cloud", "Social", "Other"]
        // Nothing except this fixed public enum is supplied by the caller. No raw chat, user names, arbitrary hosts, secrets, file names or contents.
        let prompt = "Classify the public service \(service.rawValue) using only one of these exact words: \(categories.joined(separator: ", ")). Return the single word only."
        let payload: [String: Any] = ["contents": [["parts": [["text": prompt]]]], "generationConfig": ["temperature": 0, "maxOutputTokens": 128]]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        var request = URLRequest(url: url); request.httpMethod = "POST"; request.httpBody = body
        request.timeoutInterval = 15; request.setValue("application/json", forHTTPHeaderField: "Content-Type"); request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        let config = URLSessionConfiguration.ephemeral; config.urlCache = nil; config.httpCookieStorage = nil; config.urlCredentialStorage = nil; config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config, delegate: PassGeminiNoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            let (data, response) = try await session.data(for: request)
            guard !Task.isCancelled, (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 64 * 1024,
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = obj["candidates"] as? [[String: Any]], let content = candidates.first?["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else { return nil }
            for part in parts where (part["thought"] as? Bool) != true {
                if let text = part["text"] as? String, let match = categories.first(where: { $0.caseInsensitiveCompare(text.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame }) { return match }
            }
        } catch { return nil }
        return nil
    }
    /// Separate, explicitly authorized public analysis. No callers from the private save/search pipeline.
    static func analyzePublic(text: String, media: Data?, mime: String?) async -> String? {
        guard let key = key(), !Task.isCancelled, text.utf8.count <= 16000,
              let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else { return nil }
        var parts: [[String: Any]] = [["text": "Analyze only the public content selected by the user. Summarize the content, suggest a category and describe relevant details. Do not request personal or secret data.\n" + text]]
        if let media {
            guard let mime, ["image/jpeg", "image/png", "image/webp", "application/pdf", "video/mp4", "video/quicktime"].contains(mime), media.count <= 8 * 1024 * 1024 else { return nil }
            parts.append(["inlineData": ["mimeType": mime, "data": media.base64EncodedString()]])
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || media != nil,
              let bytes = try? JSONSerialization.data(withJSONObject: ["contents": [["parts": parts]], "generationConfig": ["temperature": 0.2, "maxOutputTokens": 1024]]) else { return nil }
        var request = URLRequest(url: url); request.httpMethod = "POST"; request.httpBody = bytes; request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type"); request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        let config = URLSessionConfiguration.ephemeral; config.urlCache = nil; config.httpCookieStorage = nil; config.urlCredentialStorage = nil; config.timeoutIntervalForResource = 60
        let session = URLSession(configuration: config, delegate: PassGeminiNoRedirect(), delegateQueue: nil); defer { session.invalidateAndCancel() }
        do {
            let (data, response) = try await session.data(for: request)
            guard !Task.isCancelled, (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 256 * 1024,
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any], let candidates = obj["candidates"] as? [[String: Any]], let content = candidates.first?["content"] as? [String: Any], let responseParts = content["parts"] as? [[String: Any]] else { return nil }
            let output = responseParts.filter { ($0["thought"] as? Bool) != true }.compactMap { $0["text"] as? String }.joined(separator: "\n")
            return output.isEmpty ? nil : String(output.prefix(12000))
        } catch { return nil }
    }

}

@MainActor struct PassGeminiSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @AppStorage(PassGeminiClient.preference) private var enabled = false
    @State private var key = ""
    @State private var configured = false
    @State private var status: String?
    @State private var checking = false
    @State private var publicAnalysis = false
    @State private var job: Task<Void, Never>?
    var body: some View {
        SIDPage {
            Text("Gemini API").font(.largeTitle.bold())
            Text(sidText("Необязательная облачная классификация публичных сервисов. Передаётся только название известного сервиса (например Google), не твой аккаунт, пароль, сообщение или документ. Сохранение и поиск всегда локальные.", "Optional cloud classification of public services. Only the known public service name (e.g. Google) is sent, never your account, password, message or document. Saving and search are always local.")).foregroundStyle(WalletTheme.secondary)
            SecureField("Gemini API key", text: $key).textContentType(.password).autocorrectionDisabled().textInputAutocapitalization(.never).padding(16).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 20))
            Button(sidText("Сохранить API-ключ", "Save API key")) {
                do { try PassGeminiClient.setKey(key); key = ""; configured = true; status = sidText("Ключ сохранён на устройстве. Подключение ещё не проверено.", "Key saved on device. Connection not tested yet.") }
                catch { status = sidText("Не удалось сохранить ключ.", "Could not save key.") }
            }.buttonStyle(SpyderActionButtonStyle(.primary)).disabled(key.isEmpty || checking)
            Toggle(sidText("Разрешить запросы с публичным названием сервиса", "Allow public service name requests"), isOn: $enabled).disabled(!configured || checking)
            Button(sidText("Проверить подключение", "Test connection")) {
                checking = true; status = nil
                job = Task { @MainActor in
                    let result = await PassGeminiClient.category(for: .google, test: true)
                    guard !Task.isCancelled else { return }
                    checking = false; status = result == nil ? sidText("Gemini недоступен. Проверь ключ и доступ к модели.", "Gemini unavailable. Check key and model access.") : sidText("Подключение подтверждено.", "Connection verified.")
                }
            }.disabled(!configured || checking)
            if configured {
                Button(sidText("Публичный анализ Gemini", "Public Gemini analysis")) { publicAnalysis = true }.buttonStyle(SpyderActionButtonStyle(.secondary))
            }
            if checking { ProgressView() }
            if let status { Text(status).font(.footnote).foregroundStyle(WalletTheme.secondary) }
            Button(sidText("Удалить API-ключ", "Remove API key"), role: .destructive) { PassGeminiClient.remove(); enabled = false; configured = false; key = ""; status = nil }.disabled(!configured || checking)
        }.navigationTitle("Gemini").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(sidText("Готово", "Done")) { dismiss() } } }
        .sheet(isPresented: $publicAnalysis) { NavigationStack { PassGeminiPublicView() }.spyderNativeSheetChrome() }
        .onAppear { configured = PassGeminiClient.configured; if !configured { enabled = false } }
        .onChange(of: phase) { _, value in if value == .background { clear(); dismiss() } }
        .onDisappear { clear() }.privacySensitive().modifier(SIDPrivacyShield())
    }
    private func clear() { job?.cancel(); job = nil; key = ""; checking = false; status = nil }
}
