import Foundation

/// Reaction events use the same signed encrypted envelope as ordinary messages.
struct SpyderChatReaction: Codable, Equatable {
    static let prefix = "spyder:reaction:v1:"
    static let choices = ["👍", "❤️", "😂", "🔥", "😮", "🙏"]
    let target: String
    let emoji: String? // nil removes this sender's reaction
    var valid: Bool { UUID(uuidString: target) != nil && (emoji.map { Self.choices.contains($0) } ?? true) }
    var payload: String? {
        guard valid, let data = try? JSONEncoder().encode(self), let text = String(data: data, encoding: .utf8) else { return nil }
        return Self.prefix + text
    }
    static func decode(_ text: String) -> Self? {
        guard text.hasPrefix(prefix), text.utf8.count < 512,
              let value = try? JSONDecoder().decode(Self.self, from: Data(text.dropFirst(prefix.count).utf8)), value.valid else { return nil }
        return value
    }
    static func state(_ history: [SpyderServerMessage]) -> [String: [String: String]] {
        var targets = Set<String>(); var result: [String: [String: String]] = [:]
        for message in history where message.verified {
            if let event = decode(message.text), targets.contains(event.target) {
                result[event.target, default: [:]][message.sender_id] = event.emoji
            } else if !message.text.hasPrefix(prefix) { targets.insert(message.id) }
        }
        return result
    }
}
