import Foundation
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

// Offline display and consistency checks only. No signing, key imports,
// network calls, trust-anchor changes, launch or mint operations.
struct RootIssuanceCandidate: Decodable {
    struct Allocation: Decodable { let public_key: String; let amount_atomic: UInt64 }
    struct Spec: Decodable {
        let timestamp_ms: UInt64; let total_supply_atomic: UInt64
        let owner_public_key: String; let treasury_public_key: String
        let allocations: [Allocation]; let validator_public_keys: [String]
    }
    struct Asset: Decodable, Equatable { let id: String; let decimals: UInt8; let initial_supply: UInt64 }
    struct Account: Decodable, Equatable { let nonce: UInt64; let balances: [String: UInt64] }
    struct Genesis: Decodable {
        let chain_id: String; let timestamp_ms: UInt64; let assets: [Asset]; let accounts: [String: Account]
    }
    struct Member: Decodable, Equatable { let public_key: String; let power: UInt64 }
    struct Validators: Decodable { let chain_id: String; let genesis_hash: String; let members: [Member] }
    let status: String; let spec: Spec; let genesis: Genesis; let genesis_hash: String
    let genesis_state_root: String; let validators: Validators; let validator_set_hash: String
    let proof_message_hex: String; let required_signers: [String]

    enum ReviewError: LocalizedError {
        case invalid(String)
        var errorDescription: String? { if case .invalid(let message) = self { return message }; return nil }
    }
    static func hex(_ text: String, bytes: Int) throws -> Data {
        guard TrustedDevnet.isHex(text, bytes * 2) else { throw ReviewError.invalid("Некорректный hex") }
        let chars = Array(text.utf8)
        func digit(_ c: UInt8) -> UInt8 { c <= 57 ? c - 48 : c - 87 }
        return Data(stride(from: 0, to: chars.count, by: 2).map { digit(chars[$0]) * 16 + digit(chars[$0 + 1]) })
    }
    private static func hash(_ bytes: Data) -> String { Data(SHA256.hash(data: bytes)).spiderHex }
    private struct Wire {
        var data: Data
        init(_ domain: String) { data = Data(domain.utf8) }
        mutating func integer(_ n: UInt64) { data.append(contentsOf: (0..<8).reversed().map { UInt8(truncatingIfNeeded: n >> ($0 * 8)) }) }
        mutating func string(_ s: String) {
            let b = Data(s.utf8); let n = UInt32(b.count)
            data.append(contentsOf: (0..<4).reversed().map { UInt8(truncatingIfNeeded: n >> ($0 * 8)) }); data.append(b)
        }
    }
    static func load(_ data: Data) throws -> Self {
        guard data.count <= 2 * 1024 * 1024 else { throw ReviewError.invalid("Файл больше 2 МБ") }
        let value = try JSONDecoder().decode(Self.self, from: data)
        try value.check(); return value
    }
    func check() throws {
        let s = spec
        func require(_ ok: Bool, _ message: String) throws { if !ok { throw ReviewError.invalid(message) } }
        let mainnet = status == "MAINNET_POLICY_CANDIDATE_NOT_ACTIVATED"
        try require(mainnet || status == "OFFLINE_CANDIDATE_NO_LIVE_ISSUANCE", "Неподдерживаемый режим")
        try require(s.timestamp_ms > 0 && s.total_supply_atomic > 0 && (1...1024).contains(s.allocations.count), "Некорректная эмиссия")
        try require(s.owner_public_key != s.treasury_public_key, "Root и Treasury должны быть разными")
        let funded = Set(s.allocations.map(\.public_key)); let vs = Set(s.validator_public_keys)
        let custody = funded.union([s.owner_public_key, s.treasury_public_key])
        try require(funded.count == s.allocations.count && funded.contains(s.treasury_public_key), "Повтор или отсутствие Treasury")
        try require(s.validator_public_keys.count == 4 && vs.count == 4 && vs.isDisjoint(with: custody), "Некорректный набор валидаторов")
        let signers = custody.union(vs).sorted()
        try require(required_signers == signers, "Состав подписантов не совпадает")
        var demo = Set<String>()
        for i in 0...255 {
            let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(repeating: UInt8(i), count: 32))
            demo.insert(key.publicKey.rawRepresentation.spiderHex)
        }
        for k in signers {
            _ = try Self.hex(k, bytes: 32)
            try require(!demo.contains(k) && k != String(repeating: "00", count: 32) && k != "01" + String(repeating: "00", count: 31), "Известный тестовый или слабый ключ")
        }
        if mainnet {
            let cap: UInt64 = 9_999_999_999_000_000_000
            let shares: [UInt64] = [35, 15, 10, 5, 5, 5]
            try require(s.total_supply_atomic == 7_499_999_999_250_000_000 && s.allocations.map(\.amount_atomic) == shares.map { cap / 100 * $0 }, "M-01: неверное распределение")
            try require(s.allocations[1].public_key == s.treasury_public_key, "M-01: неверный Treasury")
        }
        var total: UInt64 = 0; var accounts: [String: Account] = [:]
        for a in s.allocations {
            let address = SpiderDevnetSigner.address(for: try Self.hex(a.public_key, bytes: 32))
            let (next, overflow) = total.addingReportingOverflow(a.amount_atomic)
            try require(!overflow && a.amount_atomic > 0 && accounts[address] == nil, "Ошибка распределения")
            total = next; accounts[address] = Account(nonce: 0, balances: ["SPD": a.amount_atomic])
        }
        try require(total == s.total_supply_atomic && genesis.timestamp_ms == s.timestamp_ms && genesis.accounts == accounts && genesis.assets == [Asset(id: "SPD", decimals: 9, initial_supply: total)], "Genesis не соответствует распределению")
        var state = Wire("SPIDER/STATE/V1\0")
        state.integer(1); state.string("SPD"); state.data.append(9); state.integer(total); state.integer(UInt64(accounts.count))
        for address in accounts.keys.sorted() {
            guard let amount = accounts[address]?.balances["SPD"] else { throw ReviewError.invalid("Нет баланса") }
            state.string(address); state.integer(0); state.integer(1); state.string("SPD"); state.integer(amount)
        }
        state.integer(0)
        let root = Self.hash(state.data)
        var chain = Wire(mainnet ? "SPIDER/MAINNET/GENESIS-DOMAIN/V1\0" : "SPIDER/PRIVATE-SPD/GENESIS-DOMAIN/V1\0"); chain.integer(s.timestamp_ms); chain.string(root)
        let chainID = (mainnet ? "spider-mainnet-v1-" : "spider-private-spd-v1-") + Self.hash(chain.data)
        var gen = Wire("SPIDER/GENESIS/V1\0"); gen.string(chainID); gen.integer(s.timestamp_ms); gen.string(root)
        let digest = Self.hash(gen.data)
        let members = vs.sorted().map { Member(public_key: $0, power: 1) }
        try require(genesis.chain_id == chainID && genesis_hash == digest && genesis_state_root == root && validators.chain_id == chainID && validators.genesis_hash == digest && validators.members == members, "Хеш genesis или валидаторы не совпадают")
        var set = Wire("SPIDER/BFT/VALIDATORS/V1\0"); set.string(chainID); set.string(digest); set.integer(4)
        for m in members { set.string(m.public_key); set.integer(m.power) }
        let setHash = Self.hash(set.data)
        var proof = Wire(mainnet ? "SPIDER/MAINNET/M01/ISSUANCE-CANDIDATE/V1\0" : "SPIDER/PRIVATE-SPD/ISSUANCE-CANDIDATE/V1\0")
        for field in [chainID, digest, setHash, s.owner_public_key, s.treasury_public_key] { proof.string(field) }
        if mainnet { for a in s.allocations { proof.string(a.public_key) } }
        try require(validator_set_hash == setHash && proof_message_hex == proof.data.spiderHex, "Хеш набора или сообщение подписи не совпадает")
    }
    func checkProofs(_ data: Data) throws -> Int {
        guard data.count <= 2 * 1024 * 1024 else { throw ReviewError.invalid("Файл больше 2 МБ") }
        let proofs = try JSONDecoder().decode([String: String].self, from: data)
        guard Set(proofs.keys).isSubset(of: Set(required_signers)) else { throw ReviewError.invalid("Неизвестный подписант") }
        let message = try Self.hex(proof_message_hex, bytes: proof_message_hex.utf8.count / 2)
        for (key, signature) in proofs {
            let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: Self.hex(key, bytes: 32))
            guard publicKey.isValidSignature(try Self.hex(signature, bytes: 64), for: message) else { throw ReviewError.invalid("Неверная подпись") }
        }
        return proofs.count
    }
    static func format(_ units: UInt64) -> String {
        let fraction = String(format: "%09llu", units % 1_000_000_000)
        let trimmed = String(fraction.reversed().drop(while: { $0 == "0" }).reversed())
        return String(units / 1_000_000_000) + (trimmed.isEmpty ? "" : "." + trimmed) + " SPD"
    }
}

struct RootIssuanceReview: View {
    @Environment(\.dismiss) private var dismiss
    @State private var candidate: RootIssuanceCandidate?
    @State private var verified = 0
    @State private var importing = false
    @State private var proofsMode = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("OFFLINE · выпуск заблокирован", systemImage: "lock.shield").foregroundStyle(.orange)
                    Text("Проверка кандидата постоянной эмиссии. Не изменяет Devnet и не выпускает SPD.")
                    Button("Импортировать candidate.json") { proofsMode = false; importing = true }
                    if let error { Text(error).foregroundStyle(.red) }
                }
                Section("Spyder Monetary Protocol 1.0") {
                    LabeledContent("Максимум", value: "9 999 999 999 SPD")
                    LabeledContent("Genesis", value: "7 499 999 999,25 SPD")
                    LabeledContent("Резерв", value: "2 499 999 999,75 SPD")
                    LabeledContent("Награды", value: "15 лет · −10% в год")
                    LabeledContent("Комиссии", value: "90% / 10% / 0%")
                    Text("Политика утверждена; Internal Mainnet не активирован. Вестинг, награды и распределение комиссий ещё не исполняются ядром.").font(.footnote)
                }
                if let c = candidate {
                    Section("Genesis") {
                        LabeledContent("Эмиссия", value: RootIssuanceCandidate.format(c.spec.total_supply_atomic))
                        field("Chain ID", c.genesis.chain_id)
                        field("Genesis hash", c.genesis_hash)
                        field("Validator set hash", c.validator_set_hash)
                        field("Root public key", c.spec.owner_public_key)
                        field("Treasury public key", c.spec.treasury_public_key)
                    }
                    Section("Распределение") {
                        ForEach(c.spec.allocations, id: \.public_key) { a in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(RootIssuanceCandidate.format(a.amount_atomic)).font(.headline)
                                Text(c.status == "MAINNET_POLICY_CANDIDATE_NOT_ACTIVATED" ? (["Сообщество", "Treasury", "Команда", "Основатель", "Партнёры", "Безопасность"][c.spec.allocations.firstIndex(where: { $0.public_key == a.public_key }) ?? 0]) : (a.public_key == c.spec.treasury_public_key ? "Treasury" : "Получатель")).font(.caption)
                                Text(a.public_key).font(.caption.monospaced()).textSelection(.enabled)
                            }
                        }
                    }
                    Section("Валидаторы") { ForEach(c.spec.validator_public_keys, id: \.self) { Text($0).font(.caption.monospaced()).textSelection(.enabled) } }
                    Section("Подписи") {
                        LabeledContent("Проверено", value: "\(verified) / \(c.required_signers.count)")
                        Button("Импортировать proofs.json") { proofsMode = true; importing = true }
                        Text("Даже полный набор подписей не разрешает запуск. Обязательна строгая Python/Rust-проверка на доверенном компьютере; экран не является release gate.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Эмиссия SPD")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                error = nil; verified = 0
                if !proofsMode { candidate = nil }
                do {
                    let url = try result.get()
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }
                    let bytes = try file.read(upToCount: 2 * 1024 * 1024 + 1) ?? Data()
                    if proofsMode, let c = candidate { verified = try c.checkProofs(bytes) }
                    else if !proofsMode { candidate = try RootIssuanceCandidate.load(bytes) }
                } catch { self.error = error.localizedDescription }
            }
        }
    }
    private func field(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.caption.monospaced()).textSelection(.enabled)
        }
    }
}
