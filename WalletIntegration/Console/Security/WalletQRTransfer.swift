import Foundation
import CryptoKit

/// Wallet-to-wallet recovery, not the delegated SPP1 Wallet -> Kelvin protocol.
/// The QR contains ephemeral public keys or authenticated ciphertext, never plaintext words.
enum WalletQRTransfer {
    static let requestPrefix = "SPW1-REQ:"
    static let responsePrefix = "SPW1-RES:"
    static let lifetime: UInt64 = 300
    enum Failure: LocalizedError {
        case invalid, expired, mismatch
        var errorDescription: String? {
            switch self {
            case .invalid: return "Некорректный код переноса кошелька."
            case .expired: return "Код истёк. Начните перенос заново."
            case .mismatch: return "Проверочные коды не совпадают. Перенос отменён."
            }
        }
    }
    struct Request: Codable {
        let nonce: Data
        let receiver: Data
        let issued: UInt64
        var binding: Data {
            var bytes = Data("spyder.wallet.transfer.request.v1\0".utf8) + nonce + receiver
            bytes.append(withUnsafeBytes(of: issued.bigEndian) { Data($0) })
            return bytes
        }
        var digest: Data { WalletQRTransfer.hash(binding) }
        func validate(now: UInt64) throws {
            guard nonce.count == 32, receiver.count == 32 else { throw Failure.invalid }
            if issued > now {
                guard issued - now <= 30 else { throw Failure.expired }
            } else {
                guard now - issued < WalletQRTransfer.lifetime else { throw Failure.expired }
            }
        }
    }
    struct Response: Codable {
        let requestHash: Data
        let sender: Data
        let sealed: Data
        var header: Data { Data("spyder.wallet.transfer.response.v1\0".utf8) + requestHash + sender }
        var confirmation: String { WalletQRTransfer.fingerprint(header + sealed) }
    }
    struct Offer {
        let code: String
        let confirmation: String
    }
    final class Session {
        private let privateKey: Curve25519.KeyAgreement.PrivateKey
        private let request: Request
        let code: String
        let verification: String
        private var consumed = false
        init() throws {
            let key = Curve25519.KeyAgreement.PrivateKey()
            let nonce = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            let value = Request(nonce: nonce, receiver: key.publicKey.rawRepresentation, issued: WalletQRTransfer.now())
            privateKey = key; request = value
            code = try WalletQRTransfer.encode(value, prefix: WalletQRTransfer.requestPrefix)
            verification = WalletQRTransfer.fingerprint(value.binding)
        }
        func recover(responseCode: String, confirmation: String) throws -> String {
            guard !consumed else { throw Failure.invalid }
            try request.validate(now: WalletQRTransfer.now())
            let response = try WalletQRTransfer.decode(Response.self, responseCode, prefix: WalletQRTransfer.responsePrefix)
            guard response.requestHash == request.digest, response.sender.count == 32,
                  response.sealed.count <= 1024, response.confirmation == confirmation.uppercased() else { throw Failure.mismatch }
            let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: response.sender)
            let key = try WalletQRTransfer.key(privateKey, peer: peer, digest: request.digest, sender: response.sender)
            let clear = try AES.GCM.open(AES.GCM.SealedBox(combined: response.sealed), using: key, authenticating: response.header)
            guard let phrase = String(data: clear, encoding: .utf8) else { throw Failure.invalid }
            let canonical = try WalletVault.canonicalPhrase(phrase)
            consumed = true
            return canonical
        }
    }
    static func validateRequest(_ code: String, confirmation: String) throws -> Request {
        let request = try decode(Request.self, code, prefix: requestPrefix)
        try request.validate(now: now())
        guard fingerprint(request.binding) == confirmation.uppercased() else { throw Failure.mismatch }
        _ = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: request.receiver)
        return request
    }
    static func issue(request: Request, phrase: String) throws -> Offer {
        try request.validate(now: now())
        let canonical = try WalletVault.canonicalPhrase(phrase)
        let sender = Curve25519.KeyAgreement.PrivateKey()
        let publicKey = sender.publicKey.rawRepresentation
        let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: request.receiver)
        let key = try Self.key(sender, peer: peer, digest: request.digest, sender: publicKey)
        let draft = Response(requestHash: request.digest, sender: publicKey, sealed: Data())
        guard let sealed = try AES.GCM.seal(Data(canonical.utf8), using: key, authenticating: draft.header).combined else { throw Failure.invalid }
        let response = Response(requestHash: request.digest, sender: publicKey, sealed: sealed)
        return Offer(code: try encode(response, prefix: responsePrefix), confirmation: response.confirmation)
    }
    private static func now() -> UInt64 { UInt64(max(0, Date().timeIntervalSince1970)) }
    private static func hash(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }
    private static func fingerprint(_ data: Data) -> String { hash(data).prefix(8).map { String(format: "%02X", $0) }.joined() }
    private static func key(_ local: Curve25519.KeyAgreement.PrivateKey, peer: Curve25519.KeyAgreement.PublicKey, digest: Data, sender: Data) throws -> SymmetricKey {
        try local.sharedSecretFromKeyAgreement(with: peer).hkdfDerivedSymmetricKey(using: SHA256.self, salt: digest,
            sharedInfo: Data("spyder.wallet.transfer.aead.v1\0".utf8) + sender, outputByteCount: 32)
    }
    private static func encode<T: Encodable>(_ value: T, prefix: String) throws -> String { prefix + (try JSONEncoder().encode(value)).base64EncodedString() }
    private static func decode<T: Decodable>(_ type: T.Type, _ code: String, prefix: String) throws -> T {
        guard code.utf8.count <= 2048, code.hasPrefix(prefix),
              let bytes = Data(base64Encoded: String(code.dropFirst(prefix.count))), bytes.count <= 1536 else { throw Failure.invalid }
        return try JSONDecoder().decode(type, from: bytes)
    }
}
