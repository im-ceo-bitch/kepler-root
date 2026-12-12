import Foundation
import CryptoKit
import LocalAuthentication
import SpyderCore

struct SpyderPersonalPrepared {
    let binding: SpyderPersonalBinding
    let certificate: PersonalDeviceCertificate
    let key: SymmetricKey
    let records: [SpyderIDRecord]
}

/// One setup path for onboarding, existing installs and Vault. Serializes provisioning;
/// a conflicting concurrent request retries instead of replacing any identity or data.
actor SpyderPersonalSetup {
    static let shared = SpyderPersonalSetup()
    private var preparing = false

    func prepare(accounts: [String], context: LAContext) async throws -> SpyderPersonalPrepared {
        guard !preparing else { throw SpyderIDFailure.setupBusy }
        preparing = true
        defer { preparing = false }
        _ = try await SpyderIDRepository.authenticate(context: context)
        SpyderPassUnlockTrace.mark("authenticated")
        try Task.checkCancellation()
        let saved = try SpyderPersonalBinding.read()
        if saved != nil, !SpyderIDRepository.hasVault() { throw SpyderIDFailure.missingKey }
        let key = try SpyderIDRepository.key(context: context, allowCreate: true)
        SpyderPassUnlockTrace.mark("device-key-read")
        let owner = try SpyderIDRepository.owner(key: key)
        if owner != nil, !SpyderIDRepository.hasVault() { throw SpyderIDFailure.missingKey }
        let existing = try PersonalIdentityStore.unlock(role: .wallet, context: context)
        let expected = existing?.identityID ?? owner ?? saved?.identityID
        if let owner, let expected, owner != expected { throw SpyderIDFailure.identityMismatch }
        if let saved, let expected, saved.identityID != expected { throw SpyderIDFailure.identityMismatch }
        let candidates = try SpyderPersonalBinding.candidates(accounts: accounts, saved: saved, hasExistingOwner: expected != nil)
        let binding: SpyderPersonalBinding
        let certificate: PersonalDeviceCertificate
        if let saved, let existing, saved.identityID == existing.identityID {
            // Existing signed credential + authenticated owner protect this stable binding.
            // Seed access is required only when enrolling, repairing or exporting.
            binding = saved; certificate = existing
        } else {
            var match: (String, String, String)?
            for account in candidates {
                try Task.checkCancellation()
                let phrase = try SpyderSeedRecovery.withWallet(account) { $0 }
                guard phrase.split(separator: " ").count == 24 else {
                    continue
                }
                let id = try PersonalIdentity.identityID(phrase)
                if expected == nil || id == expected { match = (account, id, phrase); break }
            }
            guard let (account, id, phrase) = match else {
                throw expected == nil ? SpyderIDFailure.legacyIdentity : SpyderIDFailure.identityMismatch
            }
            binding = SpyderPersonalBinding(accountID: account, identityID: id)
            try Task.checkCancellation()
            if let existing { certificate = existing }
            else { certificate = try await PersonalIdentityStore.enroll(phrase: phrase, role: .wallet) }
            guard certificate.identityID == id else { throw SpyderIDFailure.identityMismatch }
        }
        try Task.checkCancellation()
        try SpyderIDRepository.initialize(context: context, key: key)
        try SpyderIDRepository.bindOwner(binding.identityID, key: key)
        SpyderPassUnlockTrace.mark("owner-verified")
        let records = try SpyderIDRepository.load(key: key)
        SpyderPassUnlockTrace.mark("records-decoded")
        try binding.persist()
        return SpyderPersonalPrepared(binding: binding, certificate: certificate, key: key, records: records)
    }
    /// Fast path for an already provisioned vault: no wallet seed read, enrollment,
    /// or writes. An authenticated owner, binding and certificate must all agree.
    func openForPass(accounts: [String], context: LAContext) async throws -> (SymmetricKey, SpyderPersonalBinding?, [SpyderIDRecord]) {
        if let saved = try SpyderPersonalBinding.read(),
           let result = try await openBoundPass(saved, accounts: accounts, context: context) {
            return (result.0, saved, result.1)
        }
        do {
            let prepared = try await prepare(accounts: accounts, context: context)
            return (prepared.key, prepared.binding, prepared.records)
        } catch SpyderIDFailure.legacyIdentity {
            let legacy = try openExistingLegacy(context: context)
            return (legacy.0, nil, legacy.1)
        }
    }
    private func openBoundPass(_ binding: SpyderPersonalBinding, accounts: [String], context: LAContext) async throws -> (SymmetricKey, [SpyderIDRecord])? {
        guard !preparing else { throw SpyderIDFailure.setupBusy }
        preparing = true
        defer { preparing = false }
        _ = try await SpyderIDRepository.authenticate(context: context)
        SpyderPassUnlockTrace.mark("authenticated")
        try Task.checkCancellation()
        guard try SpyderPersonalBinding.read() == binding, accounts.contains(binding.accountID) else { throw SpyderIDFailure.identityMismatch }
        guard SpyderIDRepository.hasVault() else { throw SpyderIDFailure.missingKey }
        let key = try SpyderIDRepository.key(context: context, allowCreate: false)
        SpyderPassUnlockTrace.mark("device-key-read")
        // Incomplete prior provisioning can use the original audited repair path.
        // A mismatched identity never falls back or creates a replacement vault.
        if let certificate = try PersonalIdentityStore.unlock(role: .wallet, context: context) {
            guard certificate.identityID == binding.identityID else { throw SpyderIDFailure.identityMismatch }
        } else { return nil }
        if let owner = try SpyderIDRepository.owner(key: key) {
            guard owner == binding.identityID else { throw SpyderIDFailure.identityMismatch }
        } else { return nil }
        SpyderPassUnlockTrace.mark("owner-verified")
        let records = try SpyderIDRepository.load(key: key)
        SpyderPassUnlockTrace.mark("records-decoded")
        try Task.checkCancellation()
        return (key, records)
    }

    /// Compatibility only: a 12-word legacy wallet may read its pre-existing local
    /// vault without creating a new identity or pretending it is a unified vault.
    func openExistingLegacy(context: LAContext) throws -> (SymmetricKey, [SpyderIDRecord]) {
        guard !preparing, try SpyderPersonalBinding.read() == nil,
              SpyderIDRepository.hasVault() || SpyderIDRepository.hasLegacyVault() else { throw SpyderIDFailure.legacyIdentity }
        try Task.checkCancellation()
        let key = try SpyderIDRepository.key(context: context, allowCreate: SpyderIDRepository.hasLegacyVault())
        guard try SpyderIDRepository.owner(key: key) == nil,
              try PersonalIdentityStore.unlock(role: .wallet, context: context) == nil else { throw SpyderIDFailure.identityMismatch }
        try SpyderIDRepository.initialize(context: context, key: key)
        return (key, try SpyderIDRepository.load(key: key))
    }

}
