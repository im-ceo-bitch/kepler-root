import Foundation

/// Local deterministic capture. No raw input is sent to any network service.
/// Only explicit credential fields are interpreted; unclassified input stays private.
enum PassChatCapture {
    struct Service {
        let title: String
        let host: String
        let words: [String]
    }
    static let services: [Service] = [
        .init(title: "Google", host: "accounts.google.com", words: ["google", "gmail", "гугл"]),
        .init(title: "GitHub", host: "github.com", words: ["github", "гитхаб"]),
        .init(title: "Cloudflare", host: "cloudflare.com", words: ["cloudflare"]),
        .init(title: "Telegram", host: "telegram.org", words: ["telegram", "телеграм"]),
        .init(title: "Apple", host: "apple.com", words: ["apple", "icloud"]),
        .init(title: "Instagram", host: "instagram.com", words: ["instagram", "инстаграм"]),
        .init(title: "Facebook", host: "facebook.com", words: ["facebook", "фейсбук"]),
        .init(title: "Gemini", host: "ai.google.dev", words: ["gemini"])
    ]
    struct Account: Equatable {
        let title: String
        let website: String
        let username: String
        var password: String
    }
    enum Result {
        case account(Account), missingPassword(Account), secret(String, String), note(String, String), restricted, needsDescription
    }
    static func trim(_ input: String) -> String { input.trimmingCharacters(in: .whitespacesAndNewlines) }
    static func isSearch(_ text: String) -> Bool {
        guard let first = PassLanguage.tokens(text, limit: 1).first else { return false }
        return ["найди", "найти", "покажи", "открой", "где", "find", "show", "search", "open", "top", "topib", "qidir"].contains(first)
    }
    static func parse(_ input: String) -> Result {
        guard !trim(input).isEmpty, input.utf8.count <= 200_000 else { return .needsDescription }
        if PassIntelligencePolicy.restricted(input) { return .restricted }
        if let key = PassIntelligencePolicy.key(caption: "", evidence: input) { return .secret(key.title, key.value) }
        if let c = PassIntelligencePolicy.credential(caption: "", evidence: input) {
            return .account(.init(title: c.service, website: c.host, username: c.username, password: c.secret))
        }
        let tokens = Set(PassLanguage.tokens(input))
        let matches = services.filter { service in service.words.contains(where: { tokens.contains($0) }) }
        // Do not infer a password from arbitrary prose, or silently assign ambiguous credentials.
        let accountWords: Set<String> = ["аккаунт", "account", "login", "логин", "hisob"]
        if matches.count == 1, let service = matches.first, !tokens.isDisjoint(with: accountWords),
           !PassIntelligencePolicy.containsSecretHint(input) {
            let emails = Set(PassIntelligencePolicy.matches(#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, in: input))
            guard emails.count <= 1 else { return .needsDescription }
            return .missingPassword(.init(title: service.title == "Google" ? "Google аккаунт" : service.title, website: service.host, username: emails.first ?? "", password: ""))
        }
        let normalized = PassLanguage.normalize(trim(input))
        if normalized.hasPrefix("заметка:") || normalized.hasPrefix("note:") { return .note("Note", input) }
        return .needsDescription
    }
}
