import Foundation
import Combine
import CryptoKit
import LocalAuthentication
import SpyderCore

@MainActor
final class SpyderIDStore: ObservableObject {
    @Published private(set) var records: [SpyderIDRecord] = []
    @Published private(set) var unlocked = false
    @Published private(set) var busy = false
    @Published var error: String?
    private var key: SymmetricKey?
    @Published private(set) var binding: SpyderPersonalBinding?
    private var context: LAContext?
    private var generation = UUID()
    var passSession: UUID { generation }
    @Published private(set) var passLogos: [String: Data] = [:]
    private var passLogosLoaded = false
    private var passLogoJobs: [String: Task<Void, Never>] = [:]
    private var passLogoPending: [PassBrand] = []
    private var passLogoFailures: Set<String> = []
    private var passAutoJob: Task<Void, Never>?
    @Published private(set) var passAutoStatus: String?
    @Published private(set) var passVerifiedModel: String?
    @Published private(set) var passConnectionChecking = false
    private var passConnectionGeneration = UUID()
    func setPassConnection(_ model: String?) {
        passConnectionGeneration = UUID(); passConnectionChecking = false
        passVerifiedModel = model.flatMap { PassChatGPTStatus.validModel($0) ? $0 : nil }
    }
    func refreshPassConnection() async {
        guard !passConnectionChecking else { return }
        guard let client = PassChatGPTRoute.current() else { setPassConnection(nil); return }
        let id = UUID(); passConnectionGeneration = id; passConnectionChecking = true
        defer { if passConnectionGeneration == id { passConnectionChecking = false } }
        do {
            var status = try await client.request(.status)
            let saved = UserDefaults.standard.string(forKey: "spyder.pass.chatgpt.selected.v1")
            let deadline = ContinuousClock().now.advanced(by: .seconds(120))
            guard !Task.isCancelled, passConnectionGeneration == id else { return }
            if status.state == "unknown" {
                let op = UUID(); status = try await client.request(.inspect, operation: op)
                status = try await client.awaitCompletion(status, operation: op, deadline: deadline)
            }
            guard !Task.isCancelled, passConnectionGeneration == id else { return }
            if status.state == "unverified", let saved = [saved, status.model, status.models.first].compactMap({ $0 }).first(where: { status.models.contains($0) }) {
                let op = UUID(); status = try await client.request(.test, model: saved, operation: op)
                status = try await client.awaitCompletion(status, operation: op, deadline: deadline)
            }
            guard !Task.isCancelled, passConnectionGeneration == id else { return }
            let model = status.confirmedModel
            if let model { UserDefaults.standard.set(model, forKey: "spyder.pass.chatgpt.selected.v1") }
            passVerifiedModel = model
        } catch {
            guard !Task.isCancelled, passConnectionGeneration == id else { return }
            passVerifiedModel = nil
        }
    }
    var hasVault: Bool { SpyderIDRepository.hasVault() }
    func unlock(accounts: [String], accept: @MainActor (SpyderPersonalBinding?) -> Bool) async {
        guard !busy else { return }
        error = nil; busy = true
        let token = generation
        let auth = LAContext()
        SpyderPassUnlockTrace.mark("unlock-requested")
        context = auth // lock() can invalidate even while the system prompt is open.
        defer {
            auth.invalidate()
            if token == generation { context = nil; busy = false }
        }
        do {
            let result: (SymmetricKey, SpyderPersonalBinding?, [SpyderIDRecord]) = try await withTaskCancellationHandler(operation: {
                try await SpyderPersonalSetup.shared.openForPass(accounts: accounts, context: auth)
            }, onCancel: { auth.invalidate() })
            guard token == generation, !Task.isCancelled else { return }
            guard accept(result.1) else { throw SpyderIDFailure.identityMismatch }
            // Finish the authentication context before exposing any sensitive SwiftUI content.
            auth.invalidate(); context = nil
            key = result.0; binding = result.1; records = result.2
            unlocked = true
            SpyderPassUnlockTrace.mark("session-published")
            schedulePassSync()
            refreshSystemIndex()
        } catch {
            guard token == generation, !Task.isCancelled else { return }
            SpyderPassUnlockTrace.mark("unlock-error")
            if let failure = error as? SpyderIDFailure { self.error = failure.localizedDescription }
            else if let failure = error as? PersonalIdentityError { self.error = failure.localizedDescription }
            else if error is LAError { self.error = sidText("Авторизация не завершена. Повторите попытку.", "Authentication was not completed. Try again.") }
            else { self.error = sidText("Не удалось открыть сейф. Данные не изменены.", "Could not open vault. Data was not changed.") }
        }
    }
    private func refreshSystemIndex() {
        guard unlocked, PassSystemExtensions.autoFillInstalled else { return }
        SpyderIDRepository.index(records)
    }
    func lock() {
        cancelPassLogoDownloads(); passLogos = [:]; passLogosLoaded = false; passLogoFailures = []
        passAutoJob?.cancel(); passAutoJob = nil; passAutoStatus = nil
        generation = UUID(); context?.invalidate(); context = nil
        unlocked = false; key = nil; binding = nil; records = []; busy = false; error = nil
        PassTemporaryMedia.cleanStale()
    }
    // Require fresh user presence for password disclosure; do not reuse the vault-open context.
    func authorizeSensitiveAccess() async throws {
        guard unlocked else { throw SpyderIDFailure.locked }
        let token = generation
        let auth = try await SpyderIDRepository.authenticate()
        defer { auth.invalidate() }
        guard unlocked, token == generation, !Task.isCancelled else { throw SpyderIDFailure.locked }
    }
    func reload() {
        guard let key, unlocked else { return }
        do { records = try SpyderIDRepository.load(key: key) }
        catch { self.error = error.localizedDescription }
    }
    func save(_ value: SpyderIDRecord, replacingExisting: Bool = false) throws {
        guard let key, unlocked else { throw SpyderIDFailure.locked }
        var value = value
        value.title = value.title.trimmingCharacters(in: .whitespacesAndNewlines)
        try SpyderIDRepository.validate(value)
        let previousDate = value.modified
        value.modified = Date()
        records = try SpyderIDRepository.mutate(key: key) { current in
            if let index = current.firstIndex(where: { $0.id == value.id }) {
                guard SpyderVaultEditPolicy.permits(replacing: replacingExisting, exists: true, unchanged: current[index].modified == previousDate && current[index].passkey == value.passkey, knownLocally: true) else { throw SpyderIDFailure.conflict }
                current[index] = value
            } else {
                // An item deleted in another process must not silently reappear.
                guard SpyderVaultEditPolicy.permits(replacing: replacingExisting, exists: false, unchanged: false, knownLocally: self.records.contains(where: { $0.id == value.id })) else { throw SpyderIDFailure.conflict }
                current.append(value)
            }
        }
        schedulePassSync()
        refreshSystemIndex()
    }
    /// One encrypted transaction: no partial batch saves and no credential replacement.
    func savePassMediaBatch(_ items: [SpyderIDRecord]) throws -> [UUID] {
        guard let key, unlocked else { throw SpyderIDFailure.locked }
        guard !items.isEmpty, items.count <= PassMediaBatch.maxCount * (PassMediaBatch.maxExtractedPerFile + 1) else { throw SpyderIDFailure.tooLarge }
        for item in items { try SpyderIDRepository.validate(item) }
        var ids: [UUID] = []
        records = try SpyderIDRepository.mutate(key: key) { current in
            ids = try PassMediaBatch.merge(items, into: &current)
        }
        schedulePassSync(); refreshSystemIndex()
        return ids
    }
    func delete(_ id: UUID) throws {
        guard let key, unlocked else { throw SpyderIDFailure.locked }
        let expected = records.first { $0.id == id }?.modified
        records = try SpyderIDRepository.mutate(key: key) { current in
            if let item = current.first(where: { $0.id == id }), item.modified != expected { throw SpyderIDFailure.conflict }
            current.removeAll { $0.id == id }
        }
        schedulePassSync()
        refreshSystemIndex()
    }
    // Chat history is separate from vault records and never included in sync/export.
    private func passChatHistoryURL() throws -> URL {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { throw SpyderIDFailure.storage }
        var folder = base.appendingPathComponent("SpiderPassChat", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: folder.path)
        var flags = URLResourceValues(); flags.isExcludedFromBackup = true; try folder.setResourceValues(flags)
        return folder.appendingPathComponent("history.v1.bin")
    }
    private var passChatAAD: Data { Data("com.spyder.pass.chat.history.v1".utf8) }
    func passChatHistory() throws -> PassChatArchive {
        guard let key, unlocked else { throw SpyderIDFailure.locked }
        let url = try passChatHistoryURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return PassChatArchive() }
        guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 12 * 1024 * 1024 else { throw SpyderIDFailure.tooLarge }
        let data = try AES.GCM.open(AES.GCM.SealedBox(combined: Data(contentsOf: url)), using: key, authenticating: passChatAAD)
        let result = try JSONDecoder().decode(PassChatArchive.self, from: data)
        guard result.version == 1 else { throw SpyderIDFailure.incompatible }; return result
    }
    func savePassChatThread(_ thread: PassChatThread) throws {
        guard let key, unlocked else { throw SpyderIDFailure.locked }
        var archive = try passChatHistory(); guard try archive.put(thread) else { return }
        let data = try JSONEncoder().encode(archive)
        guard data.count <= 10 * 1024 * 1024, let sealed = try AES.GCM.seal(data, using: key, authenticating: passChatAAD).combined else { throw SpyderIDFailure.tooLarge }
        try sealed.write(to: passChatHistoryURL(), options: [.atomic, .completeFileProtection])
    }
    private var passLogoAAD: Data { Data("com.spyder.pass.logos.v1".utf8) }
    private func passLogoURL() throws -> URL {
        try passChatHistoryURL().deletingLastPathComponent().appendingPathComponent("logos.v1.bin")
    }
    func preparePassLogos() {
        guard unlocked, let key, !passLogosLoaded else { return }
        do {
            let url = try passLogoURL()
            if FileManager.default.fileExists(atPath: url.path) {
                guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= PassBrand.maxCache else { return }
                let data = try AES.GCM.open(AES.GCM.SealedBox(combined: Data(contentsOf: url)), using: key, authenticating: passLogoAAD)
                let decoded = try JSONDecoder().decode([String: Data].self, from: data)
                guard PassBrand.validCache(decoded) else { return }
                passLogos = decoded
            }
            passLogosLoaded = true
        } catch { /* A damaged or other-owner cache is never overwritten. Vault remains usable. */ }
    }
    func cancelPassLogoDownloads() {
        for job in passLogoJobs.values { job.cancel() }
        passLogoJobs.removeAll(); passLogoPending.removeAll()
    }
    func requestPassLogo(_ brand: PassBrand) {
        guard unlocked, PassBrand.registered(brand.id) == brand else { return }
        preparePassLogos()
        guard passLogosLoaded, passLogos[brand.id] == nil, passLogoJobs[brand.id] == nil, !passLogoFailures.contains(brand.id) else { return }
        if passLogoJobs.count >= 3 {
            if !passLogoPending.contains(brand) { passLogoPending.append(brand) }
            return
        }
        let token = generation
        passLogoJobs[brand.id] = Task { @MainActor [weak self] in
            defer {
                if let self, !Task.isCancelled, self.generation == token {
                    self.passLogoJobs[brand.id] = nil
                    if !self.passLogoPending.isEmpty { let next = self.passLogoPending.removeFirst(); self.requestPassLogo(next) }
                }
            }
            do {
                let icon = try await PassLogoFetch.download(brand.id)
                guard let self, !Task.isCancelled, self.unlocked, self.generation == token, let key = self.key else { return }
                var updated = self.passLogos; updated[brand.id] = icon
                guard PassBrand.validCache(updated) else { return }
                let data = try JSONEncoder().encode(updated)
                guard data.count < PassBrand.maxCache, let sealed = try AES.GCM.seal(data, using: key, authenticating: self.passLogoAAD).combined, sealed.count <= PassBrand.maxCache else { return }
                try sealed.write(to: self.passLogoURL(), options: [.atomic, .completeFileProtection])
                self.passLogos = updated
            } catch {
                guard let self, !Task.isCancelled, self.generation == token else { return }
                self.passLogoFailures.insert(brand.id)
            }
        }
    }
    func backup() throws -> (data: Data, recovery: String, passkeyIDs: [UUID]) {
        guard let key, unlocked else { throw SpyderIDFailure.locked }
        let latest = try SpyderIDRepository.load(key: key)
        let recovery = SymmetricKey(size: .bits256)
        let bytes = recovery.withUnsafeBytes { Data($0) }
        return (try SpyderIDCodec.seal(latest, key: recovery), bytes.base64EncodedString(), latest.filter { $0.passkey != nil }.map(\.id))
    }
    func seedBackup() throws -> (data: Data, passkeyIDs: [UUID]) {
        guard let key, let binding, unlocked else { throw SpyderIDFailure.locked }
        let latest = try SpyderIDRepository.load(key: key)
        let bytes = try SpyderSeedRecovery.withWallet(binding.accountID) { phrase in
            guard try PersonalIdentity.identityID(phrase) == binding.identityID else { throw SpyderIDFailure.identityMismatch }
            return try SpyderSeedRecovery.seal(latest, phrase: phrase)
        }
        return (bytes, latest.filter { $0.passkey != nil }.map(\.id))
    }
    func seedRestore(_ data: Data) throws -> Int {
        guard let binding, unlocked else { throw SpyderIDFailure.locked }
        return try SpyderSeedRecovery.withWallet(binding.accountID) { phrase in
            guard try PersonalIdentity.identityID(phrase) == binding.identityID else { throw SpyderIDFailure.identityMismatch }
            return try restore(data, recoveryKey: SpyderSeedRecovery.vaultKey(phrase))
        }
    }
    func markPasskeysBackedUp(_ ids: [UUID]) throws {
        guard let key, unlocked else { throw SpyderIDFailure.locked }
        records = try SpyderIDRepository.mutate(key: key) { current in
            for i in current.indices where ids.contains(current[i].id) && current[i].passkey != nil {
                current[i].passkey?.backedUp = true
                current[i].modified = Date()
            }
        }
    }
    func restore(_ data: Data, recovery: String) throws -> Int {
        guard let bytes = Data(base64Encoded: recovery.trimmingCharacters(in: .whitespacesAndNewlines)), bytes.count == 32 else { throw SpyderIDFailure.invalidRecord }
        return try restore(data, recoveryKey: SymmetricKey(data: bytes))
    }
    private func restore(_ data: Data, recoveryKey: SymmetricKey) throws -> Int {
        guard let key, unlocked else { throw SpyderIDFailure.locked }
        guard data.count <= 31 * 1024 * 1024 else { throw SpyderIDFailure.tooLarge }
        let imported = try SpyderIDCodec.open(data, key: recoveryKey)
        return try mergePortable(imported)
    }
    func latestPassRecords() throws -> [SpyderIDRecord] {
        guard let key, unlocked else { throw SpyderIDFailure.locked }
        return try SpyderIDRepository.load(key: key)
    }
    func mergePortable(_ imported: [SpyderIDRecord]) throws -> Int {
        guard let key, unlocked else { throw SpyderIDFailure.locked }
        for item in imported { try SpyderIDRepository.validate(item) }
        records = try SpyderIDRepository.mutate(key: key) { current in
            // Exact duplicates skipped; conflicts imported as independent records, never overwrite.
            for var item in imported {
                if var passkey = item.passkey {
                    if let index = current.firstIndex(where: { $0.passkey?.relyingParty == passkey.relyingParty && $0.passkey?.credentialID == passkey.credentialID }) {
                        guard current[index].passkey?.privateKey == passkey.privateKey,
                              current[index].passkey?.userHandle == passkey.userHandle else { throw SpyderIDFailure.conflict }
                        current[index].passkey?.backedUp = true
                        current[index].modified = Date()
                        continue
                    }
                    passkey.backedUp = true; item.passkey = passkey
                }
                if current.contains(where: { $0 == item }) { continue }
                if current.contains(where: { $0.id == item.id }) { item.id = UUID() }
                current.append(item)
            }
        }

        schedulePassSync()
        refreshSystemIndex()
        return imported.count
    }
    func replacePassSnapshot(_ imported: [SpyderIDRecord], expected: [SpyderIDRecord], session: UUID) throws {
        guard let key, unlocked, session == generation, !Task.isCancelled else { throw SpyderIDFailure.locked }
        records = try SpyderIDRepository.mutate(key: key) { current in
            guard current == expected else { throw SpyderIDFailure.conflict }
            current = imported
        }
        refreshSystemIndex()
    }
    func readPassCloudState() throws -> PassCloudState? {
        guard let key, unlocked else { throw SpyderIDFailure.locked }
        let url = try SpyderIDRepository.directory().appendingPathComponent("pass-cloud-v1.bin")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try PassPortable.open(PassCloudState.self, PassPortable.readFile(url), key: key, domain: "cloud-settings")
    }
    func savePassCloudState(_ state: PassCloudState, session: UUID) throws {
        guard let key, unlocked, session == generation, !Task.isCancelled else { throw SpyderIDFailure.locked }
        let url = try SpyderIDRepository.directory().appendingPathComponent("pass-cloud-v1.bin")
        try PassPortable.seal(state, key: key, domain: "cloud-settings").write(to: url, options: [.atomic, .completeFileProtection])
    }

    func setPassAutoSync(_ enabled: Bool) throws {
        guard PassCloudAvailability.enabled else { throw SpyderIDFailure.configuration }
        guard !PassCloud.inFlight else { throw SpyderIDFailure.setupBusy }
        guard var state = try readPassCloudState(), state.lastSync != nil else { throw SpyderIDFailure.configuration }
        state.autoSync = enabled
        try savePassCloudState(state, session: generation)
        if enabled { schedulePassSync() }
        else { passAutoJob?.cancel(); passAutoJob = nil; passAutoStatus = nil }
    }
    private func schedulePassSync() {
        guard PassCloudAvailability.enabled else { return }
        guard unlocked, let state = try? readPassCloudState(), state.autoSync == true else { return }
        passAutoJob?.cancel()
        passAutoStatus = sidText("Ожидает синхронизации", "Waiting to sync")
        let session = generation
        passAutoJob = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, self.unlocked, self.generation == session,
                      let current = try self.readPassCloudState(), current.autoSync == true else { return }
                self.passAutoStatus = sidText("Синхронизация…", "Syncing…")
                let outcome = try await PassCloud.sync(store: self, recovery: current.recovery, authenticate: false)
                guard !Task.isCancelled, self.generation == session else { return }
                self.passAutoStatus = outcome == .conflict ? sidText("Конфликт — открой iCloud Sync", "Conflict — open iCloud Sync") : sidText("Синхронизация подтверждена", "Sync confirmed")
            } catch {
                if !Task.isCancelled, let self, self.generation == session { self.passAutoStatus = sidText("Синхронизация не подтверждена", "Sync not confirmed") }
            }
        }
    }

}
