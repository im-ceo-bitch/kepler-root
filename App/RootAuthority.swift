import Foundation
import CryptoKit
import Security
import LocalAuthentication

// MARK: - Trust anchor

/// The ONE Spider Devnet this build is allowed to administer.
///
/// Trust anchor = values pinned in the signed app bundle (Info.plist key
/// `SpyderTrustedDevnet`). The Info.plist is covered by the app's code
/// signature, so the pin cannot be changed without a new signed build. There is
/// deliberately no "trust on first use": a server is never able to introduce
/// its own chain/genesis/treasury. Any mismatch is a hard reject.
struct TrustedDevnet: Equatable {
    let chainID: String
    let network: String
    let genesisHash: String
    let treasury: String
    let serverID: String
    let supplySPD: String
    let validatorKeys: [String]

    static let infoKey = "SpyderTrustedDevnet"

    static func bundled(_ bundle: Bundle = .main) throws -> TrustedDevnet {
        guard let raw = bundle.object(forInfoDictionaryKey: infoKey) as? [String: Any] else {
            throw RootFailure.message("В сборке нет доверенной конфигурации Devnet. Подключение запрещено.")
        }
        return try TrustedDevnet(raw)
    }

    init(_ raw: [String: Any]) throws {
        func text(_ key: String) throws -> String {
            guard let value = raw[key] as? String, !value.isEmpty else { throw RootFailure.message("Доверенная конфигурация Devnet повреждена (\(key)).") }
            return value
        }
        chainID = try text("chain_id"); network = try text("network"); genesisHash = try text("genesis_hash")
        treasury = try text("treasury"); serverID = try text("server_id"); supplySPD = try text("supply_spd")
        validatorKeys = raw["validator_keys"] as? [String] ?? []
        guard chainID == SpiderDevnetSigner.chainID, network == "DEVNET",
              TrustedDevnet.isHex(genesisHash, 64), TrustedDevnet.isHex(serverID, 32),
              SpiderDevnetSigner.isValidAddress(treasury), RootOperations.validSupply(supplySPD),
              validatorKeys.count == 4, Set(validatorKeys).count == 4,
              validatorKeys.allSatisfy({ TrustedDevnet.isHex($0, 64) }) else {
            throw RootFailure.message("Доверенная конфигурация Devnet некорректна. Подключение запрещено.")
        }
    }

    static func isHex(_ value: String, _ count: Int) -> Bool {
        value.utf8.count == count && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

// MARK: - Authority model

struct RootDeviceProof: Codable {
    let public_key: String
    let timestamp: Int
    let nonce: String
    let signature: String

    static func message(server: String, owner: String, device: String, stamp: Int, nonce: String) -> Data {
        Data("SPYDER/ROOT/DEVICE-ENROLL/V1\n\(server)\n\(owner)\n\(device)\n\(stamp)\n\(nonce)".utf8)
    }
}

struct RootDeviceList: Decodable {
    struct Device: Decodable, Identifiable {
        let public_key: String
        var enrolled: Int? = nil
        var id: String { public_key }
    }
    let owner: String
    let devices: [Device]
}

/// Root Authority: admin key accepted by the pinned server.
enum RootAuthorityState: Equatable {
    case locked, unverified, verified
    var title: String {
        switch self {
        case .locked: return "Заблокирован"
        case .unverified: return "Не подтверждён сервером"
        case .verified: return "Подтверждён сервером"
        }
    }
}

/// Treasury Authority: the separately held key whose address equals the pinned treasury.
enum TreasuryAuthorityState: Equatable {
    case notConnected           // no treasury key on this device
    case connected              // key stored locally and matches the pin; server proof not yet done in this session
    case verified               // server verified a fresh signature against manifest.treasury in this session
    case mismatch(String)       // derived address differs from the pinned treasury
    var title: String {
        switch self {
        case .notConnected: return "Не подключён"
        case .connected: return "Подключён · требуется проверка"
        case .verified: return "Подключён и подтверждён"
        case .mismatch: return "Несовпадение адреса"
        }
    }
    var isVerified: Bool { self == .verified }
}

enum TreasuryAuthority {
    static let legacyMacAdminKey = "e37dfa3c0f3aba3f9a4b2e647960657ec53fb9fcb87ed20c67e284eb1e2db300"

    /// No writes unless both public identities match. The original item is never written.
    static func copyLegacy(expectedAdmin: String, expectedTreasury: String,
                           readLegacy: () throws -> String,
                           addTreasury: (String, String) throws -> String) throws {
        let phrase = try readLegacy()
        guard RootIdentity.publicKey(try RootIdentity.key(phrase)) == expectedAdmin else {
            throw RootFailure.message("Исходная запись не соответствует публичному ключу этого Mac. Ничего не сохранено.")
        }
        _ = try signingKey(phrase, expected: expectedTreasury)
        _ = try addTreasury(phrase, expectedTreasury)
    }

    /// Must match Node/service.py `treasury_proof_message` byte for byte.
    static func proofMessage(serverID: String, chainID: String, genesisHash: String, treasury: String,
                             adminKey: String, timestamp: Int, nonce: String) -> Data {
        Data("SPYDER/ROOT/TREASURY-AUTHORITY/V1\n\(serverID)\n\(chainID)\n\(genesisHash)\n\(treasury)\n\(adminKey)\n\(timestamp)\n\(nonce)".utf8)
    }
    /// Derive the treasury account locally; refuse anything that is not the pinned treasury.
    static func derive(_ phrase: String, expected: String) throws -> (phrase: String, address: String) {
        let normalized = try RootIdentity.normalize(phrase)
        let address = try SpiderProtocolV1.account(mnemonic: normalized).address
        guard address == expected else {
            throw RootFailure.message("Эта фраза не принадлежит казначейству доверенной Devnet. Ключ не сохранён.")
        }
        return (normalized, address)
    }
    static func signingKey(_ phrase: String, expected: String) throws -> Curve25519.Signing.PrivateKey {
        let value = try derive(phrase, expected: expected)
        let key = try SpiderProtocolV1.devnetSigningKey(mnemonic: value.phrase)
        guard SpiderDevnetSigner.address(for: key.publicKey.rawRepresentation) == expected else {
            throw RootFailure.message("Ключ казначейства не совпадает с доверенным адресом.")
        }
        return key
    }
}

// MARK: - Treasury key storage (device-only, never sent to the server, never logged)

enum TreasuryVault {
    private static let hintKey = "root.treasury.address"
    private static var query: [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.spyder.root.treasury.v1", kSecAttrAccount as String: "mnemonic"]
        #if os(macOS)
        q[kSecUseDataProtectionKeychain as String] = true
        #endif
        return q
    }
    static var exists: Bool {
        var q = query; q[kSecReturnAttributes as String] = true
        q[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail
        let code = SecItemCopyMatching(q as CFDictionary, nil)
        return code == errSecSuccess || code == errSecInteractionNotAllowed
    }
    /// Public address recorded at import time (non-secret display hint only; never trusted for signing).
    static var addressHint: String? { UserDefaults.standard.string(forKey: hintKey) }
    static func save(_ phrase: String, expected: String) throws -> String {
        let value = try TreasuryAuthority.derive(phrase, expected: expected)
        guard !exists else { throw RootFailure.message("Ключ казначейства уже сохранён на этом устройстве.") }
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .userPresence, &error) else {
            throw RootFailure.message("Не удалось настроить защиту ключа казначейства.")
        }
        var q = query
        q[kSecAttrAccessControl as String] = access
        q[kSecValueData as String] = Data(value.phrase.utf8)
        q[kSecAttrSynchronizable as String] = false
        let result = SecItemAdd(q as CFDictionary, nil)
        guard result == errSecSuccess else { throw RootFailure.message("Keychain: \(result)") }
        UserDefaults.standard.set(value.address, forKey: hintKey)
        return value.address
    }
    static func read() throws -> String {
        var q = query; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        let context = LAContext(); context.localizedReason = "Открыть ключ казначейства Spyder Root"
        q[kSecUseAuthenticationContext as String] = context
        q[kSecUseOperationPrompt as String] = "Подтверди доступ к ключу казначейства"
        var result: CFTypeRef?
        let code = SecItemCopyMatching(q as CFDictionary, &result)
        guard code == errSecSuccess, let bytes = result as? Data, let value = String(data: bytes, encoding: .utf8) else {
            throw RootFailure.message("Доступ к ключу казначейства не получен: \(code)")
        }
        return value
    }
    static func remove() {
        SecItemDelete(query as CFDictionary)
        UserDefaults.standard.removeObject(forKey: hintKey)
    }
}
