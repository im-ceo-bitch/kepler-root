import Foundation
#if SPYDER_PASS_ICLOUD
import CloudKit
import CryptoKit
#endif

/// Off by default: only enable with a matching signed CloudKit capability.
enum PassCloudAvailability {
    #if SPYDER_PASS_ICLOUD
    static let enabled = true
    #else
    static let enabled = false
    #endif
}

struct PassCloudState: Codable {
    let owner: String
    let account: String
    let recovery: String
    var baseline: String?
    var lastSync: Date?
    var autoSync: Bool? = nil
}
#if SPYDER_PASS_ICLOUD
private struct PassCloudPayload: Codable { let owner: String; let archive: PassArchive }
#endif

@MainActor enum PassCloud {
    static let containerID = "iCloud.com.spyder.wallet"
    private(set) static var inFlight = false
    static func sync(store: SpyderIDStore, recovery: String, authenticate: Bool = true) async throws -> PassSyncDecision {
        #if SPYDER_PASS_ICLOUD
        guard !inFlight else { throw SpyderIDFailure.setupBusy }; inFlight = true
        defer { inFlight = false }
        if authenticate { try await store.authorizeSensitiveAccess() }
        guard store.unlocked, !Task.isCancelled else { throw SpyderIDFailure.locked }
        guard let owner = store.binding?.identityID else { throw SpyderIDFailure.identityMismatch }
        let session = store.passSession
        let key = try PassPortable.key(recovery)
        let container = CKContainer(identifier: containerID)
        guard try await container.accountStatus() == .available else { throw SpyderIDFailure.configuration }
        let account = try await container.userRecordID().recordName
        guard store.unlocked, store.passSession == session, !Task.isCancelled else { throw SpyderIDFailure.locked }
        let existing = try store.readPassCloudState()
        if !authenticate { guard existing?.autoSync == true else { throw SpyderIDFailure.locked } }
        if let existing {
            guard existing.owner == owner, existing.account == account, existing.recovery == recovery else { throw SpyderIDFailure.identityMismatch }
        }
        var state = existing ?? PassCloudState(owner: owner, account: account, recovery: recovery, baseline: nil, lastSync: nil)
        let local = try store.latestPassRecords()
        let localDigest = try PassPortable.digest(local, key: key)
        let db = container.privateCloudDatabase
        // One opaque record per iCloud account; wrong recovery key never creates a second vault.
        let id = CKRecord.ID(recordName: "spyder-pass-snapshot-v1")
        let remote: CKRecord?
        do { remote = try await db.record(for: id) }
        catch let error as CKError where error.code == .unknownItem { remote = nil }
        guard store.unlocked, store.passSession == session, !Task.isCancelled else { throw SpyderIDFailure.locked }
        var remoteRecords: [SpyderIDRecord]?
        if let remote {
            guard let url = (remote["payload"] as? CKAsset)?.fileURL else { throw SpyderIDFailure.storage }
            let payload = try PassPortable.open(PassCloudPayload.self, PassPortable.readFile(url), key: key, domain: "cloud")
            guard payload.owner == owner, payload.archive.scope == .full else { throw SpyderIDFailure.identityMismatch }
            remoteRecords = try payload.archive.materialize()
        }
        let remoteDigest = try remoteRecords.map { try PassPortable.digest($0, key: key) }
        let decision = PassSyncPolicy.decide(local: localDigest, remote: remoteDigest, baseline: state.baseline, localEmpty: local.isEmpty)
        guard decision != .conflict else { return .conflict }
        guard try await container.userRecordID().recordName == account else { throw SpyderIDFailure.identityMismatch }
        guard store.unlocked, store.passSession == session, !Task.isCancelled else { throw SpyderIDFailure.locked }
        guard try store.latestPassRecords() == local else { throw SpyderIDFailure.conflict }
        // Persist key before first write. The encrypted settings file is excluded from device backup.
        try store.savePassCloudState(state, session: session)
        if decision == .upload {
            let payload = PassCloudPayload(owner: owner, archive: PassArchive(local, scope: .full))
            let bytes = try PassPortable.seal(payload, key: key, domain: "cloud")
            let url = try SpyderIDRepository.directory().appendingPathComponent("cloud-upload-\(UUID().uuidString).bin")
            defer { try? FileManager.default.removeItem(at: url) }
            try bytes.write(to: url, options: [.atomic, .completeFileProtection])
            let record = remote ?? CKRecord(recordType: "SpyderPassSnapshot", recordID: id)
            record["payload"] = CKAsset(fileURL: url)
            let result = try await db.modifyRecords(saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: true)
            guard let saved = result.saveResults[id] else { throw SpyderIDFailure.storage }
            _ = try saved.get()
        } else if decision == .download {
            guard let remoteRecords else { throw SpyderIDFailure.storage }
            try store.replacePassSnapshot(remoteRecords, expected: local, session: session)
        }
        // If locked/cancelled or local changed mid-upload, do not display false success.
        state.baseline = decision == .download ? remoteDigest : localDigest
        state.lastSync = Date()
        try store.savePassCloudState(state, session: session)
        guard try PassPortable.digest(store.latestPassRecords(), key: key) == state.baseline else { throw SpyderIDFailure.conflict }
        return decision
        #else
        // No authentication, settings writes, network requests or false success.
        throw SpyderIDFailure.configuration
        #endif
    }
}
