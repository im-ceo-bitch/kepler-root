import Foundation
import SpyderPayKit

/// Durable checkout or consent. OTP itself is never persisted.
struct SpyderPayServiceOperation: Codable {
    let requestID: UUID
    let authRequestID: UUID
    let invoiceRequestID: UUID
    let card: String
    let amount: Int64
    let account: SandboxServiceAccount?
    var invoice: SandboxInvoice?
    let offer: SandboxRecurringOffer?
    let firstDue: Int64?
    let ends: Int64?
    let maxRuns: Int64?
    var checkout: SandboxCheckout?
    var mandate: SandboxMandate?
    var challenge: SandboxBankCardChallenge?
    var submitted = false
    init(card: String, amount: Int64, account: SandboxServiceAccount? = nil, invoice: SandboxInvoice? = nil, offer: SandboxRecurringOffer? = nil, firstDue: Int64? = nil, ends: Int64? = nil, maxRuns: Int64? = nil) {
        requestID = UUID(); authRequestID = UUID(); invoiceRequestID = UUID()
        self.card = card; self.amount = amount; self.account = account; self.invoice = invoice; self.offer = offer; self.firstDue = firstDue; self.ends = ends; self.maxRuns = maxRuns
    }
    var request: String { requestID.uuidString.lowercased() }
    var operationID: String? { checkout?.id ?? mandate?.id }
    var terminal: Bool { if let checkout { return checkout.state != "pending" }; if let mandate { return mandate.state != "pending" }; return false }
    var canExecute: Bool { operationID != nil && !terminal && !submitted && challenge?.state == "verified" }
    var paid: Bool { checkout?.state == "paid" }
    var state: String { checkout?.state ?? mandate?.state ?? "preparing" }
    func validate() throws {
        guard UUID(uuidString: card) != nil, (1...1_000_000).contains(amount) else { throw WalletError.invalidInput }
        if let offer {
            try offer.validate()
            guard account == nil, invoice == nil, checkout == nil, offer.amount == amount, let firstDue, let ends, let maxRuns, firstDue > 0, ends >= firstDue, (1...24).contains(maxRuns) else { throw WalletError.mismatch }
            if let mandate {
                try mandate.validate()
                guard mandate.request_id == request, mandate.card_id == card, mandate.offer_id == offer.id, mandate.merchant == offer.merchant, mandate.amount == amount, mandate.cadence == offer.cadence, mandate.first_due == firstDue, mandate.ends == ends, mandate.max_runs == maxRuns, mandate.service_account_id == offer.service_account_id, mandate.service_code == offer.service_code else { throw WalletError.mismatch }
            }
        } else {
            guard mandate == nil, firstDue == nil, ends == nil, maxRuns == nil, account != nil || invoice != nil else { throw WalletError.mismatch }
            if let account { try account.validate() }
            if let invoice {
                try invoice.validate(); guard invoice.amount == amount, invoice.state == "pending" else { throw WalletError.mismatch }
                if let account { guard invoice.service_account_id == account.id, invoice.service_code == account.service, invoice.merchant == account.merchant else { throw WalletError.mismatch } }
            }
            if let checkout {
                try checkout.validate()
                guard let invoice, checkout.request_id == request, checkout.invoice_id == invoice.id, checkout.card_id == card, checkout.amount == amount, checkout.merchant == invoice.merchant, checkout.service_account_id == invoice.service_account_id, checkout.service_code == invoice.service_code else { throw WalletError.mismatch }
            }
        }
        if let challenge {
            try challenge.validate()
            guard let operationID, challenge.purpose == "authenticate", challenge.request_id == authRequestID.uuidString.lowercased(), challenge.operation_ref == operationID, challenge.card_id == card, challenge.amount == amount else { throw WalletError.mismatch }
        }
        if submitted { guard operationID != nil, challenge?.state == "verified" else { throw WalletError.mismatch } }
    }
}

/// Strictly accepts private Sandbox invoice links; never opens external URLs.
enum SpyderPaySandboxLink {
    static func invoiceID(_ raw: String) -> String? {
        let prefix = "spiderpay://sandbox/invoice/"
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.hasPrefix(prefix), let id = UUID(uuidString: String(value.dropFirst(prefix.count))), value == prefix + id.uuidString.lowercased() else { return nil }
        return id.uuidString.lowercased()
    }
}
