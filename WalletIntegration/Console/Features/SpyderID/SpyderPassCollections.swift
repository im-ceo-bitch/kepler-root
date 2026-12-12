import Foundation
import UniformTypeIdentifiers

// Virtual collections over existing records; no duplicate data, keys, files or migrations.
enum PassSmartCategory: String, CaseIterable, Identifiable, Hashable {
    case api, crypto, identity, media
    var id: String { rawValue }
    var title: String {
        switch self {
        case .api: return sidText("API-ключи", "API keys")
        case .crypto: return "Crypto"
        case .identity: return sidText("Личные документы", "Identity documents")
        case .media: return sidText("Медиа", "Media")
        }
    }
    var symbol: String {
        switch self { case .api: return "terminal"; case .crypto: return "key.radiowaves.forward"; case .identity: return "person.text.rectangle"; case .media: return "photo.on.rectangle" }
    }
    func contains(_ item: SpyderIDRecord) -> Bool {
        let label = PassLanguage.normalize(item.categoryLabel ?? "")
        switch self {
        case .api: return item.kind == .notes && item.sensitiveNote && ["api", "token", "токен"].contains { label.contains($0) }
        case .crypto: return item.kind == .notes && item.sensitiveNote && ["crypto", "seed", "recovery", "крипто", "мнемони", "восстановлен"].contains { label.contains($0) }
        case .identity: return item.kind == .documents && ["passport", "identity", "паспорт", "личные документы", "pasport"].contains { label.contains($0) }
        case .media:
            guard item.kind == .documents, let name = item.fileName else { return false }
            guard let type = UTType(filenameExtension: (name as NSString).pathExtension) else { return false }
            return type.conforms(to: .image) || type.conforms(to: .movie)
        }
    }
    func newRecord() -> SpyderIDRecord {
        var record = SpyderIDRecord(kind: self == .api || self == .crypto ? .notes : .documents)
        switch self {
        case .api: record.privateNote = true; record.categoryLabel = "API key"
        case .crypto: record.privateNote = true; record.categoryLabel = "Crypto recovery"
        case .identity: record.categoryLabel = "Identity"
        case .media: record.categoryLabel = "Media"
        }
        return record
    }
}
