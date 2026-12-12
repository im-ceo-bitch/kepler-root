import Foundation
import SpyderPayKit

/// Read-only projection, never a ledger or a source of available balance.
struct SpyderPayFinancialEntry: Identifiable, Equatable {
    enum Source: String, CaseIterable { case wallet, p2p, checkout, autopay }
    enum Category: String, CaseIterable { case payment, transfer, funding, refund, reserve, mobile, internet, electricity, gas, water, government, education, other }
    let id: String
    let source: Source
    let category: Category
    let date: Date?
    let amount: Int64 // signed UZS; zero is not substituted for missing data
    let state: String
    let reference: String
    let counterparty: String?
    let account: String?
    let invoice: String?
    let fee: Int64?
    let refunded: Int64?
    var expense: Int64? {
        guard state == "posted" || state == "paid" else { return nil }
        guard amount < 0, category != .transfer, category != .funding, category != .reserve, category != .other, category != .refund else { return nil }
        return -amount - (refunded ?? 0)
    }
    static func date(_ value: String) -> Date? {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: value) { return d }; f.formatOptions = [.withInternetDateTime]; return f.date(from: value)
    }
    static func category(_ code: String?) -> Category {
        switch code {
        case "mobile": return .mobile
        case "internet": return .internet
        case "electricity": return .electricity
        case "gas": return .gas
        case "water": return .water
        case "government": return .government
        case "education": return .education
        default: return .payment
        }
    }
    static func ledger(_ e: LedgerActivity, account: String) -> Self {
        let c: Category
        switch e.kind { case "merchant_payment": c = .payment; case "merchant_refund": c = .refund; case "transfer": c = .transfer; case "sandbox_credit": c = .funding; case "bank_reserve", "bank_release": c = .reserve; default: c = .other }
        return Self(id: "wallet:\(account):\(e.id)", source: .wallet, category: c, date: date(e.created_at), amount: e.amount, state: "posted", reference: e.id, counterparty: nil, account: account, invoice: e.invoice_id, fee: nil, refunded: nil)
    }
    static func movement(_ e: SandboxMovementActivity.Entry) -> Self {
        let p = e.operation, outgoing = e.direction == "outgoing"
        return Self(id: "p2p:\(p.id)", source: .p2p, category: .transfer, date: Date(timeIntervalSince1970: Double(p.finalized ?? p.created)), amount: outgoing ? -p.total : p.amount, state: p.state, reference: p.id, counterparty: outgoing ? p.target_card : p.source_card, account: outgoing ? p.source_card : p.target_card, invoice: nil, fee: outgoing ? p.fee : nil, refunded: nil)
    }
    static func checkout(_ r: SandboxPaymentReceipt) -> Self {
        let q = r.checkout
        return Self(id: "checkout:\(q.id)", source: .checkout, category: category(q.service_code), date: Date(timeIntervalSince1970: Double(q.finalized ?? q.created)), amount: -q.total, state: "paid", reference: q.id, counterparty: q.merchant, account: q.card_id, invoice: q.invoice_id, fee: q.fee, refunded: r.refunded_total)
    }
    static func recurring(_ r: SandboxRecurringRun, mandate: SandboxMandate) -> Self {
        Self(id: "autopay:\(mandate.id):\(r.id)", source: .autopay, category: category(mandate.service_code), date: Date(timeIntervalSince1970: Double(r.created)), amount: -r.amount, state: r.state, reference: r.id, counterparty: mandate.merchant, account: mandate.card_id, invoice: nil, fee: nil, refunded: nil)
    }
    static func sorted(_ entries: [Self]) -> [Self] {
        var seen = Set<String>()
        return entries.filter { seen.insert($0.id).inserted }.sorted {
            let l = $0.date ?? .distantPast, r = $1.date ?? .distantPast
            return l == r ? $0.id < $1.id : l > r
        }
    }
    static func totals(_ entries: [Self]) -> [Category: Decimal] {
        var result: [Category: Decimal] = [:]
        for e in sorted(entries) { if let v = e.expense, v > 0 { result[e.category, default: 0] += Decimal(v) } }
        return result
    }
}

struct SpyderPayFinancialSnapshot {
    var entries: [SpyderPayFinancialEntry] = []
    var receipts: [String: SandboxPaymentReceipt] = [:]
    var unavailable: Set<SpyderPayFinancialEntry.Source> = []
    var truncated: Set<SpyderPayFinancialEntry.Source> = []
    var loadedAt: Date?
}
