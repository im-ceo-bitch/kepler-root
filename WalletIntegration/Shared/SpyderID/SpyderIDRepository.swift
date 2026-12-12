import Foundation
import CryptoKit
import Security
import LocalAuthentication
import AuthenticationServices
import Darwin

// Shared by the app and its signed extensions. No process caches the on-disk snapshot.
// All writes are read/modify/write under a cross-process lock to avoid lost updates.
enum SpyderIDRepository {
    static let group = "group.com.spyder.wallet.id"
    private static let service = "com.spyder.wallet.id-vault.shared.v1"
    static func directory() throws -> URL {
        guard let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { throw SpyderIDFailure.configuration }
        var folder = root.appendingPathComponent("SpyderIDVault", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
        var flags = URLResourceValues(); flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        return folder
    }
    private static func keyGroup() throws -> String {
        // Prefer the configured signing group when Xcode expanded the prefix.
        // Older archives leave the variable literal; use the authenticated probe below.
        if let configured = Bundle.main.object(forInfoDictionaryKey: "SpyderIDKeychainGroup") as? String,
           !configured.contains("$("), configured.hasSuffix(".com.spyder.wallet.id"),
           configured.split(separator: ".").count == 5 {
            return configured
        }
        // Discover the actual signing prefix at runtime. Unsigned archives may not expand
        // AppIdentifierPrefix in Info.plist before cloud-signing during export.
        let probe: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.spyder.id.access-group-probe", kSecAttrAccount as String: "prefix",
            kSecReturnAttributes as String: true]
        var result: CFTypeRef?
        var status = SecItemCopyMatching(probe as CFDictionary, &result)
        if status == errSecItemNotFound {
            var add = probe; add[kSecValueData as String] = Data()
            add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(add as CFDictionary, &result)
            if status == errSecDuplicateItem { status = SecItemCopyMatching(probe as CFDictionary, &result) }
        }
        guard status == errSecSuccess, let attributes = result as? [String: Any],
              let group = attributes[kSecAttrAccessGroup as String] as? String,
              let prefix = group.split(separator: ".").first, !prefix.isEmpty else { throw SpyderIDFailure.configuration }
        return String(prefix) + ".com.spyder.wallet.id"
    }
    private static func keyQuery() throws -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: "encryption-key", kSecAttrAccessGroup as String: try keyGroup()]
    }
    static func hasVault() -> Bool {
        // A read-only status query; SwiftUI may call this repeatedly while rendering.
        guard let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return false }
        return FileManager.default.fileExists(atPath: root.appendingPathComponent("SpyderIDVault/vault.bin").path)
    }
    static func hasLegacyVault() -> Bool {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return false }
        return FileManager.default.fileExists(atPath: support.appendingPathComponent("SpyderIDVault/vault.bin").path)
    }
    static func authenticate(context: LAContext = LAContext()) async throws -> LAContext {
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { throw SpyderIDFailure.passcode }
        guard try await context.evaluatePolicy(.deviceOwnerAuthentication,
            localizedReason: sidText("Подтвердите доступ к сейфу Spyder ID", "Authenticate to access your Spyder ID vault")) else { throw SpyderIDFailure.locked }
        return context
    }
    static func key(context: LAContext, allowCreate: Bool) throws -> SymmetricKey {
        _ = try directory()
        var query = try keyQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecUseAuthenticationContext as String] = context
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, data.count == 32 { return SymmetricKey(data: data) }
        if status == errSecMissingEntitlement { throw SpyderIDFailure.configuration }
        if status == errSecUserCanceled || status == errSecAuthFailed || status == errSecInteractionNotAllowed { throw SpyderIDFailure.locked }
        guard status == errSecItemNotFound, allowCreate, !hasVault(),
              !FileManager.default.fileExists(atPath: try directory().appendingPathComponent("owner.bin").path) else { throw SpyderIDFailure.missingKey }
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, &error) else { throw SpyderIDFailure.passcode }
        let newKey = SymmetricKey(size: .bits256)
        var add = try keyQuery()
        add[kSecAttrAccessControl as String] = access
        add[kSecValueData as String] = newKey.withUnsafeBytes { Data($0) }
        add[kSecAttrSynchronizable as String] = false
        let added = SecItemAdd(add as CFDictionary, nil)
        if added == errSecDuplicateItem { return try key(context: context, allowCreate: false) }
        if added == errSecMissingEntitlement { throw SpyderIDFailure.configuration }
        guard added == errSecSuccess else { throw SpyderIDFailure.storage }
        return newKey
    }
    static func locked<T>(_ operation: (URL) throws -> T) throws -> T {
        let folder = try directory()
        let fd = Darwin.open(folder.appendingPathComponent("vault.lock").path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw SpyderIDFailure.storage }
        defer { Darwin.close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw SpyderIDFailure.storage }
        defer { flock(fd, LOCK_UN) }
        return try operation(folder.appendingPathComponent("vault.bin"))
    }
    private static func read(_ url: URL, key: SymmetricKey) throws -> [SpyderIDRecord] {
        guard FileManager.default.fileExists(atPath: url.path) else { throw SpyderIDFailure.missingKey }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 31 * 1024 * 1024 else { throw SpyderIDFailure.tooLarge }
        return try SpyderIDCodec.open(Data(contentsOf: url), key: key)
    }
    // The owner marker is authenticated with the existing device key. Never overwrite
    // a different owner, nor treat a damaged marker as an unbound vault.
    private static let ownerAAD = Data("com.spyder.id.vault.owner.v1".utf8)
    private static func readOwner(_ url: URL, key: SymmetricKey) throws -> String? {
        let marker = url.deletingLastPathComponent().appendingPathComponent("owner.bin")
        guard FileManager.default.fileExists(atPath: marker.path) else { return nil }
        let size = try marker.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 256 else { throw SpyderIDFailure.identityMismatch }
        let data = try AES.GCM.open(AES.GCM.SealedBox(combined: Data(contentsOf: marker)), using: key, authenticating: ownerAAD)
        guard let id = String(data: data, encoding: .utf8), id.utf8.count == 64,
              id.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw SpyderIDFailure.identityMismatch }
        return id
    }
    static func owner(key: SymmetricKey) throws -> String? {
        try locked { try readOwner($0, key: key) }
    }
    static func bindOwner(_ identity: String, key: SymmetricKey) throws {
        try locked { url in
            _ = try read(url, key: key)
            if let existing = try readOwner(url, key: key) {
                guard existing == identity else { throw SpyderIDFailure.identityMismatch }
                return
            }
            guard identity.utf8.count == 64, identity.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                  let sealed = try AES.GCM.seal(Data(identity.utf8), using: key, authenticating: ownerAAD).combined else { throw SpyderIDFailure.identityMismatch }
            try sealed.write(to: url.deletingLastPathComponent().appendingPathComponent("owner.bin"), options: [.atomic, .completeFileProtection])
        }
    }
    static func load(key: SymmetricKey) throws -> [SpyderIDRecord] {
        try locked { try read($0, key: key) }
    }
    @discardableResult
    static func mutate(key: SymmetricKey, _ change: (inout [SpyderIDRecord]) throws -> Void) throws -> [SpyderIDRecord] {
        try locked { url in
            var records = try read(url, key: key)
            try change(&records)
            for record in records { try validate(record) }
            let encrypted = try SpyderIDCodec.seal(records, key: key)
            try encrypted.write(to: url, options: [.atomic, .completeFileProtection])
            return records
        }
    }
    static func validate(_ record: SpyderIDRecord) throws {
        guard !record.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              record.title.count <= 500, record.website.count <= 4096, record.username.count <= 4096,
              record.password.count <= 16384, record.note.count <= 200000, (record.searchDescription?.count ?? 0) <= 2000,
              (record.recognizedText?.count ?? 0) <= 20000,
              record.recognizedText == nil || record.kind == .documents else { throw SpyderIDFailure.invalidRecord }
        if let passkey = record.passkey {
            guard record.kind == .passwords, record.website == passkey.relyingParty, record.password.isEmpty, record.isDraft != true else { throw SpyderIDFailure.invalidRecord }
            try SpyderIDWebAuthn.validate(passkey)
        }
        if record.kind == .passwords && record.passkey == nil && (record.password.isEmpty || record.username.isEmpty) { throw SpyderIDFailure.invalidRecord }
        if record.kind == .documents && record.fileData == nil { throw SpyderIDFailure.invalidRecord }
        if record.kind == .notes && record.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw SpyderIDFailure.invalidRecord }
        if (record.fileData?.count ?? 0) > 10 * 1024 * 1024 { throw SpyderIDFailure.tooLarge }
    }
    // Called only by the containing app, after authentication. Fail closed on legacy corruption.
    static func initialize(context: LAContext, key: SymmetricKey) throws {
        try locked { url in
            if FileManager.default.fileExists(atPath: url.path) { _ = try read(url, key: key); return }
            guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { throw SpyderIDFailure.storage }
            let legacy = support.appendingPathComponent("SpyderIDVault/vault.bin")
            var records: [SpyderIDRecord] = []
            if FileManager.default.fileExists(atPath: legacy.path) {
                let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: "com.spyder.wallet.id-vault.v1", kSecAttrAccount as String: "encryption-key",
                    kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne,
                    kSecUseAuthenticationContext as String: context]
                var value: CFTypeRef?
                guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess,
                      let bytes = value as? Data, bytes.count == 32 else { throw SpyderIDFailure.missingKey }
                records = try read(legacy, key: SymmetricKey(data: bytes))
            }
            for record in records { try validate(record) }
            try SpyderIDCodec.seal(records, key: key).write(to: url, options: [.atomic, .completeFileProtection])
            _ = try read(url, key: key)
            // Legacy copy is intentionally retained for rollback; future writes use the shared vault only.
        }
    }
    static func host(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed.contains("://") ? trimmed : "https://" + trimmed),
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        return host.hasSuffix(".") ? String(host.dropLast()) : host
    }
    static func matches(_ record: SpyderIDRecord, host: String) -> Bool {
        guard record.kind == .passwords, record.passkey == nil,
              let savedHost = self.host(record.website), let requestedHost = self.host(host) else { return false }
        return savedHost == requestedHost
    }
    static func index(_ records: [SpyderIDRecord]) {
        let identities = records.filter { $0.kind == .passwords && $0.isDraft != true }.compactMap { record -> (any ASCredentialIdentity)? in
            if let passkey = record.passkey {
                return ASPasskeyCredentialIdentity(relyingPartyIdentifier: passkey.relyingParty, userName: record.username,
                    credentialID: passkey.credentialID, userHandle: passkey.userHandle, recordIdentifier: record.id.uuidString)
            }
            guard let domain = host(record.website) else { return nil }
            return ASPasswordCredentialIdentity(serviceIdentifier: ASCredentialServiceIdentifier(identifier: domain, type: .domain),
                user: record.username, recordIdentifier: record.id.uuidString)
        }
        ASCredentialIdentityStore.shared.getState { state in
            guard state.isEnabled else { return }
            ASCredentialIdentityStore.shared.replaceCredentialIdentities(identities) { _, _ in }
        }
    }
}
