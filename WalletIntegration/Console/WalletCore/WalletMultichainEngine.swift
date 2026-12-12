import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Separate from Ethereum's existing chat/direct nonce journal. Never execute chain 1 here.
enum WalletMultiError: LocalizedError {
    case pending, unsupported, feeChanged, signature, journal, metadata
    var errorDescription: String? {
        switch self {
        case .pending: "Pending or uncertain transaction. Refresh its status; do not resend."
        case .unsupported: "This asset or network is not enabled for this transfer engine."
        case .feeChanged: "Network fees or nonce changed. Prepare a new quote."
        case .signature: "Local signature or transaction hash could not be verified."
        case .journal: "Transaction journal unavailable or invalid. Transfer blocked."
        case .metadata: "Token metadata is missing or inconsistent between providers."
        }
    }
}

extension WalletNetworkAsset {
    var multiValid: Bool {
        if isNative { return self == .native(network) }
        return WalletEVMUnits.isAddress(contract) && contract == contract.lowercased() && (0...36).contains(decimals) &&
            ticker.range(of: "^[A-Za-z0-9._-]{1,16}$", options: .regularExpression) != nil
    }
}

struct WalletMultiQuote: Equatable, Sendable {
    let asset: WalletNetworkAsset
    let sender: String; let recipient: String; let units: String
    let nonce: UInt64; let gas: UInt64; let price: UInt64
    let l1Fee: String; let operatorFee: String; let endpoint: String; let checkedAt: Date
    var fee: String { get throws { try WalletExactAmount.add(WalletExactAmount.add(WalletExactAmount.multiply(String(price), by: gas), l1Fee), operatorFee) } }
    var target: String { asset.isNative ? recipient : asset.contract }
    var value: String { asset.isNative ? units : "0" }
    var calldata: String { get throws { asset.isNative ? "0x" : try WalletEVMUnits.transferData(to: recipient, baseUnits: units) } }
    func fresh(now: Date = Date()) throws {
        let age = now.timeIntervalSince(checkedAt)
        guard age >= 0, age < 45 else { throw WalletExpansionError.stale }
        guard asset.multiValid, asset.network != .ethereum, asset.network.endpoints.contains(endpoint),
              WalletEVMUnits.isAddress(sender), WalletEVMUnits.isAddress(recipient), sender == sender.lowercased(), recipient == recipient.lowercased(), sender != recipient,
              WalletExactAmount.valid(units), units != "0", nonce <= 10_000_000_000,
              (21_000...10_000_000).contains(gas), (1...3_000_000_000_000).contains(price),
              WalletExactAmount.valid(l1Fee), WalletExactAmount.valid(operatorFee) else { throw WalletExpansionError.invalid }
        if asset.network != .base && asset.network != .optimism { guard l1Fee == "0", operatorFee == "0" else { throw WalletExpansionError.invalid } }
        _ = try fee
    }
    func permits(_ next: Self) throws {
        try fresh(); try next.fresh()
        guard asset == next.asset, sender == next.sender, recipient == next.recipient, units == next.units,
              nonce == next.nonce, gas >= next.gas, price >= next.price,
              WalletExactAmount.compare(l1Fee, next.l1Fee) >= 0,
              WalletExactAmount.compare(operatorFee, next.operatorFee) >= 0 else { throw WalletMultiError.feeChanged }
    }
}

/// EIP-155 legacy envelope, supported by the selected EVM chains. The complete payload is built locally.
/// No remote unsigned transaction or arbitrary calldata is accepted.
enum WalletMultiRLP {
    static func scalar(_ bytes: Data) -> Data { Data(bytes.drop(while: { $0 == 0 })) }
    static func prefix(_ count: Int, _ base: UInt8) -> Data {
        if count < 56 { return Data([base + UInt8(count)]) }
        let n = WalletEVMSigningBytes.quantity(UInt64(count)); return Data([base + 55 + UInt8(n.count)]) + n
    }
    static func bytes(_ data: Data) -> Data {
        if data.count == 1, let first = data.first, first < 128 { return data }
        return prefix(data.count, 0x80) + data
    }
    static func list(_ fields: [Data]) -> Data {
        let data = fields.reduce(into: Data()) { $0.append(bytes($1)) }
        return prefix(data.count, 0xc0) + data
    }
    static func fields(_ q: WalletMultiQuote) throws -> [Data] {
        [WalletEVMSigningBytes.quantity(q.nonce), WalletEVMSigningBytes.quantity(q.price), WalletEVMSigningBytes.quantity(q.gas),
         try WalletEVMSigningBytes.hex(q.target), scalar(try WalletEVMSigningBytes.decimal(q.value)),
         try WalletEVMSigningBytes.hex(q.calldata, maxBytes: 128)]
    }
    static func unsigned(_ q: WalletMultiQuote) throws -> Data {
        list(try fields(q) + [WalletEVMSigningBytes.quantity(UInt64(q.asset.network.id)), Data(), Data()])
    }
    static func signed(_ q: WalletMultiQuote, signature: Data) throws -> Data {
        try q.fresh()
        guard signature.count == 65, let parity = signature.last, parity <= 1 else { throw WalletMultiError.signature }
        let r = scalar(Data(signature.prefix(32))), s = scalar(Data(signature.dropFirst(32).prefix(32)))
        let halfOrder = try WalletEVMSigningBytes.hex("0x7fffffffffffffffffffffffffffffff5d576e7357a4501ddfe92f46681b20a0")
        guard !r.isEmpty, !s.isEmpty, s.count < 32 || !halfOrder.lexicographicallyPrecedes(s) else { throw WalletMultiError.signature }
        let v = UInt64(q.asset.network.id) * 2 + 35 + UInt64(parity)
        return list(try fields(q) + [WalletEVMSigningBytes.quantity(v), r, s])
    }
    static func hex(_ d: Data) -> String { "0x" + d.map { String(format: "%02x", $0) }.joined() }
    static func word(_ n: String) throws -> String {
        let h = String(try WalletEVMUnits.hexFromDecimal(n).dropFirst(2)); return String(repeating: "0", count: 64-h.count) + h
    }
    static func selector(_ s: String) -> String { hex(Data(WalletEVMKeccak256.hash(Data(s.utf8)).prefix(4))) }
}

/// Strict, injectable RPC. Only this module may publish the locally constructed envelope.
struct WalletMultiRPC: Sendable {
    typealias Transport = @Sendable (String, String, Data) async throws -> Data
    let transport: Transport
    init(transport: @escaping Transport = { endpoint, method, params in try await Self.live(endpoint, method, params) }) { self.transport = transport }
    static func live(_ endpoint: String, _ method: String, _ params: Data) async throws -> Data {
        guard WalletEVMNetwork.allCases.flatMap(\.endpoints).contains(endpoint),
              ["eth_chainId","eth_getBalance","eth_getCode","eth_call","eth_getTransactionCount","eth_estimateGas","eth_gasPrice","eth_sendRawTransaction","eth_getTransactionReceipt","eth_getBlockByNumber"].contains(method),
              let url = URL(string: endpoint), let array = try JSONSerialization.jsonObject(with: params) as? [Any] else { throw WalletExpansionError.invalid }
        let id = UUID().uuidString
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.httpMethod = "POST"; request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["jsonrpc":"2.0","id":id,"method":method,"params":array])
        let data = try await WalletExpansionHTTP.load(request)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String:Any], json["jsonrpc"] as? String == "2.0", json["id"] as? String == id,
              json["error"] == nil || json["error"] is NSNull, let result = json["result"] else { throw WalletExpansionError.mismatch }
        return try JSONSerialization.data(withJSONObject: result, options: .fragmentsAllowed)
    }
    func call(_ endpoint: String, _ method: String, _ params: [Any]) async throws -> Any {
        try Task.checkCancellation()
        return try JSONSerialization.jsonObject(with: await transport(endpoint, method, JSONSerialization.data(withJSONObject: params)), options: .fragmentsAllowed)
    }
    func string(_ endpoint: String, _ method: String, _ params: [Any]) async throws -> String {
        guard let s = try await call(endpoint, method, params) as? String else { throw WalletExpansionError.mismatch }; return s
    }
    func verify(_ network: WalletEVMNetwork, _ endpoint: String) async throws {
        guard network.endpoints.contains(endpoint), try WalletExactAmount.fromHex(await string(endpoint,"eth_chainId",[])) == String(network.id) else { throw WalletExpansionError.wrongNetwork }
    }
    func readToken(_ network: WalletEVMNetwork, contract: String) async throws -> WalletNetworkAsset {
        let address = contract.lowercased()
        guard WalletEVMUnits.isAddress(contract), network.endpoints.count >= 2 else { throw WalletMultiError.metadata }
        var candidates: [WalletNetworkAsset] = []
        for endpoint in network.endpoints {
            try await verify(network, endpoint)
            let code = try await string(endpoint,"eth_getCode",[address,"latest"])
            guard code != "0x", code.hasPrefix("0x"), code.count % 2 == 0, code.count <= 200_000, code.dropFirst(2).utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else { throw WalletMultiError.metadata }
            let d = try WalletExactAmount.abiWord(await string(endpoint,"eth_call",[["to":address,"data":"0x313ce567"],"latest"]))
            guard let decimals = Int(d), (0...36).contains(decimals) else { throw WalletMultiError.metadata }
            let sym = try Self.decodeSymbol(await string(endpoint,"eth_call",[["to":address,"data":"0x95d89b41"],"latest"]))
            let asset = WalletNetworkAsset(network: network, contract: address, ticker: sym, decimals: decimals)
            guard asset.multiValid else { throw WalletMultiError.metadata }; candidates.append(asset)
        }
        guard let first = candidates.first, candidates.allSatisfy({ $0 == first }) else { throw WalletMultiError.metadata }
        if let known = WalletNetworkAsset.tokens.first(where: { $0.id == first.id }), known != first { throw WalletMultiError.metadata }
        return first
    }
    static func decodeSymbol(_ hex: String) throws -> String {
        let b = try WalletEVMSigningBytes.hex(hex, maxBytes: 128)
        guard hex.count % 2 == 0 else { throw WalletMultiError.metadata }
        let content: Data
        if b.count == 32 { content = Data(b.prefix(while: { $0 != 0 })); guard b.dropFirst(content.count).allSatisfy({ $0 == 0 }) else { throw WalletMultiError.metadata } }
        else {
            guard b.count == 96, b.prefix(32) == Data(repeating: 0,count:31)+Data([32]), b.dropFirst(32).prefix(31).allSatisfy({$0 == 0}), (1...16).contains(b[63]) else { throw WalletMultiError.metadata }
            let count = Int(b[63]); content = Data(b[64..<64+count]); guard b.dropFirst(64+count).allSatisfy({ $0 == 0 }) else { throw WalletMultiError.metadata }
        }
        guard let s = String(data: content, encoding:.utf8), s.range(of:"^[A-Za-z0-9._-]{1,16}$", options:.regularExpression) != nil else { throw WalletMultiError.metadata }; return s
    }
    func balance(_ asset: WalletNetworkAsset, owner: String, endpoint: String, tag: String = "pending") async throws -> String {
        guard asset.multiValid, WalletEVMUnits.isAddress(owner), asset.network.endpoints.contains(endpoint) else { throw WalletExpansionError.invalid }
        if asset.isNative { return try WalletExactAmount.fromHex(await string(endpoint,"eth_getBalance",[owner,tag])) }
        let data = "0x70a08231" + String(repeating:"0",count:24) + owner.dropFirst(2).lowercased()
        return try WalletExactAmount.abiWord(await string(endpoint,"eth_call",[["to":asset.contract,"data":data],tag]))
    }
    func snapshot(_ asset: WalletNetworkAsset, owner: String) async throws -> WalletTokenSnapshot {
        var last: Error = WalletExpansionError.unavailable
        for endpoint in asset.network.endpoints {
            do { try await verify(asset.network,endpoint); let raw = try await balance(asset,owner:owner,endpoint:endpoint,tag:"latest"); return .init(asset:asset,owner:owner.lowercased(),raw:raw,fetchedAt:Date()) }
            catch { try Task.checkCancellation(); last = error }
        }; throw last
    }
    func quote(asset: WalletNetworkAsset, sender: String, recipient: String, amount: String, endpoint: String) async throws -> WalletMultiQuote {
        let start = Date(), sender = sender.lowercased(), recipient = recipient.lowercased()
        guard asset.network != .ethereum, asset.multiValid, WalletEVMUnits.isAddress(sender), WalletEVMUnits.isAddress(recipient), sender != recipient else { throw WalletMultiError.unsupported }
        let units = try WalletExactAmount.parse(amount, decimals:asset.decimals)
        guard units != "0" else { throw WalletExpansionError.invalid }
        try await verify(asset.network,endpoint)
        if !asset.isNative {
            let d = try WalletExactAmount.abiWord(await string(endpoint,"eth_call",[["to":asset.contract,"data":"0x313ce567"],"pending"]))
            guard d == String(asset.decimals) else { throw WalletMultiError.metadata }
            if !WalletNetworkAsset.tokens.contains(asset) {
                let symbol = try Self.decodeSymbol(await string(endpoint,"eth_call",[["to":asset.contract,"data":"0x95d89b41"],"pending"]))
                guard symbol == asset.ticker else { throw WalletMultiError.metadata }
            }
            guard try WalletExactAmount.compare(await balance(asset,owner:sender,endpoint:endpoint),units) >= 0 else { throw WalletEVMPreflightError.insufficientTokens }
        }
        let native = try await balance(.native(asset.network),owner:sender,endpoint:endpoint)
        let nonce = try WalletEVMUnits.integer(await string(endpoint,"eth_getTransactionCount",[sender,"pending"]),upperBound:10_000_000_000)
        let price = try WalletEVMUnits.integer(await string(endpoint,"eth_gasPrice",[]),upperBound:3_000_000_000_000)
        var tx = ["from":sender,"to":asset.isNative ? recipient : asset.contract,"value":asset.isNative ? try WalletEVMUnits.hexFromDecimal(units) : "0x0", "gasPrice":"0x"+String(price,radix:16)]
        if !asset.isNative { tx["data"] = try WalletEVMUnits.transferData(to:recipient,baseUnits:units) }
        let estimate = try WalletEVMUnits.integer(await string(endpoint,"eth_estimateGas",[tx]),upperBound:8_000_000)
        guard estimate >= 21_000, price > 0 else { throw WalletExpansionError.invalid }; let gas = estimate + estimate/5
        tx["gas"] = "0x"+String(gas,radix:16)
        let simulation = try await string(endpoint,"eth_call",[tx,"pending"])
        if asset.isNative { try WalletEVMUnits.validateSimulation(simulation,asset:.eth) }
        else { try WalletEVMUnits.validateSimulation(simulation,asset:.usdc) } // strict true; nonstandard tokens intentionally fail closed
        var l1 = "0", op = "0"
        if asset.network == .base || asset.network == .optimism {
            let provisional = WalletMultiQuote(asset:asset,sender:sender,recipient:recipient,units:units,nonce:nonce,gas:gas,price:price,l1Fee:"0",operatorFee:"0",endpoint:endpoint,checkedAt:start)
            let oracle = "0x420000000000000000000000000000000000000f"
            // Fjord unsigned size includes EIP-155 fields. Extra bytes add conservative padding.
            let size = try WalletMultiRLP.unsigned(provisional).count + 16
            let l1Data = try WalletMultiRLP.selector("getL1FeeUpperBound(uint256)") + WalletMultiRLP.word(String(size))
            let opData = try WalletMultiRLP.selector("getOperatorFee(uint256)") + WalletMultiRLP.word(String(gas))
            l1 = try WalletExactAmount.abiWord(await string(endpoint,"eth_call",[["to":oracle,"data":l1Data],"latest"]))
            op = try WalletExactAmount.abiWord(await string(endpoint,"eth_call",[["to":oracle,"data":opData],"latest"]))
            // Additional fee estimates can change until inclusion; reserve 2x the current estimates.
            l1 = try WalletExactAmount.multiply(l1,by:2); op = try WalletExactAmount.multiply(op,by:2)
        }
        let result = WalletMultiQuote(asset:asset,sender:sender,recipient:recipient,units:units,nonce:nonce,gas:gas,price:price,l1Fee:l1,operatorFee:op,endpoint:endpoint,checkedAt:start)
        try result.fresh()
        let required = try WalletExactAmount.add(result.fee,result.value)
        guard WalletExactAmount.compare(native,required) >= 0 else { throw WalletEVMPreflightError.insufficientETH }
        try await verify(asset.network,endpoint); try result.fresh(); return result
    }
    func prepare(asset: WalletNetworkAsset, sender: String, recipient: String, amount: String) async throws -> WalletMultiQuote {
        guard asset.network.endpoints.count == 2 else { throw WalletExpansionError.unavailable }
        let endpoints = asset.network.endpoints
        async let a = quote(asset:asset,sender:sender,recipient:recipient,amount:amount,endpoint:endpoints[0])
        async let b = quote(asset:asset,sender:sender,recipient:recipient,amount:amount,endpoint:endpoints[1])
        let (first,second) = try await (a,b)
        guard first.nonce == second.nonce, first.units == second.units else { throw WalletMultiError.feeChanged }
        func larger(_ a: String, _ b: String) -> String { WalletExactAmount.compare(a,b) >= 0 ? a : b }
        let merged = WalletMultiQuote(asset:asset,sender:first.sender,recipient:first.recipient,units:first.units,nonce:first.nonce,
            gas:max(first.gas,second.gas),price:max(first.price,second.price),l1Fee:larger(first.l1Fee,second.l1Fee),operatorFee:larger(first.operatorFee,second.operatorFee),endpoint:first.endpoint,checkedAt:min(first.checkedAt,second.checkedAt))
        for endpoint in endpoints {
            let raw = try await balance(.native(asset.network),owner:first.sender,endpoint:endpoint)
            guard try WalletExactAmount.compare(raw,WalletExactAmount.add(merged.fee,merged.value)) >= 0 else { throw WalletEVMPreflightError.insufficientETH }
        }
        try merged.fresh(); return merged
    }
    func revalidate(_ q: WalletMultiQuote) async throws {
        try q.fresh()
        for endpoint in q.asset.network.endpoints {
            let next = try await quote(asset:q.asset,sender:q.sender,recipient:q.recipient,amount:WalletExactAmount.display(q.units,decimals:q.asset.decimals),endpoint:endpoint)
            try q.permits(next)
            // The approved ceiling, not merely the latest estimate, must be funded.
            let balance = try await balance(.native(q.asset.network),owner:q.sender,endpoint:endpoint)
            guard try WalletExactAmount.compare(balance,WalletExactAmount.add(q.fee,q.value)) >= 0 else { throw WalletEVMPreflightError.insufficientETH }
            // Simulate the exact approved envelope's public fields, not only the latest quote.
            var tx = ["from":q.sender,"to":q.target,"value":try WalletEVMUnits.hexFromDecimal(q.value),"gas":"0x"+String(q.gas,radix:16),"gasPrice":"0x"+String(q.price,radix:16)]
            if !q.asset.isNative { tx["data"] = try q.calldata }
            let result = try await string(endpoint,"eth_call",[tx,"pending"])
            try WalletEVMUnits.validateSimulation(result,asset:q.asset.isNative ? .eth : .usdc)
        }
        try q.fresh()
    }
}

struct WalletMultiRecord: Codable, Identifiable, Sendable {
    enum State: String, Codable, Sendable { case unknown, submitted, confirmed, failed; var terminal: Bool { self == .confirmed || self == .failed } }
    let id: String; let asset: WalletNetworkAsset; let sender: String; let recipient: String; let units: String; let nonce: UInt64; let fee: String; let created: Date
    var state: State
    static func hashValid(_ hash: String) -> Bool { hash.range(of:"^0x[0-9a-f]{64}$",options:.regularExpression) != nil }
}
struct WalletMultiSigned: Sendable { let raw: Data; let hash: String }
struct WalletMultiJournal {
    let directory: URL
    static func local() throws -> Self {
        let base = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        return .init(directory:base.appendingPathComponent("SpyderMultichainJournalV1",isDirectory:true))
    }
    private func path(_ network: WalletEVMNetwork, _ sender: String) throws -> URL {
        guard network != .ethereum, WalletEVMUnits.isAddress(sender), sender == sender.lowercased() else { throw WalletMultiError.journal }
        return directory.appendingPathComponent("\(network.id)-\(sender).json")
    }
    func read(_ network: WalletEVMNetwork, _ sender: String) throws -> [WalletMultiRecord] {
        guard let data = try WalletJournalDurability.read(path(network,sender)) else { return [] }
        guard data.count <= 1_000_000, let rows = try? JSONDecoder().decode([WalletMultiRecord].self,from:data), rows.count <= 1000,
              Set(rows.map(\.id)).count == rows.count, rows.filter({ !$0.state.terminal }).count <= 1,
              rows.allSatisfy({ $0.asset.multiValid && $0.asset.network == network && $0.sender == sender && WalletEVMUnits.isAddress($0.recipient) && $0.recipient == $0.recipient.lowercased() && WalletMultiRecord.hashValid($0.id) && WalletExactAmount.valid($0.units) && $0.units != "0" && WalletExactAmount.valid($0.fee) && $0.nonce <= 10_000_000_000 }) else { throw WalletMultiError.journal }
        try WalletJournalDurability.adoptValidated(path(network,sender))
        return rows
    }
    private func write(_ rows: [WalletMultiRecord], _ network: WalletEVMNetwork, _ sender: String) throws {
        try WalletJournalDurability.write(JSONEncoder().encode(rows), to: path(network,sender))
    }
    // Called synchronously on the main actor, before the only publication attempt.
    func reserve(_ q: WalletMultiQuote, signed: WalletMultiSigned) throws -> WalletMultiRecord {
        try q.fresh()
        guard WalletMultiRecord.hashValid(signed.hash), WalletEVMKeccak256.hex(signed.raw) == signed.hash else { throw WalletMultiError.signature }
        var rows = try read(q.asset.network,q.sender)
        guard rows.count < 1000, rows.allSatisfy({ $0.state.terminal && $0.id != signed.hash && $0.nonce < q.nonce }) else { throw WalletMultiError.pending }
        let row = WalletMultiRecord(id:signed.hash,asset:q.asset,sender:q.sender,recipient:q.recipient,units:q.units,nonce:q.nonce,fee:try q.fee,created:Date(),state:.unknown)
        rows.insert(row,at:0); try write(rows,q.asset.network,q.sender); return row
    }
    func update(_ row: WalletMultiRecord, state: WalletMultiRecord.State) throws {
        var rows = try read(row.asset.network,row.sender)
        guard let index = rows.firstIndex(where:{$0.id == row.id}), !rows[index].state.terminal else { throw WalletMultiError.journal }
        if state == .unknown { return }
        rows[index].state = state; try write(rows,row.asset.network,row.sender)
    }
}
extension WalletMultiRPC {
    // Caller must have persisted the reservation and checked the active wallet/chain immediately before this call.
    func publish(_ signed: WalletMultiSigned, record: WalletMultiRecord, endpoint: String) async throws {
        guard record.state == .unknown, record.asset.network.endpoints.contains(endpoint), record.asset.network != .ethereum,
              signed.hash == record.id, WalletEVMKeccak256.hex(signed.raw) == signed.hash else { throw WalletMultiError.signature }
        let hash = try await string(endpoint,"eth_sendRawTransaction",[WalletMultiRLP.hex(signed.raw)])
        guard hash.lowercased() == signed.hash else { throw WalletExpansionError.mismatch }
    }
    func status(_ row: WalletMultiRecord) async throws -> WalletMultiRecord.State {
        var states: [WalletMultiRecord.State] = []
        var hashes: [String] = []
        for endpoint in row.asset.network.endpoints {
            try await verify(row.asset.network,endpoint)
            guard let receipt = try await call(endpoint,"eth_getTransactionReceipt",[row.id]) as? [String:Any] else { return row.state }
            guard (receipt["transactionHash"] as? String)?.lowercased() == row.id,
                  (receipt["from"] as? String)?.lowercased() == row.sender,
                  (receipt["to"] as? String)?.lowercased() == (row.asset.isNative ? row.recipient : row.asset.contract),
                  let block = receipt["blockNumber"] as? String, let blockHash = (receipt["blockHash"] as? String)?.lowercased(), WalletMultiRecord.hashValid(blockHash),
                  let height = try? WalletEVMUnits.integer(block,upperBound:UInt64.max), height > 0,
                  let status = receipt["status"] as? String, status == "0x0" || status == "0x1" else { throw WalletExpansionError.mismatch }
            guard let final = try await call(endpoint,"eth_getBlockByNumber",["finalized",false]) as? [String:Any], let finalHex = final["number"] as? String,
                  try WalletEVMUnits.integer(finalHex,upperBound:UInt64.max) >= height,
                  let finalHash = (final["hash"] as? String)?.lowercased(), WalletMultiRecord.hashValid(finalHash),
                  let canonical = try await call(endpoint,"eth_getBlockByNumber",[block,false]) as? [String:Any], (canonical["hash"] as? String)?.lowercased() == blockHash,
                  canonical["number"] as? String == block else { return row.state }
            if status == "0x1", !row.asset.isNative {
                let topic = WalletEVMKeccak256.hex(Data("Transfer(address,address,uint256)".utf8))
                let from = "0x" + String(repeating:"0",count:24) + row.sender.dropFirst(2)
                let to = "0x" + String(repeating:"0",count:24) + row.recipient.dropFirst(2)
                let data = "0x" + (try WalletMultiRLP.word(row.units))
                guard let logs = receipt["logs"] as? [[String:Any]], logs.contains(where: {
                    ($0["address"] as? String)?.lowercased() == row.asset.contract && ($0["topics"] as? [String])?.map({$0.lowercased()}) == [topic,from,to] && ($0["data"] as? String)?.lowercased() == data && ($0["removed"] as? Bool) != true
                }) else { return row.state }
            }
            states.append(status == "0x1" ? .confirmed : .failed); hashes.append(blockHash)
        }
        guard states.count >= 2, let first = states.first, states.allSatisfy({$0 == first}), Set(hashes).count == 1 else { return row.state }
        return first
    }
}
