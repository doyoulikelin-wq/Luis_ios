import XCTest
@testable import Guigui

final class GuiguiPairFusionTests: XCTestCase {
    func testBackgroundPausesAndReduceMotionKeepsProgress() {
        let start = ContinuousClock.now
        var run = PairFusionPlayback()
        XCTAssertEqual(run.schedule(.milliseconds(2600), at: start), .milliseconds(2600))
        XCTAssertNil(run.schedule(.zero, at: start + .milliseconds(1300)))
        XCTAssertFalse(run.running)
        XCTAssertFalse(run.finish())
        let resumed = start + .seconds(20)
        XCTAssertEqual(run.progress(at: resumed), 0.5, accuracy: 0.0001)
        XCTAssertEqual(run.schedule(.milliseconds(330), at: resumed), .milliseconds(165))
        XCTAssertEqual(run.progress(at: resumed + .milliseconds(165)), 1)
        XCTAssertTrue(run.finish())
        XCTAssertFalse(run.finish())
        XCTAssertNil(run.schedule(.seconds(1), at: resumed + .seconds(2)))
    }

    func testSkipOrExitRetiresPendingCompletion() {
        let start = ContinuousClock.now
        var run = PairFusionPlayback()
        _ = run.schedule(.milliseconds(2600), at: start)
        run.cancel()
        XCTAssertFalse(run.running)
        XCTAssertFalse(run.finish())
        XCTAssertNil(run.schedule(.milliseconds(330), at: start + .seconds(3)))
    }
}
