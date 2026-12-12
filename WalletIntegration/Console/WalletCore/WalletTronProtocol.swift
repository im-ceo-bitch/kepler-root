import Foundation

// TRON Mainnet only. All amounts are exact integer sun / token base units (6 decimals).
enum WalletTronError: LocalizedError {
    case invalid, rpc, network, funds, simulation, fee, expired, signature, journal, pending
    var errorDescription: String? {
        switch self {
        case .invalid: return "Некорректный адрес или сумма TRON."
        case .rpc: return "TRON RPC: ответ недоступен или не прошёл проверку."
        case .network: return "Провайдер не подтвердил TRON Mainnet."
        case .funds: return "Недостаточно TRX или USDT для суммы и резерва комиссии."
        case .simulation: return "Симуляция USDT не подтверждена. Перевод остановлен."
        case .fee: return "Не удалось безопасно оценить комиссию TRON."
        case .expired: return "Расчёт устарел. Проверьте реквизиты заново."
        case .signature: return "Подпись не соответствует выбранному кошельку."
        case .journal: return "Не удалось безопасно открыть или сохранить журнал TRON."
        case .pending: return "Предыдущий перевод ещё не подтверждён. Проверьте его статус."
        }
    }
}

enum WalletTronAsset: String, CaseIterable, Identifiable, Codable, Sendable {
    case trx = "TRX", usdt = "USDT"
    var id: String { rawValue }
    var label: String { self == .trx ? "TRX · TRON" : "USDT · TRC-20" }
}

enum WalletTronBytes {
    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
    static func decode(_ value: String, count: Int? = nil) -> Data? {
        let bytes = Array(value.utf8)
        guard bytes.count <= 4096, bytes.count.isMultiple(of: 2), count == nil || bytes.count == count! * 2 else { return nil }
        func nibble(_ b: UInt8) -> UInt8? {
            switch b { case 48...57: return b - 48; case 65...70: return b - 55; case 97...102: return b - 87; default: return nil }
        }
        var result = Data()
        for i in stride(from: 0, to: bytes.count, by: 2) {
            guard let a = nibble(bytes[i]), let b = nibble(bytes[i+1]) else { return nil }
            result.append(a << 4 | b)
        }
        return result
    }
    static func amount(_ text: String) throws -> UInt64 {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard value.range(of: "^[0-9]{1,12}(\\.[0-9]{1,6})?$", options: .regularExpression) != nil else { throw WalletTronError.invalid }
        let parts = value.split(separator: ".")
        let fraction = parts.count == 2 ? String(parts[1]) : ""
        guard let units = UInt64(String(parts[0]) + fraction + String(repeating: "0", count: 6-fraction.count)), units > 0, units <= UInt64(Int64.max) else { throw WalletTronError.invalid }
        return units
    }
    static func display(_ units: UInt64) -> String {
        let fraction = String(format: "%06llu", units % 1_000_000)
        let trimmed = String(fraction.reversed().drop(while: { $0 == "0" }).reversed())
        return String(units / 1_000_000) + (trimmed.isEmpty ? "" : "." + trimmed)
    }
    static func abiWord(_ units: UInt64) -> Data {
        var be = units.bigEndian
        return Data(repeating: 0, count: 24) + withUnsafeBytes(of: &be) { Data($0) }
    }
    static func abiNumber(_ hex: String) throws -> UInt64 {
        guard let d = decode(hex, count: 32), d.prefix(24).allSatisfy({ $0 == 0 }) else { throw WalletTronError.rpc }
        return d.suffix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }
}

enum WalletTronAddress {
    static let usdt = "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t"
    private static let alphabet = Array("123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz".utf8)
    static func payload(_ text: String) -> Data? {
        guard text.utf8.count == 34, text.first == "T" else { return nil }
        var decoded = [UInt8]()
        for c in text.utf8 {
            guard let digit = alphabet.firstIndex(of: c) else { return nil }
            var carry = digit
            for i in decoded.indices.reversed() {
                let n = Int(decoded[i])*58 + carry; decoded[i] = UInt8(n & 255); carry = n >> 8
            }
            while carry > 0 { decoded.insert(UInt8(carry & 255), at: 0); carry >>= 8 }
        }
        guard decoded.count == 25, decoded.first == 0x41 else { return nil }
        let body = Data(decoded.prefix(21))
        let checksum = WalletTronHash.sha256(WalletTronHash.sha256(body)).prefix(4)
        guard Data(decoded.suffix(4)) == checksum else { return nil }
        return body
    }
    static func validRecipient(_ value: String) -> Bool {
        guard let body = payload(value) else { return false }
        return !body.dropFirst().allSatisfy { $0 == 0 } && value != usdt
    }
    static func qr(_ value: String) -> String? {
        let address = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return validRecipient(address) ? address : nil
    }
    static func abiAddress(_ value: String) throws -> Data {
        guard let bytes = payload(value) else { throw WalletTronError.invalid }
        return Data(repeating: 0, count: 12) + bytes.dropFirst()
    }
}

// Minimal canonical protobuf encoder. The RPC never supplies bytes to be signed.
// Official protocol: Transaction.raw, Contract, Any, TransferContract, TriggerSmartContract.
enum WalletTronWire {
    static func varint(_ value: UInt64) -> Data {
        var x = value; var out = Data()
        while x >= 128 { out.append(UInt8(x & 127) | 128); x >>= 7 }
        out.append(UInt8(x)); return out
    }
    static func number(_ field: UInt64, _ value: UInt64) -> Data { varint(field << 3) + varint(value) }
    static func bytes(_ field: UInt64, _ value: Data) -> Data { varint((field << 3) | 2) + varint(UInt64(value.count)) + value }
    static func transferData(recipient: String, amount: UInt64) throws -> Data {
        Data([0xa9, 0x05, 0x9c, 0xbb]) + (try WalletTronAddress.abiAddress(recipient)) + WalletTronBytes.abiWord(amount)
    }
    static func raw(asset: WalletTronAsset, sender: String, recipient: String, amount: UInt64,
                    blockID: Data, timestamp: UInt64, expiration: UInt64, feeLimit: UInt64) throws -> Data {
        guard let owner = WalletTronAddress.payload(sender), let target = WalletTronAddress.payload(recipient),
              WalletTronAddress.validRecipient(recipient), sender != recipient, amount > 0, amount <= UInt64(Int64.max),
              blockID.count == 32, timestamp > 0, expiration > timestamp, expiration - timestamp <= 120_000,
              (asset == .trx ? feeLimit == 0 : (feeLimit > 0 && feeLimit <= 100_000_000)) else { throw WalletTronError.invalid }
        let type: UInt64 = asset == .trx ? 1 : 31
        let name = asset == .trx ? "TransferContract" : "TriggerSmartContract"
        let parameter: Data
        if asset == .trx { parameter = bytes(1, owner) + bytes(2, target) + number(3, amount) }
        else {
            guard let contract = WalletTronAddress.payload(WalletTronAddress.usdt) else { throw WalletTronError.invalid }
            parameter = bytes(1, owner) + bytes(2, contract) + bytes(4, try transferData(recipient: recipient, amount: amount))
        }
        let any = bytes(1, Data(("type.googleapis.com/protocol." + name).utf8)) + bytes(2, parameter)
        let contract = number(1, type) + bytes(2, any)
        var result = bytes(1, Data(blockID[6..<8])) + bytes(4, Data(blockID[8..<16]))
        result += number(8, expiration); result += bytes(11, contract); result += number(14, timestamp)
        if feeLimit > 0 { result += number(18, feeLimit) }
        return result
    }
    // At publication, recheck canonical outer framing and locally derived txID.
    static func validateEnvelope(_ envelope: Data, txID: String) throws {
        let data = Array(envelope)
        guard data.count <= 600, data.first == 0x0a else { throw WalletTronError.signature }
        var index = 1, length = 0, shift = 0
        while true {
            guard index < data.count, shift <= 14 else { throw WalletTronError.signature }
            let byte = data[index]; index += 1
            length |= Int(byte & 127) << shift
            if byte < 128 { break }; shift += 7
        }
        guard (1...512).contains(length), index + length + 67 == data.count,
              data[index + length] == 0x12, data[index + length + 1] == 65 else { throw WalletTronError.signature }
        let raw = Data(data[index..<index+length]), sig = Data(data.suffix(65))
        guard try signed(raw: raw, signature: sig) == envelope,
              WalletTronBytes.hex(WalletTronHash.sha256(raw)) == txID else { throw WalletTronError.signature }
    }
    static func signed(raw: Data, signature: Data) throws -> Data {
        guard !raw.isEmpty, raw.count <= 512, signature.count == 65, let recovery = signature.last, recovery <= 1 else { throw WalletTronError.signature }
        return bytes(1, raw) + bytes(2, signature)
    }
}

struct WalletTronQuote: Sendable {
    let asset: WalletTronAsset
    let sender: String
    let recipient: String
    let amount: UInt64
    let blockID: Data
    let timestamp: UInt64
    let expiration: UInt64
    let energy: UInt64
    let energyAvailable: UInt64
    let bandwidth: UInt64
    let bandwidthAvailable: UInt64
    let estimatedFee: UInt64
    let reserve: UInt64
    let feeLimit: UInt64
    let activationFee: UInt64
    var raw: Data { get throws { try WalletTronWire.raw(asset: asset, sender: sender, recipient: recipient, amount: amount, blockID: blockID, timestamp: timestamp, expiration: expiration, feeLimit: feeLimit) } }
    func ensureFresh(now: Date = Date()) throws {
        let seconds = now.timeIntervalSince1970
        guard seconds.isFinite, seconds > 0, seconds < Double(Int64.max / 1000) else { throw WalletTronError.expired }
        let ms = UInt64(seconds * 1000)
        guard ms >= timestamp, ms - timestamp <= 45_000, expiration > ms, expiration - ms >= 15_000 else { throw WalletTronError.expired }
    }
}
