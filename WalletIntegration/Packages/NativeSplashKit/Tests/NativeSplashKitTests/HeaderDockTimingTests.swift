import XCTest
@testable import NativeSplashKit

final class HeaderDockTimingTests: XCTestCase {
    func testPhoneGeometry() {
        let bounds = CGRect(x: 0, y: 0, width: 375, height: 734)
        let mark = HeaderDockTiming.launchFrame(in: bounds)
        XCTAssertEqual(mark.width, 292.5, accuracy: 0.001)
        XCTAssertEqual(mark.midX, bounds.midX)
        XCTAssertEqual(mark.midY, bounds.midY)
        XCTAssertEqual(mark.width / mark.height, HeaderDockTiming.businessAspectRatio, accuracy: 0.001)
    }
    func testTabletCap() { XCTAssertEqual(HeaderDockTiming.launchFrame(in: CGRect(x: 0, y: 0, width: 900, height: 1000)).width, 360) }
    func testShortLandscape() { XCTAssertLessThanOrEqual(HeaderDockTiming.launchFrame(in: CGRect(x: 0, y: 0, width: 800, height: 100), aspectRatio: 1).height, 65) }
    func testInvalidAspectRatio() { XCTAssertEqual(HeaderDockTiming.launchFrame(in: CGRect(x: 0, y: 0, width: 375, height: 700), aspectRatio: .nan), HeaderDockTiming.launchFrame(in: CGRect(x: 0, y: 0, width: 375, height: 700))) }
    func testEmptyBounds() { XCTAssertEqual(HeaderDockTiming.launchFrame(in: .zero), .zero) }
    func testValidDestination() { XCTAssertTrue(HeaderDockTiming.validTarget(CGRect(x: 20, y: 12, width: 140, height: 38), in: CGRect(x: 0, y: 0, width: 375, height: 734))) }
    func testOffscreenDestination() { XCTAssertFalse(HeaderDockTiming.validTarget(CGRect(x: -120, y: 12, width: 140, height: 38), in: CGRect(x: 0, y: 0, width: 375, height: 734))) }
    func testEmptyDestination() { XCTAssertFalse(HeaderDockTiming.validTarget(.zero, in: CGRect(x: 0, y: 0, width: 375, height: 734))) }
    func testDuration() { XCTAssertEqual(HeaderDockTiming.minimumDuration + HeaderDockTiming.flightDuration, 1.18, accuracy: 0.0001); XCTAssertGreaterThan(HeaderDockTiming.minimumDuration, HeaderDockTiming.revealDuration) }
}
