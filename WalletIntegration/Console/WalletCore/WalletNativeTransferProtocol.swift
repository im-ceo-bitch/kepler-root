import Foundation

enum WalletNativeError: LocalizedError {
    case invalid, funds, rpc, network, fee, expired, signature, pending, journal
    var errorDescription: String? {
        switch self {
        case .invalid: return "Некорректные или неподдерживаемые реквизиты."
        case .funds: return "Недостаточно подтверждённых средств для суммы и комиссии."
        case .rpc: return "Не удалось согласовать данные сетевых узлов."
        case .network: return "Не подтверждена основная сеть."
        case .fee: return "Не удалось безопасно оценить комиссию."
        case .expired: return "Расчёт устарел. Подготовьте перевод снова."
        case .signature: return "Подпись или адрес не соответствует кошельку."
        case .pending: return "Есть незавершённый перевод. Не повторяйте его."
        case .journal: return "Не удалось безопасно сохранить или прочитать журнал."
        }
    }
}

enum WalletNativeKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case btc = "BTC", sol = "SOL", spl = "SPL"
    var id: String { rawValue }
    var chain: SpyderChain { self == .btc ? .bitcoin : .solana }
    var feeTicker: String { self == .btc ? "BTC" : "SOL" }
    var feeDecimals: Int { self == .btc ? 8 : 9 }
    var network: String { self == .btc ? "Bitcoin" : "Solana" }
}

enum WalletNativeBytes {
    static func amount(_ value: String, decimals: Int) throws -> UInt64 {
        guard (0...18).contains(decimals) else { throw WalletNativeError.invalid }
        let s = value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard s.utf8.count <= 40, s.range(of: "^[0-9]+(\\.[0-9]+)?$", options: .regularExpression) != nil else { throw WalletNativeError.invalid }
        let p = s.split(separator: "."), fraction = p.count == 2 ? String(p[1]) : ""
        guard fraction.count <= decimals, let n = UInt64(String(p[0]) + fraction + String(repeating: "0", count: decimals-fraction.count)), n > 0 else { throw WalletNativeError.invalid }
        return n
    }
    static func display(_ n: UInt64, decimals: Int) -> String {
        guard decimals > 0, decimals <= 18 else { return String(n) }
        let s = String(n), padded = String(repeating: "0", count: max(0, decimals+1-s.count)) + s
        let tail = String(padded.suffix(decimals).reversed().drop(while: { $0 == "0" }).reversed())
        return String(padded.dropLast(decimals)) + (tail.isEmpty ? "" : "." + tail)
    }
    static func le<T: FixedWidthInteger>(_ n: T) -> Data { var v = n.littleEndian; return withUnsafeBytes(of: &v) { Data($0) } }
    static func compact(_ n: Int) -> Data { n < 253 ? Data([UInt8(n)]) : Data([253]) + le(UInt16(n)) } // bounded by transaction limits
    static func varBytes(_ data: Data) -> Data { compact(data.count) + data }
    static func doubleSHA(_ d: Data) -> Data { WalletTronHash.sha256(WalletTronHash.sha256(d)) }
    static func base58(_ data: Data) -> String {
        let alphabet = Array("123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz")
        var digits = [Int]()
        for byte in data {
            var carry = Int(byte)
            for i in digits.indices { let v = digits[i]*256+carry; digits[i] = v%58; carry = v/58 }
            while carry > 0 { digits.append(carry%58); carry /= 58 }
        }
        return String(repeating: "1", count: data.prefix(while: { $0 == 0 }).count) + String(digits.reversed().map { alphabet[$0] })
    }
    static func solKey(_ s: String) throws -> Data {
        guard let d = WalletAddressValidator.decodeBase58(s), d.count == 32 else { throw WalletNativeError.invalid }
        return Data(d)
    }
    static func btcScript(_ s: String) throws -> Data {
        // Legacy P2PKH / P2SH destinations: Base58Check, mainnet version only.
        if s.hasPrefix("1") || s.hasPrefix("3") {
            guard let decoded = WalletAddressValidator.decodeBase58(s), decoded.count == 25 else { throw WalletNativeError.invalid }
            let body = Data(decoded.prefix(21)), checksum = Data(decoded.suffix(4))
            guard Data(doubleSHA(body).prefix(4)) == checksum else { throw WalletNativeError.invalid }
            let payload = Data(body.dropFirst())
            if body.first == 0 { return Data([0x76,0xa9,0x14]) + payload + Data([0x88,0xac]) }
            if body.first == 5 { return Data([0xa9,0x14]) + payload + Data([0x87]) }
            throw WalletNativeError.invalid
        }
        guard WalletAddressValidator.check(s, for: .bitcoin) == .valid else { throw WalletNativeError.invalid }
        let alphabet = Array("qpzry9x8gf2tvdw0s3jn54khce6mua7l")
        let digits = s.lowercased().dropFirst(3).compactMap { alphabet.firstIndex(of: $0) }
        guard let v = digits.first, let payload = WalletAddressValidator.convertFiveToEight(Array(digits.dropFirst().dropLast(6))),
              (v == 0 && (payload.count == 20 || payload.count == 32)) || (v == 1 && payload.count == 32) else { throw WalletNativeError.invalid }
        return Data([v == 0 ? 0 : 0x51, UInt8(payload.count)] + payload)
    }
    static func recipient(_ raw: String, kind: WalletNativeKind) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .btc { return (try? btcScript(s)) == nil ? nil : (s.lowercased().hasPrefix("bc1") ? s.lowercased() : s) }
        guard let bytes = try? solKey(s), bytes.contains(where: { $0 != 0 }) else { return nil }; return s
    }
    // Convert verified compact ECDSA signature to strict DER + SIGHASH_ALL.
    static func der(_ sig: Data) throws -> Data {
        guard sig.count == 65, let parity = sig.last, parity <= 1 else { throw WalletNativeError.signature }
        let halfOrder = WalletTronBytes.decode("7fffffffffffffffffffffffffffffff5d576e7357a4501ddfe92f46681b20a0", count: 32)!
        let s = Data(sig[32..<64]); guard !halfOrder.lexicographicallyPrecedes(s) else { throw WalletNativeError.signature }
        func integer(_ d: Data) throws -> Data {
            var b = Data(d.drop(while: { $0 == 0 })); guard let first = b.first else { throw WalletNativeError.signature }
            if first >= 128 { b.insert(0, at: 0) }; return Data([2, UInt8(b.count)]) + b
        }
        let body = try integer(Data(sig.prefix(32))) + integer(s)
        return Data([0x30, UInt8(body.count)]) + body + Data([1])
    }
}

struct WalletBTCInput: Codable, Equatable, Sendable {
    let txid: String; let vout: UInt32; let value: UInt64
    var id: String { txid + ":" + String(vout) }
    var outpoint: Data { Data(WalletTronBytes.decode(txid, count: 32)!.reversed()) + WalletNativeBytes.le(vout) }
}

struct WalletBTCPlan: Sendable {
    let sender: String; let recipient: String; let amount: UInt64; let inputs: [WalletBTCInput]; let fee: UInt64; let change: UInt64
    static let maxMoney: UInt64 = 2_100_000_000_000_000
    static let maxFee: UInt64 = 500_000
    static let dust: UInt64 = 546 // conservative for supported output scripts
    static func prepare(sender: String, recipient: String, amount: UInt64, available: [WalletBTCInput], rate: UInt64) throws -> Self {
        let source = try WalletNativeBytes.btcScript(sender), dest = try WalletNativeBytes.btcScript(recipient)
        guard source.count == 22, source.prefix(2) == Data([0,20]), source != dest, (dust...maxMoney).contains(amount), (1...500).contains(rate), available.count <= 5000,
              Set(available.map(\.id)).count == available.count, available.allSatisfy({ WalletTronBytes.decode($0.txid, count: 32) != nil && $0.txid == $0.txid.lowercased() && (1...maxMoney).contains($0.value) }) else { throw WalletNativeError.invalid }
        var picked = [WalletBTCInput](), total: UInt64 = 0
        for i in available.sorted(by: { $0.value == $1.value ? $0.id < $1.id : $0.value > $1.value }).prefix(32) {
            guard total <= maxMoney-i.value else { throw WalletNativeError.invalid }; total += i.value; picked.append(i)
            let f0 = rate * UInt64(12 + 69*picked.count + 9 + dest.count)
            let f1 = f0 + rate * UInt64(9 + source.count)
            guard total >= amount, total-amount >= f0 else { continue }
            let remainder = total-amount
            let change = remainder >= f1+dust ? remainder-f1 : 0
            // Do not burn an arbitrary remainder when adding change is uneconomical.
            let fee = remainder-change
            guard fee <= maxFee, fee <= f1+dust else { throw WalletNativeError.fee }
            return .init(sender: sender, recipient: recipient, amount: amount, inputs: picked, fee: fee, change: change)
        }
        throw WalletNativeError.funds
    }
    var sequence: Data { WalletNativeBytes.le(UInt32.max) }
    var version: Data { WalletNativeBytes.le(UInt32(2)) }
    var locktime: Data { WalletNativeBytes.le(UInt32(0)) }
    func outputBytes() throws -> [Data] {
        let output = WalletNativeBytes.le(amount) + WalletNativeBytes.varBytes(try WalletNativeBytes.btcScript(recipient))
        if change == 0 { return [output] }
        return [output, WalletNativeBytes.le(change) + WalletNativeBytes.varBytes(try WalletNativeBytes.btcScript(sender))]
    }
    func body() throws -> Data {
        let ins = inputs.reduce(into: Data()) { $0 += $1.outpoint + Data([0]) + sequence }
        let outs = try outputBytes()
        return WalletNativeBytes.compact(inputs.count) + ins + WalletNativeBytes.compact(outs.count) + outs.reduce(Data(), +)
    }
    func txID() throws -> String { WalletTronBytes.hex(Data(WalletNativeBytes.doubleSHA(version + (try body()) + locktime).reversed())) }
    func digest(index: Int) throws -> Data {
        guard inputs.indices.contains(index) else { throw WalletNativeError.invalid }
        let hash = WalletNativeBytes.doubleSHA(inputs.reduce(into: Data()) { $0 += $1.outpoint })
        let seq = WalletNativeBytes.doubleSHA(inputs.reduce(into: Data()) { data, _ in data += sequence })
        let script = Data([0x76,0xa9,0x14]) + Data(try WalletNativeBytes.btcScript(sender).dropFirst(2)) + Data([0x88,0xac])
        let outHash = WalletNativeBytes.doubleSHA(try outputBytes().reduce(Data(), +))
        var pre = version + hash + seq + inputs[index].outpoint
        pre += WalletNativeBytes.varBytes(script) + WalletNativeBytes.le(inputs[index].value) + sequence
        pre += outHash + locktime + WalletNativeBytes.le(UInt32(1))
        return WalletNativeBytes.doubleSHA(pre)
    }
    func signed(publicKey: Data, signatures: [Data]) throws -> Data {
        guard publicKey.count == 33, signatures.count == inputs.count else { throw WalletNativeError.signature }
        var witness = Data()
        for s in signatures { witness += Data([2]) + WalletNativeBytes.varBytes(try WalletNativeBytes.der(s)) + WalletNativeBytes.varBytes(publicKey) }
        return version + Data([0,1]) + (try body()) + witness + locktime
    }
}

struct WalletSolToken: Codable, Equatable, Sendable {
    let account: String; let owner: String; let mint: String; let decimals: Int; let balance: UInt64
}
struct WalletSolPlan: Sendable {
    static let system = "11111111111111111111111111111111"
    static let token = "TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA"
    let sender: String; let recipient: String; let amount: UInt64; let blockhash: String; let lastHeight: UInt64
    let source: WalletSolToken?; let destination: WalletSolToken?
    func message() throws -> Data {
        guard amount > 0, lastHeight > 0, sender != recipient, WalletNativeBytes.recipient(recipient, kind: .sol) != nil else { throw WalletNativeError.invalid }
        let from = try WalletNativeBytes.solKey(sender), to = try WalletNativeBytes.solKey(recipient), block = try WalletNativeBytes.solKey(blockhash)
        guard block.contains(where: { $0 != 0 }), from.contains(where: { $0 != 0 }) else { throw WalletNativeError.invalid }
        if let source, let destination {
            guard source.owner == sender, destination.owner == recipient, source.mint == destination.mint,
                  source.decimals == destination.decimals, (0...18).contains(source.decimals), source.balance >= amount else { throw WalletNativeError.invalid }
            let keys = [from, try WalletNativeBytes.solKey(source.account), try WalletNativeBytes.solKey(destination.account), try WalletNativeBytes.solKey(source.mint), try WalletNativeBytes.solKey(Self.token)]
            guard Set(keys).count == keys.count, !keys.contains(to) else { throw WalletNativeError.invalid }
            let data = Data([12]) + WalletNativeBytes.le(amount) + Data([UInt8(source.decimals)]) // TransferChecked
            return Data([1,0,2,5]) + keys.reduce(Data(), +) + block + Data([1,4,4,1,3,2,0,10]) + data
        }
        guard source == nil, destination == nil, recipient != Self.token else { throw WalletNativeError.invalid }
        let data = WalletNativeBytes.le(UInt32(2)) + WalletNativeBytes.le(amount)
        return Data([1,0,1,3]) + from + to + (try WalletNativeBytes.solKey(Self.system)) + block + Data([1,2,2,0,1,12]) + data
    }
    func transaction(signature: Data) throws -> Data {
        guard signature.count == 64 else { throw WalletNativeError.signature }
        return Data([1]) + signature + (try message())
    }
}

struct WalletNativeQuote: Sendable {
    let kind: WalletNativeKind; let sender: String; let recipient: String; let amount: UInt64; let decimals: Int; let fee: UInt64
    let btc: WalletBTCPlan?; let sol: WalletSolPlan?; let created: Date
    var mint: String? { sol?.source?.mint }
    func fresh(now: Date = Date()) throws {
        let age = now.timeIntervalSince(created)
        guard age >= 0, age <= (kind == .btc ? 90 : 45) else { throw WalletNativeError.expired }
        switch kind {
        case .btc: guard let btc, sol == nil, btc.sender == sender, btc.recipient == recipient, btc.amount == amount, btc.fee == fee, decimals == 8 else { throw WalletNativeError.invalid }
        case .sol, .spl:
            guard let sol, btc == nil, sol.sender == sender, sol.recipient == recipient, sol.amount == amount, fee > 0, fee <= 100_000,
                  (kind == .sol ? sol.source == nil && decimals == 9 : sol.source?.decimals == decimals) else { throw WalletNativeError.invalid }
            _ = try sol.message()
        }
    }
}
