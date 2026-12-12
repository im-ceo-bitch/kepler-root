import Foundation

enum PassSearch {
    static func results(_ records: [SpyderIDRecord], query: String) -> [SpyderIDRecord] {
        results(records, parsed: PassLanguage.query(query))
    }
    static func results(_ records: [SpyderIDRecord], parsed: PassLanguage.Query) -> [SpyderIDRecord] {
        return records.compactMap { item -> (SpyderIDRecord, Int)? in
            // Never index password, passkey private key, secret note body or file bytes.
            let fields = [item.title, item.kind.rawValue, item.kind.title, item.categoryLabel ?? "", item.categoryLabel == "Crypto recovery" ? "wallet recovery" : "", item.fileName ?? "", item.searchDescription ?? "", item.kind == .documents && !item.sensitiveNote ? (item.recognizedText ?? "") : "", item.passkey?.relyingParty ?? "", safeHost(item.website), item.username, item.kind == .notes && item.privateNote == false ? item.note : ""]
            guard let rank = PassLanguage.score(parsed, fields: fields, modified: item.modified) else { return nil }
            return (item, rank)
        }.sorted { a, b in a.1 == b.1 ? (a.0.modified == b.0.modified ? a.0.id.uuidString < b.0.id.uuidString : a.0.modified > b.0.modified) : a.1 > b.1 }.map(\.0)
    }
    private static func safeHost(_ value: String) -> String { SpyderIDRepository.host(value) ?? "" }
}
