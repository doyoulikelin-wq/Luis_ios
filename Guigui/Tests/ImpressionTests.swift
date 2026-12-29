import XCTest
@testable import Guigui

final class GuiguiGreetingLayoutTests: XCTestCase {
    func testShortThreeLineGreetingNarrowsOnlyWithoutGrowing() {
        // 13 mini AX5, excluding the paper's top and bottom padding. Three lines are 2.67pt
        // shorter than three single lines plus the two requested gaps.
        let full = CGSize(width: 328.3333, height: 193.3333)
        for (natural, narrow): (CGFloat, CGFloat) in [(655, 279.6667), (653.3333, 278.3333)] {
            func bubble(narrowHeight: CGFloat, hardBreak: Bool = false) -> CGSize {
                let layout = GuiguiGreetingLayout(width: 375, hasBreak: hardBreak)
                return layout.bubbleSize { width in
                    guard let width else { return CGSize(width: natural, height: 63.3333) }
                    if width >= full.width { return full }
                    return CGSize(width: min(width, narrow), height: narrowHeight)
                }
            }
            XCTAssertEqual(bubble(narrowHeight: full.height), CGSize(width: narrow, height: full.height))
            XCTAssertEqual(bubble(narrowHeight: full.height + 0.5), full)
            XCTAssertEqual(bubble(narrowHeight: full.height, hardBreak: true), full)
        }

        // A longer greeting already fills three lines evenly at this width.
        let wider = GuiguiGreetingLayout(width: 402, hasBreak: false)
        let longer = wider.bubbleSize { width in
            guard let width else { return CGSize(width: 717, height: 55) }
            return CGSize(width: min(width, 340), height: 171)
        }
        XCTAssertEqual(longer.width, 340)
    }

    func testGreetingScrollSettlesOnMeasuredRowsAndReachesTheLastLine() {
        // SE AX5, 29 lines in a two-line viewport. A 297pt stop used to cut both edges.
        let rows = GuiguiGreetingRows(step: 128.5 - 63.5)
        let extent: CGFloat = 1884 - 128.5
        XCTAssertEqual(rows.stop(at: 297, extent: extent), 325, accuracy: 0.5)
        XCTAssertEqual(rows.stop(at: -12, extent: extent), 0)
        XCTAssertEqual(rows.stop(at: 1751, extent: extent), extent)
        // A three-line greeting must still scroll through its final line.
        XCTAssertEqual(rows.stop(at: 59, extent: 193.5 - 128.5), 65)
    }

    func testReadingMarkerTracksOverflowInsideTheTextMargin() throws {
        // S14 measured on SE at AX5, with the closing question on its own line.
        let viewport = CGRect(x: 0, y: 0, width: 330, height: 128.5)
        XCTAssertNil(GuiguiGreetingRows.marker(in: viewport, contentHeight: 128.5))
        XCTAssertNil(GuiguiGreetingRows.marker(in: viewport, contentHeight: 63.5))
        let extent = 1885.5 - viewport.height
        for fraction: CGFloat in [0, 0.5, 1] {
            let visible = viewport.offsetBy(dx: 0, dy: extent * fraction)
            let mark = try XCTUnwrap(GuiguiGreetingRows.marker(in: visible, contentHeight: 1885.5))
            XCTAssertTrue(visible.contains(mark))
            XCTAssertGreaterThanOrEqual(mark.minX - (visible.maxX - 12), 6)
            XCTAssertGreaterThanOrEqual(visible.maxX - mark.maxX, 3)
            let travel = visible.height - 4 - mark.height
            XCTAssertEqual(mark.minY - visible.minY, 2 + travel * fraction, accuracy: 0.01)
        }
    }

    func testLandingLeavesRoomForLateEntryAndFullAnimationCanvas() {
        // Measured landing area above the composer on SE, mini, 17 Pro and Air.
        for (width, height): (CGFloat, CGFloat) in [(375, 487), (375, 568), (402, 618), (420, 650)] {
            let plan = GuiguiLandingAnchor(viewport: CGSize(width: width, height: height),
                                           rowHeight: 44, lineHeight: 21, focused: false)
            let invite = GuiguiLandingAnchor(viewport: CGSize(width: width, height: height),
                                             rowHeight: 44, lineHeight: 21, focused: false, invite: true)
            XCTAssertEqual(invite.figure, plan.figure, "读取生辰后切换气泡不移动精灵")
            XCTAssertTrue(plan.fortuneFirst)
            XCTAssertFalse(plan.scrollControls)
            XCTAssertEqual(plan.figure.midX, width / 2, accuracy: 0.01)
            XCTAssertGreaterThanOrEqual(plan.figure.minY - plan.fortuneHeight, 66 + 14)
            XCTAssertGreaterThanOrEqual(plan.figure.height, 108)
            XCTAssertLessThanOrEqual(plan.figure.maxY, height - 138 - 44)
            XCTAssertLessThanOrEqual(plan.figure.height * 672 / 384, width - 16 + 0.01)
        }
    }

    func testAccessibilityGreetingLeavesRoleTappableAboveReturnButtons() {
        // SE at AX5 had 261pt above the return row. The previous 225pt top
        // placed the tap centre at 279pt, opening the impression sheet instead.
        for (room, textHeight): (CGFloat, CGFloat) in [(261, 128.5), (342, 193.5), (424, 193.5)] {
            let plan = GuiguiLandingAnchor(viewport: CGSize(width: 375, height: room + 182),
                                           rowHeight: 44, lineHeight: 59, focused: false)
            XCTAssertFalse(plan.fortuneFirst)
            XCTAssertGreaterThanOrEqual(plan.readingHeight, textHeight + 22 + 14)
            XCTAssertLessThanOrEqual(plan.figure.maxY, room - 8)
            XCTAssertGreaterThanOrEqual(plan.figure.width, 44)
            XCTAssertLessThanOrEqual(plan.figure.height + plan.fortuneHeight, room)
        }
    }

    func testShortViewportKeepsActionsScrollableAndKeyboardKeepsTapTarget() {
        let size = CGSize(width: 568, height: 143)
        let compact = GuiguiLandingAnchor(viewport: size, rowHeight: 44, lineHeight: 21, focused: false)
        XCTAssertTrue(compact.scrollControls)
        let keyboard = GuiguiLandingAnchor(viewport: size, rowHeight: 44, lineHeight: 65, focused: true)
        XCTAssertFalse(keyboard.scrollControls)
        XCTAssertEqual(keyboard.figure.midY, size.height / 2, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(keyboard.figure.width, 44)
        XCTAssertLessThanOrEqual(keyboard.figure.maxY, size.height)
    }

    func testBirthInvitationKeepsItsOwnTapTargetAboveSpiritWhileTyping() {
        for (height, line): (CGFloat, CGFloat) in [(180, 21), (261, 59)] {
            let plan = GuiguiLandingAnchor(viewport: CGSize(width: 375, height: height),
                                           rowHeight: 44, lineHeight: line, focused: true, invite: true)
            XCTAssertGreaterThanOrEqual(plan.readingHeight, 2 * line + 2 * GuiguiGreetingLayout.verticalInset + 14)
            XCTAssertGreaterThanOrEqual(plan.figure.minY, plan.readingHeight)
            XCTAssertGreaterThanOrEqual(plan.figure.width, 44)
            XCTAssertLessThanOrEqual(plan.figure.maxY, height)
        }
    }

    func testShortGreetingHugsTextAndLongGreetingKeepsItsFullHeight() {
        let layout = GuiguiGreetingLayout(width: 320, hasBreak: false)
        let short = CGSize(width: 79, height: 21)
        XCTAssertEqual(layout.bubbleSize { _ in short }, short)
        let balanced = layout.bubbleSize { width in
            guard let width else { return CGSize(width: 413, height: 30) }
            return CGSize(width: width, height: width < 239 ? 96 : 63)
        }
        XCTAssertLessThan(balanced.width, 288)
        XCTAssertEqual(balanced.height, 63)
        let long = layout.bubbleSize { width in
            guard let width else { return CGSize(width: 2400, height: 72) }
            return CGSize(width: width, height: 1700)
        }
        XCTAssertEqual(long, CGSize(width: 288, height: 1700))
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
            let spaces = " \n　"
            store.draft = spaces
            store.chat.show(.tianji)
            XCTAssertFalse(store.chat.allowsQuickQuestions)
            store.chat.show(.renli)
            XCTAssertTrue(store.chat.allowsQuickQuestions)
            await store.chat.resume("resume-fixture", store: store)
            let original = try XCTUnwrap(store.thread)
            XCTAssertEqual(original.id, "resume-fixture")
            XCTAssertEqual(store.draft, spaces)
            XCTAssertEqual(store.messages.last?.image_id, "image-1")
            XCTAssertTrue(try self.requestBodies().isEmpty)
            try await store.deleteMemory(original)
            XCTAssertNil(store.thread)
            XCTAssertNil(store.impressions.preview)
        }
    }
}
#endif
