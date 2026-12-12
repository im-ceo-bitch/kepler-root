import Foundation
import CryptoKit
import SpyderCore
import SwiftUI
import UniformTypeIdentifiers

/// Wallet-only format. No raw mnemonic is ever sent to Kelvin or the network.
/// This is an explicit encrypted file backup, not an automatic distributed backup.
enum SpyderLegacyWalletMigration {
    private struct Envelope: Codable { let version: Int; let identity: String; let sealed: Data }
    private struct Payload: Codable { let phrase: String; let label: String }
    static let maxBytes = 16_384
    private static func context(_ root: String, expected: String) throws -> (SymmetricKey, Data) {
        let canonical = try PersonalIdentity.canonicalPhrase(root)
        guard try PersonalIdentity.identityID(canonical) == expected else { throw PersonalPairingError.mismatch }
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(canonical.utf8)), salt: Data("com.spyder.wallet.root.v1".utf8), info: Data("wallet-legacy-migration.v1".utf8), outputByteCount: 32)
        return (key, Data("spyder.personal.wallet.migration.v1\0".utf8) + Data(expected.utf8))
    }
    static func seal(legacy: String, label: String, root: String, expected: String) throws -> Data {
        let phrase = try WalletVault.canonicalPhrase(legacy)
        guard phrase.split(separator: " ").count == 12, !label.isEmpty, label.utf8.count <= 256 else { throw PersonalIdentityError.invalidCredential }
        let (key, aad) = try context(root, expected: expected)
        guard let sealed = try AES.GCM.seal(JSONEncoder().encode(Payload(phrase: phrase, label: label)), using: key, authenticating: aad).combined else { throw PersonalIdentityError.unavailable }
        return try JSONEncoder().encode(Envelope(version: 1, identity: expected, sealed: sealed))
    }
    static func open(_ data: Data, root: String, expected: String) throws -> (phrase: String, label: String) {
        guard data.count <= maxBytes, let envelope = try? JSONDecoder().decode(Envelope.self, from: data), envelope.version == 1, envelope.identity == expected, envelope.sealed.count <= 4096 else { throw PersonalIdentityError.invalidCredential }
        let (key, aad) = try context(root, expected: expected)
        let clear = try AES.GCM.open(AES.GCM.SealedBox(combined: envelope.sealed), using: key, authenticating: aad)
        let payload = try JSONDecoder().decode(Payload.self, from: clear)
        let phrase = try WalletVault.canonicalPhrase(payload.phrase)
        guard phrase.split(separator: " ").count == 12, !payload.label.isEmpty, payload.label.utf8.count <= 256 else { throw PersonalIdentityError.invalidCredential }
        return (phrase, payload.label)
    }
    static func read(_ url: URL) throws -> Data {
        let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
        let data = try handle.read(upToCount: maxBytes + 1) ?? Data()
        guard !data.isEmpty, data.count <= maxBytes else { throw PersonalIdentityError.invalidCredential }
        return data
    }
}

struct SpyderLegacyWalletMigrationView: View {
    @EnvironmentObject private var wallet: WalletAccess
    @Environment(\.scenePhase) private var phase
    let identity: PersonalDeviceCertificate
    @State private var source = ""
    @State private var busy = false
    @State private var status = ""
    @State private var exporting = false
    @State private var importing = false
    @State private var document: SIDTransferDocument?
    @State private var job: Task<Void, Never>?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Резервная копия старого кошелька").font(.headline)
            Text("Копия защищается основным Spyder ID независимо от активного кошелька. Старый кошелёк не изменяется. Файл защищён новым Spyder ID; до запуска Spyder Storage его нужно хранить самостоятельно.").font(.footnote)
            Picker("Старый кошелёк (12 слов)", selection: $source) {
                Text("Выбрать").tag("")
                ForEach(wallet.accounts.filter { $0.id != SpyderPersonalBinding.saved?.accountID }) { Text($0.name).tag($0.id) }
            }
            Button("Создать зашифрованную копию") { exportLegacy() }.buttonStyle(.bordered).disabled(busy || source.isEmpty || !wallet.unlocked)
            Button("Импортировать зашифрованную копию") { importing = true }.buttonStyle(.bordered).disabled(busy || !wallet.unlocked)
            if !status.isEmpty { Text(status).font(.footnote) }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .data, defaultFilename: "Spyder-Legacy-Wallet.sppwallet") { result in
            document = nil
            switch result { case .success: status = "Зашифрованная копия сохранена. Старый кошелёк не изменён."; case .failure: status = "Копия не сохранена." }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            switch result { case .success(let url): restoreLegacy(url); case .failure: status = "Файл не открыт." }
        }
        .onChange(of: phase) { _, value in if value == .background { job?.cancel(); job = nil; busy = false } }
        .onDisappear { job?.cancel(); job = nil; document = nil; busy = false }
    }
    private func exportLegacy() {
        guard let binding = SpyderPersonalBinding.saved, binding.identityID == identity.identityID,
              let account = wallet.accounts.first(where: { $0.id == source }), account.id != binding.accountID else { return }
        let rootID = binding.accountID, expected = identity.identityID
        busy = true; status = ""
        job = Task { @MainActor in
            defer { if !Task.isCancelled { busy = false } }
            do {
                let data = try await Task.detached {
                    try SpyderSeedRecovery.withWallet(rootID) { root in
                        try SpyderSeedRecovery.withWallet(account.id) { old in
                            try SpyderLegacyWalletMigration.seal(legacy: old, label: account.name, root: root, expected: expected)
                        }
                    }
                }.value
                guard !Task.isCancelled, wallet.unlocked, SpyderPersonalBinding.saved == binding, source == account.id else { return }
                document = SIDTransferDocument(data: data); exporting = true
            } catch { if !Task.isCancelled { status = error.localizedDescription } }
        }
    }
    private func restoreLegacy(_ url: URL) {
        guard let binding = SpyderPersonalBinding.saved, binding.identityID == identity.identityID else { return }
        let rootID = binding.accountID, expected = identity.identityID, accounts = wallet.accounts
        busy = true; status = ""
        job = Task { @MainActor in
            defer { if !Task.isCancelled { busy = false } }
            do {
                let result = try await Task.detached { () -> (phrase: String, label: String, duplicate: Bool) in
                    let data = try SpyderLegacyWalletMigration.read(url)
                    let value = try SpyderSeedRecovery.withWallet(rootID) { try SpyderLegacyWalletMigration.open(data, root: $0, expected: expected) }
                    // Check every locally discoverable account; cancellation/denial fails closed.
                    for account in accounts where account.id != rootID {
                        let same = try SpyderSeedRecovery.withWallet(account.id) { try WalletVault.canonicalPhrase($0) == value.phrase }
                        if same { return ("", value.label, true) }
                    }
                    return (value.phrase, value.label, false)
                }.value
                guard !Task.isCancelled, wallet.unlocked, SpyderPersonalBinding.saved == binding, wallet.accounts == accounts else { return }
                if result.duplicate { status = "Этот кошелёк уже существует. Ничего не изменено."; return }
                // Add-only storage; do not change active root account or any existing key.
                try wallet.addMigratedLegacyPhrase(result.phrase, label: result.label)
                status = "Кошелёк восстановлен с прежней фразой. Средства не переводились."
            } catch { if !Task.isCancelled { status = error.localizedDescription } }
        }
    }
}
