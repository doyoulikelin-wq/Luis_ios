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

    func testProfessionalBriefKeepsTheConditionInHistoryAndSearch() throws {
        func check(_ content: String, detail: String? = nil, mode: String? = "tianji", expected: String) throws {
            var row: [String: Any] = ["role": "assistant", "id": "a", "content": content,
                                      "citations": [], "created_at": "", "conversation_id": "c"]
            row["answer_mode"] = mode
            row["detail"] = detail
            let data = try JSONSerialization.data(withJSONObject: row)
            let message = try JSONDecoder().decode(GuiguiMessage.self, from: data)
            XCTAssertEqual(message.renliSummary, expected)
            XCTAssertEqual(try JSONDecoder().decode(GuiguiMemoryItem.self, from: data).renliSummary, expected)
            XCTAssertEqual(message.content, content)
            XCTAssertEqual(message.detail, detail)
        }

        let verdict = "屏风可以放。但过道窄于一人时不要放。"
        let hundred = String(repeating: "字", count: 100 - verdict.unicodeScalars.count) + verdict
        let detail = "屏风可以放。\n\n但过道窄于一人时不要放。\n\n" + String(repeating: "详细依据。", count: 25)
        try check(verdict, expected: verdict)
        try check(hundred, expected: hundred)
        try check(hundred, detail: detail, expected: hundred)
        try check(detail, expected: verdict)
        let reason = String(repeating: "详细依据", count: 30)
        try check("屏风可以放。\n过道太窄就先别放。\n" + reason, expected: "屏风可以放。过道太窄就先别放。")
        try check("屏风可以放，但过道太窄就先别放，" + reason, expected: "屏风可以放，但过道太窄就先别放…")
        try check("建议和适用条件请一起看，完整内容在「详细分析」里。", detail: detail, mode: nil, expected: verdict)
        try check("完整判断和适用条件请一起看，内容在「详细分析」里。", detail: detail, expected: verdict)
        try check(detail, mode: "renli", expected: detail)

        // Older caption fallbacks persisted a warning and a text-only answer in content.
        let notice = "这次我看不到图片。\n\n"
        let decision = "按你描述的门厅，屏风可以放。"
        let restriction = "但过道太窄就先别放。"
        let caption = notice + decision + restriction
        let oldPhoto = caption + "\n\n屏风能挡住从门外看向客厅的视线，给沙发边留点隐私。你可以先在地上比划一下摆放位置，打开大门，走一趟从门口到客厅的路线，看看平常进出拐弯时会不会被挡住。"
        XCTAssertEqual(oldPhoto.unicodeScalars.count, 112)
        try check(oldPhoto, expected: caption)
        try check(oldPhoto, mode: "renli", expected: oldPhoto)
        try check(caption, expected: caption)

        // A whole explanatory sentence can push a qualification beyond the cut.
        let explanation = "屏风在门与客厅之间能稍微挡一下视线，让开门的人不用直接看到沙发和餐桌，这个做法主要照顾的是家里人的隐私，也能让来访的人在门口先有一个放东西和换鞋的地方，给客厅留出一块更适合聊天的空间。"
        let long = decision + explanation + restriction
        try check(long, expected: decision + restriction)
        try check(notice + long, expected: caption)
        try check(notice + reason, expected: "这次我看不到图片。")

        // The final pronoun refers to the second subject. Keep its lead-in intact.
        let first = "鞋柜可以先放在入户门左侧。"
        let mirror = "穿衣镜更适合挪到卧室侧墙，既能在换衣服的时候照到全身，也能避免一开门就看到人影。站在门外和床边分别看一眼，你就能知道这面镜子平时会映到哪些地方。如果会照到床，就把它装在衣柜门内侧。"
        XCTAssertEqual((first + mirror).unicodeScalars.count, 103)
        try check(first + mirror, expected: mirror)
        let shorter = mirror.replacingOccurrences(of: "分别", with: "各")
        try check(first + shorter, expected: shorter)
        try check("完整判断和适用条件请一起看，内容在「详细分析」里。", detail: first + mirror, mode: nil, expected: mirror)

        // An intervening subject that cannot fit must not be elided before a pronoun.
        let ambiguous = "书桌可以留在原位。书桌旁的落地灯" + reason + "。如果挡住门，就把它移到墙边。"
        try check(ambiguous, expected: "点「展开」查看完整判断和适用条件。")
        try check(first + "站在门内和门外分别看一眼，" + reason + "。", expected: first)
    }

    @MainActor
    func testTianjiNoticePointsToExpandWithoutRewritingTheAnswerOrItsSources() throws {
        let original = "这段判断的条件不能省，请点「详细推演」看原文。"
        let full = "屏风可以放。\n\n但过道窄于一人时不要放。"
        let row: [String: Any] = ["id": "a", "role": "assistant", "conversation_id": "c",
                                  "answer_mode": "tianji", "content": original, "detail": full,
                                  "citations": [["book": "合成书", "chapter": "门厅"]], "created_at": ""]
        let data = try JSONSerialization.data(withJSONObject: row)
        let message = try JSONDecoder().decode(GuiguiMessage.self, from: data)
        let hit = try JSONDecoder().decode(GuiguiMemoryItem.self, from: data)
        XCTAssertEqual(message.renliSummary, "点「展开」查看完整判断和适用条件。")
        XCTAssertEqual(hit.renliSummary, message.renliSummary)
        XCTAssertEqual(message.content, original)
        XCTAssertEqual(hit.content, original)
        XCTAssertEqual(message.detail, full)
        XCTAssertEqual(message.citations.map(\.book), ["合成书"])
        XCTAssertEqual(message.citations.map(\.chapter), ["门厅"])
        let stream = GuiguiStreamingText()
        stream.append(original)
        XCTAssertEqual(stream.renliSummary, message.renliSummary)
        XCTAssertEqual(stream.text, original)
        let article = try XCTUnwrap(GuiguiStarDetail.detailText(message.detail, after: message.content))
        XCTAssertEqual(article.text, full)
        XCTAssertEqual(article.textForCopy, full)
        let alternate = "这段判断的条件不能省，请点『详细推演』看原文。"
        XCTAssertEqual(GuiguiRenliSummary.extract(alternate), message.renliSummary)
        for notice in [original, alternate, "建议和适用条件请一起看，完整内容在「详细分析」里。",
                       "完整判断和适用条件请一起看，内容在「详细分析」里。"] {
            XCTAssertNil(GuiguiStarDetail.visibleBrief(notice, detail: article.text))
            XCTAssertEqual(GuiguiStarDetail.visibleBrief(notice, detail: nil), notice)
            XCTAssertEqual(GuiguiStarDetail.visibleBrief(notice, detail: " \n　"), notice)
        }
        let quoted = "原文写的是：“\(original)”"
        XCTAssertEqual(GuiguiRenliSummary.extract(quoted), quoted)
        XCTAssertEqual(GuiguiStarDetail.visibleBrief(quoted, detail: full), quoted)
    }

    func testTianjiCardsKeepFollowUpAcrossPageBoundaryAndRestartAfterOrdinaryAnswer() throws {
        var rows: [GuiguiMessage] = []
        for (i, mode) in [GuiguiAnswerMode.tianji, .tianji, .renli, .tianji].enumerated() {
            rows.append(try message("q\(i)", "user"))
            var answer = try message("a\(i)", "assistant")
            answer.answerMode = mode
            rows.append(answer)
        }
        rows.append(GuiguiMessage(pending: "pending", content: "那明年呢？"))
        let all = TianjiReplyStyle.index(rows, visibleFrom: 0, pending: nil)
        XCTAssertEqual(all["a0"]?.compact, false)
        XCTAssertNil(all["pending"])
        let page = TianjiReplyStyle.index(rows, visibleFrom: 2, pending: "pending")
        XCTAssertNil(page["a0"])
        XCTAssertEqual(page["a1"]?.compact, true)
        XCTAssertNil(page["a2"])
        XCTAssertEqual(page["a3"]?.compact, false)
        XCTAssertEqual(page["pending"]?.compact, true)

        let turns = GuiguiStarTurn.pair(rows, pendingReference: nil, startedAt: .now)
        let live = GuiguiStarTurn.readings(turns, pending: true, mode: .tianji)
        XCTAssertEqual(live.map(\.starID), ["a0", "a1", "a3", "pending"])
        let ordinary = GuiguiStarTurn.readings(turns, pending: true, mode: .renli)
        XCTAssertEqual(ordinary.map(\.starID), ["a0", "a1", "a3"])
    }

    @MainActor
    func testStarDetailSkipsOneWholeOpeningButCopiesTheOriginal() throws {
        let brief = "不一定。辛金生在夏天，要先看火势。火多时，己土才可能起到晦火、生金的作用。"
        let rest = "先看全局。\n再看水能否制火。\n\n" + brief
        for separator in ["\n", "\n\n", "\r\n\r\n"] {
            let original = brief + separator + rest
            let detail = try XCTUnwrap(GuiguiStarDetail.detailText(original, after: brief))
            XCTAssertEqual(detail.text, rest)
            XCTAssertEqual(detail.textForCopy, original)
        }
        XCTAssertNil(GuiguiStarDetail.detailText(brief, after: brief))
        XCTAssertNil(GuiguiStarDetail.detailText(brief + "\n\n", after: brief))
    }

    @MainActor
    func testStarDetailOnlyEquatesFullWidthStopsAndSemicolonsBetweenHanCharacters() throws {
        let brief = "甲木见癸水，癸是正印。乙木见癸水，癸是偏印。"
        let opening = "甲木见癸水，癸是正印；乙木见癸水，癸是偏印。"
        for (summary, first) in [(brief, opening), (opening, brief)] {
            let rest = "再看下一段。\n\n" + first
            let original = first + "\r\n\r\n" + rest
            let detail = try XCTUnwrap(GuiguiStarDetail.detailText(original, after: summary))
            XCTAssertEqual(detail.text, rest)
            XCTAssertEqual(detail.textForCopy, original)
            XCTAssertNil(GuiguiStarDetail.detailText(first, after: summary))
        }
        for (summary, first) in [
            (brief, opening.replacingOccurrences(of: "；", with: "？")),
            (brief, opening.replacingOccurrences(of: "；", with: ";")),
            (brief, opening.replacingOccurrences(of: "乙木", with: "甲木")),
            (brief, opening.replacingOccurrences(of: "癸是", with: "癸不是")),
            (brief, opening.replacingOccurrences(of: "正印", with: "印")),
            (brief, opening + "还要看条件。"),
            ("甲木。乙木。", "甲木；乙木；"),
            ("先看甲。再看乙。", "先看甲；有时再看乙。"),
            ("甲。乙", "甲； 乙"),
            ("占比为3。5。", "占比为3；5。"),
            ("数值3.5。再核。", "数值3.6；再核。"),
            ("A。B", "A；B")
        ] {
            let original = first + "\n\n余文。"
            XCTAssertEqual(GuiguiStarDetail.detailText(original, after: summary)?.text, original, first)
        }
    }

    @MainActor
    func testStarDetailKeepsQualificationsAndNonidenticalOpenings() throws {
        let brief = "屏风可以放。"
        for original in [brief + "但过道太窄就先别放。\n\n量一下过道。",
                         "屏风可以放在门旁。\n\n先试摆。",
                         "屏风可以放吗？\n\n先看过道。",
                         "先看过道。\n\n" + brief] {
            let detail = try XCTUnwrap(GuiguiStarDetail.detailText(original, after: brief))
            XCTAssertEqual(detail.text, original)
            XCTAssertEqual(detail.textForCopy, original)
        }
    }

    @MainActor
    func testProfessionalStreamStartsAtFirstCharacterAndNeverCutsACondition() {
        let stream = GuiguiStreamingText()
        stream.append("屏")
        XCTAssertEqual(stream.renliSummary, "屏")
        stream.append("风可以放。")
        stream.append("但过道窄于一人时不要放。")
        stream.flush()
        let verdict = "屏风可以放。但过道窄于一人时不要放。"
        XCTAssertEqual(stream.renliSummary, verdict)
        let extra = String(repeating: "👩🏽‍💻", count: 30)
        stream.append(extra)
        stream.flush()
        XCTAssertEqual(stream.renliSummary, verdict)
        XCTAssertEqual(stream.text, verdict + extra)

        stream.reset()
        let notice = "这次我看不到图片。\n\n"
        stream.append(notice)
        stream.append(verdict + "\n\n" + extra)
        stream.flush()
        XCTAssertEqual(stream.renliSummary, notice + verdict)
        XCTAssertEqual(stream.text, notice + verdict + "\n\n" + extra)

        stream.reset()
        stream.append("屏风可以放。\n过道太窄就先别放。\n" + extra)
        XCTAssertEqual(stream.renliSummary, "屏风可以放。过道太窄就先别放。")

        stream.reset()
        stream.append("屏风可以放。但" + extra + "时不要放。")
        XCTAssertFalse(stream.renliSummary.contains("可以放"))
        XCTAssertLessThanOrEqual(stream.renliSummary.unicodeScalars.count, 100)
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
