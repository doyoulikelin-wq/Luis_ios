import XCTest
@testable import Guigui

final class GuiguiGreetingLayoutTests: XCTestCase {
    func testShortThreeLineGreetingNarrowsOnlyWithoutGrowing() {
        // 13 mini AX5, including padding. The measured three lines are 2.67pt
        // shorter than three single lines plus the two requested gaps.
        let full = CGSize(width: 328.3333, height: 215.3333)
        for (natural, narrow): (CGFloat, CGFloat) in [(655, 279.6667), (653.3333, 278.3333)] {
            func bubble(narrowHeight: CGFloat, hardBreak: Bool = false) -> CGSize {
                let layout = GuiguiGreetingLayout(viewport: CGSize(width: 375, height: 342),
                                                  hasBreak: hardBreak, actionWidth: 352)
                return layout.placement { width in
                    guard let width else { return CGSize(width: natural, height: 85.3333) }
                    if width >= full.width { return full }
                    return CGSize(width: min(width, narrow), height: narrowHeight)
                }.bubble.size
            }
            XCTAssertEqual(bubble(narrowHeight: full.height), CGSize(width: narrow, height: full.height))
            XCTAssertEqual(bubble(narrowHeight: full.height + 0.5), full)
            XCTAssertEqual(bubble(narrowHeight: full.height, hardBreak: true), full)
        }

        // A longer greeting already fills three lines evenly at this width.
        let wider = GuiguiGreetingLayout(viewport: CGSize(width: 402, height: 261),
                                         hasBreak: false, actionWidth: 352)
        let longer = wider.placement { width in
            guard let width else { return CGSize(width: 717, height: 77) }
            return CGSize(width: min(width, 340), height: 193)
        }
        XCTAssertEqual(longer.bubble.width, 340)
    }

    func testAccessibilityGreetingFitsBeforeScrollingAndFortuneRemainsReachable() {
        // The three-line AX5 return greeting measured 193.5pt before padding.
        // 261pt was available on SE, 342pt on mini, less with wrapped shortcuts.
        for (height, first): (CGFloat, Bool) in [(261, false), (342, true), (310, false), (237, false), (215, false)] {
            let viewport = CGSize(width: 375, height: height)
            let layout = GuiguiGreetingLayout(viewport: viewport, hasBreak: false, actionWidth: 352)
            let plan = layout.placement(fortuneHeight: 95.5) { width in
                width == nil ? CGSize(width: 810, height: 85) : CGSize(width: 330, height: 215.5)
            }
            XCTAssertLessThanOrEqual(plan.bubble.maxY - 11, height)
            // The 215pt viewport fits the words, but not all the padding and tail.
            if height >= 233.5 { XCTAssertLessThanOrEqual(plan.bubble.maxY + 10, height) }
            XCTAssertGreaterThan(plan.figure.minY, plan.bubble.maxY + 10)
            XCTAssertEqual(plan.fortune.height, 95.5)
            if first {
                XCTAssertLessThanOrEqual(plan.fortune.maxY, plan.bubble.minY)
            } else {
                XCTAssertGreaterThanOrEqual(plan.fortune.minY, plan.figure.maxY)
                XCTAssertEqual(plan.fortune.maxY, plan.size.height)
            }
            // The whole character can be tapped at the bottom of the scroll area.
            XCTAssertGreaterThanOrEqual(plan.figure.height, 108)
            XCTAssertGreaterThanOrEqual(plan.figure.minY, plan.size.height - height)
        }
    }

    func testDefaultGreetingStaysCloseToHairButClearOfWideEffects() {
        let viewport = CGSize(width: 375, height: 326)
        func pose(_ clip: CGFloat) -> GuiguiGreetingLayout.Placement {
            GuiguiGreetingLayout(viewport: viewport, hasBreak: false, actionWidth: clip)
                .placement { _ in CGSize(width: 155, height: 43) }
        }
        let idle = pose(352)
        // Clip 01 has at least 307 visible rows. At the temple it reaches 112px right of center.
        let scale = idle.figure.height / 384
        let tip = idle.bubble.minX - GuiguiGreetingLayout.tailReach
        XCTAssertTrue(idle.beside)
        XCTAssertGreaterThan(307 * scale, 180)
        XCTAssertLessThan(tip - (idle.figure.midX + 112 * scale), 32)
        XCTAssertLessThan(idle.figure.maxX, idle.bubble.minX)
        for clip: CGFloat in [416, 672] {
            let wide = pose(clip)
            XCTAssertEqual(wide.bubble, idle.bubble)
            XCTAssertLessThan(wide.figure.midX + clip * wide.figure.height / 768, tip)
        }
    }

    func testShortGreetingFitsBesideCharacterEvenDuringWideActions() {
        let area = CGSize(width: 390, height: 312)
        for width: CGFloat in [79, 164] {
            var idle: GuiguiGreetingLayout.Placement?
            for clip: CGFloat in [352, 416, 672] {
                let layout = GuiguiGreetingLayout(viewport: area, hasBreak: false, actionWidth: clip)
                let plan = layout.placement { _ in CGSize(width: width, height: 43) }
                XCTAssertTrue(plan.beside)
                XCTAssertEqual(plan.bubble.width, width)
                XCTAssertLessThanOrEqual(plan.bubble.maxX, area.width - 12)
                let halfClip = plan.figure.height * clip / 768
                XCTAssertGreaterThanOrEqual(plan.figure.midX - halfClip, 0)
                XCTAssertLessThan(plan.figure.midX + halfClip, plan.bubble.minX)
                if let idle {
                    XCTAssertEqual(plan.bubble, idle.bubble)
                    XCTAssertEqual(plan.figure.midX, idle.figure.midX, accuracy: 0.01)
                } else { idle = plan }
            }
        }
    }

    func testGreetingWrapsWithoutCuttingTheLastLineOrCoveringTheCharacter() {
        let area = CGSize(width: 320, height: 160)
        let layout = GuiguiGreetingLayout(viewport: area, hasBreak: false, actionWidth: 352)
        let balanced = layout.placement { width in
            // A 26-point greeting with a slightly longer first clause.
            guard let width else { return CGSize(width: 413, height: 52) }
            return CGSize(width: width, height: width < 239 ? 118 : 85)
        }
        XCTAssertFalse(balanced.beside)
        XCTAssertLessThan(balanced.bubble.width, 288)
        XCTAssertEqual(balanced.bubble.height, 85)
        let large = layout.placement { width in
            guard let width else { return CGSize(width: 424, height: 72) }
            return CGSize(width: width, height: width < 288 ? 220 : 170)
        }
        let paragraphs = GuiguiGreetingLayout(viewport: area, hasBreak: true, actionWidth: 352)
            .placement { _ in CGSize(width: 101, height: 66) }
        XCTAssertEqual(large.bubble.height, 170)
        XCTAssertEqual(large.bubble.minX, 16)
        for plan in [large, paragraphs] {
            XCTAssertFalse(plan.beside)
            XCTAssertLessThan(plan.bubble.maxY + 10, plan.figure.minY)
            XCTAssertGreaterThan(plan.size.height, area.height)
            XCTAssertLessThanOrEqual(plan.figure.maxY, plan.size.height)
            XCTAssertGreaterThan(plan.figure.height, 100)
        }
    }
}

#if GUIGUI_STREAM_TEST && targetEnvironment(simulator)
import os

// Use the same isolated account, URLProtocol and chat state as the retry contracts.
extension SessionRenewalTests {
    private var invitation: String {
        #"{"day":"2026-12-23","ask":false,"answers":[],"invite_id":"a1","impression":{"id":"u1","text":"想安静一会儿","source":"我去散步","confirmed":false}}"#
    }

    private var first: String {
        #"{"day":"2026-12-23","ask":true,"answers":[],"question":{"id":"company","text":"希望我怎么陪你？","choices":["听","聊","别的"]}}"#
    }

    private var answered: String {
        #"{"day":"2026-12-23","ask":false,"answers":[{"id":"company","day":"2026-12-23","text":"希望我怎么陪你？","choices":["听","聊","别的"],"answer":"让我说完"}],"feedback":"好，我听着。","question":{"id":"followup","text":"下次呢？","choices":["等我","留入口","问问我"]}}"#
    }

    func testImpressionPreviewOpenWriteAndReentryPreserveChat() async throws {
        try await withChat { store in
            let model = store.impressions
            let sequence = [(200, invitation), (200, first), (503, "{}"), (200, answered), (200, answered)]
            SessionProtocol.impressions.withLock { $0 = sequence }
            let selection = store.selection
            store.draft = "我的聊天草稿"
            store.draftImages = [Data([1]), Data([2])]
            store.chat.show(.tianji)
            await model.refresh()
            XCTAssertEqual(model.preview?.inviteID, "a1")
            XCTAssertNil(model.page)
            XCTAssertTrue(try self.requestBodies().isEmpty)
            model.prepare()
            await model.perform("open")
            XCTAssertNil(model.preview?.inviteID)
            XCTAssertEqual(model.page?.ask, true)
            XCTAssertEqual(model.page?.question?.choices, ["听", "聊", "别的"])
            let original = model.page
            await model.perform("answer", id: "company", value: "  ")
            await model.perform("answer", id: "company", value: String(repeating: "字", count: 161))
            XCTAssertEqual(try self.requestBodies().count, 1)
            await model.perform("answer", id: "company", value: "让我说完")
            XCTAssertNotNil(model.error)
            XCTAssertEqual(model.page, original)
            await model.perform("answer", id: "company", value: " 让我说完\n")
            XCTAssertNil(model.error)
            XCTAssertEqual(model.page?.answers.first?.answer, "让我说完")
            XCTAssertEqual(model.page?.feedback, "好，我听着。")
            XCTAssertEqual(model.page?.question?.id, "followup")
            XCTAssertEqual(model.page?.ask, false)
            model.close()
            model.prepare()
            XCTAssertNil(model.page)
            XCTAssertFalse(model.busy)
            await model.perform("open")
            XCTAssertEqual(model.page?.ask, false)
            let posts = try self.requestBodies()
            let offset = TimeZone.current.secondsFromGMT() / 60
            XCTAssertEqual(posts.compactMap { $0["action"] as? String }, ["open", "answer", "answer", "open"])
            XCTAssertEqual(posts.first as NSDictionary?, ["action":"open", "offset":offset] as NSDictionary)
            XCTAssertEqual(posts.dropFirst().first as NSDictionary?,
                           ["action":"answer", "offset":offset, "day":"2026-12-23", "id":"company", "answer":"让我说完"] as NSDictionary)
            XCTAssertEqual(store.draft, "我的聊天草稿")
            XCTAssertEqual(store.draftImages, [Data([1]), Data([2])])
            XCTAssertEqual(store.selection, selection)
            XCTAssertEqual(store.chat.displayMode, .tianji)
        }
    }

    func testImpressionStaleChangeReopensOnceAndOldServerIsQuiet() async throws {
        try await withChat { store in
            let nextDay = #"{"day":"2026-12-24","ask":false,"answers":[],"question":null}"#
            let sequence = [(404, "{}"), (200, first), (409, "{}"), (200, nextDay), (200, nextDay)]
            SessionProtocol.impressions.withLock { $0 = sequence }
            let model = store.impressions
            await model.refresh()
            XCTAssertNil(model.preview)
            XCTAssertNil(store.error)
            await model.perform("open")
            let wrote = await model.perform("skip", id: "company")
            XCTAssertFalse(wrote)
            XCTAssertEqual(model.page?.day, "2026-12-24")
            XCTAssertNil(model.page?.question)
            await model.perform("stop")
            let posts = try self.requestBodies()
            XCTAssertEqual(posts.compactMap { $0["action"] as? String }, ["open", "skip", "open", "stop"])
            XCTAssertEqual(posts.last?["day"] as? String, "2026-12-24")
            XCTAssertNil(posts.last?["id"])
            XCTAssertFalse(model.busy)
        }
    }

    func testImpressionEditsForgetAndLogoutClearPageAndPreview() async throws {
        try await withChat { store in
            let sequence = [(200, answered), (200, answered), (200, answered), (200, answered), (200, answered)]
            SessionProtocol.impressions.withLock { $0 = sequence }
            let model = store.impressions
            await model.perform("open")
            await model.perform("edit", id: "u1", value: " 想散步 ")
            await model.perform("confirm", id: "u1")
            await model.perform("forget", id: "company")
            await model.perform("dismiss", id: "u1")
            let bodies = try self.requestBodies()
            XCTAssertEqual(bodies.compactMap { $0["id"] as? String }, ["u1", "u1", "company", "u1"])
            XCTAssertEqual(bodies.compactMap { $0["text"] as? String }, ["想散步"])
            XCTAssertTrue(bodies.allSatisfy { $0["answer"] == nil })
            XCTAssertTrue(bodies.dropFirst().allSatisfy { $0["day"] as? String == "2026-12-23" })
            try await store.logout()
            XCTAssertNil(model.page)
            XCTAssertNil(model.preview)
            XCTAssertNil(model.error)
        }
    }

    func testImpressionGreetingRefreshAndExpiredSessionRemovePreviousDay() async throws {
        try await withChat { store in
            let greeting = #"{"day":"2026-12-24","ask":false,"answers":[],"greeting":"后来去河边了吗？","impression":{"id":"u1","text":"想安静一会儿","source":"我去散步","confirmed":true}}"#
            let expired = #"{"error":{"code":"session_expired","message":"请重新登录。"}}"#
            SessionProtocol.impressions.withLock { $0 = [(200, greeting), (401, expired)] }
            let model = store.impressions
            await model.refresh()
            XCTAssertEqual(model.preview?.greeting, "后来去河边了吗？")
            XCTAssertTrue(model.preview?.hasEntry == true)
            XCTAssertNil(model.preview?.resumeID)
            XCTAssertNil(model.page)
            await model.refresh()
            XCTAssertNil(store.session)
            XCTAssertNil(model.preview)
            XCTAssertTrue(try self.requestBodies().isEmpty)
        }
    }

    func testImpressionSeenKeepsContinuationAndOnlyAcknowledgesTheVisibleNoteOnce() async throws {
        try await withChat { store in
            let welcome = #"{"day":"2026-12-24","ask":false,"answers":[],"resume_id":"resume-fixture","impression":{"id":"note-source","text":"想独处","source":"去散步","confirmed":true}}"#
            let receipt = #"{"day":"2026-12-24","ask":false,"answers":[]}"#
            let sequence = [(200, invitation), (200, welcome), (200, receipt), (200, receipt)]
            SessionProtocol.impressions.withLock { $0 = sequence }
            let model = store.impressions
            await model.refresh()
            XCTAssertNil(model.preview?.welcome)
            await model.refresh()
            let visible = try XCTUnwrap(model.preview)
            let key = try XCTUnwrap(visible.welcome)
            store.chat.show(.tianji)
            await model.markSeen(key)
            store.chat.show(.renli)
            model.prepare()
            await model.markSeen(key)
            model.close()
            XCTAssertTrue(try self.requestBodies().isEmpty)
            await model.markSeen(key)
            await model.markSeen(key)
            XCTAssertEqual(model.preview, visible)
            XCTAssertNil(model.page)
            XCTAssertFalse(model.busy)
            let offset = TimeZone.current.secondsFromGMT() / 60
            let posts = try self.requestBodies()
            XCTAssertEqual(posts.count, 1)
            XCTAssertEqual(posts.first as NSDictionary?, ["action":"seen", "day":"2026-12-24",
                                                           "id":"note-source", "offset":offset] as NSDictionary)
            await store.chat.resume("resume-fixture", store: store)
            XCTAssertEqual(store.thread?.id, "resume-fixture")
            store.startNew()
            await model.refresh()
            XCTAssertNil(model.preview?.resumeID)
            await model.markSeen(key)
            XCTAssertEqual(try self.requestBodies().count, 1)
        }
    }

    func testImpressionSeenConflictNeverOpensQuestionsOrDisplaysAnError() async throws {
        try await withChat { store in
            let greeting = #"{"day":"2026-12-24","ask":false,"answers":[],"greeting":"后来去河边了吗？","impression":{"id":"u1","text":"想独处","source":"去散步","confirmed":true}}"#
            SessionProtocol.impressions.withLock { $0 = [(200, greeting), (409, "{}")] }
            let model = store.impressions
            await model.refresh()
            let key = try XCTUnwrap(model.preview?.welcome)
            await model.markSeen(key)
            XCTAssertEqual(try self.requestBodies().compactMap { $0["action"] as? String }, ["seen"])
            XCTAssertEqual(model.preview?.greeting, "后来去河边了吗？")
            XCTAssertNil(model.page)
            XCTAssertNil(model.error)
            XCTAssertNil(store.error)
            XCTAssertFalse(model.busy)
        }
    }

    func testImpressionUnicodeScalarLimitForAnswerAndEdit() async throws {
        try await withChat { store in
            let sequence = [(200, first), (200, answered), (200, answered)]
            SessionProtocol.impressions.withLock { $0 = sequence }
            let model = store.impressions
            await model.perform("open")
            let limit = String(repeating: "e\u{301}", count: 80)
            XCTAssertEqual(limit.unicodeScalars.count, 160)
            for action in ["answer", "edit"] {
                let id = action == "answer" ? "company" : "u1"
                let tooLong = await model.perform(action, id: id, value: limit + "字")
                XCTAssertFalse(tooLong)
                let accepted = await model.perform(action, id: id, value: limit)
                XCTAssertTrue(accepted)
            }
            XCTAssertEqual(try self.requestBodies().compactMap { $0["action"] as? String }, ["open", "answer", "edit"])
        }
    }

    func testImpressionResumeReadsOriginalConversationWithoutPostingAndDeletionClearsIt() async throws {
        try await withChat { store in
            let response = #"{"day":"2026-12-24","ask":false,"answers":[],"resume_id":"resume-fixture"}"#
            SessionProtocol.impressions.withLock { $0 = [(200, response)] }
            await store.impressions.refresh()
            XCTAssertEqual(store.impressions.preview?.resumeID, "resume-fixture")
            store.draft = "暂时不切换"
            await store.chat.resume("resume-fixture", store: store)
            XCTAssertNil(store.thread)
            XCTAssertEqual(store.draft, "暂时不切换")
            store.draft = ""
            await store.chat.resume("resume-fixture", store: store)
            let original = try XCTUnwrap(store.thread)
            XCTAssertEqual(original.id, "resume-fixture")
            XCTAssertEqual(store.messages.last?.image_id, "image-1")
            XCTAssertTrue(try self.requestBodies().isEmpty)
            try await store.deleteMemory(original)
            XCTAssertNil(store.thread)
            XCTAssertNil(store.impressions.preview)
        }
    }
}
#endif
