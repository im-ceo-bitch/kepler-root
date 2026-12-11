import XCTest
@testable import SpyderRoot

final class RootOperationsTests: XCTestCase {
    func testHealthDoesNotConfuseProcessCountWithAgreement() {
        func health(_ state: String?, _ agreed: Bool, running: Int = 4, gateway: Bool = true,
                    connected: Bool = true, configured: Bool = true, desired: Bool = true) -> RootOperations.Health {
            RootOperations.health(connected: connected, configured: configured, running: running, gateway: gateway,
                                  desired: desired, consensus: state, agreed: agreed)
        }
        XCTAssertEqual(health("unavailable", false), .waiting)
        XCTAssertEqual(health("agreed", false), .waiting)
        XCTAssertEqual(health("agreed", true), .ready)
        XCTAssertEqual(health("mismatch", false), .mismatch)
        XCTAssertEqual(health("agreed", true, running: 3), .degraded)
        XCTAssertEqual(health("agreed", true, gateway: false), .degraded)
        XCTAssertEqual(health("agreed", true, connected: false), .disconnected)
        XCTAssertEqual(health(nil, false, configured: false), .unconfigured)
        XCTAssertEqual(health(nil, false, running: 0, gateway: false, desired: false), .stopped)
        XCTAssertEqual(health("agreed", true, desired: false), .degraded)
        XCTAssertEqual(RootOperations.health(connected: true, configured: true, running: 4, gateway: true,
            desired: false, consensus: "agreed", agreed: true, lifecycle: "stopping"), .stopping)
        XCTAssertEqual(RootOperations.health(connected: true, configured: true, running: 4, gateway: true,
            desired: true, consensus: "agreed", agreed: true, lifecycle: "recovering"), .waiting)
    }
    func testDistributionRequiresAllGates() {
        for state in [RootOperations.Health.disconnected, .unconfigured, .stopped, .stopping, .degraded, .waiting, .mismatch, .ready] {
            for flags in 0..<32 {
                let busy = flags & 1 != 0, chain = flags & 2 != 0, pending = flags & 4 != 0, balance = flags & 8 != 0, treasury = flags & 16 != 0
                // Only all gates together, including a server-verified Treasury Authority.
                XCTAssertEqual(RootOperations.canDistribute(health: state, busy: busy, hasChain: chain, hasPending: pending, hasBalance: balance, treasuryVerified: treasury), state == .ready && flags == 26)
            }
        }
    }
    func testAmountAndSupplyBoundaries() {
        for s in ["0", "01", "", "1.5", "-1", "10000000000", " 1", "١"] { XCTAssertFalse(RootOperations.validSupply(s)) }
        for s in ["1", "1000000", "9999999999"] { XCTAssertTrue(RootOperations.validSupply(s)) }
        XCTAssertNil(RootOperations.total(amount: 0, fee: 1))
        XCTAssertNil(RootOperations.total(amount: UInt64.max, fee: 1))
        XCTAssertEqual(RootOperations.total(amount: 100, fee: 1), 101)
    }
}

final class RootDashboardHistoryTests: XCTestCase {
    private let origin = Date(timeIntervalSince1970: 1000)
    private func sample(_ offset: Double, height: UInt64? = 20, rpc: Double? = 5) -> RootDashboardSample {
        .init(date: origin.addingTimeInterval(offset), height: height, rpcMilliseconds: rpc)
    }
    func testHistoryBoundAndWindow() {
        var h = RootDashboardHistory()
        for i in 0..<140 { h.append(sample(Double(i) * 8), network: "A") }
        XCTAssertEqual(h.samples.count, 120)
        XCTAssertEqual(h.samples.first?.date, sample(160).date)
        h.append(sample(4000), network: "A")
        XCTAssertEqual(h.samples, [sample(4000)])
    }
    func testResetOnNetworkChangeClockReversalAndLogout() {
        var h = RootDashboardHistory()
        h.append(sample(0), network: "A")
        h.append(sample(8), network: "A")
        h.append(sample(16), network: "B")
        XCTAssertEqual(h.samples, [sample(16)])
        h.append(sample(4), network: "B")
        XCTAssertEqual(h.samples, [sample(4)])
        h.reset()
        XCTAssertTrue(h.samples.isEmpty)
    }
    func testMissingSamplesNeverBecomeZeros() {
        var h = RootDashboardHistory()
        let unavailable = sample(0, height: nil, rpc: nil)
        h.append(unavailable, network: "A")
        XCTAssertNil(h.samples.last?.height)
        XCTAssertNil(h.samples.last?.rpcMilliseconds)
        XCTAssertEqual(RootDashboardHistory.meanRPC([1, 2, 3, 4]), 2.5)
        XCTAssertEqual(RootDashboardHistory.meanRPC([0, 0, 0, 0]), 0)
        XCTAssertNil(RootDashboardHistory.meanRPC([1, 2, 3, nil]))
        XCTAssertNil(RootDashboardHistory.meanRPC([1, 2, 3, -1]))
        XCTAssertNil(RootDashboardHistory.meanRPC([1, 2, 3]))
    }
}
