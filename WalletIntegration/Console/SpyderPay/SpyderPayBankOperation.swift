import Foundation
import SpyderPayKit

// Persist only operation identifiers and validated server snapshots; never OTP or credentials.
struct SpyderPayBankOperation: Codable {
    enum Kind: String, Codable { case link, p2p, deposit, withdrawal }
    let kind: Kind
    let requestID: UUID
    let authRequestID: UUID
    let fixture: String?
    let card: String?
    let target: String?
    let amount: Int64?
    var challenge: SandboxBankCardChallenge?
    var p2p: SandboxP2P?
    var funding: SandboxFunding?
    var submitted = false

    init(kind: Kind, fixture: String? = nil, card: String? = nil, target: String? = nil, amount: Int64? = nil) {
        self.kind = kind; self.fixture = fixture; self.card = card; self.target = target; self.amount = amount
        requestID = UUID(); authRequestID = UUID()
    }
    var request: String { requestID.uuidString.lowercased() }
    var authRequest: String { authRequestID.uuidString.lowercased() }
    var terminal: Bool {
        switch kind {
        case .link: return challenge.map { $0.state != "pending" } ?? false
        case .p2p: return p2p.map { $0.state != "pending" } ?? false
        case .deposit, .withdrawal:
            guard let funding else { return false }
            return ["cancelled", "expired"].contains(funding.state) || ["settled", "failed", "cancelled"].contains(funding.bank_state ?? "")
        }
    }
    var settled: Bool { p2p?.state == "settled" || funding?.bank_state == "settled" }
    var canExecute: Bool { kind != .link && !submitted && !terminal && challenge?.state == "verified" && (p2p?.state == "pending" || funding?.state == "pending") }
    var canCancel: Bool { !terminal && (kind == .link ? challenge?.state == "pending" : p2p?.state == "pending" || funding?.state == "pending") }
    func validate() throws {
        if kind == .link {
            guard ["virtual-card-alice", "virtual-card-bob"].contains(fixture ?? ""), card == nil, target == nil, amount == nil, p2p == nil, funding == nil, !submitted else { throw WalletError.mismatch }
            if let challenge { try challenge.validate(); guard challenge.purpose == "link", challenge.fixture == fixture, challenge.request_id == request else { throw WalletError.mismatch } }
            return
        }
        guard fixture == nil, let card, let target, let amount, UUID(uuidString: card) != nil, UUID(uuidString: target) != nil, (1...1_000_000).contains(amount) else { throw WalletError.invalidInput }
        if kind == .p2p {
            guard card != target, funding == nil else { throw WalletError.mismatch }
            if let p2p { try p2p.validate(); guard p2p.request_id == request, p2p.source_card == card, p2p.target_card == target, p2p.amount == amount else { throw WalletError.mismatch } }
        } else {
            guard p2p == nil else { throw WalletError.mismatch }
            if let funding { try funding.validate(); guard funding.request_id == request, funding.card_id == card, funding.account == target, funding.direction == kind.rawValue, funding.amount == amount else { throw WalletError.mismatch } }
        }
        if let challenge {
            try challenge.validate()
            guard challenge.purpose == "authenticate", challenge.request_id == authRequest, challenge.card_id == card, challenge.operation_ref == (p2p?.id ?? funding?.id), challenge.amount == (p2p?.total ?? funding?.amount) else { throw WalletError.mismatch }
        }
        if submitted { guard challenge?.state == "verified", p2p != nil || funding != nil else { throw WalletError.mismatch } }
    }
}
