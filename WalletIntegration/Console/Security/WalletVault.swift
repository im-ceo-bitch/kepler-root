import Foundation
import Combine
import LocalAuthentication
import Security
import BIP39MnemonicKit

/// Wallet seeds never enter UserDefaults, application files, network requests or logs.
/// Existing v1 wallet is retained under its original Keychain account for migration.
enum WalletVault {
    private static let service = "com.spyder.wallet.spyder.wallet.v1"
    static let legacyID = "primary"
    private static let rootTestingService = "com.spyder.root.wallet.devnet.seed.v1"
    private static func seedService(_ profile: WalletProfile) -> String {
        profile == .rootTesting ? rootTestingService : service
    }
    private static func validID(_ id: String, profile: WalletProfile) -> Bool {
        profile == .rootTesting ? id == legacyID : validAccountID(id)
    }
    private static let indexService = "com.spyder.wallet.account-index.v1"
    // Serialize read/modify/write reservations within this process.
    private static let mutationLock = NSLock()
    private static func accountName(_ id: String) -> String {
        id == legacyID ? "bip39-english-mnemonic" : "bip39-english-mnemonic." + id
    }

    enum VaultError: LocalizedError {
        case devicePasscodeRequired, alreadyExists, invalidPhrase, notFound, invalidAccountIndex, failed(OSStatus)
        var errorDescription: String? {
            switch self {
            case .devicePasscodeRequired: return "Установите код-пароль iPhone для защиты ключей."
            case .alreadyExists: return "Этот кошелёк уже сохранён."
            case .invalidPhrase: return "Неверная BIP-39 фраза. Проверьте 12/24 слова и их порядок."
            case .notFound: return "Защищённая копия кошелька не найдена. Используйте фразу восстановления."
            case .invalidAccountIndex: return "Индекс кошельков повреждён. Создание новых кошельков остановлено до восстановления."
            case .failed(let status): return "Ошибка защищённого хранилища (\(status))."
            }
        }
    }

    private static func validAccountID(_ id: String) -> Bool {
        id == legacyID || UUID(uuidString: id) != nil
    }

    static func accountIDs() -> [String] {
        // Discovery may be incomplete while protected data is unavailable; mutation must not
        // use this fallback and overwrite the durable index.
        (try? readAccountIDs()) ?? (exists() ? [legacyID] : [])
    }

    private static func readAccountIDs() throws -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: indexService,
            kSecAttrAccount as String: "local-accounts",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return exists() ? [legacyID] : [] }
        guard status == errSecSuccess else { throw VaultError.failed(status) }
        guard let data = result as? Data,
              let ids = try? JSONDecoder().decode([String].self, from: data),
              ids.allSatisfy(Self.validAccountID), Set(ids).count == ids.count else {
            throw VaultError.invalidAccountIndex
        }
        return ids
    }

    private static func writeAccountIDs(_ ids: [String]) throws {
        let payload = try JSONEncoder().encode(Array(Set(ids)).sorted())
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: indexService,
            kSecAttrAccount as String: "local-accounts"
        ]
        let update: [String: Any] = [kSecValueData as String: payload]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw VaultError.failed(status) }
        var add = query
        add[kSecValueData as String] = payload
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let result = SecItemAdd(add as CFDictionary, nil)
        guard result == errSecSuccess else { throw VaultError.failed(result) }
    }

    private static func registerAccount(_ id: String) throws {
        try writeAccountIDs(try readAccountIDs() + [id])
    }

    /// Removes a reservation when the corresponding seed item could not be created.
    /// A stale index entry is filtered by `exists(id:)`, but we still clean it up eagerly.
    private static func unregisterAccount(_ id: String) throws {
        try writeAccountIDs(try readAccountIDs().filter { $0 != id })
    }

    static func makeNewPhrase(wordCount: Int = 24) throws -> String {
        guard wordCount == 12 || wordCount == 24 else { throw VaultError.invalidPhrase }
        return try BIP39.generate(strength: wordCount == 24 ? .bits256 : .bits128).phrase
    }

    static func canonicalPhrase(_ input: String) throws -> String {
        let words = input.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.count == 12 || words.count == 24 else { throw VaultError.invalidPhrase }
        let normalized = words.joined(separator: " ")
        guard BIP39.validate(normalized) else { throw VaultError.invalidPhrase }
        return normalized
    }

    static func exists(id: String = legacyID, profile: WalletProfile = .personal) -> Bool {
        guard validID(id, profile: profile) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: seedService(profile),
            kSecAttrAccount as String: accountName(id),
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail
        ]
        let result = SecItemCopyMatching(query as CFDictionary, nil)
        return result == errSecSuccess || result == errSecInteractionNotAllowed
    }

    static func save(_ rawPhrase: String, id: String = legacyID, profile: WalletProfile = .personal) throws {
        mutationLock.lock(); defer { mutationLock.unlock() }
        guard validID(id, profile: profile) else { throw VaultError.invalidAccountIndex }
        guard !exists(id: id, profile: profile) else { throw VaultError.alreadyExists }
        let phrase = try canonicalPhrase(rawPhrase)
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            throw VaultError.devicePasscodeRequired
        }
        var securityError: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil,
            kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, &securityError) else {
            throw VaultError.devicePasscodeRequired
        }
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: seedService(profile),
            kSecAttrAccount as String: accountName(id),
            kSecAttrAccessControl as String: access,
            kSecValueData as String: Data(phrase.utf8),
            kSecAttrSynchronizable as String: false
        ]
        // Reserve the public account identifier first. If the process is interrupted before
        // the seed write, WalletAccess filters the stale index entry through exists(id:).
        // This ordering prevents a successfully stored seed from becoming undiscoverable when
        // the subsequent index write fails.
        if profile == .personal { try registerAccount(id) }
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else {
            // The seed was not created. Roll back the reservation; a failed rollback is safe
            // (the stale public ID is filtered) but must be surfaced for diagnostics.
            if profile == .personal, status != errSecDuplicateItem { try unregisterAccount(id) }
            throw VaultError.failed(status)
        }
    }

    static func revealForBackup(id: String = legacyID, profile: WalletProfile = .personal) throws -> [String] {
        try readWords(id: id, reason: "Подтвердите доступ к секретной фразе Spyder Wallet", context: LAContext(), profile: profile)
    }

    static func revealForSigning(id: String, reason: String, context: LAContext, profile: WalletProfile = .personal) throws -> [String] {
        try readWords(id: id, reason: reason, context: context, profile: profile)
    }

    private static func readWords(id: String, reason: String, context: LAContext, profile: WalletProfile) throws -> [String] {
        guard validID(id, profile: profile) else { throw VaultError.notFound }
        context.localizedReason = reason
        defer { context.invalidate() }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: seedService(profile),
            kSecAttrAccount as String: accountName(id),
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecReturnData as String: true,
            kSecUseAuthenticationContext as String: context,
            kSecUseOperationPrompt as String: reason
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data,
              let phrase = String(data: data, encoding: .utf8) else { throw VaultError.failed(status) }
        return try canonicalPhrase(phrase).split(separator: " ").map(String.init)
    }
}

/// Explicit user-opt-in. iCloud Keychain uses a different, synchronizable Keychain item.
/// This is NOT an app server backup and propagation between devices is not guaranteed.
enum WalletICloudRecovery {
    private static let service = "com.spyder.wallet.backup.icloud.v1"
    private static let account = "bip39-recovery"

    static func exists() -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecReturnAttributes as String: true,
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail
        ]
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        return status == errSecSuccess || status == errSecInteractionNotAllowed
    }

    static func saveWithConsent(_ phrase: String) throws {
        let canonical = try WalletVault.canonicalPhrase(phrase)
        var securityError: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil,
            kSecAttrAccessibleWhenUnlocked, .userPresence, &securityError) else {
            throw WalletVault.VaultError.devicePasscodeRequired
        }
        let attrs: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: true,
            kSecAttrAccessControl as String: access,
            kSecValueData as String: Data(canonical.utf8)
        ]
        // Never silently overwrite an existing backup of another seed.
        guard !exists() else { throw WalletVault.VaultError.alreadyExists }
        let status = SecItemAdd(attrs as CFDictionary, nil)
        guard status == errSecSuccess else { throw WalletVault.VaultError.failed(status) }
    }

    static func restore() throws -> String {
        let context = LAContext()
        context.localizedReason = "Восстановить кошелёк из iCloud Keychain"
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: true,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationContext as String: context,
            kSecUseOperationPrompt as String: "Восстановить фразу"
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { throw WalletVault.VaultError.notFound }
        guard status == errSecSuccess, let bytes = result as? Data,
              let phrase = String(data: bytes, encoding: .utf8) else {
            throw WalletVault.VaultError.failed(status)
        }
        return try WalletVault.canonicalPhrase(phrase)
    }
}

struct SpyderWalletAccount: Codable, Identifiable, Hashable {
    let id: String
    var name: String
}

@MainActor
final class WalletAccess: ObservableObject {
    // Preserve the manual lock and current account when Root remounts Wallet.
    static let rootShared = WalletAccess()

    @Published private(set) var hasWallet = false
    @Published private(set) var unlocked = false
    @Published private(set) var finishingSetup = false
    @Published private(set) var appLockEnabled = WalletAppLockPreference.launchEnabled()
    @Published private(set) var accounts: [SpyderWalletAccount] = []
    @Published private(set) var activeWalletID = ""
    @Published var errorMessage: String?

    private var resumeWithoutPrompt = false
    private var unlockGate = WalletUnlockGate()
    private var unlockContext: LAContext?

    private static let accountsKey = "spyder.wallet.accountMetadata.v2"
    private static let selectionKey = "spyder.wallet.selectedAccount.v2"

    @Published private(set) var recoverableWalletIDs: [String] = []
    @Published private(set) var recoveringStoredWallet = false
    private var recoveryAttempt: UUID?
    private var recoveryContext: LAContext?

    @Published private(set) var identitySessionEpoch = UUID()
    @Published private(set) var identityBinding: SpyderPersonalBinding?
    @Published private(set) var financialServiceEnabled = SpyderAccountServicePolicy.financeEnabled(marker: UserDefaults.standard.object(forKey: SpyderAccountServicePolicy.deferredRootKey))
    @Published private(set) var activatingFinancialService = false
    private var financialActivationContext: LAContext?
    private var financialActivationAttempt: UUID?

    var sessionReady: Bool { hasWallet && !finishingSetup }
    var financialServiceReady: Bool { sessionReady && financialServiceEnabled }
    var identityTicket: SpyderIdentitySessionTicket? {
        guard sessionReady, unlocked, let binding = identityBinding,
              accounts.contains(where: { $0.id == binding.accountID }),
              (try? SpyderPersonalBinding.read()) == binding else { return nil }
        return .init(epoch: identitySessionEpoch, rootAccountID: binding.accountID, identityID: binding.identityID)
    }
    func refreshIdentityBinding() {
        let next = SpyderPersonalBinding.saved
        if identityBinding != next { identityBinding = next; identitySessionEpoch = UUID(); cancelFinancialActivation() }
    }
    func isCurrentIdentity(_ ticket: SpyderIdentitySessionTicket, active: Bool) -> Bool {
        guard let current = identityTicket else { return false }
        return ticket.isCurrent(epoch: identitySessionEpoch, rootAccountID: current.rootAccountID,
            identityID: current.identityID, ready: sessionReady, unlocked: unlocked, active: active)
    }
    func passOpenTicket() throws -> SpyderPassOpenTicket {
        guard sessionReady, unlocked else { throw SpyderIDFailure.locked }
        let binding = try SpyderPersonalBinding.read()
        let ids = accounts.map(\.id)
        guard !ids.isEmpty, binding.map({ ids.contains($0.accountID) }) ?? true else { throw SpyderIDFailure.identityMismatch }
        return .init(epoch: identitySessionEpoch, accounts: ids, initialBinding: binding)
    }
    func canPublishPass(_ ticket: SpyderPassOpenTicket, binding: SpyderPersonalBinding?, foreground: Bool) -> Bool {
        do {
            let persisted = try SpyderPersonalBinding.read()
            return ticket.permits(epoch: identitySessionEpoch, authorizedIDs: accounts.map(\.id), persisted: persisted,
                returned: binding, ready: sessionReady, unlocked: unlocked, foreground: foreground)
        } catch { return false }
    }
    func finishIdentityOnlySetup() -> Bool {
        guard let binding = SpyderPersonalBinding.saved, SpyderAccountServicePolicy.canDefer(authorizedIDs: accounts.map(\.id), rootID: binding.accountID, finishing: finishingSetup, unlocked: unlocked) else { return false }
        UserDefaults.standard.set(binding.accountID, forKey: SpyderAccountServicePolicy.deferredRootKey)
        financialServiceEnabled = false
        finishSetup()
        return sessionReady
    }
    var canActivateFinancialService: Bool {
        SpyderAccountServicePolicy.canActivate(marker: UserDefaults.standard.object(forKey: SpyderAccountServicePolicy.deferredRootKey), authorizedIDs: accounts.map(\.id), rootID: identityTicket?.rootAccountID, ready: sessionReady, unlocked: unlocked)
    }
    func cancelFinancialActivation() {
        financialActivationAttempt = nil; financialActivationContext?.invalidate(); financialActivationContext = nil
        activatingFinancialService = false
    }
    func activateFinancialService() async {
        guard !activatingFinancialService, canActivateFinancialService, let ticket = identityTicket else { return }
        let epoch = identitySessionEpoch, attempt = UUID(), context = LAContext()
        financialActivationAttempt = attempt; financialActivationContext = context; activatingFinancialService = true
        defer { if financialActivationAttempt == attempt { cancelFinancialActivation() } }
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Activate Spyder Wallet"),
                  epoch == identitySessionEpoch, financialActivationAttempt == attempt, !Task.isCancelled,
                  isCurrentIdentity(ticket, active: true), canActivateFinancialService else { return }
            UserDefaults.standard.removeObject(forKey: SpyderAccountServicePolicy.deferredRootKey)
            financialServiceEnabled = true
        } catch { if financialActivationAttempt == attempt, !Task.isCancelled { errorMessage = error.localizedDescription } }
    }

    init() {
        let defaults = UserDefaults.standard
        let saved = defaults.data(forKey: Self.accountsKey).flatMap {
            try? JSONDecoder().decode([SpyderWalletAccount].self, from: $0)
        } ?? []
        let wanted = defaults.string(forKey: Self.selectionKey)
        let available = Set((WalletVault.accountIDs() + saved.map(\.id)).filter { WalletVault.exists(id: $0) })
        let session = defaults.object(forKey: WalletSessionPolicy.key) as? Bool
        let authorized = Set(WalletSessionPolicy.authorizedIDs(session: session, savedIDs: saved.map(\.id), selectedID: wanted, availableIDs: available))
        var seen = Set<String>()
        accounts = saved.filter { authorized.contains($0.id) && seen.insert($0.id).inserted }
        recoverableWalletIDs = available.subtracting(authorized).sorted()
        hasWallet = !accounts.isEmpty
        activeWalletID = accounts.first(where: { $0.id == wanted })?.id ?? accounts.first?.id ?? ""
        finishingSetup = WalletSessionPolicy.resumesSetup(session: session, pendingID: defaults.string(forKey: WalletSessionPolicy.pendingSetupKey), authorizedIDs: accounts.map(\.id), selectedID: activeWalletID)
        identityBinding = SpyderPersonalBinding.saved
        unlocked = WalletAppLockPreference.initiallyUnlocked(hasWallet: hasWallet, enabled: appLockEnabled || finishingSetup)
        // Never persist discovered accounts or create an authorization marker at first launch.
        if hasWallet { persistAccounts() }
        else { defaults.set(false, forKey: WalletSessionPolicy.key) }
    }

    func refreshRecoveryOptions() {
        recoverableWalletIDs = WalletVault.accountIDs().filter { id in
            WalletVault.exists(id: id) && !accounts.contains(where: { $0.id == id })
        }
    }

    func cancelStoredRecovery() {
        recoveryAttempt = nil
        recoveryContext?.invalidate()
        recoveryContext = nil
        recoveringStoredWallet = false
    }

    /// Explicit selection + authenticated read of the specific saved seed. Never activate
    /// all the other Keychain records as a side effect of restoring one account.
    func restoreStoredAccount(_ id: String) async -> Bool {
        guard !recoveringStoredWallet, recoverableWalletIDs.contains(id) else { return false }
        let attempt = UUID()
        let context = LAContext()
        recoveryAttempt = attempt
        recoveryContext = context
        recoveringStoredWallet = true
        defer { if recoveryAttempt == attempt { cancelStoredRecovery() } }
        do {
            _ = try await Task.detached(priority: .userInitiated) {
                try WalletVault.revealForSigning(id: id, reason: "Восстановить кошелёк из Keychain", context: context).count
            }.value
            guard !Task.isCancelled, recoveryAttempt == attempt, recoverableWalletIDs.contains(id) else { return false }
            activateAccount(id, name: id == WalletVault.legacyID ? "Основной кошелёк" : "Восстановленный кошелёк")
            return true
        } catch {
            if recoveryAttempt == attempt, !Task.isCancelled { errorMessage = error.localizedDescription }
            return false
        }
    }

    private func activateAccount(_ id: String, name: String) {
        let first = !hasWallet
        accounts.append(.init(id: id, name: name))
        activeWalletID = id
        recoverableWalletIDs.removeAll { $0 == id }
        finishingSetup = first
        hasWallet = true
        unlocked = true
        if first {
            UserDefaults.standard.set(id, forKey: WalletSessionPolicy.pendingSetupKey)
            persistAuthorizedAccounts()
        } else { persistAccounts() }
        refreshIdentityBinding()
    }

    func setAppLockEnabled(_ enabled: Bool) {
        guard appLockEnabled != enabled else { return }
        appLockEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: WalletAppLockPreference.key)
        if !enabled && hasWallet && !finishingSetup { unlocked = true }
    }

    private func persistAccounts() {
        guard sessionReady else { return }
        persistAuthorizedAccounts()
    }
    private func persistAuthorizedAccounts() {
        guard hasWallet, !accounts.isEmpty else { return }
        if let bytes = try? JSONEncoder().encode(accounts) {
            UserDefaults.standard.set(bytes, forKey: Self.accountsKey)
        }
        UserDefaults.standard.set(activeWalletID, forKey: Self.selectionKey)
        UserDefaults.standard.set(true, forKey: WalletSessionPolicy.key)
    }

    func savePhrase(_ phrase: String) -> Bool {
        do {
            // A fresh installation may still contain an old primary seed. Always allocate
            // a new ID rather than overwrite it or accidentally authorize it.
            let id = (!hasWallet && !WalletVault.exists(id: WalletVault.legacyID)) ? WalletVault.legacyID : UUID().uuidString
            try WalletVault.save(phrase, id: id)
            activateAccount(id, name: hasWallet ? "Кошелёк \(accounts.count + 1)" : "Основной кошелёк")
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Add-only restoration of a legacy account after explicit identity and duplicate checks.
    /// The selected root wallet is unchanged; the old wallet derivation is untouched.
    func addMigratedLegacyPhrase(_ phrase: String, label: String) throws {
        let canonical = try WalletVault.canonicalPhrase(phrase)
        guard canonical.split(separator: " ").count == 12, unlocked, hasWallet else { throw WalletVault.VaultError.invalidPhrase }
        let id = UUID().uuidString
        try WalletVault.save(canonical, id: id)
        accounts.append(.init(id: id, name: String(label.prefix(40))))
        persistAccounts()
    }

    var activeAccountName: String { accounts.first(where: { $0.id == activeWalletID })?.name ?? "Кошелёк" }

    func switchAccount(_ id: String) {
        guard accounts.contains(where: { $0.id == id }) else { return }
        activeWalletID = id
        persistAccounts()
    }

    func renameActive(_ text: String) {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 40,
              let index = accounts.firstIndex(where: { $0.id == activeWalletID }) else { return }
        accounts[index].name = name
        persistAccounts()
    }

    func finishSetup() {
        guard hasWallet, unlocked else { return }
        finishingSetup = false
        persistAccounts()
        UserDefaults.standard.removeObject(forKey: WalletSessionPolicy.pendingSetupKey)
        refreshIdentityBinding()
    }
    /// Tear down sensitive UI on background even when the presentation lock is off.
    /// Only resume a session that was open before backgrounding; a manual lock stays locked.
    func suspendForBackground() {
        // Preserve ordinary navigation for app-switcher snapshots with the optional
        // presentation lock off. Transaction and vault caches are cleared by their owners.
        identitySessionEpoch = UUID(); cancelFinancialActivation()
        if !finishingSetup, WalletAppLockPreference.canResumeWithoutPrompt(wasUnlocked: unlocked, enabled: appLockEnabled) {
            cancelStoredRecovery(); unlockGate.cancel(); unlockContext?.invalidate(); unlockContext = nil
            resumeWithoutPrompt = false
            return
        }
        lock()
    }

    func resumeAfterBackground() {
        guard resumeWithoutPrompt else { return }
        resumeWithoutPrompt = false
        if hasWallet && !appLockEnabled { unlocked = true }
    }

    func lock() {
        resumeWithoutPrompt = false
        identitySessionEpoch = UUID(); cancelFinancialActivation()
        // A system-auth callback may arrive after the app has been backgrounded.
        cancelStoredRecovery()
        unlockGate.cancel()
        unlockContext?.invalidate()
        unlockContext = nil
        if hasWallet { unlocked = false }
    }

    func unlock() {
        guard hasWallet, !unlocked, let attempt = unlockGate.begin() else { return }
        let context = LAContext()
        unlockContext = context
        context.localizedReason = "Разблокировать Spyder Wallet"
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Открыть Spyder Wallet") { success, error in
            Task { @MainActor in
                guard self.unlockGate.finish(attempt) else { return }
                self.unlockContext?.invalidate()
                self.unlockContext = nil
                if success { self.unlocked = true }
                else if let error, (error as NSError).code != LAError.userCancel.rawValue {
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }
}
