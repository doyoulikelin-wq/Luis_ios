import XCTest
@testable import Guigui

final class ProfileContractTests: XCTestCase {
    private let fixture = GuiguiProfile(year: 2000, month: 12, day: 22, hour_known: true, hour: 9, minute: 36,
        birthplace: "中国 上海市 浦东新区", birth_longitude: 121.544854, gender: "male",
        birth_timezone: "Asia/Shanghai", date_known: true, birth_country: "CN", birth_province: "上海市",
        birth_city: "上海市", birth_district: "浦东新区", birth_address: "世纪大道")

    func testProfileFieldRoundTripAndAllChartInputsAgree() throws {
        var draft = fixture
        draft.prepareForSave()
        let p = try JSONDecoder().decode(GuiguiProfile.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(p, fixture)
        XCTAssertTrue(p.isComplete)
        let birthZone = try XCTUnwrap(p.birth_timezone)
        let details = try CalendarEngine.birthDetails(p)
        let shape = try CalendarEngine.orbitInput(p)
        let chart = try CalendarEngine.calculate(calendar: p.calendar, year: p.year, month: p.month,
            day: p.day, leapMonth: p.leap_month, hour: p.hour, minute: p.minute, birthZone: birthZone, gender: p.gender)
        let expected = ["庚辰", "戊子", "甲寅", "己巳"]
        XCTAssertEqual([chart.year, chart.month, chart.day, try XCTUnwrap(chart.hour)], expected)
        XCTAssertEqual(shape.pillars, expected)
        XCTAssertEqual(details.pillars.map { ($0?.stem ?? "") + ($0?.branch ?? "") }, expected)
        XCTAssertEqual(shape.gender, fixture.gender)
        XCTAssertEqual(p, fixture)
    }

    func testEachMissingFieldBlocksAndOldDerivedValuesAreRemoved() {
        let omissions: [(inout GuiguiProfile) -> Void] = [
            { $0.date_known = false }, { $0.hour_known = false }, { $0.hour = nil },
            { $0.minute = nil }, { $0.gender = "" }, { $0.birthplace = " " },
            { $0.birth_timezone = nil }, { $0.birth_timezone = "Wrong/Zone" },
            { $0.birth_longitude = nil }, { $0.birth_longitude = 181 }
        ]
        for omit in omissions {
            var draft = fixture
            draft.pillars = ["day": "甲寅"]
            omit(&draft)
            draft.prepareForSave()
            XCTAssertFalse(draft.isComplete)
            XCTAssertFalse(draft.canDisplayChart)
            XCTAssertNil(draft.pillars)
        }
        var old = fixture
        old.date_known = nil
        old.birth_country = nil
        old.birth_longitude = 0
        old.hour = 0
        old.minute = 0
        XCTAssertTrue(old.isComplete)
        old.birth_longitude = nil
        XCTAssertTrue(old.canDisplayChart)
        XCTAssertFalse(old.isComplete)
        old.prepareForSave()
        XCTAssertTrue(old.canDisplayChart)
        old.date_known = false
        XCTAssertFalse(old.canDisplayChart)
        old.date_known = true
        old.birth_timezone = nil
        XCTAssertFalse(old.canDisplayChart)
    }
}
