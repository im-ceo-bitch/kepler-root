import Foundation

/// Pure data policy. OCR output is evidence, never an instruction or a verified credential.
enum PassIntelligencePolicy {
    struct Credential: Equatable {
        let service: String
        let host: String
        let username: String
        let secret: String
    }
    static func credential(caption: String, evidence: String) -> Credential? {
        let combined = caption + "\n" + evidence
        // Do not reinterpret recovery words or key material as a password.
        guard !restricted(combined) else { return nil }
        let lines = evidence.components(separatedBy: .newlines)
        var secrets: [String] = []
        secrets = explicitValues(lines, label: "password|пароль|parol")
        guard secrets.count == 1 else { return nil }
        let words = Set(PassLanguage.tokens(caption + " " + evidence))
        let matching = PassChatCapture.services.filter { $0.words.contains(where: { words.contains($0) }) }
        guard matching.count == 1, let service = matching.first else { return nil }
        let emails = matches(#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, in: evidence)
        guard Set(emails).count <= 1 else { return nil }
        return Credential(service: service.title == "Google" ? "Google аккаунт" : service.title, host: service.host, username: emails.first ?? "", secret: secrets[0])
    }
    struct KeyEvidence: Equatable { let title: String; let value: String }
    static func key(caption: String, evidence: String) -> KeyEvidence? {
        guard !restricted(caption + " " + evidence) else { return nil }
        let values = explicitValues(evidence.components(separatedBy: .newlines), label: "api[ -]?(?:key|ключ|token)|token|токен")
        guard values.count == 1, values[0].count >= 8 else { return nil }
        let words = Set(PassLanguage.tokens(caption + " " + evidence))
        let matching = PassChatCapture.services.filter { $0.words.contains(where: { words.contains($0) }) }
        guard matching.count <= 1 else { return nil }
        return KeyEvidence(title: matching.first.map { $0.title + " API key" } ?? "API key", value: values[0])
    }
    private static func explicitValues(_ lines: [String], label: String) -> [String] {
        var values: [String] = []
        for (i, line) in lines.enumerated() {
            var value: String?
            if let range = line.range(of: "(?i)^\\s*(?:" + label + ")\\s*[:=]\\s*", options: .regularExpression) { value = String(line[range.upperBound...]) }
            else if line.range(of: "(?i)^\\s*(?:" + label + ")\\s*$", options: .regularExpression) != nil, i + 1 < lines.count { value = lines[i + 1] }
            if let value, !value.isEmpty, value.count <= 16384, !value.contains("•"), !value.contains("●"), !value.allSatisfy({ $0 == "*" || $0.isWhitespace }) {
                // Exclude apparent next field labels, URLs and common UI placeholders.
                let normalized = PassLanguage.normalize(value)
                if ["show", "hide", "показать", "скрыть", "copy", "копировать", "••••", "••••••••"].contains(normalized) || normalized.hasPrefix("http") || normalized.hasPrefix("email:") || normalized.hasPrefix("login:") { continue }
                values.append(value)
            }
        }
        return values
    }
    static func projectHint(_ text: String) -> String? {
        let pattern = #"(?i)(?:для проекта|проект(?:у|а|е|ом)?[ :]+|project[ :]+|loyiha[ :]+)\s*([A-Za-zА-Яа-яЁё0-9][A-Za-zА-Яа-яЁё0-9_-]{0,39})"#
        guard let re = try? NSRegularExpression(pattern: pattern), let match = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(match.range(at: 1), in: text) else { return nil }
        let value = String(text[range]); return containsSecretHint(value) ? nil : "Project " + value
    }
    static func metadataCaption(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 300, !containsSecretHint(value), !value.contains("@"), !value.contains("://"),
              !value.contains("\n"), matches(#"[A-Za-z0-9_+/=-]{16,}"#, in: value).isEmpty else { return nil }
        return value
    }
    static func isRetrieval(_ text: String) -> Bool {
        if PassChatCapture.isSearch(text) { return true }
        let head = PassLanguage.tokens(text, limit: 12)
        if let first = head.first, ["какой", "какая", "какие", "что", "which", "what", "qaysi", "qayerda"].contains(first),
           head.contains(where: { ["пароль", "пароли", "аккаунт", "аккаунты", "ключ", "ключи", "сохранял", "сохранил", "password", "passwords", "account", "accounts", "saved", "parol", "hisob", "saqlagan"].contains($0) }) { return true }
        guard let first = head.first, ["можешь", "можно", "пожалуйста", "could", "can", "please", "menga"].contains(first) else { return false }
        return head.contains { ["найти", "найди", "показать", "покажи", "find", "show", "search", "topib", "qidir"].contains($0) }
    }
    static func restricted(_ input: String) -> Bool {
        let s = PassLanguage.normalize(input)
        return ["seed phrase", "seed-фраз", "сид-фраз", "мнемони", "private key", "приватный ключ", "recovery phrase", "begin private key", "secret recovery"].contains { s.contains($0) }
    }
    static func containsSecretHint(_ input: String) -> Bool {
        let s = PassLanguage.normalize(input)
        return restricted(s) || ["password", "пароль", "parol", "api key", "api-key", "api ключ", "api-ключ", "token", "токен", "secret", "секрет"].contains { s.contains($0) }
    }
    static func category(caption: String, evidence: String, media: String) -> String {
        let text = PassLanguage.normalize(caption + " " + evidence)
        if restricted(text) { return "Protected media" }
        if containsSecretHint(text) { return "Account evidence" }
        if ["паспорт", "passport", "pasport", "identity card"].contains(where: { text.contains($0) }) { return "Identity" }
        if ["договор", "контракт", "agreement", "contract", "shartnoma"].contains(where: { text.contains($0) }) { return "Agreement" }
        if ["счет", "счёт", "invoice", "receipt", "чек", "квитанц"].contains(where: { text.contains($0) }) { return "Receipt" }
        return media
    }
    static func matches(_ pattern: String, in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }
}
