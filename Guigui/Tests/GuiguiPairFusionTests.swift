import XCTest
import UIKit
@testable import Guigui

final class GuiguiPairFusionTests: XCTestCase {
    func testSpiritsUseEachParticipantsDayAndFaceTheirPartner() throws {
        func person(_ id: String, _ day: String) -> GuiguiPairPerson {
            GuiguiPairPerson(id: id, name: "林", profile: GuiguiProfile(pillars: ["day": "癸亥"]),
                             pillars: ["甲辰", "丁巳", day, "庚午"])
        }
        let days = ["甲子", "乙丑", "丙寅", "丁卯", "戊辰", "己巳", "庚午", "辛未", "壬申", "癸酉"]
        let names = ["蓁蓁", "依依", "夭夭", "烛红", "安如", "知春", "如霜", "小星", "潮生", "癸癸"]
        for (index, day) in days.enumerated() {
            let spirit = try XCTUnwrap(PairSpirit(person("a", day)))
            XCTAssertEqual(spirit.name, names[index])
            XCTAssertNotNil(UIImage(named: spirit.assetName))
            XCTAssertEqual(spirit.mirrored(at: .upper), day == "己巳")
            XCTAssertNotEqual(spirit.mirrored(at: .upper), spirit.mirrored(at: .lower))
        }
        XCTAssertEqual(PairSpirit(person("a", "己巳")), PairSpirit(person("b", "己未")))
        XCTAssertNil(PairSpirit(person("self", "")))
    }

    func testSmallScreenKeepsSpiritsClearOfPillarsAndReturnsToOppositeSides() {
        let size = CGSize(width: 320, height: 568)
        let frame = PairFusionFrame(size: size, dark: true)
        for seat in [PairSeat.upper, .lower] {
            let landing = CGRect(x: seat == .upper ? 36 : 232, y: 102, width: 52, height: 52)
            let entry = frame.pose(for: seat, progress: 0.10, landing: landing)
            let radius = landing.width * entry.scale / 2
            if seat == .upper {
                XCTAssertLessThan(entry.center.y + radius, size.height * 0.37)
            } else {
                XCTAssertGreaterThan(entry.center.y - radius, size.height * 0.82)
            }
            XCTAssertEqual(frame.pose(for: seat, progress: 0.72, landing: landing).opacity, 0)
            for p in [0.99, 1.0] {
                let end = frame.pose(for: seat, progress: p, landing: landing)
                XCTAssertEqual(end.center, CGPoint(x: landing.midX, y: landing.midY))
                XCTAssertEqual(end.opacity, 1)
                XCTAssertEqual(end.scale, 1)
                XCTAssertEqual(end.tilt, 0)
            }
        }
    }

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
