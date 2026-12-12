import Foundation
import SpyderPayKit

/// Persist immutable request parameters before dispatch; recovery never creates a new refund ID.
struct SpyderPayBusinessOperation: Codable, Equatable {
    enum Kind: String, Codable { case order, refund }
    let kind: Kind
    let request: UUID
    let desk: String
    let order: String
    let invoice: String?
    let amount: Int64
    let ttl: Int64
    func validate() throws {
        guard UUID(uuidString:desk) != nil, order.range(of:"^[A-Za-z0-9][A-Za-z0-9._:-]{0,95}$",options:.regularExpression) != nil,
              (1...1_000_000).contains(amount), (1...60).contains(ttl) else { throw WalletError.invalidInput }
        if kind == .order { guard invoice == nil, order == request.uuidString.lowercased() else { throw WalletError.invalidInput } }
        else { guard let invoice, UUID(uuidString:invoice) != nil else { throw WalletError.invalidInput } }
    }
    func verify(_ result: SandboxBusinessOrder) throws {
        try validate(); try result.validate()
        guard result.desk_id == desk, result.order_id == order, (kind == .order ? result.amount == amount : result.invoice_id == invoice) else { throw WalletError.mismatch }
    }
}
