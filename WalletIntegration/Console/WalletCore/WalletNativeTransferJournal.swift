import Foundation

struct WalletNativeSigned: Sendable { let raw: Data; let id: String }
struct WalletNativeRecord: Codable, Identifiable, Sendable {
    enum State: String, Codable, Sendable {
        case unknown, submitted, confirmed, failed
        var terminal: Bool { self == .confirmed || self == .failed }
        var label: String {
            switch self {
            case .unknown: return "Результат неизвестен · не повторять перевод"
            case .submitted: return "Принято узлом · ожидает подтверждения"
            case .confirmed: return "Подтверждено сетью"
            case .failed: return "Ошибка исполнения · комиссия возможна"
            }
        }
    }
    let id: String; let kind: WalletNativeKind; let sender: String; let recipient: String; let amount: UInt64; let decimals: Int; let fee: UInt64; let mint: String?; let created: Date
    var state: State
    static func validID(_ id: String, kind: WalletNativeKind) -> Bool {
        if kind == .btc { return id == id.lowercased() && WalletTronBytes.decode(id, count: 32) != nil }
        return (64...88).contains(id.count) && id.range(of: "^[1-9A-HJ-NP-Za-km-z]+$", options: .regularExpression) != nil
    }
}
struct WalletNativeJournal {
    let directory: URL
    static func local() throws -> Self {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return .init(directory: base.appendingPathComponent("SpyderNativeTransactionJournalV1", isDirectory: true))
    }
    private func path(_ sender: String, _ kind: WalletNativeKind) throws -> URL {
        guard WalletNativeBytes.recipient(sender, kind: kind) == sender else { throw WalletNativeError.journal }
        return directory.appendingPathComponent(kind.network + "-" + sender + ".json")
    }
    func read(_ sender: String, kind: WalletNativeKind) throws -> [WalletNativeRecord] {
        guard let data = try WalletJournalDurability.read(path(sender, kind)) else { return [] }
        guard data.count <= 1_000_000, let rows = try? JSONDecoder().decode([WalletNativeRecord].self, from: data), rows.count <= 1000,
              Set(rows.map(\.id)).count == rows.count, rows.filter({ !$0.state.terminal }).count <= 1,
              rows.allSatisfy({ $0.sender == sender && $0.kind.network == kind.network && WalletNativeRecord.validID($0.id, kind: $0.kind) && $0.amount > 0 && (0...18).contains($0.decimals) && WalletNativeBytes.recipient($0.recipient, kind: $0.kind) == $0.recipient && ($0.kind != .spl || ($0.mint.flatMap { WalletNativeBytes.recipient($0, kind: .sol) }) != nil) }) else { throw WalletNativeError.journal }
        try WalletJournalDurability.adoptValidated(path(sender, kind))
        return rows
    }
    private func write(_ rows: [WalletNativeRecord], sender: String, kind: WalletNativeKind) throws {
        try WalletJournalDurability.write(JSONEncoder().encode(rows), to: path(sender, kind))
    }
    // All mutation is synchronous on the main actor before publication.
    func reserve(_ quote: WalletNativeQuote, signed: WalletNativeSigned) throws -> WalletNativeRecord {
        try quote.fresh()
        guard WalletNativeRecord.validID(signed.id, kind: quote.kind) else { throw WalletNativeError.signature }
        if let btc = quote.btc { guard try btc.txID() == signed.id else { throw WalletNativeError.signature } }
        else { guard signed.raw.count >= 65, signed.raw.first == 1, WalletNativeBytes.base58(Data(signed.raw.dropFirst().prefix(64))) == signed.id else { throw WalletNativeError.signature } }
        var rows = try read(quote.sender, kind: quote.kind)
        guard rows.count < 1000, rows.allSatisfy({ $0.state.terminal }), !rows.contains(where: { $0.id == signed.id }) else { throw WalletNativeError.pending }
        let record = WalletNativeRecord(id: signed.id, kind: quote.kind, sender: quote.sender, recipient: quote.recipient, amount: quote.amount, decimals: quote.decimals, fee: quote.fee, mint: quote.mint, created: Date(), state: .unknown)
        rows.insert(record, at: 0); try write(rows, sender: quote.sender, kind: quote.kind); return record
    }
    func update(_ record: WalletNativeRecord, state: WalletNativeRecord.State) throws {
        var rows = try read(record.sender, kind: record.kind)
        guard let index = rows.firstIndex(where: { $0.id == record.id }), !rows[index].state.terminal else { throw WalletNativeError.journal }
        if state == .unknown { return }
        rows[index].state = state; try write(rows, sender: record.sender, kind: record.kind)
    }
}
