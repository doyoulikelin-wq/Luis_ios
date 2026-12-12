import XCTest
@testable import Guigui

final class BirthPickerTests: XCTestCase {
    func testSolarDatesStayCivilAcrossTimeZonesAndLeapYears() throws {
        let leap = BirthPickerDate(year: 2024, month: 2, day: 29)
        XCTAssertEqual(BirthPickerDate(leap.civilDate), leap)
        let nextDay = try XCTUnwrap(BirthPickerDate.civil.date(byAdding: .day, value: 1, to: leap.civilDate))
        XCTAssertEqual(BirthPickerDate(nextDay), BirthPickerDate(year: 2024, month: 3, day: 1))
        let february = BirthPickerDate(year: 2023, month: 2, day: 28)
        XCTAssertEqual(BirthPickerDate(february.civilDate + 86400), BirthPickerDate(year: 2023, month: 3, day: 1))

        let midnight = try XCTUnwrap(ISO8601DateFormatter().date(from: "2024-02-28T16:00:00Z"))
        let shanghai = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let chicago = try XCTUnwrap(TimeZone(identifier: "America/Chicago"))
        XCTAssertEqual(BirthPickerDate(midnight, in: shanghai), leap)
        XCTAssertEqual(BirthPickerDate(midnight, in: chicago).day, 28)
    }

    func testCalendarSwitchKeepsBirthdayAndRemainingFields() throws {
        var profile = GuiguiProfile()
        profile.year = 2023; profile.month = 3; profile.day = 22
        profile.gender = "female"; profile.hour_known = true; profile.hour = 23; profile.minute = 5
        profile.birthplace = "上海市"; profile.birth_longitude = 121.47
        profile.date_known = true
        let lunar = try BirthPickerDate(profile).converted(to: "lunar")
        XCTAssertEqual(lunar, BirthPickerDate(year: 2023, month: -2, day: 1))
        let changed = lunar.applying(to: profile, calendar: "lunar", confirmed: profile.date_known)
        XCTAssertTrue(changed.leap_month)
        XCTAssertEqual(changed.month, 2)
        let back = try BirthPickerDate(changed).converted(to: "solar")
        XCTAssertEqual(back.applying(to: changed, calendar: "solar", confirmed: changed.date_known), profile)
        XCTAssertFalse(lunar.applying(to: profile, calendar: "lunar", confirmed: false).date_known == true)
        XCTAssertThrowsError(try BirthPickerDate(year: 1901, month: 1, day: 1).converted(to: "lunar"))
    }

    func testLunarWheelsFollowLeapMonthsLengthsAndBirthplaceToday() throws {
        let limit = BirthPickerDate(year: 2025, month: -6, day: 4)
        let feb = BirthPickerDate(year: 2023, month: 2, day: 30)
        let leapFeb = try feb.selecting(year: 2023, month: -2, through: limit)
        XCTAssertEqual(leapFeb, BirthPickerDate(year: 2023, month: -2, day: 29))
        let nextYear = try leapFeb.selecting(year: 2024, month: -2, through: limit)
        XCTAssertEqual(nextYear, BirthPickerDate(year: 2024, month: 2, day: 29))
        XCTAssertEqual(try BirthPickerDate.lunarMonths(2024, through: limit).map(\.number), Array(1...12))
        XCTAssertEqual(try BirthPickerDate.lunarMonths(2025, through: limit).map(\.number), [1,2,3,4,5,6,-6])
        XCTAssertEqual(try feb.selecting(year: 2025, month: 9, through: limit), limit)
        XCTAssertEqual(try feb.selecting(year: 2025, month: 6, through: limit).day, 30)
    }
}
