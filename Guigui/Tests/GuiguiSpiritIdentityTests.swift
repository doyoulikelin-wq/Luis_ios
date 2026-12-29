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
    func testFirstMessageUsesProfileResolvedDuringSend() async throws {
        try await withChat { store in
            await store.open(GuiguiConversation(id: "fixture", title: "测试", created_at: "", updated_at: ""))
            XCTAssertTrue(store.needsSpiritBirth)
            var pair = GuiguiPairDialog.Turn(question: "怎么相处？")
            // The regular preflight GET is the first time this device sees the saved birth.
            SessionProtocol.profile.withLock { $0 = .saved(SessionProtocol.revision) }
            SessionProtocol.delivery.withLock { $0 = .completed }
            await store.send(question: "你叫什么名字？")
            XCTAssertEqual(store.spiritIndex, 4)
            XCTAssertEqual(try self.requestBodies().compactMap { $0["spirit_index"] as? Int }, [4])
            let body = pair.requestBody(content: pair.question, currentSpirit: store.spiritIndex)
            XCTAssertEqual(body["spirit_index"] as? Int, 4)
            XCTAssertEqual(pair.requestBody(content: "怎么相处？", currentSpirit: 7)["spirit_index"] as? Int, 4)
        }
    }

    func testSpiritStaysWithOriginalChatAndPairRequestsOnRetry() async throws {
        try await withChat { store in
            await store.open(GuiguiConversation(id: "fixture", title: "测试", created_at: "", updated_at: ""))
            let visitor = store.spiritIndex
            var pair = GuiguiPairDialog.Turn(question: "怎么相处？")
            let content = "合盘（不用账号档案）\n甲方：丙子 壬辰 戊子 壬子\n乙方：庚辰 戊子 甲寅 己巳\n" + pair.question
            let first = pair.requestBody(content: content, currentSpirit: visitor)

            SessionProtocol.delivery.withLock { $0 = .disconnected }
            await store.send(question: "你叫什么名字？")
            XCTAssertNotNil(store.failedDraft)
            SessionProtocol.profile.withLock { $0 = .saved(SessionProtocol.revision) }
            await store.loadProfile()
            XCTAssertEqual(store.spiritIndex, 4)

            SessionProtocol.delivery.withLock { $0 = .completed }
            await store.send(retrying: true)
            XCTAssertNil(store.failedDraft)
            SessionProtocol.delivery.withLock { $0 = .disconnected }
            await store.send(question: "你是谁？")
            let requests = try self.requestBodies()
            XCTAssertEqual(requests.compactMap { $0["spirit_index"] as? Int }, [visitor, visitor, 4])
            let ids = requests.compactMap { $0["client_id"] as? String }
            XCTAssertEqual(Set(ids.prefix(2)).count, 1)
            XCTAssertEqual(Set(ids).count, 2)

            let retry = pair.requestBody(content: content, currentSpirit: store.spiritIndex)
            XCTAssertEqual(first as NSDictionary, retry as NSDictionary)
            XCTAssertEqual(retry["spirit_index"] as? Int, visitor)
            XCTAssertEqual(retry["content"] as? String, content)
        }
    }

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
