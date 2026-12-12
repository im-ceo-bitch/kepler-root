import Foundation

/// Local organization only. No message text, contact names or keys are persisted.
struct SpyderMessengerFolder: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var peers: Set<String>
}

struct SpyderMessengerFolderStore {
    static let prefix = "spyder.messenger.folders.v1."
    static func key(persona: String?, server: String) -> String? {
        guard let persona, !persona.isEmpty, !server.isEmpty else { return nil }
        return prefix + Data("\(persona.utf8.count):\(persona)\(server)".utf8).base64EncodedString()
    }
    static func load(persona: String?, server: String, defaults: UserDefaults = .standard) -> [SpyderMessengerFolder] {
        guard let key = key(persona: persona, server: server), let data = defaults.data(forKey: key),
              let folders = try? JSONDecoder().decode([SpyderMessengerFolder].self, from: data) else { return [] }
        return Array(folders.prefix(20))
    }
    @discardableResult
    static func save(_ folders: [SpyderMessengerFolder], persona: String?, server: String, defaults: UserDefaults = .standard) -> Bool {
        guard let key = key(persona: persona, server: server), folders.count <= 20,
              Set(folders.map(\.id)).count == folders.count,
              folders.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.name.count <= 32 }),
              let data = try? JSONEncoder().encode(folders) else { return false }
        defaults.set(data, forKey: key)
        return true
    }
}

enum SpyderMessengerFilter: Hashable {
    case all, unread, pinned, folder(UUID)

    func includes(peer: String, unread: Int, pinned: Bool, folders: [SpyderMessengerFolder]) -> Bool {
        switch self {
        case .all: return true
        case .unread: return unread > 0
        case .pinned: return pinned
        case .folder(let id): return folders.first(where: { $0.id == id })?.peers.contains(peer) == true
        }
    }
}

/// Parsing and searching operate on the in-memory, verified history only.
enum SpyderMessengerTimeline {
    static func date(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
    static func day(_ value: String, calendar: Calendar = .current) -> Date? {
        date(value).map { calendar.startOfDay(for: $0) }
    }
    static func isWebLink(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty, components.user == nil, components.password == nil else { return false }
        return true
    }
    static func matches(_ text: String, query: String, verified: Bool) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return verified && !term.isEmpty && text.localizedCaseInsensitiveContains(term)
    }
}
