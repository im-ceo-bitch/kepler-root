import Foundation
import CryptoKit

/// Metadata is transmitted exclusively inside the existing signed E2EE envelope.
struct SpyderChatAttachment: Codable, Equatable {
    enum Kind: String, Codable { case photo, video, audio, document
        var title: String { switch self { case .photo: return "Фото"; case .video: return "Видео"; case .audio: return "Голосовое сообщение"; case .document: return "Документ" } }
        var icon: String { switch self { case .photo: return "photo"; case .video: return "video"; case .audio: return "waveform"; case .document: return "doc" } }
    }
    static let prefix = "spyder:media:v1:"
    static let maxBytes = 2 * 1024 * 1024
    let id: UUID
    let kind: Kind
    let name: String
    let count: Int
    let key: String
    var valid: Bool {
        count > 0 && count <= Self.maxBytes && !name.isEmpty && name.count <= 100 &&
        !name.contains("/") && !name.contains("\\") && name != "." && name != ".." &&
        name.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) } && Data(base64Encoded: key)?.count == 32
    }
    var payload: String? {
        guard valid, let data = try? JSONEncoder().encode(self), let text = String(data: data, encoding: .utf8),
              Self.prefix.utf8.count + data.count <= 2000 else { return nil }
        return Self.prefix + text
    }
    static func decode(_ text: String) -> Self? {
        guard text.hasPrefix(prefix), text.utf8.count <= 2000,
              let value = try? JSONDecoder().decode(Self.self, from: Data(text.dropFirst(prefix.count).utf8)), value.valid else { return nil }
        return value
    }
    static func prepare(_ data: Data, kind: Kind, name: String) throws -> (Self, Data) {
        let secret = SymmetricKey(size: .bits256)
        let descriptor = Self(id: UUID(), kind: kind, name: name, count: data.count,
                              key: secret.withUnsafeBytes { Data($0).base64EncodedString() })
        guard descriptor.valid else { throw Error.invalid }
        let encrypted = try ChaChaPoly.seal(data, using: secret, authenticating: descriptor.aad).combined
        return (descriptor, encrypted)
    }
    private var aad: Data { Data("spyder-media-v1:\(id.uuidString.lowercased()):\(kind.rawValue):\(count):\(name)".utf8) }
    func open(_ data: Data) throws -> Data {
        guard valid, data.count == count + 28, let raw = Data(base64Encoded: key) else { throw Error.invalid }
        let result = try ChaChaPoly.open(ChaChaPoly.SealedBox(combined: data), using: SymmetricKey(data: raw), authenticating: aad)
        guard result.count == count else { throw Error.invalid }; return result
    }
    enum Error: LocalizedError { case invalid, stale, unavailable
        var errorDescription: String? { switch self { case .invalid: return "Файл недопустим или превышает 2 МиБ."; case .stale: return "Личность или активный чат изменились."; case .unavailable: return "Вложение недоступно. Проверьте подключение и срок хранения." } }
    }
}
