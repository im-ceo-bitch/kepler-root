import Foundation
import SwiftUI
import LocalAuthentication

@MainActor
final class WalletUSDTTransferStore: ObservableObject {
    // Root's tab is unmounted when hidden. Keep one process-wide owner of the
    // durable EVM journal and busy/refreshing gates across tab/scene transitions.
    static let rootShared = WalletUSDTTransferStore()

    @Published private(set) var records: [WalletUSDTTransferRecord] = []
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    private let journal: WalletUSDTTransferJournal
    private var context: LAContext?
    private var generation = UUID()
    @Published private(set) var refreshing = false
    private var refreshCursor: [String: Int] = [:]
    private lazy var publication = WalletUSDTPublication(journal: journal)
    private var announcing = false

    init() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("unavailable")
        journal = WalletUSDTTransferJournal(file: folder.appendingPathComponent("SpyderTransfers/usdt-v1.json"))
    }
    func reload() async {
        do { records = try await journal.all() }
        catch { self.error = error.localizedDescription }
    }
    func cancelAuthorization() { generation = UUID(); context?.invalidate(); context = nil }

    func send(intent: WalletEVMUnsignedIntent, quote: WalletEVMQuote, walletID: String,
              recipient: SpyderChatRecipient?, server: String, authorize: @escaping () -> Bool) async -> WalletUSDTTransferRecord? {
        guard !busy else { return nil }
        guard !refreshing else {
            error = "Проверяется история транзакций. Новый перевод не был отправлен. Обновите расчёт позже."
            return nil
        }
        busy = true; error = nil
        let action = UUID(); generation = action
        defer { busy = false; context = nil }
        var possibleRecord: WalletUSDTTransferRecord?
        do {
            guard authorize(), !walletID.isEmpty,
                  (try? WalletEVMUnsignedIntent(quote: quote, expectedSender: intent.sender)) == intent,
                  let endpoint = WalletEthereumRPC.endpoints.first(where: { $0.host == quote.provider }) else {
                throw WalletUSDTTransferError.invalid
            }
            if let recipient {
                guard intent.asset == .usdt, recipient.payment.asset == .usdtEthereum,
                      recipient.payment.address?.caseInsensitiveCompare(intent.recipient) == .orderedSame,
                      WalletEthereumSignature.verifyOwnership(recipient.payment, requester: recipient.ownerID,
                        receiver: recipient.peerID, server: server) else { throw WalletUSDTTransferError.unprovenAddress }
            } else {
                guard server.isEmpty else { throw WalletUSDTTransferError.invalid }
            }
            try intent.ensureFresh()
            try await journal.reopenAfterUnlock()
            try await journal.recoverInterruptedPreparation()
            let existing = try await journal.all()
            guard !existing.contains(where: { !$0.final && $0.intent.sender.caseInsensitiveCompare(intent.sender) == .orderedSame }) else {
                throw WalletUSDTTransferError.duplicate
            }
            if let recipient {
                guard !existing.contains(where: { !$0.isStandalone && $0.ownerID == recipient.ownerID && $0.peerID == recipient.peerID &&
                    $0.server == server && $0.requestID == recipient.payment.requestID && !$0.permitsRetry }) else {
                    throw WalletUSDTTransferError.requestAlreadyPaid
                }
            }
            // Revalidate balances and the nonce immediately before requesting user presence.
            let latest = try await WalletEVMPreflightClient(endpoints: [endpoint]).quote(sender: intent.sender,
                recipient: intent.recipient, amount: intent.amount, asset: intent.asset)
            guard latest.nonce == intent.nonce, latest.gasLimit <= intent.gasLimit,
                  latest.maxFeePerGas <= intent.maxFeePerGas, latest.priorityFeePerGas <= intent.priorityFeePerGas,
                  generation == action, authorize() else { throw WalletUSDTTransferError.stale }
            let binding = recipient.map { WalletUSDTChatBinding(requestID: $0.payment.requestID, ownerID: $0.ownerID,
                peerID: $0.peerID, server: server, addressIssuedAt: $0.payment.issuedAt) }
            let auth = LAContext(); context = auth
            // No biometric reuse window; this vault read requests user presence for this exact review.
            auth.touchIDAuthenticationAllowableReuseDuration = 0
            let signature = try await Task.detached(priority: .userInitiated) {
                try WalletEVMOfflineSigner.sign(intent: intent, walletID: walletID, context: auth, binding: binding)
            }.value
            // Face ID can briefly keep the scene inactive after returning the result.
            for _ in 0..<20 {
                if authorize() { break }
                guard generation == action else { throw WalletUSDTTransferError.cancelled }
                try await Task.sleep(for: .milliseconds(50))
            }
            guard generation == action, authorize(), recipient?.payment.isValid() ?? true else { throw WalletUSDTTransferError.cancelled }
            try intent.ensureFresh()
            let rpc = WalletEthereumRPC()
            guard try await rpc.chainAndNonce(endpoint: endpoint, sender: intent.sender) == intent.nonce,
                  generation == action, authorize() else { throw WalletUSDTTransferError.stale }
            let verified = try WalletEthereumSignature.verifiedTransfer(raw: signature.encoded, intent: intent,
                binding: binding, authorizationSignature: signature.authorizationSignature)
            try intent.ensureFresh()
            let record = WalletUSDTTransferRecord(id: UUID(), walletID: walletID, ownerID: recipient?.ownerID ?? "",
                peerID: recipient?.peerID ?? "", requestID: recipient?.payment.requestID ?? UUID(), server: server,
                intent: intent, txHash: verified.hash, submittedAt: Int(Date().timeIntervalSince1970),
                binding: binding, authorizationSignature: signature.authorizationSignature, stage: .reserved,
                standalone: recipient == nil ? true : nil)
            if !record.isStandalone {
                guard SpyderTransferEnvelope(requestID: record.requestID, txHash: record.txHash,
                    intent: intent, submittedAt: record.submittedAt, binding: record.binding, authorizationSignature: record.authorizationSignature).payload != nil else { throw WalletUSDTTransferError.invalid }
            }
            // Retain the local hash if a disk failure occurs after a possible RPC attempt.
            var uncertain = record; uncertain.stage = .resultUnknown
            possibleRecord = uncertain
            let stage = try await publication.publish(record: record, payload: verified, endpoint: endpoint,
                authorize: { self.generation == action && authorize() })
            var published = record
            published.stage = stage
            records.append(published)
            await reload()
            return records.first(where: { $0.id == record.id }) ?? published
        } catch {
            self.error = error.localizedDescription
            // Prefer the durable journal. If reading fails after the publication boundary,
            // conservatively retain the known hash without claiming successful broadcast.
            do {
                records = try await journal.all()
                return possibleRecord.flatMap { candidate in records.first(where: { $0.id == candidate.id && $0.stage != .prepared }) }
            } catch {
                if let possibleRecord, !records.contains(where: { $0.id == possibleRecord.id }) { records.append(possibleRecord) }
                return possibleRecord
            }
        }
    }
    func refresh(walletID: String, verifiedSender: String? = nil) async {
        guard !refreshing, !busy else { return }
        refreshing = true; defer { refreshing = false }
        do { try await journal.reopenAfterUnlock(); try await journal.recoverInterruptedPreparation() }
        catch { self.error = error.localizedDescription; return }
        await reload()
        let pending = records.filter { record in
            let belongs = verifiedSender.map { record.intent.sender.caseInsensitiveCompare($0) == .orderedSame } ?? (record.walletID == walletID)
            return belongs && !record.final && record.stage != .prepared
        }
            .sorted { ($0.submittedAt, $0.id.uuidString) < ($1.submittedAt, $1.id.uuidString) }
        guard !pending.isEmpty else { refreshCursor.removeValue(forKey: walletID); return }
        let start = (refreshCursor[walletID] ?? 0) % pending.count
        // Rotate even when old attempts remain unknown; a permanently missing tx must not starve others.
        let batch = min(5, pending.count)
        for offset in 0..<batch {
            guard !Task.isCancelled else { break }
            let record = pending[(start + offset) % pending.count]
            refreshCursor[walletID] = (start + offset + 1) % pending.count
            do {
                let result = try await WalletEVMOutgoingTracker().reconcile(txHash: record.txHash, intent: record.intent, notBefore: max(record.submittedAt, record.binding?.addressIssuedAt ?? 0))
                switch result {
                case .confirmed: try await journal.update(record.id, stage: .confirmed, finalized: true)
                case .reverted: try await journal.update(record.id, stage: .reverted, finalized: true)
                case .pending, .observed:
                    if record.stage != .acknowledged && record.stage != .reverted && record.stage != .confirmed { try await journal.update(record.id, stage: .acknowledged) }
                case .notSeen: break // Never permission to repeat a financial transfer.
                }
            } catch is CancellationError { break }
            catch { /* Preserve the uncertain attempt, including when a provider is unavailable. */ }
        }
        await reload()
    }
    /// Only call with an address re-derived from the authenticated vault. Does not publish.
    func recoveryRecords(verifiedSender: String) async throws -> [WalletUSDTTransferRecord] {
        guard !busy, !refreshing else { throw WalletUSDTTransferError.unavailable }
        try await journal.reopenAfterUnlock()
        return try await journal.all().filter {
            $0.intent.sender.caseInsensitiveCompare(verifiedSender) == .orderedSame && $0.stage != .prepared
        }
    }
    func announce(chat: SpyderChatStore) async {
        guard !announcing, !Task.isCancelled else { return }
        announcing = true; defer { announcing = false }
        await reload()
        for record in records where record.canAnnounce && !record.announced && record.ownerID == chat.activePersonaID && record.server == chat.serverAddress {
            guard !Task.isCancelled, record.ownerID == chat.activePersonaID, record.server == chat.serverAddress else { break }
            guard let payload = SpyderTransferEnvelope(requestID: record.requestID, txHash: record.txHash,
                intent: record.intent, submittedAt: record.submittedAt, binding: record.binding, authorizationSignature: record.authorizationSignature).payload else { continue }
            // Stable persisted client ID prevents a duplicate chat card after timeout/restart.
            if await chat.sendMessage(to: record.peerID, text: payload, clientID: record.id.uuidString.lowercased()) {
                do { try await journal.update(record.id, announced: true) } catch { self.error = error.localizedDescription }
            }
        }
        await reload()
    }
}
