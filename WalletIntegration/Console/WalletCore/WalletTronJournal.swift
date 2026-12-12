import Foundation

struct WalletTronRecord: Codable, Identifiable, Equatable, Sendable {
    enum State: String, Codable, Sendable {
        case unknown, submitted, confirmed, failed
        var terminal: Bool { self == .confirmed || self == .failed }
        var label: String {
            switch self {
            case .unknown: return "Результат неизвестен · не повторять перевод"
            case .submitted: return "Принято узлом · ожидает подтверждения"
            case .confirmed: return "Подтверждено сетью"
            case .failed: return "Отклонено при выполнении · комиссия возможна"
            }
        }
    }
    let id: String
    let asset: WalletTronAsset
    let sender: String
    let recipient: String
    let amount: UInt64
    let created: Date
    var state: State
}

// Public tx metadata only. Scope by derived address rather than local account ID:
// two local accounts restored from the same seed must share the same pending lock.
struct WalletTronJournal {
    let directory: URL
    static func local() throws -> Self {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return .init(directory: base.appendingPathComponent("SpyderTronJournalV1", isDirectory: true))
    }
    private func path(_ address: String) throws -> URL {
        guard WalletTronAddress.payload(address) != nil else { throw WalletTronError.journal }
        return directory.appendingPathComponent(address + ".json")
    }
    func read(_ address: String) throws -> [WalletTronRecord] {
        let url = try path(address)
        guard let data = try WalletJournalDurability.read(url) else { return [] }
        guard data.count <= 1_000_000, let list = try? JSONDecoder().decode([WalletTronRecord].self, from: data), list.count <= 500,
              Set(list.map(\.id)).count == list.count, list.allSatisfy({ $0.sender == address && $0.amount > 0 && WalletTronBytes.decode($0.id, count: 32) != nil && WalletTronAddress.validRecipient($0.recipient) }),
              list.filter({ !$0.state.terminal }).count <= 1 else { throw WalletTronError.journal }
        try WalletJournalDurability.adoptValidated(url)
        return list
    }
    private func write(_ list: [WalletTronRecord], _ address: String) throws {
        try WalletJournalDurability.write(JSONEncoder().encode(list), to: path(address))
    }
    // Synchronous, called only on the main actor in production before awaiting network.
    func reserve(_ quote: WalletTronQuote) throws -> WalletTronRecord {
        try quote.ensureFresh()
        var list = try read(quote.sender)
        guard list.allSatisfy({ $0.state.terminal }) else { throw WalletTronError.pending }
        guard list.count < 500 else { throw WalletTronError.journal }
        let id = WalletTronBytes.hex(WalletTronHash.sha256(try quote.raw))
        guard !list.contains(where: { $0.id == id }) else { throw WalletTronError.pending }
        let record = WalletTronRecord(id: id, asset: quote.asset, sender: quote.sender, recipient: quote.recipient, amount: quote.amount, created: Date(), state: .unknown)
        list.insert(record, at: 0); try write(list, quote.sender)
        return record
    }
    func update(_ record: WalletTronRecord, state: WalletTronRecord.State) throws {
        var list = try read(record.sender)
        guard let index = list.firstIndex(where: { $0.id == record.id }), !list[index].state.terminal else { throw WalletTronError.journal }
        guard state != .unknown || list[index].state == .unknown else { return }
        list[index].state = state; try write(list, record.sender)
    }
}
