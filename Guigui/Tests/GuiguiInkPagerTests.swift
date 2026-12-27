import XCTest
@testable import Guigui

final class GuiguiInkPagerTests: XCTestCase {
    private let home = GuiguiInkTravel(origin: .renli, height: 0.48)

    func testVerticalAndAmbiguousDiagonalsStayWithTheChild() {
        XCTAssertFalse(GuiguiInkTravel.isHorizontal(CGPoint(x: 8, y: 70)))
        XCTAssertFalse(GuiguiInkTravel.isHorizontal(CGPoint(x: -35, y: -33)))
        XCTAssertTrue(GuiguiInkTravel.isHorizontal(CGPoint(x: -50, y: 8)))
        XCTAssertTrue(GuiguiInkTravel.isHorizontal(CGPoint(x: 50, y: -8)))
    }

    func testTwoDirectionsAndBothReturns() {
        let pulse = GuiguiInkTravel(origin: .pulse, height: 0.5)
        let pair = GuiguiInkTravel(origin: .pair, height: 0.5)
        XCTAssertEqual(home.moved(by: -0.45).destination(speed: 0, cancelled: false), .pair)
        XCTAssertEqual(home.moved(by: 0.45).destination(speed: 0, cancelled: false), .pulse)
        XCTAssertEqual(pulse.moved(by: -0.35).destination(speed: 0, cancelled: false), .renli)
        XCTAssertEqual(pair.moved(by: 0.35).destination(speed: 0, cancelled: false), .renli)
        XCTAssertEqual(pulse.moved(by: 0.8), pulse)
        XCTAssertEqual(pair.moved(by: -0.8), pair)
        XCTAssertEqual(pulse.moved(by: -2).position, 1)
        XCTAssertEqual(pair.moved(by: 2).position, 1)
    }

    func testSpeedDoesNotCommitATapOrOverrideCancellation() {
        XCTAssertEqual(home.moved(by: 0.04).destination(speed: 3, cancelled: false), .renli)
        XCTAssertEqual(home.moved(by: -0.13).destination(speed: 0, cancelled: false), .renli)
        XCTAssertEqual(home.moved(by: -0.13).destination(speed: -1.8, cancelled: false), .pair)
        XCTAssertEqual(home.moved(by: 0.9).destination(speed: 4, cancelled: true), .renli)
        XCTAssertEqual(home.moved(by: -0.64).destination(speed: 2, cancelled: false), .renli)
    }

    func testSameSeamInOppositeDirectionsAndRetraceAcrossHome() {
        let left = home.moved(by: -0.45)
        let right = GuiguiInkTravel(origin: .pair, height: 0.48).moved(by: 0.55)
        XCTAssertEqual(left.seam, 0.55, accuracy: 0.0001)
        XCTAssertEqual(left.seam, right.seam, accuracy: 0.0001)
        XCTAssertEqual(left.position, right.position, accuracy: 0.0001)
        XCTAssertEqual(left.moved(by: 0.45), home)
        XCTAssertTrue(left.moved(by: 0.7).touchesPulse)
        XCTAssertFalse(right.touchesPulse)
    }

    func testInterruptSettlingAtPresentedPosition() {
        let release = home.moved(by: -0.4)
        let caught = release.settling(to: .pair, fraction: 0.5)
        XCTAssertEqual(caught.position, 1.925, accuracy: 0.0001)
        XCTAssertEqual(caught.moved(by: 0), caught)
        let reversed = caught.moved(by: 0.8)
        XCTAssertEqual(reversed.destination(speed: 0, cancelled: false), .renli)
        XCTAssertEqual(reversed.settling(to: .renli, fraction: 1).position, 1, accuracy: 0.0001)
        XCTAssertEqual(release.settling(to: .pair, fraction: 1).position, 2, accuracy: 0.0001)
    }
}
