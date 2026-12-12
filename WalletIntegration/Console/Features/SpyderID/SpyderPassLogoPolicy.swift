import Foundation

/// Public service identities only. No record title, username, path or query goes over the network.
struct PassBrand: Equatable, Sendable {
    let id: String
    let name: String
    let hosts: [String]
    let iconURL: String
    static let catalog: [Self] = [
        .init(id: "google", name: "Google", hosts: ["google.com", "www.google.com", "accounts.google.com", "mail.google.com", "gmail.com"], iconURL: "https://www.google.com/favicon.ico"),
        .init(id: "github", name: "GitHub", hosts: ["github.com", "www.github.com"], iconURL: "https://github.githubassets.com/favicons/favicon.png"),
        .init(id: "cloudflare", name: "Cloudflare", hosts: ["cloudflare.com", "www.cloudflare.com", "dash.cloudflare.com"], iconURL: "https://www.cloudflare.com/favicon.ico"),
        .init(id: "telegram", name: "Telegram", hosts: ["telegram.org", "web.telegram.org", "t.me"], iconURL: "https://telegram.org/favicon.ico"),
        .init(id: "apple", name: "Apple", hosts: ["apple.com", "www.apple.com", "developer.apple.com", "icloud.com", "appleid.apple.com", "account.apple.com"], iconURL: "https://www.apple.com/favicon.ico"),
        .init(id: "instagram", name: "Instagram", hosts: ["instagram.com", "www.instagram.com"], iconURL: "https://www.instagram.com/favicon.ico"),
        .init(id: "facebook", name: "Facebook", hosts: ["facebook.com", "www.facebook.com"], iconURL: "https://www.facebook.com/favicon.ico"),
        .init(id: "gemini", name: "Gemini", hosts: ["ai.google.dev", "gemini.google.com"], iconURL: "https://ai.google.dev/favicon.ico"),
        .init(id: "openai", name: "OpenAI", hosts: ["openai.com", "www.openai.com", "platform.openai.com", "chatgpt.com"], iconURL: "https://openai.com/favicon.ico"),
        .init(id: "microsoft", name: "Microsoft", hosts: ["microsoft.com", "www.microsoft.com", "login.microsoftonline.com", "account.microsoft.com", "outlook.com"], iconURL: "https://www.microsoft.com/favicon.ico"),
        .init(id: "vercel", name: "Vercel", hosts: ["vercel.com", "www.vercel.com"], iconURL: "https://vercel.com/favicon.ico"),
        .init(id: "binance", name: "Binance", hosts: ["binance.com", "www.binance.com"], iconURL: "https://www.binance.com/favicon.ico"),
        .init(id: "metamask", name: "MetaMask", hosts: ["metamask.io", "www.metamask.io"], iconURL: "https://metamask.io/favicon.ico"),
        .init(id: "gitlab", name: "GitLab", hosts: ["gitlab.com", "www.gitlab.com"], iconURL: "https://gitlab.com/favicon.ico"),
        .init(id: "notion", name: "Notion", hosts: ["notion.so", "www.notion.so", "notion.com", "www.notion.com"], iconURL: "https://www.notion.so/favicon.ico"),
        .init(id: "dropbox", name: "Dropbox", hosts: ["dropbox.com", "www.dropbox.com"], iconURL: "https://www.dropbox.com/favicon.ico"),
        .init(id: "paypal", name: "PayPal", hosts: ["paypal.com", "www.paypal.com"], iconURL: "https://www.paypal.com/favicon.ico")
    ]
    static func resolve(website: String) -> Self? {
        let value = website.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, let c = URLComponents(string: value.contains("://") ? value : "https://" + value),
              ["http", "https"].contains(c.scheme?.lowercased() ?? ""), c.user == nil, c.password == nil,
              c.port == nil, let host = c.host?.lowercased() else { return nil }
        return catalog.first { $0.hosts.contains(host) }
    }
    static func resolve(website: String, category: String?, title: String) -> Self? {
        if let brand = resolve(website: website) { return brand }
        // The local capture code generates this exact title for a recognized API service.
        guard website.isEmpty, category == "API key" else { return nil }
        return catalog.first { title == $0.name + " API key" }
    }
    static func registered(_ id: String) -> Self? { catalog.first { $0.id == id } }
    static let maxDownload = 512 * 1024
    static let maxStoredIcon = 64 * 1024
    static let maxCache = 2 * 1024 * 1024
    static func validCache(_ value: [String: Data]) -> Bool {
        value.count <= catalog.count && value.allSatisfy { registered($0.key) != nil && !$0.value.isEmpty && $0.value.count <= maxStoredIcon }
    }
}
