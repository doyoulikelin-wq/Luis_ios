import SwiftUI
import XCTest
@testable import Guigui

final class GuiguiLocalAppearanceTests: XCTestCase {
    private func check(_ date: String, in zone: String, _ scheme: ColorScheme, next: String,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let iso = ISO8601DateFormatter()
        let period = GuiguiLocalAppearance.Period(at: try XCTUnwrap(iso.date(from: date)),
                                                   timeZone: try XCTUnwrap(TimeZone(identifier: zone)))
        XCTAssertEqual(period.scheme, scheme, file: file, line: line)
        XCTAssertEqual(period.nextChange, try XCTUnwrap(iso.date(from: next)), file: file, line: line)
    }

    func testLocalBoundariesAndMidnight() throws {
        let zone = "Asia/Shanghai"
        let morning = "2026-12-31T07:00:00+08:00"
        let evening = "2026-12-31T19:00:00+08:00"
        let tomorrow = "2027-01-01T07:00:00+08:00"
        try check("2026-12-31T06:59:59+08:00", in: zone, .dark, next: morning)
        try check(morning, in: zone, .light, next: evening)
        try check("2026-12-31T18:59:59+08:00", in: zone, .light, next: evening)
        try check(evening, in: zone, .dark, next: tomorrow)
        try check("2027-01-01T00:00:00+08:00", in: zone, .dark, next: tomorrow)
    }

    func testChangingDeviceZoneAtTheSameInstant() throws {
        let instant = "2026-12-27T12:00:00Z"
        try check(instant, in: "Asia/Shanghai", .dark, next: "2026-12-27T23:00:00Z")
        try check(instant, in: "Asia/Kathmandu", .light, next: "2026-12-27T13:15:00Z")
        try check(instant, in: "America/New_York", .light, next: "2026-12-28T00:00:00Z")
    }

    func testLocalMorningAfterShortAndLongNights() throws {
        let zone = "America/New_York"
        try check("2026-03-07T19:00:00-05:00", in: zone, .dark, next: "2026-03-08T07:00:00-04:00")
        try check("2026-10-31T19:00:00-04:00", in: zone, .dark, next: "2026-11-01T07:00:00-05:00")
    }
}
