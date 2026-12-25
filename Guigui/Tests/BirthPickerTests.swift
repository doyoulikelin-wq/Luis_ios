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

    func testSolarWheelsClampToTheSelectedMonthWithoutRollingForward() {
        let end = BirthPickerDate(year: 2025, month: 6, day: 12)
        let leap = BirthPickerDate.SolarWheels(.init(year: 2024, month: 2, day: 31), through: end)
        XCTAssertEqual(leap.selection, BirthPickerDate(year: 2024, month: 2, day: 29))
        let ordinary = BirthPickerDate.SolarWheels(.init(year: 2023, month: 2, day: leap.selection.day), through: end)
        XCTAssertEqual(ordinary.selection, BirthPickerDate(year: 2023, month: 2, day: 28))
        let april = BirthPickerDate.SolarWheels(.init(year: 2025, month: 4, day: 31), through: end)
        XCTAssertEqual(april.selection, BirthPickerDate(year: 2025, month: 4, day: 30))
        let december = BirthPickerDate.SolarWheels(.init(year: 2025, month: 12, day: 31), through: end)
        XCTAssertEqual(december.months, 1...6)
        XCTAssertEqual(december.days, 1...12)
        XCTAssertEqual(december.selection, end)
    }

    func testSolarWheelRangeEndsOnBirthplaceToday() throws {
        let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: "2024-12-31T16:30:00Z"))
        let shanghai = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let chicago = try XCTUnwrap(TimeZone(identifier: "America/Chicago"))
        let newYear = BirthPickerDate(year: 2025, month: 1, day: 1)
        let east = BirthPickerDate.SolarWheels(newYear, through: BirthPickerDate(instant, in: shanghai))
        XCTAssertEqual(east.years, 1901...2025)
        XCTAssertEqual(east.months, 1...1)
        XCTAssertEqual(east.days, 1...1)
        XCTAssertEqual(east.selection, newYear)
        let first = BirthPickerDate(year: 1901, month: 1, day: 1)
        let chicagoToday = BirthPickerDate(instant, in: chicago)
        let west = BirthPickerDate.SolarWheels(first, through: chicagoToday)
        XCTAssertEqual(west.years, 1901...2024)
        XCTAssertEqual(west.selection, first)
        XCTAssertEqual(west.months, 1...12)
        XCTAssertEqual(west.days, 1...31)
        XCTAssertEqual(BirthPickerDate.SolarWheels(newYear, through: chicagoToday).selection,
                       BirthPickerDate(year: 2024, month: 12, day: 31))
    }

    func testCrossYearEditWritesTheVisibleMonthAndBlocksUnconfirmedSaves() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2024-12-31T16:30:00Z"))
        var form = GuiguiProfile(year: 2025, month: 1, day: 1, hour_known: true, hour: 9, minute: 30,
                                 birthplace: "芝加哥", birth_longitude: -87.63, gender: "female",
                                 birth_timezone: "Asia/Shanghai", date_known: true)
        let original = form
        form.birth_timezone = "America/Chicago"
        let preview = try BirthPickerDate.Selection(form, now: now)
        XCTAssertEqual(preview.displayed, BirthPickerDate(year: 2024, month: 12, day: 31))
        XCTAssertThrowsError(try preview.switching(form, to: "lunar"))
        XCTAssertTrue(form.isComplete)
        XCTAssertThrowsError(try BirthPickerDate.validateForSave(form, now: now))
        var partial = form
        partial.hour_known = false
        XCTAssertFalse(partial.isComplete)
        XCTAssertThrowsError(try BirthPickerDate.validateForSave(partial, now: now))

        let edited = preview.applyingSolar(to: form, day: 30)
        let expected = BirthPickerDate(year: 2024, month: 12, day: 30)
        XCTAssertEqual(edited, expected.applying(to: form, calendar: "solar", confirmed: true))
        XCTAssertNoThrow(try BirthPickerDate.validateForSave(edited, now: now))
        let lunar = try BirthPickerDate.Selection(edited, now: now).switching(edited, to: "lunar")
        XCTAssertEqual(try BirthPickerDate.Selection(lunar, now: now).switching(lunar, to: "solar"), edited)

        form.birth_timezone = "Asia/Shanghai"
        XCTAssertEqual(form, original)
        XCTAssertEqual(try BirthPickerDate.Selection(form, now: now).checkedDate(), BirthPickerDate(original))
    }

    func testDatePreviewAcceptsOnlyAnExplicitConfirmationOrAnUnknownBirthday() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2024-12-31T16:30:00Z"))
        var form = GuiguiProfile(year: 2025, month: 1, day: 1, birth_timezone: "America/Chicago")
        XCTAssertNil(form.date_known)
        XCTAssertThrowsError(try BirthPickerDate.validateForSave(form, now: now))
        form.date_known = false
        XCTAssertNoThrow(try BirthPickerDate.validateForSave(form, now: now))
        let preview = try BirthPickerDate.Selection(form, now: now)
        let accepted = preview.displayed.applying(to: form, calendar: form.calendar, confirmed: true)
        XCTAssertEqual(accepted.date_known, true)
        XCTAssertEqual(BirthPickerDate(accepted), BirthPickerDate(year: 2024, month: 12, day: 31))
        XCTAssertNoThrow(try BirthPickerDate.validateForSave(accepted, now: now))
        form.birth_timezone = "Asia/Shanghai"
        let lunar = try BirthPickerDate.Selection(form, now: now).switching(form, to: "lunar")
        XCTAssertEqual(lunar.date_known, false)
        XCTAssertEqual(try BirthPickerDate.Selection(lunar, now: now).switching(lunar, to: "solar"), form)
        var west = lunar
        west.birth_timezone = "America/Chicago"
        let lunarPreview = try BirthPickerDate.Selection(west, now: now)
        XCTAssertEqual(try lunarPreview.displayed.converted(to: "solar"), BirthPickerDate(accepted))
        XCTAssertNoThrow(try BirthPickerDate.validateForSave(west, now: now))
        west.date_known = true
        XCTAssertThrowsError(try BirthPickerDate.validateForSave(west, now: now))
        form.prepareForSave()
        XCTAssertEqual(form.date_known, false)
        XCTAssertEqual(BirthPickerDate(form), BirthPickerDate(GuiguiProfile()))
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
