import Foundation
import XCTest
@testable import SpyderRoot

final class RootIntelligenceTests: XCTestCase {
    func testExactMonetaryPolicy() {
        let p = RootDashboardPolicy.self
        XCTAssertEqual(p.genesisAtomic + p.reserveAtomic, p.maxAtomic)
        XCTAssertEqual(p.allocations.count, 7)
        XCTAssertEqual(p.allocations.map(\.percent).reduce(0, +), 100)
        XCTAssertEqual(p.allocations.map(\.atomic).reduce(0, +), p.maxAtomic)
        XCTAssertEqual(p.allocations.filter { $0.id != "validators" }.map(\.atomic).reduce(0, +), p.genesisAtomic)
        XCTAssertEqual(p.rewards.count, 15)
        XCTAssertEqual(p.rewards.reduce(0, +), p.reserveAtomic)
        XCTAssertTrue(zip(p.rewards, p.rewards.dropFirst()).allSatisfy { $0.0 > $0.1 })
        XCTAssertEqual(p.validatorFee + p.treasuryFee + p.burnFee, 100)
        XCTAssertEqual(p.allocations.first { $0.id == "founder" }?.cliff, 2)
        XCTAssertEqual(p.allocations.first { $0.id == "team" }?.cliff, 1)
    }
    func testAtomicFormatting() {
        XCTAssertEqual(RootDashboardPolicy.format(0), "0,000000000")
        XCTAssertEqual(RootDashboardPolicy.format(1), "0,000000001")
        XCTAssertEqual(RootDashboardPolicy.format(1234567890123456789), "1 234 567 890,123456789")
        XCTAssertEqual(RootDashboardPolicy.format(RootDashboardPolicy.maxAtomic), "9 999 999 999,000000000")
        XCTAssertEqual(RootDashboardPolicy.format(RootDashboardPolicy.rewards[0]), "314 818 295,172088717")
    }
    private func sample(_ seconds: Int, pid: Int? = 42, cpu: Double? = 15, rss: UInt64? = 1_048_576, rpc: Int? = 4) -> RootNodeSample {
        .init(date: Date(timeIntervalSince1970: Double(seconds)), pid: pid, cpu: cpu, rss: rss, rpc: rpc)
    }
    func testHistoryLimitsAndSessionIsolation() {
        var history = RootNodeHistory()
        for i in 0..<140 {
            let s = sample(i * 8)
            history.append([0: s], at: s.date, network: "A")
        }
        XCTAssertEqual(history.byNode[0]?.count, 120)
        XCTAssertEqual(history.byNode[0]?.first?.date, sample(160).date)
        XCTAssertNil(history.byNode[1]?.last?.cpu)
        let s = sample(4000)
        history.append([1: s], at: s.date, network: "A")
        XCTAssertEqual(history.byNode[1], [s])
        XCTAssertNil(history.byNode[0]?.last?.pid)
        history.append([2: s], at: s.date, network: "B")
        XCTAssertEqual(history.byNode[2], [s])
        XCTAssertNil(history.byNode[1]?.last?.pid)
        let earlier = sample(3900)
        history.append([3: earlier], at: earlier.date, network: "B")
        XCTAssertEqual(history.byNode[3], [earlier])
        history.reset()
        XCTAssertTrue(history.byNode.isEmpty)
    }
    func testChartGapsAndRestarts() {
        let samples = [sample(0), sample(8, cpu: nil), sample(16), sample(24, pid: 43), sample(100, pid: 43), sample(108, pid: nil), sample(116, pid: 43, cpu: -.infinity), sample(124, pid: 43, cpu: 0)]
        let cpu = RootNodeHistory.points(samples, metric: .cpu)
        XCTAssertEqual(cpu.map(\.value), [15, 15, 15, 15, 0])
        XCTAssertEqual(Set(cpu.map(\.segment)).count, 5)
        XCTAssertEqual(RootNodeHistory.points([sample(0)], metric: .ram).first?.value, 1)
        XCTAssertEqual(RootNodeHistory.points([sample(0, rpc: 0)], metric: .rpc).first?.value, 0)
        XCTAssertTrue(RootNodeHistory.points([sample(0, rpc: -1)], metric: .rpc).isEmpty)
    }
    private func history(status: String = "included_in_verified_devnet_block", duplicate: Bool = false) throws -> RootTreasuryHistory {
        func entry(_ id: String, _ height: UInt64) -> [String: Any] {
            ["id": String(repeating: id, count: 64), "height": height, "block_hash": String(repeating: "c", count: 64), "status": status,
             "transaction": ["payload": ["chain_id": "dev", "sender": "treasury", "recipient": "other", "asset_id": "SPD", "amount": 1]]]
        }
        let json: [String: Any] = ["chain_id": "dev", "account": "treasury", "finality": "verified_bft_evidence_research", "tip_height": 11,
                                   "transactions": [entry("a", 9), entry(duplicate ? "a" : "b", 11)], "next_before_height": NSNull()]
        return try JSONDecoder().decode(RootTreasuryHistory.self, from: JSONSerialization.data(withJSONObject: json))
    }
    func testTreasuryPageFiltersFutureAndRejectsUntrustedShape() throws {
        let good = try history()
        XCTAssertEqual(good.confirmedPage(chain: "dev", address: "treasury", agreedHeight: 10)?.map(\.height), [9])
        XCTAssertNil(good.confirmedPage(chain: "other", address: "treasury", agreedHeight: 10))
        XCTAssertNil(good.confirmedPage(chain: "dev", address: "other", agreedHeight: 10))
        XCTAssertNil(good.confirmedPage(chain: "dev", address: "treasury", agreedHeight: 12))
        XCTAssertNil(try history(status: "pending").confirmedPage(chain: "dev", address: "treasury", agreedHeight: 10))
        XCTAssertNil(try history(duplicate: true).confirmedPage(chain: "dev", address: "treasury", agreedHeight: 10))
    }
}
