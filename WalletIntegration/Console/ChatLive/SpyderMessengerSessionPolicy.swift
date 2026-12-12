import Foundation

/// Re-run startup after an explicitly requested retry, including after a name
/// claim finalizes without changing the local identity ticket.
struct SpyderMessengerStartupRequest: Hashable {
    let ticket: SpyderIdentitySessionTicket?
    let retry: UUID
}

/// A retry of the same uncommitted draft must reuse its durable journal ID.
/// Only kept in the live composer, never persisted as plaintext.
struct SpyderMessengerDraftRetry {
    private var text: String?
    private var id: String?
    mutating func changed(to value: String) {
        if text != value { text = nil; id = nil }
    }
    mutating func identifier(for value: String) -> String {
        if text == value, let id { return id }
        let next = UUID().uuidString.lowercased()
        text = value; id = next
        return next
    }
}

/// Routes require a verified provider in the current authenticated session.
/// No wallet balance, selected wallet or financial service flag is involved.
enum SpyderMessengerSessionPolicy {
    static func permits(candidate: Bool, ready: Bool, active: Bool, owner: String?, current: String?, peer: String?, knownPeers: Set<String>) -> Bool {
        guard candidate, ready, active, let owner, !owner.isEmpty, owner == current,
              let peer, !peer.isEmpty, peer != owner else { return false }
        return knownPeers.contains(peer)
    }
}
