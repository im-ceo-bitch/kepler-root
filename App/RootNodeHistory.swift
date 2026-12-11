import Foundation

/// Read-only local observations, scoped to the verified network and session.
struct RootNodeSample: Identifiable, Equatable {
    let date: Date
    let pid: Int?
    let cpu: Double?
    let rss: UInt64?
    let rpc: Int?
    var id: Date { date }
}

struct RootNodeHistory {
    private(set) var byNode: [Int: [RootNodeSample]] = [:]
    private var network: String?
    private var last: Date?
    static let limit = 120
    static let window: TimeInterval = 30 * 60

    mutating func reset() { byNode.removeAll(); network = nil; last = nil }
    mutating func append(_ observations: [Int: RootNodeSample], at date: Date, network identity: String) {
        if network != identity || (last.map { date <= $0 } ?? false) { reset() }
        network = identity; last = date
        for index in 0..<4 {
            var samples = byNode[index] ?? []
            let sample = observations[index] ?? .init(date: date, pid: nil, cpu: nil, rss: nil, rpc: nil)
            samples.append(sample)
            samples.removeAll { date.timeIntervalSince($0.date) > Self.window }
            if samples.count > Self.limit { samples.removeFirst(samples.count - Self.limit) }
            byNode[index] = samples
        }
    }

    enum Metric: String, CaseIterable { case cpu, ram, rpc }
    struct Point: Identifiable, Equatable {
        let date: Date
        let value: Double
        let segment: Int
        var id: Date { date }
    }
    static func points(_ samples: [RootNodeSample], metric: Metric) -> [Point] {
        var result: [Point] = [], segment = 0
        var prior: RootNodeSample?
        for sample in samples {
            let value: Double?
            switch metric {
            case .cpu: value = sample.cpu
            case .ram: value = sample.rss.map { Double($0) / 1_048_576 }
            case .rpc: value = sample.rpc.map(Double.init)
            }
            guard let value, value.isFinite, value >= 0, sample.pid != nil else {
                segment += 1; prior = nil; continue
            }
            if let prior, prior.pid != sample.pid || sample.date.timeIntervalSince(prior.date) > 30 { segment += 1 }
            result.append(.init(date: sample.date, value: value, segment: segment)); prior = sample
        }
        return result
    }
}
