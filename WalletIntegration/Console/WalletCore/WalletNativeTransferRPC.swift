import Foundation
import CoreFoundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct WalletNativeRPC: Sendable {
    static let bitcoin = ["https://blockstream.info/api", "https://mempool.space/api"]
    static let solana = ["https://api.mainnet-beta.solana.com", "https://solana-rpc.publicnode.com"]
    static let bitcoinGenesis = "000000000019d6689c085ae165831e934ff763ae46a2a6c172b3f1b60a8ce26f"
    static let solanaGenesis = "5eykt4UsFv8P8NJdTREpY1vzqKqZKvdpKuc147dw2N9d"
    let load: @Sendable (URLRequest) async throws -> Data
    init(load: @escaping @Sendable (URLRequest) async throws -> Data = { try await WalletExpansionHTTP.load($0) }) { self.load = load }
    private func http(_ host: String, _ path: String, body: Data? = nil, type: String = "text/plain") async throws -> Data {
        guard (Self.bitcoin + Self.solana).contains(host), let url = URL(string: host + path) else { throw WalletNativeError.rpc }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        if let body { req.httpMethod = "POST"; req.httpBody = body; req.setValue(type, forHTTPHeaderField: "Content-Type") }
        return try await load(req)
    }
    private func json(_ data: Data) throws -> [String:Any] {
        guard let result = try JSONSerialization.jsonObject(with: data) as? [String:Any] else { throw WalletNativeError.rpc }; return result
    }
    private func number(_ value: Any?) throws -> UInt64 {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), let v = UInt64(n.stringValue) else { throw WalletNativeError.rpc }; return v
    }
    private func text(_ data: Data) throws -> String {
        guard let s = String(data: data, encoding: .utf8) else { throw WalletNativeError.rpc }; return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private func call(_ host: String, _ method: String, _ params: [Any]) async throws -> Any {
        let id = UUID().uuidString
        let payload = try JSONSerialization.data(withJSONObject: ["jsonrpc":"2.0", "id":id, "method":method, "params":params])
        let result = try json(await http(host, "", body: payload, type: "application/json"))
        guard result["id"] as? String == id, result["jsonrpc"] as? String == "2.0", result["error"] == nil || result["error"] is NSNull, let value = result["result"] else { throw WalletNativeError.rpc }
        return value
    }
    private func resultValue(_ result: Any) throws -> Any {
        guard let object = result as? [String:Any], let value = object["value"] else { throw WalletNativeError.rpc }; return value
    }
    private func verifyBTC(_ host: String) async throws {
        guard try text(await http(host, "/block-height/0")) == Self.bitcoinGenesis else { throw WalletNativeError.network }
    }
    private func verifySOL(_ host: String) async throws {
        guard try await call(host, "getGenesisHash", []) as? String == Self.solanaGenesis else { throw WalletNativeError.network }
    }
    private func btcInputs(_ host: String, sender: String) async throws -> [WalletBTCInput] {
        let rows = try WalletBitcoinInventory.decode(await http(host, "/address/"+sender+"/utxo"))
        return rows.filter { $0.status.confirmed }.map { .init(txid: $0.txid, vout: $0.vout, value: $0.value) }.sorted { $0.id < $1.id }
    }
    private func verifyOutputs(_ host: String, plan: WalletBTCPlan) async throws {
        let script = try WalletTronBytes.hex(WalletNativeBytes.btcScript(plan.sender))
        for input in plan.inputs {
            let tx = try json(await http(host, "/tx/"+input.txid))
            guard tx["txid"] as? String == input.txid, let outputs = tx["vout"] as? [[String:Any]], outputs.indices.contains(Int(input.vout)) else { throw WalletNativeError.rpc }
            let out = outputs[Int(input.vout)]
            guard out["scriptpubkey"] as? String == script, try number(out["value"]) == input.value else { throw WalletNativeError.rpc }
        }
    }
    private func quoteBTC(sender: String, recipient: String, amount: UInt64) async throws -> WalletNativeQuote {
        var inventories = [[WalletBTCInput]](), rate: UInt64 = 1
        for host in Self.bitcoin {
            try await verifyBTC(host)
            inventories.append(try await btcInputs(host, sender: sender))
            let estimates = try json(await http(host, "/fee-estimates"))
            guard let n = estimates["6"] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite, n.doubleValue > 0, n.doubleValue <= 500 else { throw WalletNativeError.fee }
            rate = max(rate, UInt64(ceil(n.doubleValue)))
        }
        guard inventories[0] == inventories[1] else { throw WalletNativeError.rpc }
        let plan = try WalletBTCPlan.prepare(sender: sender, recipient: recipient, amount: amount, available: inventories[0], rate: rate)
        for host in Self.bitcoin { try await verifyOutputs(host, plan: plan) }
        return .init(kind: .btc, sender: sender, recipient: recipient, amount: amount, decimals: 8, fee: plan.fee, btc: plan, sol: nil, created: Date())
    }
    private func solBalance(_ host: String, _ owner: String) async throws -> UInt64 {
        try number(resultValue(await call(host, "getBalance", [owner,["commitment":"finalized"]])))
    }
    private func validateSOLRecipient(_ host: String, _ owner: String) async throws {
        let value = try resultValue(await call(host, "getAccountInfo", [owner,["encoding":"base64","commitment":"finalized"]]))
        if value is NSNull { return }
        guard let account = value as? [String:Any], account["owner"] as? String == WalletSolPlan.system, account["executable"] as? Bool == false,
              let data = account["data"] as? [String], data == ["", "base64"] else { throw WalletNativeError.invalid }
    }
    private func tokens(_ host: String, owner: String, mint: String) async throws -> [WalletSolToken] {
        let value = try resultValue(await call(host, "getTokenAccountsByOwner", [owner,["mint":mint],["encoding":"jsonParsed","commitment":"finalized"]]))
        guard let rows = value as? [[String:Any]], rows.count <= 128 else { throw WalletNativeError.rpc }
        var accounts = [WalletSolToken](), seen = Set<String>()
        for row in rows {
            guard let address = row["pubkey"] as? String, WalletNativeBytes.recipient(address, kind: .sol) != nil, seen.insert(address).inserted,
                  let account = row["account"] as? [String:Any], account["owner"] as? String == WalletSolPlan.token, account["executable"] as? Bool == false,
                  let data = account["data"] as? [String:Any], let parsed = data["parsed"] as? [String:Any], parsed["type"] as? String == "account",
                  let info = parsed["info"] as? [String:Any], info["owner"] as? String == owner, info["mint"] as? String == mint,
                  let state = info["state"] as? String, ["initialized","frozen"].contains(state),
                  let amount = info["tokenAmount"] as? [String:Any], let raw = amount["amount"] as? String, let balance = UInt64(raw), raw == String(balance) else { throw WalletNativeError.rpc }
            let decimals = try number(amount["decimals"])
            guard decimals <= 18 else { throw WalletNativeError.invalid }
            if state == "initialized" { accounts.append(.init(account: address, owner: owner, mint: mint, decimals: Int(decimals), balance: balance)) }
        }
        return accounts.sorted { $0.account < $1.account }
    }
    private func validBlock(_ host: String, _ plan: WalletSolPlan) async throws {
        let valid = try resultValue(await call(host, "isBlockhashValid", [plan.blockhash,["commitment":"confirmed"]]))
        let height = try number(await call(host, "getBlockHeight", [["commitment":"confirmed"]]))
        guard let flag = valid as? Bool, flag, height < plan.lastHeight, plan.lastHeight-height > 5 else { throw WalletNativeError.expired }
    }
    private func simulate(_ host: String, _ plan: WalletSolPlan) async throws {
        // A valid signature must NEVER reach any RPC before durable reservation.
        let raw = try plan.transaction(signature: Data(repeating: 0, count: 64))
        let result = try resultValue(await call(host, "simulateTransaction", [raw.base64EncodedString(),["encoding":"base64", "commitment":"confirmed", "sigVerify":false, "replaceRecentBlockhash":false]]))
        guard let value = result as? [String:Any], value["err"] is NSNull else { throw WalletNativeError.rpc }
    }
    private func quoteSOL(kind: WalletNativeKind, sender: String, recipient: String, entered: String, mint: String) async throws -> WalletNativeQuote {
        var sourceRows = [[WalletSolToken]](), destRows = [[WalletSolToken]]()
        var balances = [UInt64]()
        for host in Self.solana {
            try await verifySOL(host)
            try await validateSOLRecipient(host, sender)
            try await validateSOLRecipient(host, recipient)
            balances.append(try await solBalance(host, sender))
            if kind == .spl {
                guard WalletNativeBytes.recipient(mint, kind: .sol) != nil else { throw WalletNativeError.invalid }
                sourceRows.append(try await tokens(host, owner: sender, mint: mint)); destRows.append(try await tokens(host, owner: recipient, mint: mint))
            }
        }
        var source: WalletSolToken?, destination: WalletSolToken?, decimals = 9
        if kind == .spl {
            guard sourceRows[0] == sourceRows[1], destRows[0] == destRows[1], destRows[0].count == 1, let d = destRows[0].first else { throw WalletNativeError.rpc }
            decimals = d.decimals; destination = d
            let amount = try WalletNativeBytes.amount(entered, decimals: decimals)
            guard let s = sourceRows[0].filter({ $0.decimals == decimals && $0.balance >= amount }).sorted(by: { $0.balance > $1.balance }).first else { throw WalletNativeError.funds }
            source = s
        }
        let amount = try WalletNativeBytes.amount(entered, decimals: decimals)
        let latest = try resultValue(await call(Self.solana[0], "getLatestBlockhash", [["commitment":"confirmed"]]))
        guard let info = latest as? [String:Any], let hash = info["blockhash"] as? String else { throw WalletNativeError.rpc }
        let height = try number(info["lastValidBlockHeight"])
        let plan = WalletSolPlan(sender: sender, recipient: recipient, amount: amount, blockhash: hash, lastHeight: height, source: source, destination: destination)
        let message = try plan.message()
        var fees = [UInt64]()
        for host in Self.solana {
            try await validBlock(host, plan)
            fees.append(try number(resultValue(await call(host, "getFeeForMessage", [message.base64EncodedString(),["commitment":"confirmed"]]))))
            try await simulate(host, plan)
        }
        guard fees[0] == fees[1], let fee = fees.first, fee > 0, fee <= 100_000, let balance = balances.min(), balance >= fee,
              kind != .sol || balance-fee >= amount else { throw WalletNativeError.funds }
        return .init(kind: kind, sender: sender, recipient: recipient, amount: amount, decimals: decimals, fee: fee, btc: nil, sol: plan, created: Date())
    }
    func quote(kind: WalletNativeKind, sender: String, recipient: String, entered: String, mint: String = "") async throws -> WalletNativeQuote {
        guard WalletNativeBytes.recipient(sender, kind: kind) == sender, WalletNativeBytes.recipient(recipient, kind: kind) == recipient, sender != recipient else { throw WalletNativeError.invalid }
        if kind == .btc { return try await quoteBTC(sender: sender, recipient: recipient, amount: WalletNativeBytes.amount(entered, decimals: 8)) }
        return try await quoteSOL(kind: kind, sender: sender, recipient: recipient, entered: entered, mint: mint)
    }
    // Revalidate after user approval but before reserving a transaction ID. No broadcast here.
    func revalidate(_ quote: WalletNativeQuote) async throws {
        try quote.fresh()
        if let btc = quote.btc {
            for host in Self.bitcoin {
                try await verifyBTC(host)
                let available = try await btcInputs(host, sender: btc.sender)
                guard btc.inputs.allSatisfy({ available.contains($0) }) else { throw WalletNativeError.funds }
            }
        } else if let sol = quote.sol {
            for host in Self.solana {
                try await verifySOL(host); try await validBlock(host, sol)
                let fee = try number(resultValue(await call(host, "getFeeForMessage", [sol.message().base64EncodedString(),["commitment":"confirmed"]])))
                guard fee == quote.fee else { throw WalletNativeError.fee }
                if let source = sol.source, let dest = sol.destination {
                    let from = try await tokens(host, owner: sol.sender, mint: source.mint)
                    let to = try await tokens(host, owner: sol.recipient, mint: dest.mint)
                    guard from.contains(where: { $0.account == source.account && $0.decimals == source.decimals && $0.balance >= quote.amount }),
                          to.contains(where: { $0.account == dest.account && $0.decimals == dest.decimals }) else { throw WalletNativeError.rpc }
                } else { try await validateSOLRecipient(host, sol.recipient) }
                try await simulate(host, sol)
            }
        } else { throw WalletNativeError.invalid }
        try quote.fresh()
    }
    func publish(_ signed: WalletNativeSigned, kind: WalletNativeKind) async throws {
        if kind == .btc {
            guard try text(await http(Self.bitcoin[0], "/tx", body: Data(WalletTronBytes.hex(signed.raw).utf8))) == signed.id else { throw WalletNativeError.rpc }
        } else {
            guard try await call(Self.solana[0], "sendTransaction", [signed.raw.base64EncodedString(),["encoding":"base64","skipPreflight":false,"preflightCommitment":"confirmed","maxRetries":0]]) as? String == signed.id else { throw WalletNativeError.rpc }
        }
    }
    func status(_ record: WalletNativeRecord) async throws -> WalletNativeRecord.State {
        if record.kind == .btc {
            var blocks = [String]()
            for host in Self.bitcoin {
                try await verifyBTC(host)
                let status = try json(await http(host, "/tx/"+record.id+"/status"))
                guard status["confirmed"] as? Bool == true, let hash = status["block_hash"] as? String, WalletTronBytes.decode(hash, count: 32) != nil else { return record.state }
                let height = try number(status["block_height"])
                let tipText = try text(await http(host, "/blocks/tip/height"))
                guard let tip = UInt64(tipText), height > 0, tip >= height, tip-height >= 5 else { return record.state }
                blocks.append(hash)
            }
            guard blocks[0] == blocks[1] else { return record.state }; return .confirmed
        }
        var outcomes = [WalletNativeRecord.State]()
        for host in Self.solana {
            try await verifySOL(host)
            let values = try resultValue(await call(host, "getSignatureStatuses", [[record.id],["searchTransactionHistory":true]]))
            guard let rows = values as? [Any], rows.count == 1, let row = rows[0] as? [String:Any], row["confirmationStatus"] as? String == "finalized", let error = row["err"] else { return record.state }
            outcomes.append(error is NSNull ? .confirmed : .failed)
        }
        return outcomes[0] == outcomes[1] ? outcomes[0] : record.state
    }
}
