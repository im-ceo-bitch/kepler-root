import Foundation

/// Presentation/operation policy. Never equate a running process with finalized consensus.
enum RootOperations {
    enum Health: Equatable {
        case disconnected, unconfigured, stopped, stopping, degraded, waiting, mismatch, ready
        var title: String {
            switch self {
            case .disconnected: return "Нет связи с Root"
            case .unconfigured: return "Devnet не создана"
            case .stopped: return "Сеть остановлена"
            case .stopping: return "Безопасная остановка"
            case .degraded: return "Сеть требует внимания"
            case .waiting: return "Ожидаем согласования"
            case .mismatch: return "Расхождение валидаторов"
            case .ready: return "Сеть согласована"
            }
        }
    }
    static func health(connected: Bool, configured: Bool, running: Int, gateway: Bool,
                       desired: Bool, consensus: String?, agreed: Bool, lifecycle: String? = nil) -> Health {
        guard connected else { return .disconnected }
        guard configured else { return .unconfigured }
        if lifecycle == "stopping" { return .stopping }
        if !desired && (running > 0 || gateway) { return .degraded }
        if consensus == "mismatch" { return .mismatch }
        if running == 0 && !gateway && !desired { return .stopped }
        guard running == 4 && gateway else { return .degraded }
        return agreed && lifecycle != "recovering" ? .ready : .waiting
    }
    /// Financial actions additionally require a server-verified Treasury Authority.
    /// The admin (Root Authority) key alone never enables them.
    static func canDistribute(health: Health, busy: Bool, hasChain: Bool,
                              hasPending: Bool, hasBalance: Bool, treasuryVerified: Bool) -> Bool {
        treasuryVerified && health == .ready && !busy && hasChain && !hasPending && hasBalance
    }
    static func validSupply(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }),
              value.first != "0", let number = UInt64(value) else { return false }
        return number <= 9_999_999_999
    }
    static func total(amount: UInt64, fee: UInt64) -> UInt64? {
        let (sum, overflow) = amount.addingReportingOverflow(fee)
        return amount > 0 && !overflow ? sum : nil
    }
}


/// In-memory, verified snapshots only. No persistence, new RPCs or authority decisions.
struct RootDashboardSample: Equatable, Identifiable {
    let date: Date
    let height: UInt64?
    let rpcMilliseconds: Double?
    var id: Date { date }
}

struct RootDashboardHistory {
    private(set) var samples: [RootDashboardSample] = []
    private var network: String?
    static let limit = 120
    static let window: TimeInterval = 30 * 60

    mutating func reset() { samples.removeAll(); network = nil }
    mutating func append(_ sample: RootDashboardSample, network identity: String) {
        if network != identity || (samples.last.map { sample.date <= $0.date } ?? false) {
            reset()
            network = identity
        }
        samples.removeAll { sample.date.timeIntervalSince($0.date) > Self.window }
        samples.append(sample)
        if samples.count > Self.limit { samples.removeFirst(samples.count - Self.limit) }
    }

    /// Require exactly four distinct successful validator status RPCs.
    static func meanRPC(_ milliseconds: [Int?]) -> Double? {
        guard milliseconds.count == 4 else { return nil }
        let valid = milliseconds.compactMap { $0 }.filter { $0 >= 0 }
        guard valid.count == 4 else { return nil }
        return valid.reduce(0.0) { $0 + Double($1) } / 4.0
    }
}
