import Foundation
import CoreFoundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct WalletTronBalance: Sendable {
    let trx: UInt64
    let usdt: UInt64
    let energy: UInt64
    let bandwidth: UInt64
    let activated: Bool
}

@MainActor
struct WalletTronRPC {
    // The only production endpoint. No API key or Cloudflare dependency. Rate limits fail closed.
    private let root = "https://api.trongrid.io"
    private static let genesis = "00000000000000001ebf88508a03865c71d452e25f4d51194196a1d22b6653dc"
    private let transport: (@MainActor (String, [String: Any]) async throws -> [String: Any])?
    init(transport: (@MainActor (String, [String: Any]) async throws -> [String: Any])? = nil) { self.transport = transport }

    private func post(_ path: String, _ body: [String: Any] = [:]) async throws -> [String: Any] {
        let result: [String: Any]
        if let transport { result = try await transport(path, body) }
        else {
            guard let url = URL(string: root + path) else { throw WalletTronError.rpc }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 15; config.timeoutIntervalForResource = 20
            let session = URLSession(configuration: config, delegate: WalletTronNoRedirect(), delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.url == url, (200..<300).contains(http.statusCode), data.count < 8_000_000,
                  let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw WalletTronError.rpc }
            result = object
        }
        guard result["Error"] == nil, result["error"] == nil else { throw WalletTronError.rpc }
        return result
    }
    private func uint(_ input: Any?, defaultZero: Bool = false) throws -> UInt64 {
        if input == nil, defaultZero { return 0 }
        guard let n = input as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              let v = UInt64(n.stringValue), v <= UInt64(Int64.max) else { throw WalletTronError.rpc }
        return v
    }
    private func yes(_ value: Any?) -> Bool {
        guard let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return false }
        return n.boolValue
    }
    func checkNetwork() async throws {
        let data = try await post("/wallet/getblockbynum", ["num": 0])
        guard (data["blockID"] as? String)?.lowercased() == Self.genesis else { throw WalletTronError.network }
    }
    private func account(_ address: String) async throws -> (UInt64, Bool) {
        guard let expected = WalletTronAddress.payload(address) else { throw WalletTronError.invalid }
        let result = try await post("/wallet/getaccount", ["address": address, "visible": true])
        if result.isEmpty { return (0, false) }
        guard let actual = result["address"] as? String,
              WalletTronAddress.payload(actual) == expected else { throw WalletTronError.rpc }
        return (try uint(result["balance"], defaultZero: true), true)
    }
    private func available(_ address: String) async throws -> (UInt64, UInt64, UInt64) {
        let r = try await post("/wallet/getaccountresource", ["address": address, "visible": true])
        guard !r.isEmpty else { throw WalletTronError.rpc }
        func remaining(_ limit: String, _ used: String) throws -> UInt64 {
            let cap = try uint(r[limit], defaultZero: true), consumed = try uint(r[used], defaultZero: true)
            return cap > consumed ? cap-consumed : 0
        }
        return (try remaining("EnergyLimit", "EnergyUsed"), try remaining("NetLimit", "NetUsed"), try remaining("freeNetLimit", "freeNetUsed"))
    }
    private func constant(owner: String, selector: String, parameter: Data) async throws -> [String: Any] {
        let result = try await post("/wallet/triggerconstantcontract", ["owner_address": owner, "contract_address": WalletTronAddress.usdt,
            "function_selector": selector, "parameter": WalletTronBytes.hex(parameter), "visible": true])
        guard let status = result["result"] as? [String: Any], yes(status["result"]) else { throw WalletTronError.simulation }
        return result
    }
    private func tokenBalance(_ address: String) async throws -> UInt64 {
        let response = try await constant(owner: address, selector: "balanceOf(address)", parameter: WalletTronAddress.abiAddress(address))
        guard let values = response["constant_result"] as? [String], values.count == 1 else { throw WalletTronError.rpc }
        return try WalletTronBytes.abiNumber(values[0])
    }
    func balance(_ address: String) async throws -> WalletTronBalance {
        try await checkNetwork()
        let (trx, active) = try await account(address)
        let token = try await tokenBalance(address)
        let resources = active ? try await available(address) : (0,0,0)
        return .init(trx: trx, usdt: token, energy: resources.0, bandwidth: max(resources.1, resources.2), activated: active)
    }
    private func parameters() async throws -> [String: UInt64] {
        let data = try await post("/wallet/getchainparameters")
        guard let entries = data["chainParameter"] as? [[String: Any]] else { throw WalletTronError.rpc }
        let keys = Set(["getTransactionFee", "getEnergyFee", "getCreateAccountFee", "getCreateNewAccountFeeInSystemContract", "getCreateNewAccountBandwidthRate"])
        var result = [String: UInt64]()
        for item in entries {
            guard let key = item["key"] as? String, keys.contains(key) else { continue }
            guard result[key] == nil else { throw WalletTronError.rpc }
            result[key] = try uint(item["value"])
        }
        guard Set(result.keys) == keys, let byte = result["getTransactionFee"], (1...100_000).contains(byte),
              let energy = result["getEnergyFee"], (1...100_000).contains(energy),
              let rate = result["getCreateNewAccountBandwidthRate"], (1...100).contains(rate),
              result["getCreateAccountFee"]! <= 100_000_000, result["getCreateNewAccountFeeInSystemContract"]! <= 100_000_000 else { throw WalletTronError.fee }
        return result
    }
    private func reference(now: UInt64) async throws -> Data {
        let result = try await post("/wallet/getnowblock")
        guard let id = result["blockID"] as? String, let bytes = WalletTronBytes.decode(id, count: 32),
              let header = result["block_header"] as? [String: Any], let raw = header["raw_data"] as? [String: Any] else { throw WalletTronError.rpc }
        let time = try uint(raw["timestamp"]), number = try uint(raw["number"])
        guard number > 0, bytes.prefix(8).reduce(UInt64(0), { ($0 << 8) | UInt64($1) }) == number,
              time <= now + 5_000, now <= time + 90_000 else { throw WalletTronError.expired }
        return bytes
    }
    func quote(asset: WalletTronAsset, sender: String, recipient: String, amount: UInt64) async throws -> WalletTronQuote {
        guard WalletTronAddress.payload(sender) != nil, WalletTronAddress.validRecipient(recipient), sender != recipient, amount > 0, amount <= UInt64(Int64.max) else { throw WalletTronError.invalid }
        try await checkNetwork()
        let (trx, active) = try await account(sender)
        guard active else { throw WalletTronError.funds }
        let resources = try await available(sender)
        let prices = try await parameters()
        let energyPrice = prices["getEnergyFee"]!, bytePrice = prices["getTransactionFee"]!
        var energy: UInt64 = 0, feeLimit: UInt64 = 0, activationFee: UInt64 = 0, newAccount = false
        if asset == .usdt {
            guard try await tokenBalance(sender) >= amount else { throw WalletTronError.funds }
            let simulation = try await constant(owner: sender, selector: "transfer(address,uint256)", parameter: WalletTronAddress.abiAddress(recipient) + WalletTronBytes.abiWord(amount))
            guard let results = simulation["constant_result"] as? [String], results.count == 1,
                  results[0].isEmpty || (try? WalletTronBytes.abiNumber(results[0])) == 1 else { throw WalletTronError.simulation }
            energy = try uint(simulation["energy_used"])
            guard (1...10_000_000).contains(energy) else { throw WalletTronError.fee }
            // 30% headroom. fee_limit is total caller Energy budget, not net TRX burn.
            feeLimit = ((energy * 13 + 9) / 10) * energyPrice
            guard feeLimit <= 100_000_000 else { throw WalletTronError.fee }
        } else {
            let (_, recipientActive) = try await account(recipient)
            newAccount = !recipientActive
            if newAccount { activationFee = prices["getCreateNewAccountFeeInSystemContract"]! }
        }
        let now = UInt64(Date().timeIntervalSince1970 * 1000)
        let block = try await reference(now: now)
        let expiry = now + 120_000
        let raw = try WalletTronWire.raw(asset: asset, sender: sender, recipient: recipient, amount: amount, blockID: block, timestamp: now, expiration: expiry, feeLimit: feeLimit)
        // Include signed protobuf length plus standard 64-byte execution-result allowance.
        let bandwidth = UInt64(try WalletTronWire.signed(raw: raw, signature: Data(repeating: 0, count: 65)).count + 64)
        let net = max(resources.1, resources.2)
        let bandwidthCost = bandwidth * bytePrice
        let estimatedBandwidth: UInt64
        let reserveBandwidth: UInt64
        if newAccount {
            let required = bandwidth * prices["getCreateNewAccountBandwidthRate"]!
            let fixed = prices["getCreateAccountFee"]!
            estimatedBandwidth = resources.1 >= required ? 0 : fixed
            reserveBandwidth = max(fixed, bandwidthCost)
        } else {
            estimatedBandwidth = net >= bandwidth ? 0 : bandwidthCost
            reserveBandwidth = bandwidthCost
        }
        let estimatedEnergy = energy > resources.0 ? (energy-resources.0)*energyPrice : 0
        let reserve = feeLimit + reserveBandwidth + activationFee
        guard reserve <= 100_000_000, trx >= reserve, asset != .trx || trx-reserve >= amount else { throw WalletTronError.funds }
        return .init(asset: asset, sender: sender, recipient: recipient, amount: amount, blockID: block, timestamp: now, expiration: expiry,
                     energy: energy, energyAvailable: resources.0, bandwidth: bandwidth, bandwidthAvailable: newAccount ? resources.1 : net,
                     estimatedFee: estimatedEnergy+estimatedBandwidth+activationFee, reserve: reserve, feeLimit: feeLimit, activationFee: activationFee)
    }
    // The caller must atomically persist the locally computed txID before invoking this method.
    func publish(signed: Data, txID: String) async throws -> Bool {
        try WalletTronWire.validateEnvelope(signed, txID: txID)
        let reply = try await post("/wallet/broadcasthex", ["transaction": WalletTronBytes.hex(signed)])
        guard yes(reply["result"]) else { return false }
        // Some gateways omit txid. Treat as unknown, never create another transaction.
        return (reply["txid"] as? String)?.lowercased() == txID
    }
    func status(_ record: WalletTronRecord) async throws -> WalletTronRecord.State {
        try await checkNetwork()
        let tx = try await post("/walletsolidity/gettransactionbyid", ["value": record.id])
        if tx.isEmpty { return record.state }
        guard (tx["txID"] as? String)?.lowercased() == record.id,
              let hex = tx["raw_data_hex"] as? String, let bytes = WalletTronBytes.decode(hex),
              WalletTronBytes.hex(WalletTronHash.sha256(bytes)) == record.id,
              let ret = tx["ret"] as? [[String: Any]], ret.count == 1, let outcome = ret[0]["contractRet"] as? String else { throw WalletTronError.rpc }
        let info = try await post("/walletsolidity/gettransactioninfobyid", ["value": record.id])
        if info.isEmpty { return record.state }
        guard (info["id"] as? String)?.lowercased() == record.id, try uint(info["blockNumber"]) > 0 else { throw WalletTronError.rpc }
        let knownFailure = Set(["REVERT", "BAD_JUMP_DESTINATION", "OUT_OF_MEMORY", "PRECOMPILED_CONTRACT", "STACK_TOO_SMALL", "STACK_TOO_LARGE", "ILLEGAL_OPERATION", "STACK_OVERFLOW", "OUT_OF_ENERGY", "OUT_OF_TIME", "JVM_STACK_OVER_FLOW", "UNKNOWN", "TRANSFER_FAILED", "INVALID_CODE"])
        let execution = info["result"] as? String
        guard info["result"] == nil || execution == "FAILED" || execution == "SUCESS" || execution == "SUCCESS" else { throw WalletTronError.rpc }
        if outcome != "SUCCESS" {
            guard knownFailure.contains(outcome), execution == "FAILED" else { throw WalletTronError.rpc }
            return .failed
        }
        guard execution != "FAILED" else { throw WalletTronError.rpc }
        if record.asset == .usdt {
            guard let receipt = info["receipt"] as? [String: Any], (receipt["result"] as? String) == "SUCCESS",
                  let logs = info["log"] as? [[String: Any]], let contract = WalletTronAddress.payload(WalletTronAddress.usdt) else { throw WalletTronError.rpc }
            let from = WalletTronBytes.hex(try WalletTronAddress.abiAddress(record.sender))
            let to = WalletTronBytes.hex(try WalletTronAddress.abiAddress(record.recipient))
            let value = WalletTronBytes.hex(WalletTronBytes.abiWord(record.amount))
            let matches = logs.filter { log in
                guard let addr = (log["address"] as? String)?.lowercased(), addr == WalletTronBytes.hex(Data(contract.dropFirst())),
                      let topics = log["topics"] as? [String], topics.count == 3 else { return false }
                return topics.map { $0.lowercased() } == ["ddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef", from, to] && (log["data"] as? String)?.lowercased() == value
            }
            guard matches.count == 1 else { throw WalletTronError.rpc }
        }
        return .confirmed
    }
}

private final class WalletTronNoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
}
