import XCTest
@testable import NativeSplashKit
final class SplashTimingTests: XCTestCase {
    func testOriginalDelays() { XCTAssertEqual(SplashTiming.delays, [0, 0.06, 0.12, 0.24, 0.38, 0.72]) }
    func testMinimum() { XCTAssertEqual(SplashTiming.remaining(elapsed: 0), 1.28, accuracy: 0.0001) }
    func testPartial() { XCTAssertEqual(SplashTiming.remaining(elapsed: 0.5), 0.78, accuracy: 0.0001) }
    func testLateReadiness() { XCTAssertEqual(SplashTiming.remaining(elapsed: 3), 0) }
    func testInvalid() { XCTAssertEqual(SplashTiming.remaining(elapsed: .nan), 0) }
    func testNegative() { XCTAssertEqual(SplashTiming.remaining(elapsed: -1), 1.28, accuracy: 0.0001) }
    func testLastLayerCompletesBeforeExit() { XCTAssertLessThanOrEqual(0.72 + 0.5, SplashTiming.minimumDuration) }
}
