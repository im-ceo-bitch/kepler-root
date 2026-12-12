import Foundation
import CryptoKit

/// Portable format independent of the device-local vault.bin. All metadata is encrypted.
enum PassArchiveScope: String, Codable, CaseIterable, Identifiable {
    case full, records, assets
    var id: String { rawValue }
    var suffix: String { switch self { case .full: return "kvault"; case .records: return "krecords"; case .assets: return "kassets" } }
    var title: String { switch self {
    case .full: return sidText("Весь сейф", "Entire vault")
    case .records: return sidText("Текстовые данные", "Text records")
    case .assets: return sidText("Контентные данные", "Content assets")
    } }
}
struct PassArchive: Codable {
    let version: Int
    let scope: PassArchiveScope
    let records: [SpyderIDRecord]
    let assets: [Asset]
    struct Asset: Codable { let id: UUID; let bytes: Data }
    init(_ source: [SpyderIDRecord], scope: PassArchiveScope) {
        version = 1; self.scope = scope
        records = source.compactMap { original in
            if scope == .assets && original.fileData == nil { return nil }
            var item = original; item.fileData = nil
            if scope == .assets {
                item = SpyderIDRecord(kind: .documents)
                item.id = original.id; item.title = original.title; item.fileName = original.fileName
                item.modified = original.modified; item.categoryLabel = original.sensitiveNote ? "Protected media" : original.categoryLabel
            }
            return item
        }
        assets = scope == .records ? [] : source.compactMap { item in item.fileData.map { Asset(id: item.id, bytes: $0) } }
    }
    func materialize() throws -> [SpyderIDRecord] {
        guard version == 1, Set(records.map(\.id)).count == records.count,
              Set(assets.map(\.id)).count == assets.count,
              records.allSatisfy({ $0.fileData == nil }),
              scope != .records || assets.isEmpty else { throw SpyderIDFailure.incompatible }
        let blobs = Dictionary(uniqueKeysWithValues: assets.map { ($0.id, $0.bytes) })
        guard Set(blobs.keys).isSubset(of: Set(records.map(\.id))) else { throw SpyderIDFailure.invalidRecord }
        return try records.map { original in
            var item = original; item.fileData = blobs[item.id]
            if scope == .assets {
                guard item.kind == .documents, item.fileData != nil, item.password.isEmpty, item.username.isEmpty, item.website.isEmpty, item.note.isEmpty, item.passkey == nil, item.searchDescription == nil, item.recognizedText == nil, item.privateNote == nil else { throw SpyderIDFailure.invalidRecord }
            }
            if scope == .records && item.kind == .documents {
                // Text metadata/OCR survives independently. No fake document without original bytes.
                item.kind = .notes
                if let text = item.recognizedText, !text.isEmpty { item.note = String((item.note + "\n" + text).prefix(200000)) }; item.recognizedText = nil
                if item.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { item.note = item.fileName ?? item.title }
                item.fileName = nil
            }
            try SpyderIDRepository.validate(item)
            return item
        }
    }
}
enum PassPortable {
    static let limit = 32 * 1024 * 1024
    static let magic = Data("SPPASS1\n".utf8)
    static func key(_ text: String) throws -> SymmetricKey {
        guard let bytes = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)), bytes.count == 32 else { throw SpyderIDFailure.invalidRecord }
        return SymmetricKey(data: bytes)
    }
    static func newKey() -> String { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() } }
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }
    static func seal<T: Encodable>(_ value: T, key: SymmetricKey, domain: String) throws -> Data {
        let plain = try encode(value)
        guard plain.count <= limit - 64 else { throw SpyderIDFailure.tooLarge }
        let aad = magic + Data(domain.utf8)
        guard let box = try AES.GCM.seal(plain, using: key, authenticating: aad).combined else { throw SpyderIDFailure.storage }
        return magic + box
    }
    static func open<T: Decodable>(_ type: T.Type, _ data: Data, key: SymmetricKey, domain: String) throws -> T {
        guard data.count <= limit, data.starts(with: magic), data.count >= magic.count + 28 else { throw SpyderIDFailure.incompatible }
        let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: Data(data.dropFirst(magic.count))), using: key, authenticating: magic + Data(domain.utf8))
        return try JSONDecoder().decode(type, from: plain)
    }
    static func archive(_ records: [SpyderIDRecord], scope: PassArchiveScope, key: SymmetricKey) throws -> Data {
        let archive = PassArchive(records, scope: scope)
        _ = try archive.materialize()
        return try seal(archive, key: key, domain: "archive")
    }
    static func readArchive(_ bytes: Data, key: SymmetricKey) throws -> PassArchive {
        let archive = try open(PassArchive.self, bytes, key: key, domain: "archive")
        _ = try archive.materialize(); return archive
    }
    static func readFile(_ url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
        var bytes = Data()
        while let chunk = try handle.read(upToCount: min(1024 * 1024, limit + 1 - bytes.count)), !chunk.isEmpty {
            bytes.append(chunk)
            guard bytes.count <= limit else { throw SpyderIDFailure.tooLarge }
        }
        return bytes
    }
    static func digest(_ records: [SpyderIDRecord], key: SymmetricKey) throws -> String {
        let sorted = records.sorted { $0.id.uuidString < $1.id.uuidString }
        return try tag(encode(sorted), key: key, domain: "snapshot")
    }
    static func tag(_ bytes: Data, key: SymmetricKey, domain: String) throws -> String {
        let derived = HKDF<SHA256>.deriveKey(inputKeyMaterial: key, info: Data(("spyder.pass." + domain).utf8), outputByteCount: 32)
        return HMAC<SHA256>.authenticationCode(for: bytes, using: derived).map { String(format: "%02x", $0) }.joined()
    }
}
