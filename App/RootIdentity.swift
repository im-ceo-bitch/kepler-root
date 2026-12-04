import Foundation
import CryptoKit
import Security
import LocalAuthentication
import BIP39MnemonicKit

enum RootFailure: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

enum RootIdentity {
    static func normalize(_ input: String) throws -> String {
        let value = input.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard [12, 24].contains(value.split(separator: " ").count), BIP39.validate(value) else {
            throw RootFailure.message("Проверь слова и их порядок. Нужна фраза BIP-39 на английском из 12 или 24 слов.")
        }
        return value
    }
    static func generate() throws -> String { try BIP39.generate(strength: .bits128).phrase }
    static func key(_ phrase: String) throws -> Curve25519.Signing.PrivateKey {
        let walletKey = try SpiderProtocolV1.devnetSigningKey(mnemonic: normalize(phrase))
        let material = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: walletKey.rawRepresentation),
            salt: Data("SPYDER/ROOT/AUTH/V1".utf8), info: Data("owner-ed25519".utf8), outputByteCount: 32)
        return try Curve25519.Signing.PrivateKey(rawRepresentation: material.withUnsafeBytes { Data($0) })
    }
    static func publicKey(_ key: Curve25519.Signing.PrivateKey) -> String { hex(key.publicKey.rawRepresentation) }
    static func hex(_ bytes: Data) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
    static func requestBytes(serverID: String, time: String, nonce: String, method: String, path: String, body: Data, session: String? = nil) -> Data {
        let digest = hex(Data(SHA256.hash(data: body)))
        let context = session.map { "SPYDER/ROOT/REQUEST/V2\n\(serverID)\n\($0)" } ?? "SPYDER/ROOT/REQUEST/V1\n\(serverID)"
        return Data("\(context)\n\(time)\n\(nonce)\n\(method)\n\(path)\n\(digest)".utf8)
    }
}

enum RootVault {
    private static var query: [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.spyder.root.owner.v1", kSecAttrAccount as String: "mnemonic"]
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
    static func save(_ input: String) throws {
        let phrase = try RootIdentity.normalize(input)
        guard !exists else { throw RootFailure.message("Ключ уже сохранён на этом устройстве.") }
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .userPresence, &error) else {
            throw RootFailure.message("Не удалось настроить защиту ключа.")
        }
        var q = query
        q[kSecAttrAccessControl as String] = access
        q[kSecValueData as String] = Data(phrase.utf8)
        q[kSecAttrSynchronizable as String] = false
        let result = SecItemAdd(q as CFDictionary, nil)
        guard result == errSecSuccess else { throw RootFailure.message("Keychain: \(result)") }
    }
    static func read() throws -> String {
        var q = query; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        let context = LAContext(); context.localizedReason = "Открыть административный ключ Spyder Root"
        q[kSecUseAuthenticationContext as String] = context
        q[kSecUseOperationPrompt as String] = "Подтверди доступ к Spyder Root"
        var result: CFTypeRef?
        let code = SecItemCopyMatching(q as CFDictionary, &result)
        guard code == errSecSuccess, let bytes = result as? Data, let value = String(data: bytes, encoding: .utf8) else {
            throw RootFailure.message("Доступ к Keychain не получен: \(code)")
        }
        return value
    }
}
