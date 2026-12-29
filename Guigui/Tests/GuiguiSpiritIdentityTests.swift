import XCTest
@testable import Guigui

final class GuiguiSpiritIdentityTests: XCTestCase {
    func testTenNamesAndStableVisitorAfterClearingBirth() {
        var spirit = GuiguiSpiritIdentity()
        let visitor = spirit.index
        XCTAssertTrue((0...9).contains(visitor))
        let days = ["甲子", "乙丑", "丙寅", "丁卯", "戊辰", "己巳", "庚午", "辛未", "壬申", "癸酉"]
        let names = ["蓁蓁", "依依", "夭夭", "烛红", "安如", "知春", "如霜", "小星", "潮生", "癸癸"]
        for (index, day) in days.enumerated() {
            spirit.natalDay = day
            XCTAssertEqual(spirit.index, index)
            XCTAssertEqual(spirit.name, names[index])
        }
        spirit.natalDay = nil
        XCTAssertEqual(spirit.index, visitor)
        XCTAssertEqual(spirit.name, names[visitor])
    }

    @MainActor
    func testLegacyBirthdayAndEditsOverrideStalePillars() async {
        let birth = GuiguiProfileStore()
        var p = GuiguiProfile(year: 2024, month: 2, day: 10, hour_known: true, hour: 10, minute: 0,
                             pillars: ["year": "甲辰", "month": "丙寅", "day": "甲辰", "hour": "己巳"])
        let original = await birth.spiritChart(for: p)
        XCTAssertEqual(original?.day, p.pillars?["day"])
        p.hour = 23
        let late = await birth.spiritChart(for: p)
        XCTAssertEqual(late?.day, "乙巳")
        p.date_known = false
        p.year = 2000; p.month = 1; p.day = 1
        let cleared = await birth.spiritChart(for: p)
        XCTAssertNil(cleared)
    }

    @MainActor
    func testBirthdayWithoutTimeOrZoneUsesTheCivilDay() async {
        let birth = GuiguiProfileStore()
        var p = GuiguiProfile(calendar: "lunar", year: 2024, month: 1, day: 1,
                             hour_known: false, hour: 23, birth_timezone: "", date_known: true)
        let lunar = await birth.spiritChart(for: p)
        XCTAssertEqual(lunar?.day, "甲辰")
        XCTAssertNil(lunar?.hour)
        p.calendar = "solar"; p.month = 2; p.day = 10; p.birth_timezone = nil
        let solar = await birth.spiritChart(for: p)
        XCTAssertEqual(solar?.day, "甲辰")
    }
}

#if GUIGUI_STREAM_TEST && targetEnvironment(simulator)
extension SessionRenewalTests {
    func testSpiritFollowsAuthenticatedProfileOnly() async throws {
        let loading = GuiguiStore()
        XCTAssertFalse(loading.needsSpiritBirth)
        try await withChat { store in
            XCTAssertTrue(store.needsSpiritBirth)
            let visitor = store.spiritIndex
            await store.loadProfile()
            XCTAssertEqual(store.spiritIndex, visitor)

            SessionProtocol.profile.withLock { $0 = .saved("owner") }
            await store.loadProfile()
            XCTAssertFalse(store.needsSpiritBirth)
            XCTAssertEqual(store.spiritName, "安如") // 2000-01-01 noon, legacy date_known == nil
            SessionProtocol.profile.withLock { $0 = .unavailable }
            await store.loadProfile()
            XCTAssertFalse(store.needsSpiritBirth)
            XCTAssertEqual(store.spiritIndex, 4)

            SessionProtocol.profile.withLock { $0 = .empty }
            await store.loadProfile()
            XCTAssertTrue(store.needsSpiritBirth)
            XCTAssertEqual(store.spiritIndex, visitor)
            SessionProtocol.profile.withLock { $0 = .saved("owner") }
            await store.loadProfile()
            SessionProtocol.reply.withLock { $0 = .rejected }
            await store.onForeground()
            XCTAssertNil(store.session)
            XCTAssertNil(store.birth.spirit.natalDay)
            XCTAssertFalse(store.needsSpiritBirth)
        }
    }
}
#endif
