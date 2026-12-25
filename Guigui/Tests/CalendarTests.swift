import CoreText
import SwiftUI
import XCTest
import UIKit
@testable import Guigui

final class CalendarTests: XCTestCase {
    func testDailyFortuneChangesAtLocalZiAndStaysThroughMidnight() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let boundary = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-12T15:00:00Z"))
        let before = try CalendarEngine.dailyFortune(at: boundary - 1, zone: zone, natalDay: "甲子")
        let after = try CalendarEngine.dailyFortune(at: boundary, zone: zone, natalDay: "甲子")
        XCTAssertEqual(before.reading.day, "庚申")
        XCTAssertEqual(before.until, boundary)
        XCTAssertEqual(after.reading.day, "辛酉")
        XCTAssertEqual(after.until, boundary + 86400)
        XCTAssertEqual(try CalendarEngine.dailyFortune(at: boundary + 3600, zone: zone, natalDay: "甲子").reading, after.reading)
        let london = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
        let other = try CalendarEngine.dailyFortune(at: boundary, zone: london, natalDay: nil)
        XCTAssertEqual(other.reading.day, "庚申")
        XCTAssertEqual(other.reading.timezone, london.identifier)
        XCTAssertNotEqual(other.reading.score, before.reading.score)
    }

    @MainActor
    func testDailyFortuneFitsAndCoversTitleAndBodyGlyphs() {
        let stems = Array("甲乙丙丁戊己庚辛壬癸")
        let branches = Array("子丑寅卯辰巳午未申酉戌亥")
        var scores = "", phrases = ""
        for i in 0..<60 {
            let day = String(stems[i % 10]) + String(branches[i % 12])
            let reading = GuiguiDailyFortune.make(day: day, month: "庚子", natalDay: "甲子", zone: .current)
            XCTAssertTrue((0...100).contains(reading.score))
            XCTAssertLessThanOrEqual(reading.scoreText.count, 4)
            XCTAssertEqual(reading.suitable.map(\.count), [4, 4])
            XCTAssertEqual(reading.avoid.map(\.count), [4, 4])
            scores += reading.scoreText
            phrases += reading.suitable.joined() + reading.avoid.joined()
        }

        // Match GuiguiFortuneHeader's four lettering roles at a 20 pt unit.
        let unit: CGFloat = 20
        checkFortuneGlyphs("今日运势", size: unit * 0.98, emphasis: true)
        checkFortuneGlyphs(scores, size: unit * 1.2, emphasis: true)
        checkFortuneGlyphs("宜不宜", size: unit * 1.07, emphasis: true)
        checkFortuneGlyphs(phrases, size: unit, emphasis: false)
    }

    @MainActor
    private func checkFortuneGlyphs(_ text: String, size: CGFloat, emphasis: Bool) {
        let face = emphasis ? "STXingkaiSC-Bold" : "STXingkaiSC-Light"
        let installed = UIFont(name: face, size: size)
        let font = GuiguiType.fixed(size, emphasis: emphasis)
        XCTAssertEqual(font, installed == nil
            ? .system(size: size, weight: emphasis ? .bold : .regular)
            : .custom(face, fixedSize: size))
        let base: CTFont
        if #available(iOS 26, *) {
            base = font.resolve(in: EnvironmentValues().fontResolutionContext).ctFont
        } else {
            base = (installed ?? UIFont.systemFont(ofSize: size, weight: emphasis ? .bold : .regular)) as CTFont
        }
        // The system font relies on a cascade for Chinese. Check the font
        // actually selected for each character, including offline launches.
        for character in Set(text) {
            let sample = String(character)
            let chars = Array(sample.utf16)
            let resolved = CTFontCreateForString(base, sample as CFString, CFRange(location: 0, length: chars.count))
            let name = CTFontCopyPostScriptName(resolved) as String
            if installed != nil { XCTAssertEqual(name, face, sample) }
            XCTAssertFalse(name.contains("LastResort"), sample)
            var glyphs = [CGGlyph](repeating: 0, count: chars.count)
            XCTAssertTrue(CTFontGetGlyphsForCharacters(resolved, chars, &glyphs, chars.count), "\(sample) · \(name)")
        }
    }

    private func calculate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int?, _ minute: Int = 0,
                           calendar: String = "solar", leap: Bool = false, zone: String = "Asia/Shanghai") throws -> GuiguiChart {
        try CalendarEngine.calculate(calendar: calendar, year: year, month: month, day: day, leapMonth: leap,
          hour: hour, minute: hour == nil ? nil : minute, birthZone: zone, gender: "male",
          now: ISO8601DateFormatter().date(from: "2026-12-02T05:00:00Z")!, observationZone: "Asia/Shanghai")
    }

    func testLunarNewYearMatchesGregorianAndHourlySample() throws {
        let solar = try calculate(2024,2,10,10)
        let lunar = try calculate(2024,1,1,10,calendar:"lunar")
        XCTAssertEqual([solar.year,solar.month,solar.day,solar.hour], ["甲辰","丙寅","甲辰","己巳"])
        XCTAssertEqual([solar.year,solar.month,solar.day,solar.hour], [lunar.year,lunar.month,lunar.day,lunar.hour])
        let older = try calculate(1990,6,15,14,30)
        let sample = try XCTUnwrap((older.analysisInput?["samples"] as? [[String:Any]])?.first)
        XCTAssertEqual((sample["pillars"] as? [String:String])?.count, 5)
        XCTAssertEqual(sample["at"] as? String, "2026-12-02T05:00:00Z")
        XCTAssertEqual(older.validUntil, ISO8601DateFormatter().date(from:"2026-12-02T07:00:00Z")!)
    }

    func testCurrentSampleUsesObservationZoneWithoutChangingBirthPillars() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-02T08:10:00Z"))
        func observed(in zone: String) throws -> GuiguiChart {
            try CalendarEngine.calculate(calendar: "solar", year: 2000, month: 2, day: 5, leapMonth: false,
                hour: 12, minute: 0, birthZone: "Asia/Shanghai", gender: "female", now: now, observationZone: zone)
        }
        let shanghai = try observed(in: "Asia/Shanghai")
        let london = try observed(in: "Europe/London")
        XCTAssertEqual(shanghai.analysisInput?["pillars"] as? [String: String], london.analysisInput?["pillars"] as? [String: String])
        func sample(_ chart: GuiguiChart) throws -> [String: String] {
            let row = try XCTUnwrap((chart.analysisInput?["samples"] as? [[String: Any]])?.first)
            XCTAssertEqual(row["at"] as? String, "2026-12-02T08:10:00Z")
            return try XCTUnwrap(row["pillars"] as? [String: String])
        }
        XCTAssertNotEqual(try sample(shanghai)["hour"], try sample(london)["hour"])
        XCTAssertEqual(shanghai.observationZone, "Asia/Shanghai")
        XCTAssertEqual(london.observationZone, "Europe/London")
        XCTAssertTrue(shanghai.validUntil > now && london.validUntil > now)
    }

    func testBeforeFirstLuckPeriodIncludesFourCurrentPillars() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-02T05:00:00Z"))
        func chart(gender: String) throws -> GuiguiChart {
            try CalendarEngine.calculate(calendar: "solar", year: 2026, month: 12, day: 2, leapMonth: false,
                  hour: 12, minute: 30, birthZone: "Asia/Shanghai", gender: gender, now: now, observationZone: "Asia/Shanghai")
        }
        let before = try chart(gender: "male")
        let input = try XCTUnwrap(before.analysisInput)
        let row = try XCTUnwrap((input["samples"] as? [[String: Any]])?.first)
        let flow = try XCTUnwrap(row["pillars"] as? [String: Any])
        XCTAssertTrue(JSONSerialization.isValidJSONObject(input))
        XCTAssertTrue(flow["luck"] is NSNull)
        for key in ["year", "month", "day", "hour"] { XCTAssertNotNil(flow[key] as? String) }
        XCTAssertEqual(row["at"] as? String, "2026-12-02T05:00:00Z")
        XCTAssertGreaterThan(before.validUntil, now)
        let unknown = try chart(gender: "")
        XCTAssertEqual((unknown.analysisInput?["samples"] as? [[String: Any]])?.count, 0)
    }

    func testReadingDecodesLegacyAndRankedResults() throws {
        let old = #"{"status":"no_additional_need","explanation":"","alternatives":[],"citations":[]}"#
        let ranked = """
        {"status":"determined","explanation":"","alternatives":[{"elements":["木","火"],"primary":[],"secondary":[]}],"citations":[],
        "algorithm_version":"GX-120-TOPK-V2.1","baseline":{"primary_god":"甲","secondary_god":"丙"},
        "actions":[{"rank":1,"name":"支寅","delta_J":"0.24529"},{"rank":1,"name":"明甲","delta_J":"0.24529"}],
        "directions":[{"rank":1,"elements":["木","火"],"V":"0.13265","pure":true},{"rank":2,"elements":[],"V":"0","pure":true}]}
        """
        let analysis = try JSONDecoder().decode(GuiguiAnalysis.self, from: Data("""
        {"status":"ready","current":\(ranked),"natal":\(old),"citations":[]}
        """.utf8))
        let current = try XCTUnwrap(analysis.current)
        XCTAssertEqual(current.actions?.map(\.rank), [1, 1])
        XCTAssertEqual(current.actions?.first?.delta_J, "0.24529")
        XCTAssertEqual(current.directions?.map(\.displayName), ["木、火", "不另加五行"])
        XCTAssertEqual(current.baseline?.primary_god, "甲")
        XCTAssertEqual(current.alternatives.first?.primary, [])
        let previous = try XCTUnwrap(analysis.natal)
        XCTAssertNil(previous.directions)
        XCTAssertNil(previous.actions)
        XCTAssertEqual(previous.status, "no_additional_need")
    }

    func testLeapMonthAndInvalidCivilDays() throws {
        let leap = try calculate(2023,2,1,10,calendar:"lunar",leap:true)
        let solar = try calculate(2023,3,22,10)
        XCTAssertEqual(leap.day,solar.day)
        XCTAssertThrowsError(try calculate(2023,3,1,10,calendar:"lunar",leap:true))
        XCTAssertThrowsError(try calculate(2024,2,30,10))
        XCTAssertThrowsError(try calculate(2024,3,10,2,30,zone:"America/New_York"))
    }

    func testMissingHourNeverBecomesNoonInTheRequest() throws {
        let chart = try calculate(1990,6,15,nil)
        XCTAssertNil(chart.hour); XCTAssertNil(chart.analysisInput)
        XCTAssertTrue(chart.note?.contains("时辰未知") == true)
        let before = try calculate(1990,6,15,22)
        let after = try calculate(1990,6,15,23)
        XCTAssertNotEqual(before.day,after.day)
    }

    func testSolarTermAtSameInstantAcrossTimeZones() throws {
        // 2024 立春 16:27:07 UTC+8. The local civil day/hour remain local.
        let before = try calculate(2024,2,4,0,26,zone:"America/Los_Angeles")
        let after = try calculate(2024,2,4,0,28,zone:"America/Los_Angeles")
        let shanghai = try calculate(2024,2,4,16,28)
        XCTAssertEqual(before.year,"癸卯"); XCTAssertEqual(after.year,"甲辰")
        XCTAssertEqual(after.month,shanghai.month)
        XCTAssertNotEqual(after.hour,shanghai.hour)
    }

    func testBirthWindowUsesSavedCivilChartAndSolarClock() throws {
        var p = GuiguiProfile()
        p.year = 2000; p.month = 12; p.day = 22; p.hour_known = true
        p.hour = 9; p.minute = 36; p.gender = "male"; p.birthplace = "上海"
        let d = try CalendarEngine.birthDetails(p)
        XCTAssertEqual(d.pillars.map { ($0?.stem ?? "") + ($0?.branch ?? "") }, ["庚辰", "戊子", "甲寅", "己巳"])
        XCTAssertEqual(d.overview.lunar, "2000年冬月廿七 巳时")
        XCTAssertEqual(d.dayMaster, "甲木")
        XCTAssertTrue(d.strength.contains("木相"))
        XCTAssertTrue(d.trueSolar.hasSuffix("（城市中心）"))
        XCTAssertTrue(d.pattern.contains("正印"))
        XCTAssertEqual(GuiguiBirthplace.referenceLongitude("安徽省合肥市", zone: "Asia/Shanghai")!, 117.28, accuracy: 0.12)
        p.birthplace = "未知地点"
        XCTAssertEqual(try CalendarEngine.birthDetails(p).trueSolar, "待补出生地经度")
        p.birth_longitude = 0
        let manual = try CalendarEngine.birthDetails(p)
        XCTAssertTrue(manual.trueSolar.hasPrefix("约 2000-12-22 01:"))
        XCTAssertEqual(manual.dayMaster, d.dayMaster)
        p.hour_known = false
        let unknown = try CalendarEngine.birthDetails(p)
        XCTAssertNil(unknown.pillars[3]); XCTAssertFalse(unknown.overview.solar.contains(":"))
        XCTAssertTrue(unknown.trueSolar.contains("未填")); XCTAssertTrue(unknown.yinYang.contains("三柱"))
    }

    func testJune1989HistoricalClockAndLunarInput() throws {
        var p = GuiguiProfile()
        p.year = 1989; p.month = 6; p.day = 11; p.hour = 15; p.minute = 0
        p.hour_known = true; p.gender = "male"; p.birthplace = "乌兰浩特"
        // UTC+8 standard time (no DST) as used by the reference image.
        p.birth_timezone = "Etc/GMT-8"; p.birth_longitude = 122.08
        let standard = try CalendarEngine.birthDetails(p)
        XCTAssertEqual(standard.overview.commander, "丙火用事")
        XCTAssertEqual(standard.previousTerm, "芒种  1989-06-06 01:05:13")
        XCTAssertEqual(standard.nextTerm, "小暑  1989-07-07 11:19:25")
        XCTAssertTrue(standard.trueSolar.hasPrefix("约 1989-06-11 15:"))
        p.birth_timezone = "Asia/Shanghai"
        let summer = try CalendarEngine.birthDetails(p)
        XCTAssertTrue(summer.trueSolar.hasPrefix("约 1989-06-11 14:"))
        XCTAssertEqual(summer.previousTerm, "芒种  1989-06-06 02:05:13")
        p.calendar = "lunar"; p.month = 5; p.day = 8
        let lunar = try CalendarEngine.birthDetails(p)
        XCTAssertEqual(lunar.overview.solar, summer.overview.solar)
        XCTAssertEqual(lunar.trueSolar, summer.trueSolar)
    }
}
