import Foundation

/// Installation-local authorization. Keychain discovery is deliberately NOT a session.
enum WalletSessionPolicy {
    static let key = "spyder.wallet.session.installation.v1"
    static let pendingSetupKey = "spyder.wallet.session.pendingSetup.v1"

    enum Route: Equatable { case onboarding, unlock, home }

    /// A pending marker never authorizes a Keychain account. It only resumes
    /// an already authorized first-account setup, after local authentication.
    static func resumesSetup(session: Bool?, pendingID: String?, authorizedIDs: [String], selectedID: String?) -> Bool {
        guard session == true, let pendingID, !pendingID.isEmpty else { return false }
        return authorizedIDs == [pendingID] && selectedID == pendingID
    }

    static func route(hasWallet: Bool, unlocked: Bool, finishingSetup: Bool) -> Route {
        guard hasWallet else { return .onboarding }
        guard unlocked else { return .unlock }
        return finishingSetup ? .onboarding : .home
    }

    static func authorizedIDs(session: Bool?, savedIDs: [String], selectedID: String?, availableIDs: Set<String>) -> [String] {
        // Older releases persisted metadata and selection only in this app's sandbox.
        // Preserve an existing installation on upgrade; an empty sandbox must sign in.
        guard session == true || (session == nil && selectedID.map { savedIDs.contains($0) } == true) else { return [] }
        var seen = Set<String>()
        return savedIDs.filter { availableIDs.contains($0) && seen.insert($0).inserted }
    }
}

/// A deferred financial service is an installation-local choice, not a separate
/// secret or an authorization credential. An invalid marker disables finance.
enum SpyderAccountServicePolicy {
    static let deferredRootKey = "spyder.account.financial-deferred-root.v1"

    static func financeEnabled(marker: Any?) -> Bool { marker == nil }

    static func canDefer(authorizedIDs: [String], rootID: String?, finishing: Bool, unlocked: Bool) -> Bool {
        guard finishing, unlocked, let rootID, !rootID.isEmpty else { return false }
        return authorizedIDs == [rootID]
    }

    static func canActivate(marker: Any?, authorizedIDs: [String], rootID: String?, ready: Bool, unlocked: Bool) -> Bool {
        guard ready, unlocked, let rootID, !rootID.isEmpty,
              let saved = marker as? String, saved == rootID else { return false }
        return authorizedIDs == [rootID]
    }
}

/// A long-running identity operation belongs to one authenticated session,
/// never to the currently selected financial account.
struct SpyderIdentitySessionTicket: Equatable, Hashable {
    let epoch: UUID
    let rootAccountID: String
    let identityID: String

    func isCurrent(epoch: UUID, rootAccountID: String?, identityID: String?,
                   ready: Bool, unlocked: Bool, active: Bool) -> Bool {
        ready && unlocked && active && self.epoch == epoch &&
        self.rootAccountID == rootAccountID && self.identityID == identityID
    }
}
