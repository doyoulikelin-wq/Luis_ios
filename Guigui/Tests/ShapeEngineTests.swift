import XCTest
import JavaScriptCore
@testable import Guigui

final class ShapeEngineTests: XCTestCase {
    func testHistoryReferenceKeepsObservedZoneAndLegacyMessagesStillDecode() throws {
        var fields: [String: Any] = ["id":"fixture", "role":"user", "content":"为什么亮水？", "citations":[], "created_at":""]
        func decoded() throws -> GuiguiMessage {
            try JSONDecoder().decode(GuiguiMessage.self, from: JSONSerialization.data(withJSONObject: fields))
        }
        XCTAssertNil(try decoded().shape_context)
        XCTAssertFalse(try decoded().hasShapeField)
        fields["shape_context"] = NSNull()
        XCTAssertNil(try decoded().shape_context)
        XCTAssertTrue(try decoded().hasShapeField)
        fields["shape_context"] = ["version":1, "mode":"implicit", "profile_revision":"revision-1",
            "layer":"year", "observed_at":"2023-12-31T16:00:00.123Z", "timezone":"Asia/Shanghai",
            "screen":"element", "element":"水", "pillar":"癸卯", "channel":"branch", "target_slot":3]
        let ref = try XCTUnwrap(try decoded().shape_context)
        XCTAssertEqual(ref.label, "2024-01-01 · 流年癸卯 · 地支卯木")
        XCTAssertEqual(ref.observedDate.map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) }, 1_704_038_400_123)
        XCTAssertEqual(try JSONDecoder().decode(GuiguiShapeContext.self, from: JSONEncoder().encode(ref)), ref)
    }

    private func profile() -> GuiguiProfile {
        var p = GuiguiProfile()
        p.calendar = "solar"; p.year = 1975; p.month = 8; p.day = 27
        p.hour_known = true; p.hour = 4; p.minute = 0; p.gender = "male"
        p.birthplace = "北京"; p.birth_timezone = "Asia/Shanghai"
        return p
    }

    func testFiveElementsPartitionOneNatalTrajectory() throws {
        let context = try XCTUnwrap(JSContext())
        for name in ["lunar-1.7.7", "natal-particles"] {
            let url = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "js"))
            context.evaluateScript(try String(contentsOf: url, encoding: .utf8))
            XCTAssertNil(context.exception)
        }
        context.evaluateScript("""
            const pillars = ['庚辰','壬午','戊申','癸亥'];
            const hidden = pillars.map(pair => LunarUtil.ZHI_HIDE_GAN[pair[1]]);
            const cloud = NatalParticles.build([1,3,0, -2,9,1, 3,-1,2],pillars,hidden);
            """)
        XCTAssertNil(context.exception)
        XCTAssertEqual(context.evaluateScript("cloud.points.length")?.toInt32(), 2400)
        XCTAssertEqual(context.evaluateScript("cloud.byElement.木.length")?.toInt32(), 62)
        XCTAssertEqual(context.evaluateScript("cloud.sources.木.hidden.map(s => s.branch+s.symbol).join('、')")?.toString(), "辰乙、亥甲")
        XCTAssertEqual(context.evaluateScript("cloud.sources.木.visible.length")?.toInt32(), 0)
    }

    func testFiveFlowSnapshotsUseSeparateDriversAndPersonalLinks() async throws {
        let input = BirthInput(birth: "2005-12-25T08:00:00", gender: "female",
                               pillars: ["乙酉", "戊子", "癸未", "丙辰"], observationZone: "Asia/Shanghai")
        let epoch = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-10T20:00:00+08:00")).timeIntervalSince1970 * 1_000
        let engine = OrbitEngine()
        var paths: [[Double]] = []
        for (index, pillar) in ["庚寅", "丙午", "庚子", "戊午", "壬戌"].enumerated() {
            let slice = try await engine.layerSnapshot(input, epochMs: epoch, index: index, pillar: pillar)
            XCTAssertEqual(slice.samples.count, 1_501 * 3)
            XCTAssertEqual(slice.links.count, 2)
            XCTAssertTrue(slice.samples.allSatisfy(\.isFinite))
            for previous in paths { XCTAssertNotEqual(previous, slice.samples) }
            paths.append(slice.samples)
            if index == 1 {
                XCTAssertEqual(slice.elements, ["火", "火"])
                XCTAssertEqual(slice.links.first?.source, "流年干 丙火")
                XCTAssertEqual(slice.links.first?.target, "年干 乙木")
                XCTAssertEqual(slice.links.first?.channel, "stem")
                XCTAssertEqual(slice.links.first?.targetSlot, 0)
                XCTAssertEqual(slice.links.first?.relation, "受生于")
                XCTAssertEqual(try XCTUnwrap(slice.links.first?.strength), sqrt(0.4), accuracy: 1e-8)
            }
        }
        let nextDay = try await engine.layerSnapshot(input, epochMs: epoch + 86_400_000, index: 1, pillar: "丙午")
        XCTAssertEqual(nextDay.samples, paths[1])
    }

    func testFlowHourSnapshotRespectsObservationZoneAtRepeatedHour() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let birth = profile()
        let birthZone = try XCTUnwrap(birth.birth_timezone)
        let input = try CalendarEngine.orbitInput(birth, observationZone: zone)
        let engine = OrbitEngine()
        var paths: [[Double]] = []
        for iso in ["2026-11-01T01:58:00-04:00", "2026-11-01T01:58:00-05:00", "2026-11-01T03:05:00-05:00"] {
            let now = try XCTUnwrap(ISO8601DateFormatter().date(from: iso))
            let reference = try CalendarEngine.calculate(calendar: "solar", year: birth.year, month: birth.month,
                day: birth.day, leapMonth: false, hour: birth.hour, minute: birth.minute, birthZone: birthZone,
                gender: birth.gender, now: now, observationZone: zone.identifier)
            let samples = try XCTUnwrap(reference.analysisInput?["samples"] as? [[String: Any]])
            let pillars = try XCTUnwrap(samples[0]["pillars"] as? [String: Any])
            let hour = try XCTUnwrap(pillars["hour"] as? String)
            let snapshot = try await engine.layerSnapshot(input, epochMs: now.timeIntervalSince1970 * 1_000,
                                                          index: 4, pillar: hour)
            paths.append(snapshot.samples)
        }
        XCTAssertEqual(paths[0], paths[1])
        XCTAssertNotEqual(paths[1], paths[2])
    }

    func testRealSeedAndContinuousTailCrossSolarTerm() async throws {
        let engine = OrbitEngine()
        defer { engine.invalidate() }
        let utc8 = try XCTUnwrap(TimeZone(secondsFromGMT: 28_800))
        let input = try CalendarEngine.orbitInput(profile(), observationZone: utc8)
        let seed = try await engine.generate(input)
        XCTAssertEqual(seed.birthPillars, ["乙卯", "甲申", "乙巳", "戊寅"])
        XCTAssertEqual(seed.hiddenStems, [["乙"], ["庚","壬","戊"], ["丙","庚","戊"], ["甲","丙","戊"]])
        XCTAssertEqual(seed.natal?.count, 9_001 * 3)
        XCTAssertEqual(seed.dayunPeriods.first?.endMs, 374_817_600_000)
        let selected = try XCTUnwrap(ISO8601DateFormatter().date(from: "2020-06-05T12:00:00+08:00"))
        let start = try await engine.generate(input, at: selected.timeIntervalSince1970 * 1000)
        XCTAssertEqual(start.natal, seed.natal)
        XCTAssertEqual(start.flowPillars, ["庚子", "辛巳", "己卯", "庚午"])
        XCTAssertNotEqual(seed.flow, start.flow)
        let before = try await engine.startContinuous()
        XCTAssertEqual(before.flow, start.flow)
        let after = try await engine.advance(civilMilliseconds: 24_192_000)
        XCTAssertEqual(after.flowPillars, ["庚子", "壬午", "己卯", "癸酉"])
        XCTAssertEqual(after.seedPointsRemaining, 8_969)
        XCTAssertEqual(Array(after.flow.prefix((9_001 - 32) * 3)), Array(before.flow.dropFirst(32 * 3)))
        XCTAssertTrue(after.flow.allSatisfy(\.isFinite))
    }

    func testInternationalBirthAndRepeatedHourMatchGuiguiCalendar() async throws {
        var p = profile()
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        p.birth_timezone = zone.identifier
        p.year = 2000; p.month = 9; p.day = 25; p.hour = 23; p.minute = 36
        let input = try CalendarEngine.orbitInput(p, observationZone: zone)
        XCTAssertEqual(input.birth, "2000-09-26T11:36:00")
        let engine = OrbitEngine()
        defer { engine.invalidate() }
        let selected = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-01T01:58:00-04:00"))
        let seed = try await engine.generate(input, at: selected.timeIntervalSince1970 * 1000)
        _ = try await engine.startContinuous()
        let after = try await engine.advance(civilMilliseconds: 4_080_000)
        for frame in [seed, after] {
            let other = try CalendarEngine.calculate(calendar: "solar", year: p.year, month: p.month, day: p.day,
                leapMonth: false, hour: p.hour, minute: p.minute, birthZone: zone.identifier,
                gender: p.gender, now: frame.date, observationZone: zone.identifier)
            XCTAssertEqual(frame.birthPillars, [other.year, other.month, other.day, try XCTUnwrap(other.hour)])
            let samples = try XCTUnwrap(other.analysisInput?["samples"] as? [[String: Any]])
            let pillars = try XCTUnwrap(samples[0]["pillars"] as? [String: Any])
            XCTAssertEqual(frame.flowPillars, ["year", "month", "day", "hour"].compactMap { pillars[$0] as? String })
            XCTAssertEqual(frame.dayun, pillars["luck"] as? String)
        }
    }

    func testLunarInputUnknownHourAndIncompleteProfile() throws {
        var p = profile()
        p.year = 2023; p.month = 3; p.day = 22
        let solar = try CalendarEngine.orbitInput(p)
        p.calendar = "lunar"; p.month = 2; p.day = 1; p.leap_month = true
        XCTAssertEqual(try CalendarEngine.orbitInput(p), solar)
        p.hour_known = false
        XCTAssertThrowsError(try CalendarEngine.orbitInput(p))
        p.hour_known = true; p.gender = ""
        XCTAssertThrowsError(try CalendarEngine.orbitInput(p))
        let frame = Date(timeIntervalSince1970: 1_706_716_800).timeIntervalSince1970 * 1000
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let speeds = EvolutionSpeed.allCases.map { $0.civilMillisecondsPerFrame(at: frame, in: zone) }
        XCTAssertEqual(speeds, speeds.sorted(by: >))
        XCTAssertTrue(speeds.allSatisfy { $0 > 0 && $0 <= 151_200_000 })
    }
}

extension ShapeEngineTests {
    func testRippleScheduleAcrossDayAndExpiration() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-19T14:59:59+08:00"))
        let input = BirthInput(birth: "2000-12-22T09:36:00", gender: "male",
                               pillars: ["庚辰","戊子","甲寅","己巳"], observationZone: zone.identifier)
        let end = start.addingTimeInterval(9 * 3600)
        let plan = try RippleSchedule.build(input: input, start: start, until: end, zone: zone)
        XCTAssertEqual(plan.paths.count, 2)
        XCTAssertEqual(plan.slot(at: start, zone: zone)?.settle, false)
        XCTAssertEqual(plan.slot(at: start.addingTimeInterval(1), zone: zone)?.settle, true)
        XCTAssertEqual(plan.slot(at: start.addingTimeInterval(8 * 3600), zone: zone)?.path, 0)
        XCTAssertEqual(plan.slot(at: start.addingTimeInterval(8 * 3600 + 1), zone: zone)?.path, 1)
        XCTAssertNil(plan.slot(at: end, zone: zone))
        XCTAssertNil(plan.slot(at: start, zone: try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))))
        let loop = try (0...RippleDust.frameCount).map { phase in
            try XCTUnwrap(RippleDust.render(points: plan.paths[0], rank: 0.14, phase: phase).pngData())
        }
        XCTAssertEqual(loop.first, loop.last)
        XCTAssertEqual(Set(loop.dropLast()).count, RippleDust.frameCount)
        let restless = RippleDust.render(points: plan.paths[0], rank: 0.92, phase: 0)
        XCTAssertNotEqual(loop.first, restless.pngData())
    }

    func testRippleScheduleIncludesSpringClockChange() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-08T01:59:59-05:00"))
        let cuts = RippleSchedule.boundaries(from: start, until: start.addingTimeInterval(9000), in: zone)
        XCTAssertEqual(cuts, [start, start.addingTimeInterval(1), start.addingTimeInterval(7201)])
    }
}
