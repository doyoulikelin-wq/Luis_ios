import XCTest
@testable import Guigui

final class StarTurnTests: XCTestCase {
    private let reference = GuiguiShapeContext(mode: "explicit", profile_revision: "r1", layer: "hour",
        observed_at: "2026-01-01T00:00:00Z", timezone: "Asia/Shanghai", screen: "map")

    private func message(_ id: String, _ role: String, stamp: String = "",
                         shape: Any? = nil, image: String? = nil) throws -> GuiguiMessage {
        var fields: [String: Any] = ["id": id, "role": role, "content": "同样的文字", "citations": [], "created_at": stamp]
        fields["shape_context"] = shape
        fields["image_id"] = image
        return try JSONDecoder().decode(GuiguiMessage.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    func testTianjiEntryFindsAnswerAcrossPagesAndClearsOnlyTheOldReading() throws {
        var rows = try [message("orphan", "assistant")]
        for i in 0..<44 {
            rows.append(try message("q\(i)", "user"))
            rows.append(try message("a\(i)", "assistant"))
        }
        let position = GuiguiStarPosition()
        position.expanded = .sources
        position.readingOffset = 120
        XCTAssertTrue(position.locate("a1", in: rows))
        XCTAssertEqual(position.past, "q1")
        XCTAssertGreaterThanOrEqual(position.pageCount, 43)
        XCTAssertNil(position.expanded)
        XCTAssertNil(position.readingOffset)
        XCTAssertFalse(position.locate("missing", in: rows))
        XCTAssertEqual(position.past, "q1")
        XCTAssertTrue(position.locate("orphan", in: rows))
        XCTAssertEqual(position.past, "orphan")
        XCTAssertTrue(position.locate("a43", in: rows))
        XCTAssertNil(position.past)
        rows.append(GuiguiMessage(pending: "pending", content: "问题"))
        XCTAssertTrue(position.locate("pending", in: rows))
        XCTAssertNil(position.past)
    }

    func testHistoryAndSearchShareModeWithoutGuessingFromWords() throws {
        func check(_ expected: GuiguiAnswerMode?, _ extra: [String: Any], role: String = "assistant") throws {
            var row: [String: Any] = ["role": role, "id": "a", "content": "今天和朋友聊到风水命理",
                                     "citations": [], "created_at": "", "conversation_id": "c"]
            row.merge(extra) { _, new in new }
            let data = try JSONSerialization.data(withJSONObject: row)
            XCTAssertEqual(try JSONDecoder().decode(GuiguiMessage.self, from: data).answerMode, expected)
            XCTAssertEqual(try JSONDecoder().decode(GuiguiMemoryItem.self, from: data).answerMode, expected)
        }
        try check(.tianji, ["answer_mode": "tianji"])
        try check(.tianji, ["detail": "旧记录有详细推演"])
        try check(.tianji, ["citations": [["book": "癸癸风水规则", "chapter": "卧室"]]])
        try check(.renli, ["answer_mode": "renli"])
        try check(nil, ["answer_mode": "unknown", "detail": "  "])
        try check(nil, [:])
        try check(nil, ["answer_mode": "tianji"], role: "user")
    }

    func testOnlyAdjacentMessagesPairAndOrphansStayInOrder() throws {
        let history = try [
            message("a0", "assistant"), message("q1", "user"), message("q2", "user"), message("a2", "assistant"),
            message("a3", "assistant"), message("q4", "user"), message("gap", "system"), message("a5", "assistant")
        ]
        let turns = GuiguiStarTurn.pair(history, pendingReference: reference, startedAt: .now)
        XCTAssertEqual(turns.map(\.id), ["a0", "q1", "q2", "a3", "q4", "a5"])
        XCTAssertEqual(turns.map { $0.question?.id }, [nil, "q1", "q2", nil, "q4", nil])
        XCTAssertEqual(turns.map { $0.answer?.id }, ["a0", nil, "a2", "a3", nil, "a5"])
        XCTAssertTrue(turns.allSatisfy { $0.dateLabel.isEmpty && $0.reference == nil })
        XCTAssertTrue(GuiguiStarTurn.pair([], pendingReference: nil, startedAt: .now).isEmpty)
    }

    func testQuestionDateWinsAndDamagedHistoryFallsBackToAnswerInLocalTime() throws {
        let calendar = Calendar(identifier: .gregorian)
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 2, day: 3, hour: 0, minute: 7)))
        let iso = ISO8601DateFormatter()
        let question = try message("q1", "user", stamp: iso.string(from: date))
        let later = try message("a1", "assistant", stamp: iso.string(from: date.addingTimeInterval(3600)))
        iso.formatOptions.insert(.withFractionalSeconds)
        iso.timeZone = TimeZone(secondsFromGMT: -18000)
        let history = try [question, later, message("q2", "user", stamp: "invalid"),
                           message("a2", "assistant", stamp: iso.string(from: date)), message("q3", "user", stamp: "invalid")]
        let turns = GuiguiStarTurn.pair(history, pendingReference: reference, startedAt: .now)
        XCTAssertEqual(turns.map(\.dateLabel), ["02月03日 00:07", "02月03日 00:07", ""])
        XCTAssertNil(turns.last?.reference)
    }

    func testUndatedFinalQuestionUsesStartTimeOnlyForPendingTurn() throws {
        let question = try message("q", "user", stamp: "")
        let history = try XCTUnwrap(GuiguiStarTurn.pair([question], pendingReference: nil, startedAt: nil).last)
        XCTAssertEqual(history.question?.id, "q")
        XCTAssertTrue(history.dateLabel.isEmpty)
        XCTAssertNil(history.reference)

        let started = try XCTUnwrap(Calendar(identifier: .gregorian).date(from:
            DateComponents(year: 2026, month: 1, day: 2, hour: 3, minute: 4)))
        let pending = try XCTUnwrap(GuiguiStarTurn.pair([question], pendingReference: nil, startedAt: started).last)
        XCTAssertEqual(pending.dateLabel, "01月02日 03:04")
    }

    func testOnlyLocalTailUsesAttemptReferenceAndImageSurvivesRetry() throws {
        let shape = try JSONSerialization.jsonObject(with: JSONEncoder().encode(reference))
        let photo = try message("photo", "user", shape: shape, image: "remote")
        let reply = try message("answer", "assistant")
        let images = [Data([1, 2]), Data([3, 4])]
        let pending = GuiguiMessage(pending: "client", content: "", localImages: images)
        let ripple = GuiguiShapeContext(mode: "explicit", profile_revision: "r1", layer: "ripple",
            observed_at: reference.observed_at, timezone: reference.timezone, screen: "ripple")
        let started = try XCTUnwrap(Calendar(identifier: .gregorian).date(from:
            DateComponents(year: 2026, month: 9, day: 8, hour: 16, minute: 5)))
        let turns = GuiguiStarTurn.pair([photo, reply, pending], pendingReference: ripple, startedAt: started)
        XCTAssertEqual(turns.count, 2)
        XCTAssertEqual(turns.first?.reference, reference)
        XCTAssertEqual(turns.first?.question?.image_id, "remote")
        XCTAssertEqual(turns.last?.reference, ripple)
        XCTAssertEqual(turns.last?.question?.localImages, images)
        XCTAssertEqual(turns.last?.question?.imageCount, 2)
        XCTAssertEqual(turns.last?.dateLabel, "09月08日 16:05")
        let retry = GuiguiStarTurn.pair([pending], pendingReference: ripple, startedAt: .now)
        XCTAssertEqual(retry.first?.id, turns.last?.id)
        let done = GuiguiStarTurn.pair([pending, reply], pendingReference: ripple, startedAt: started)
        XCTAssertEqual(done.first?.id, turns.last?.id)
        XCTAssertNil(done.first?.reference)
    }

    func testClearedOrUndecodableHistoryReferenceNeverInheritsPendingReference() throws {
        for shape: Any in [NSNull(), ["mode": "explicit"]] {
            let old = try message("old", "user", shape: shape)
            let turn = try XCTUnwrap(GuiguiStarTurn.pair([old], pendingReference: reference, startedAt: .now).first)
            XCTAssertNil(turn.reference)
            XCTAssertTrue(turn.dateLabel.isEmpty)
        }
    }
}

final class QuickPromptsTests: XCTestCase {
    private let suite = "GuiguiQuickPromptsTests." + UUID().uuidString
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }
    private let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return value
    }()

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    // The local clock skips an hour on March 8, 2026.
    private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
    }

    private func prompts(_ user: String = "A", day: Int = 6) -> GuiguiQuickPrompts {
        GuiguiQuickPrompts(username: user, defaults: defaults, now: date(day), calendar: calendar)
    }

    func testInitialQuestionsAndLiveSuitableTitleOnlyWhileUnused() {
        var value = prompts()
        let home = ["从日主读我的盘", "八字里的日主怎么看？", "大运和流年有什么区别？"]
        XCTAssertEqual(value.titles(star: false, suitable: "散步"), home)
        XCTAssertEqual(value.titles(star: true, suitable: nil), ["从日主读我的盘", "这个时辰适合做什么？", "这周有什么要留意的？"])
        XCTAssertEqual(value.titles(star: true, suitable: "散步"), ["从日主读我的盘", "今天为什么宜散步？", "这个时辰要注意什么？"])
        value.use(slot: 2, star: true, now: date(6))
        let next = value.titles(star: true, suitable: "整理")
        XCTAssertEqual(next[1], "今天为什么宜整理？")
        XCTAssertNotEqual(next[2], "这个时辰要注意什么？")
        value.use(slot: 1, star: true, now: date(6))
        let replaced = value.titles(star: true, suitable: "整理")
        XCTAssertNotEqual(replaced[1], next[1])
        XCTAssertEqual(replaced[2], next[2])
        XCTAssertEqual(value.titles(star: true, suitable: nil), replaced)
        XCTAssertEqual(value.titles(star: false, suitable: nil), home)
        XCTAssertTrue(value.showsDayMaster)
    }

    func testDayMasterSharedBothWaysAndReplacementsAreIndependentAcrossRestarts() {
        for star in [false, true] {
            let user = star ? "A" : "B"
            var value = prompts(user)
            let initial = value.titles(star: !star, suitable: nil)
            value.use(slot: 0, star: star, now: date(6))
            let other = value.titles(star: !star, suitable: nil)
            XCTAssertFalse(value.showsDayMaster)
            XCTAssertNotEqual(initial[0], other[0])
            XCTAssertEqual(initial.dropFirst(), other.dropFirst())
            let first = value.titles(star: star, suitable: nil)
            XCTAssertNotEqual(first[0], other[0])
            var restored = prompts(user, day: 7)
            XCTAssertEqual(restored.titles(star: !star, suitable: nil), other)
            restored.use(slot: 0, star: !star, now: date(7))
            XCTAssertNotEqual(restored.titles(star: !star, suitable: nil)[0], other[0])
            XCTAssertEqual(restored.titles(star: star, suitable: nil), first)
        }
        XCTAssertTrue(prompts("C", day: 7).showsDayMaster)
    }

    func testFirstClickStartsThreeLocalDaysAndLaterClicksDoNotExtendThem() {
        var value = prompts(day: 1)
        let home = value.titles(star: false, suitable: nil)
        let star = value.titles(star: true, suitable: "读书")
        XCTAssertTrue(defaults.persistentDomain(forName: suite)?.isEmpty ?? true)
        value.use(slot: 1, star: false, now: date(6, 23, 59))
        value.use(slot: 0, star: true, now: date(8, 12))
        value.refresh(now: date(8, 23, 59))
        XCTAssertFalse(value.showsDayMaster)
        XCTAssertNotEqual(value.titles(star: false, suitable: nil)[1], home[1])
        value.refresh(now: date(9))
        XCTAssertTrue(value.showsDayMaster)
        XCTAssertEqual(value.titles(star: false, suitable: nil), home)
        XCTAssertEqual(value.titles(star: true, suitable: "读书"), star)
        value.use(slot: 0, star: false, now: date(11))
        XCTAssertFalse(prompts(day: 13).showsDayMaster)
        XCTAssertTrue(prompts(day: 14).showsDayMaster)
    }

    func testChangingTimeZoneDoesNotCountYesterdayAsFirstTap() {
        var beijing = calendar
        beijing.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        // The tap is March 6 in both zones. Midnight in Beijing is still March 5 in California.
        let tap = date(6, 2)
        var value = GuiguiQuickPrompts(username: "A", defaults: defaults, now: tap, calendar: beijing)
        value.use(slot: 0, star: true, now: tap)
        XCTAssertFalse(prompts(day: 8).showsDayMaster)
        XCTAssertTrue(prompts(day: 9).showsDayMaster)
    }

    func testExhaustionReplacesOnlyTappedSlotAndNeverRepeatsVisibleTitles() {
        for star in [false, true] {
            var value = prompts(star ? "sky" : "home")
            var seen = Set<String>()
            for step in 0..<160 {
                let slot = step < 80 ? 0 : step % 3
                let before = value.titles(star: star, suitable: nil)
                value.use(slot: slot, star: star, now: date(6))
                let after = value.titles(star: star, suitable: nil)
                XCTAssertEqual(before.indices.filter { before[$0] != after[$0] }, [slot])
                XCTAssertFalse(before.contains(after[slot]))
                XCTAssertEqual(Set(after).count, 3)
                XCTAssertFalse(after.contains("从日主读我的盘"))
                if step < 30 { XCTAssertTrue(seen.insert(after[slot]).inserted) }
            }
        }
    }
}
