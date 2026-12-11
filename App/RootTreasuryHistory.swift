import Foundation

/// A bounded gateway history page. Display only: not a proof verifier or permission gate.
struct RootTreasuryHistory: Decodable {
    struct Entry: Decodable, Identifiable {
        struct Signed: Decodable {
            struct Payload: Decodable {
                let chain_id: String
                let sender: String
                let recipient: String
                let asset_id: String
                let amount: UInt64
            }
            let payload: Payload
        }
        let id: String
        let height: UInt64
        let block_hash: String
        let transaction: Signed
        let status: String
    }
    let chain_id: String
    let account: String
    let finality: String
    let transactions: [Entry]
    let next_before_height: UInt64?
    let tip_height: UInt64

    /// Only accept the pinned account/chain and a page consistent with the observed consensus.
    /// A newer gateway tip can be normal, but entries beyond common height are omitted.
    func confirmedPage(chain: String, address: String, agreedHeight: UInt64) -> [Entry]? {
        guard chain_id == chain, account == address, finality == "verified_bft_evidence_research",
              agreedHeight > 0, tip_height >= agreedHeight,
              Set(transactions.map(\.id)).count == transactions.count else { return nil }
        func hex(_ value: String) -> Bool { value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }
        guard transactions.allSatisfy({ entry in
            let p = entry.transaction.payload
            return entry.status == "included_in_verified_devnet_block" && entry.height > 0 && entry.height <= tip_height &&
                hex(entry.id) && hex(entry.block_hash) && p.chain_id == chain && p.amount > 0 &&
                (p.sender == address || p.recipient == address)
        }) else { return nil }
        return transactions.filter { $0.height <= agreedHeight }
    }
}
