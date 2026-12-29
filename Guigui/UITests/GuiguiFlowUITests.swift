import XCTest
import UIKit
import UniformTypeIdentifiers

/// Supply a temporary, dedicated QA account via GUIGUI_UI_FIXTURE in the runner
/// environment. Untargeted GUI tests never send credentials or questions.
final class GuiguiFlowUITests: XCTestCase {
    private struct Fixture: Decodable { let phone: String; let username: String; let password: String }
    private let app = XCUIApplication()
    private let promptFixture = UUID().uuidString
    private let board = UIPasteboard.general
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() {
        continueAfterFailure = false
    }

    private func fixture() throws -> Fixture {
        guard let file = ProcessInfo.processInfo.environment["GUIGUI_UI_FIXTURE"], !file.isEmpty else {
            throw XCTSkip("仅在显式提供独立验收账号时运行。")
        }
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: URL(fileURLWithPath: file)))
    }

    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The test log contains the shortcut, never the pasted string.
    private func paste(_ text: String, into field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        board.setItems([[UTType.plainText.identifier: text]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(20)])
        field.tap()
        Thread.sleep(forTimeInterval: 0.35)
        field.typeKey("v", modifierFlags: [.command])
        if matchesInput(field, text) { return }
        field.press(forDuration: 1.05)
        let pasteLabels = NSPredicate(format: "label IN %@", ["粘贴", "Paste"])
        let action = app.descendants(matching: .any).matching(pasteLabels).firstMatch
        if action.waitForExistence(timeout: 2) { action.tap() }
        for host in [app, springboard] {
            let allow = host.buttons.matching(NSPredicate(format: "label IN %@", ["允许粘贴", "Allow Paste"])).firstMatch
            if allow.exists { allow.tap() }
        }
        XCTAssertTrue(matchesInput(field, text), "已输入验收内容")
    }

    private func matchesInput(_ field: XCUIElement, _ text: String) -> Bool {
        guard let current = field.value as? String else { return false }
        if field.elementType == .secureTextField { return current.count == text.count && current != field.placeholderValue }
        return current == text
    }

    private func tap(_ element: XCUIElement, _ timeout: TimeInterval = 15,
                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.exists || element.waitForExistence(timeout: timeout), "应显示操作入口", file: file, line: line)
        element.tap()
    }

    private func setSwitch(_ identifier: String, enabled: Bool) {
        let item = app.switches[identifier].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10))
        let value = enabled ? "1" : "0"
        if item.value as? String != value {
            item.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: item)
            XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 4), .completed)
        }
        XCTAssertEqual(item.value as? String, value)
    }

    private func waitForHome(ripple: Bool = false) {
        let home = app.buttons["home.settings"]
        let consent = app.alerts.buttons["暂不开启"]
        for _ in 0..<12 {
            for host in [app, springboard] {
                let later = host.buttons.matching(NSPredicate(format: "label IN %@", ["以后", "Not Now"])).firstMatch
                if later.exists { later.tap() }
            }
            if consent.exists { consent.tap() }
            if app.buttons["guide.close"].exists { app.buttons["guide.close"].tap() }
            if (app.buttons["home.pair"].exists && app.buttons["home.pair"].isHittable) || (home.exists && home.isHittable) { break }
            Thread.sleep(forTimeInterval: 0.35)
        }
        XCTAssertTrue(home.waitForExistence(timeout: 20))
        let input = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 12), "默认打开人理")
        if ripple { openPulse() }
    }

    private func openPulse(file: StaticString = #filePath, line: UInt = #line) {
        tap(app.buttons["home.pulse"], file: file, line: line)
        XCTAssertTrue(app.buttons["pulse.home"].waitForExistence(timeout: 8), file: file, line: line)
    }

    private func closeSettings() { tap(app.buttons["完成"].firstMatch) }

    private func leaveLoggedOut() {
        if app.buttons["home.settings"].exists { app.buttons["home.settings"].tap() }
        if app.buttons["settings.logout"].exists { app.buttons["settings.logout"].tap() }
    }

    private var star: XCUIElement { app.buttons["chat.star.toggle"] }
    private var completedEntries: XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'chat.tianji.' AND identifier != 'chat.tianji.pending'"))
    }

    private var readerClose: XCUIElement { app.buttons["chat.star.close"] }
    private var article: XCUIElement { app.scrollViews["chat.star.reading"] }

    private func closeReader(file: StaticString = #filePath, line: UInt = #line) {
        tap(readerClose, 5, file: file, line: line)
        XCTAssertTrue(readerClose.waitForNonExistence(timeout: 5), file: file, line: line)
        XCTAssertFalse(article.exists, file: file, line: line)
    }

    #if GUIGUI_STREAM_TEST && targetEnvironment(simulator)
    private var fixturePort: String {
        ProcessInfo.processInfo.environment["GUIGUI_STREAM_TEST_PORT"] ?? "19737"
    }

    private func signalFixture(_ path: String, expectedBrief: String? = nil, answers: [String: String]? = nil) {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(fixturePort)/\(path)")!)
        request.httpMethod = "POST"
        if let expectedBrief {
            request.httpBody = try? JSONEncoder().encode(["brief": expectedBrief])
        } else if let answers {
            request.httpBody = try? JSONEncoder().encode(answers)
        }
        let ready = expectation(description: "本机分块服务已确认 " + path)
        URLSession.shared.dataTask(with: request) { _, response, error in
            XCTAssertNil(error); XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200); ready.fulfill()
        }.resume()
        wait(for: [ready], timeout: 5)
    }

    // Digest of the synthetic streamQA login returned by the fixture.
    private let streamGuideKey = "-guigui.spiritGuide.v2.bbe7601f90d5769bc2507704cdebc0bda2fa78a8a605dabdcb0b23e10cbd333c"

    private func launchStreamFixture(birthMode: String? = nil, observeCompanion: Bool = false, ripple: Bool = false,
                                     guide: Bool = false, impressions: Bool = false, legacyGuide: Bool = false) {
        signalFixture("reset")
        if impressions { signalFixture("impression-test/enable") }
        if let birthMode { signalFixture("birth/" + birthMode) }
        if observeCompanion { signalFixture("companion/start") }
        app.launchEnvironment["GUIGUI_PROMPT_TEST_ID"] = promptFixture
        app.launchEnvironment["GUIGUI_STREAM_TEST_PORT"] = fixturePort
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchArguments += ["-guigui.waterGuide.v1.streamQA", legacyGuide ? "YES" : "NO",
                                streamGuideKey, guide ? "NO" : "YES"]
        app.launch()
        if app.textFields["login.username"].waitForExistence(timeout: 3) {
            let phone = app.textFields["login.phone"]
            phone.tap(); phone.typeText("13900000001")
            app.textFields["login.username"].tap(); app.textFields["login.username"].typeText("streamQA")
            let password = app.secureTextFields["login.password"]
            password.tap(); password.typeText("StreamFixture720!")
            let hide = app.buttons["login.hideKeyboard"]
            let submit = app.buttons["login.submit"]
            if app.keyboards.firstMatch.exists {
                XCTAssertTrue(hide.isHittable && submit.isHittable)
                XCTAssertFalse(hide.frame.intersects(submit.frame), "收起键盘不能挡住登录")
            }
            tap(submit)
            // The password sheet can appear a moment after the home buttons become hittable.
            let later = app.sheets.buttons["以后"].firstMatch
            if later.waitForExistence(timeout: 3) { later.tap() }
        }
        if guide {
            XCTAssertTrue(app.buttons["guide.next"].waitForExistence(timeout: 12))
            return
        }
        waitForHome(ripple: ripple)
    }

    private var editor: XCUIElement { app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch }

    private func verifyCopiedText(_ expected: String) {
        editor.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        editor.press(forDuration: 0.9)
        tap(app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", ["粘贴", "Paste"])).firstMatch, 5)
        let pasted = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.matchesInput(self.editor, expected)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [pasted], timeout: 5), .completed)
    }

    private func openHistory(_ kind: String, observeCompanion: Bool = false) {
        launchStreamFixture(birthMode: "known", observeCompanion: observeCompanion)
        signalFixture("history/" + kind)
        tap(app.buttons["home.history"])
        tap(app.buttons["history.open.older"])
    }

    // The down arrow beside the editor only exists in the sky. In ordinary chat
    // Back hides the keyboard, and Resume returns to the same conversation.
    private func dismissChatKeyboard(resume: Bool = true) {
        XCTAssertFalse(readerClose.exists)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        tap(app.buttons["ripple.back"])
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        if resume { tap(app.buttons["home.resume"]) }
    }

    private func openReading(_ entry: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        waitUI("从聊天卡片展开", timeout: 8, file: file, line: line) { entry.isHittable }
        XCTAssertFalse(readerClose.exists, file: file, line: line)
        entry.tap()
        waitUI("直接进入阅读区", timeout: 6, file: file, line: line) {
            self.readerClose.isHittable && self.article.exists
        }
    }

    private func openCard(_ id: String) {
        let card = app.buttons["chat.tianji." + id]
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        let chat = app.scrollViews.firstMatch
        for _ in 0..<5 where !card.isHittable {
            if card.frame.midY < chat.frame.midY { chat.swipeDown() } else { chat.swipeUp() }
        }
        openReading(card)
        XCTAssertTrue(app.staticTexts["chat.answer." + id].waitForExistence(timeout: 5))
    }

    private func openStarHistory(observeCompanion: Bool = false) {
        openHistory("star", observeCompanion: observeCompanion)
        XCTAssertTrue(app.staticTexts["chat.answer.sa3"].waitForExistence(timeout: 8))
        XCTAssertFalse(star.exists)
        snapshot("普通对话入口")
        openCard("sa3")
    }

    private func selectStar(_ id: String, earlier: Bool = true) {
        let node = app.buttons["chat.star.turn." + id]
        let track = control("chat.timeline")
        for _ in 0..<12 where !node.isHittable {
            let left = node.exists && !node.frame.isEmpty ? node.frame.midX < track.frame.midX : earlier
            if left { track.swipeRight() } else { track.swipeLeft() }
        }
        tap(node, 5)
        waitUI("切换到指定轮次 " + id, timeout: 5) {
            self.app.staticTexts["chat.answer." + id].isHittable
        }
    }

    private func revealInArticle(_ target: XCUIElement) {
        for _ in 0..<12 where !target.isHittable { article.swipeUp() }
        XCTAssertTrue(target.isHittable, target.identifier)
    }

    private func assertHidden(_ excerpts: [String], file: StaticString = #filePath, line: UInt = #line) {
        let exposed = NSCompoundPredicate(orPredicateWithSubpredicates: excerpts.map {
            NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", $0, $0)
        })
        let hits = app.descendants(matching: .any).matching(exposed).allElementsBoundByIndex
        XCTAssertTrue(hits.isEmpty, "不应显示的内容 \(hits.map { $0.identifier + " " + $0.label })",
                      file: file, line: line)
    }

    private func assertRenli(_ hidden: [String], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(readerClose.exists, file: file, line: line)
        assertHidden(hidden, file: file, line: line)
        XCTAssertFalse(app.staticTexts["chat.detail.text"].exists, file: file, line: line)
        XCTAssertFalse(article.exists, file: file, line: line)
    }

    private func sendInRenli(_ question: String) {
        XCTAssertFalse(readerClose.exists)
        paste(question, into: editor)
        tap(app.buttons["chat.send"])
    }

    private func checkTurn(_ id: String, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let answer = app.staticTexts["chat.answer." + id]
        waitUI("应定位到所点原轮 \(id)", timeout: 6, file: file, line: line) {
            self.readerClose.isHittable && answer.isHittable && answer.label == text
        }
    }

    // Both surfaces have chat.answer.<id>. The full article must open on this very tap.
    private func openDetail(_ entry: XCUIElement, containing text: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(entry.waitForExistence(timeout: 6), file: file, line: line)
        XCTAssertFalse(readerClose.exists, file: file, line: line)
        XCTAssertTrue(entry.label.contains("展开"), file: file, line: line)
        openReading(entry, file: file, line: line)
        let detail = app.staticTexts["chat.detail.text"]
        waitUI("一步进入原轮完整推演", timeout: 6, file: file, line: line) {
            self.readerClose.isHittable && self.article.exists
                && detail.exists && detail.label.contains(text)
        }
    }

    private func checkBrief(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let answers = app.staticTexts.matching(NSPredicate(
            format: "identifier BEGINSWITH 'chat.answer.' AND label == %@", text))
        waitUI("人理显示一条完整简答", timeout: 8, file: file, line: line) {
            !self.readerClose.exists && !self.app.buttons["chat.stop"].exists
                && answers.count == 1 && answers.firstMatch.isHittable
        }
    }

    func testTianjiMixedHistoryOpensExactTurns() {
        openHistory("mixed")
        checkBrief("辛苦啦，歇一会儿吧。")
        XCTAssertEqual(app.staticTexts["chat.answer.ma1"].label, "一起去东窗边坐坐吧。")
        XCTAssertEqual(app.staticTexts["chat.answer.ma2"].label, "日柱天干是甲木。")
        let hidden = ["先画出床", "从日柱读起", "验收青梧录", "青梧临窗", "碧木初生"]
        assertRenli(hidden)
        XCTAssertEqual(completedEntries.count, 2)
        XCTAssertFalse(app.buttons["chat.citations"].exists)
        snapshot("人理-四轮简答与两处推演")
        let first = app.buttons["chat.tianji.ma0"]
        let scroll = app.scrollViews.firstMatch
        for _ in 0..<4 where !first.isHittable { scroll.swipeDown() }
        let brief = app.staticTexts["chat.answer.ma0"]
        XCTAssertEqual(brief.label, "床头避开东窗。")
        XCTAssertTrue(brief.isHittable)
        openDetail(first, containing: "先画出床和窗的位置。")
        checkTurn("ma0", "床头避开东窗。")
        XCTAssertFalse(app.buttons["chat.star.turn.ma1"].exists || app.buttons["chat.star.turn.ma3"].exists)
        closeReader()
        assertRenli(hidden)
        XCTAssertTrue(brief.isHittable)
        let third = app.buttons["chat.tianji.ma2"]
        for _ in 0..<4 where !third.isHittable { scroll.swipeUp() }
        openDetail(third, containing: "从日柱读起。")
        checkTurn("ma2", "日柱天干是甲木。")
        tap(app.buttons["chat.citations"])
        waitUI("原轮引文", timeout: 5) { self.app.staticTexts["「碧木初生，根向幽泉。」"].isHittable }
        snapshot("点击详细推演-第三轮原文和出处")
        closeReader()
        assertRenli(hidden)
        XCTAssertTrue(app.staticTexts["chat.answer.ma2"].isHittable)
    }

    func testTianjiEarlierThanTwentyTurns() {
        openHistory("paged")
        checkBrief("财星透干。")
        let first = app.buttons["chat.tianji.ma0"]
        XCTAssertFalse(first.exists)
        let scroll = app.scrollViews.firstMatch
        let earlier = app.buttons["chat.earlier"]
        for _ in 0..<12 where !earlier.isHittable { scroll.swipeDown(velocity: .fast) }
        XCTAssertTrue(earlier.isHittable)
        tap(earlier)
        for _ in 0..<4 where !first.isHittable { scroll.swipeDown() }
        XCTAssertTrue(first.isHittable)
        XCTAssertEqual(app.staticTexts["chat.answer.ma0"].label, "床头避开东窗。")
        assertRenli(["先画出床", "青梧临窗", "验收青梧录"])
        openDetail(first, containing: "先画出床和窗的位置。")
        checkTurn("ma0", "床头避开东窗。")
        snapshot("第22轮翻到第1轮-完整推演")
        closeReader()
        XCTAssertTrue(first.isHittable)
        XCTAssertFalse(earlier.exists)
        XCTAssertFalse(readerClose.exists)
    }

    func testTianjiMemoryHitOpensOldAnswer() {
        launchStreamFixture(birthMode: "known", ripple: true)
        signalFixture("history/paged")
        tap(app.buttons["home.settings"])
        tap(app.buttons["settings.memory"])
        paste("东窗", into: app.searchFields.firstMatch)
        let hit = app.buttons["memory.hit.ma0"]
        XCTAssertTrue(hit.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["memory.hit.ma1"].label.contains("一起去东窗边坐坐吧。"))
        XCTAssertTrue(hit.label.contains("床头避开东窗。") && hit.label.contains("详细推演"))
        let hidden = ["先画出床", "验收青梧录", "青梧临窗"]
        assertHidden(hidden)
        snapshot("记忆搜索-同词两种简答")
        tap(hit)
        checkTurn("ma0", "床头避开东窗。")
        XCTAssertEqual(app.staticTexts["chat.detail.text"].label, "先画出床和窗的位置。")
        tap(app.buttons["chat.citations"])
        waitUI("搜索命中轮的出处与原文可读", timeout: 5) {
            self.app.staticTexts["《验收青梧录》 · 示例"].isHittable &&
                self.app.staticTexts["「青梧临窗，留隙三寸。」"].isHittable
        }
        snapshot("全部记忆-定位首轮")
        closeReader()
        assertRenli(hidden)
    }

    func testMemoryHitRestartsAnotherArticleAtTopInSameThread() {
        openHistory("articles")
        let article = app.scrollViews["chat.star.reading"]
        let answerA = app.staticTexts["chat.answer.ma2"]
        let answerB = app.staticTexts["chat.answer.ma0"]
        let end = app.staticTexts["「碧木初生，根向幽泉。」"]
        openDetail(app.buttons["chat.tianji.ma2"], containing: "从日柱读起。")
        for _ in 0..<16 where !end.isHittable { article.swipeUp() }
        XCTAssertTrue(end.isHittable)
        XCTAssertLessThan(answerA.frame.maxY, article.frame.minY)
        snapshot("同一会话-命盘长文读到出处")
        closeReader()
        tap(app.buttons["home.settings"])
        tap(app.buttons["settings.memory"])
        paste("东窗", into: app.searchFields.firstMatch)
        tap(app.buttons["memory.hit.ma0"])
        checkTurn("ma0", "床头避开东窗。")
        XCTAssertTrue(app.staticTexts["chat.detail.text"].label.hasPrefix("先画出床和窗的位置。"))
        XCTAssertGreaterThanOrEqual(answerB.frame.minY, article.frame.minY - 1)
        XCTAssertLessThan(answerB.frame.maxY, article.frame.maxY)
        XCTAssertFalse(answerA.exists || end.exists)
        snapshot("同一会话-搜索后风水长文从开头读")
    }

    func testRenliProfessionalProgressDeltaDoneAndDetail() {
        launchStreamFixture(birthMode: "known")
        sendInRenli("我的日主怎么看？")
        let partial = app.staticTexts["chat.partial"]
        waitUI("已收到带天机模式的 progress，仍在人理", timeout: 8) {
            self.app.staticTexts["chat.thinking.phase"].label == "查看命盘" && !self.readerClose.exists
        }
        XCTAssertFalse(partial.exists)
        XCTAssertTrue(app.buttons["chat.stop"].exists)
        snapshot("人理-已判断命理未出首字")
        signalFixture("thinking/text")
        XCTAssertTrue(partial.waitForExistence(timeout: 6))
        XCTAssertEqual(partial.label, "看日柱的", "首片段尚无句号时人理就应可读")
        let detail = "先找到日柱，再读上方的丁字。"
        assertRenli([detail])
        XCTAssertTrue(app.buttons["chat.stop"].exists)
        snapshot("人理-命理简答生成中")
        signalFixture("thinking/done")
        let answer = "看日柱的天干，你的日主是丁火。"
        checkBrief(answer)
        assertRenli([detail])
        XCTAssertFalse(partial.exists)
        snapshot("人理-命理简答与详细推演")
        openDetail(completedEntries.firstMatch, containing: detail)
        XCTAssertTrue(app.staticTexts[answer].isHittable)
        closeReader()
        checkBrief(answer)
        assertRenli([detail])
    }

    func testRenliFirstDeltaDisconnectAndReplay() {
        launchStreamFixture(birthMode: "known")
        sendInRenli("书桌摆在哪边合风水？")
        let partial = app.staticTexts["chat.partial"]
        XCTAssertTrue(partial.waitForExistence(timeout: 8))
        XCTAssertFalse(readerClose.exists)
        XCTAssertEqual(partial.label, "书桌靠北墙，给椅子后面留出通道。")
        let new = app.buttons["chat.new"]
        XCTAssertTrue(new.exists)
        XCTAssertFalse(new.isEnabled, "生成中禁止新建对话")
        XCTAssertTrue(app.buttons["chat.stop"].exists && partial.isHittable)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        signalFixture("thinking/done")
        let retry = app.buttons["重试"]
        XCTAssertTrue(retry.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["重新编辑"].isHittable)
        let detail = "先量好椅背与过道的距离，再移动书桌。"
        assertRenli([detail])
        tap(new)
        cancelNewChat()
        XCTAssertTrue(retry.isHittable)
        snapshot("人理-风水断流与新对话保护")
        tap(retry)
        let answer = "书桌靠北墙，给椅子后面留出通道。"
        checkBrief(answer)
        XCTAssertFalse(app.staticTexts["chat.issue"].exists)
        XCTAssertEqual(completedEntries.count, 1)
        assertRenli([detail])
        openDetail(completedEntries.firstMatch, containing: detail)
        closeReader()
        checkBrief(answer)
    }

    private func checkInterruptedDetail(stopping: Bool) {
        launchStreamFixture(birthMode: "known")
        sendInRenli("书桌摆在哪边合风水？")
        let brief = "书桌靠北墙，给椅子后面留出通道。"
        let partial = app.staticTexts["chat.partial"]
        let reading = app.scrollViews["chat.star.reading"]
        let shrink = readerClose
        XCTAssertTrue(partial.waitForExistence(timeout: 7))
        XCTAssertEqual(partial.label, brief)
        XCTAssertFalse(readerClose.exists)
        tap(app.buttons["chat.tianji.pending"])
        XCTAssertTrue(shrink.waitForExistence(timeout: 5))
        XCTAssertTrue(reading.isHittable && partial.isHittable)
        XCTAssertTrue(readerClose.isHittable)
        let issue = app.staticTexts["chat.issue"]
        if stopping {
            tap(app.buttons["chat.stop"])
            waitUI("上游收到明确取消", timeout: 6) { issue.exists && issue.label == "已停止生成" }
        }
        signalFixture("thinking/done")
        XCTAssertTrue(app.buttons["重试"].waitForExistence(timeout: 8))
        snapshot(stopping ? "已展开天机-手动停止" : "已展开天机-前台断流")
        XCTAssertTrue(readerClose.isHittable)
        XCTAssertTrue(shrink.isHittable && reading.isHittable, "从人理点开的详情应保持展开")
        XCTAssertTrue(partial.isHittable)
        XCTAssertEqual(partial.label, brief)
        XCTAssertTrue(app.buttons["重新编辑"].isHittable)
        let detail = "先量好椅背与过道的距离，再移动书桌。"
        if stopping {
            closeReader()
            assertRenli(["先量好椅背"])
            XCTAssertEqual(partial.label, brief)
            tap(app.buttons["重试"])
            checkBrief(brief)
            XCTAssertEqual(completedEntries.count, 1)
            openDetail(completedEntries.firstMatch, containing: detail)
        } else {
            tap(app.buttons["重试"])
            let body = app.staticTexts["chat.detail.text"]
            waitUI("详情内重试后仍展开同一轮完整答复", timeout: 8) {
                self.readerClose.isHittable && reading.isHittable && shrink.isHittable
                    && body.exists && body.label == detail && self.app.staticTexts[brief].isHittable
            }
            XCTAssertFalse(issue.exists)
            snapshot("天机-详情内直接重试成功")
            closeReader()
            checkBrief(brief)
            XCTAssertEqual(completedEntries.count, 1)
        }
    }

    func testRenliOpenedDetailSurvivesDisconnect() { checkInterruptedDetail(stopping: false) }

    func testRenliOpenedDetailSurvivesStop() { checkInterruptedDetail(stopping: true) }

    func testAnswerModeIsChosenForEachNewTurn() {
        launchStreamFixture(birthMode: "known")
        func ask(_ question: String, _ reply: String) {
            sendInRenli(question)
            checkBrief(reply)
        }
        ask("最近财运怎么样？", "你问的是进账。分开看已经谈妥的回款和刚接触的机会，两件事的时间点不同。")
        // JSON with no delta, followed by an ordinary turn in the same conversation.
        ask("那下个月呢？", "下个月先看回款时间。已经定下来的合同，有没有写明验收日期？")
        XCTAssertEqual(completedEntries.count, 2)
        openDetail(completedEntries.element(boundBy: 1), containing: "把下月合同中的验收条款单独列出来。")
        closeReader()
        ask("我只是担心钱不够，先陪我聊聊。", "等着钱到账的这几天，连花笔小钱都得想一遍。")
        assertRenli(["先把签约", "把下月合同"])
        XCTAssertEqual(completedEntries.count, 2)
        ask("试试旧版", "这条仍然可以读。")
        ask("我想歇一会儿。", "好，我在这儿。")
        ask("没有首段时也能看风水吗？", "先看入户门和窗的位置。")
        assertRenli(["从平面图上标记"])
        XCTAssertEqual(completedEntries.count, 3)
    }

    func testManualSwitchDuringThinkingWinsOverLateModeAndDone() {
        launchStreamFixture(birthMode: "known")
        sendInRenli("这间房的风水怎么样？")
        XCTAssertTrue(app.buttons["chat.stop"].waitForExistence(timeout: 6))
        XCTAssertFalse(star.exists || readerClose.exists)
        XCTAssertFalse(app.buttons["chat.tianji.pending"].exists)
        signalFixture("thinking/text")
        XCTAssertTrue(app.staticTexts["chat.partial"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts["chat.partial"].label, "从门口往")
        openReading(app.buttons["chat.tianji.pending"])
        XCTAssertEqual(app.staticTexts["chat.partial"].label, "从门口往")
        closeReader()
        editor.tap()
        editor.typeText("next")
        signalFixture("thinking/done")
        let answer = "从门口往里看，能直接看到床吗？"
        checkBrief(answer)
        assertRenli(["用半透的帘子"])
        XCTAssertEqual(editor.value as? String, "next")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        let detail = completedEntries.firstMatch
        XCTAssertTrue(detail.isHittable)
        XCTAssertLessThanOrEqual(detail.frame.maxY, editor.frame.minY)
        snapshot("人理-键盘草稿与风水简答")
        openDetail(detail, containing: "用半透的帘子保留采光。")
        XCTAssertEqual(editor.value as? String, "next")
        closeReader()
        checkBrief(answer)
        XCTAssertEqual(editor.value as? String, "next")
    }

    func testRenliKeepsConditionsAtBriefLimit() {
        launchStreamFixture(birthMode: "known")
        sendInRenli("书桌可以靠窗摆吗？")
        let answer = "书桌可以靠窗摆。前提是侧面采光，屏幕没有反光，椅背和墙之间能留出足够的距离。请先坐下来，把电脑转向侧墙，再看看窗户的倒影和进门的视线。早上和下午的光线不同，建议各看一次。如果椅子挡住门，就不要这样摆。"
        XCTAssertEqual(answer.unicodeScalars.count, 100)
        let partial = app.staticTexts["chat.partial"]
        XCTAssertTrue(partial.waitForExistence(timeout: 8))
        XCTAssertEqual(partial.label, answer)
        XCTAssertTrue(app.buttons["chat.stop"].exists)
        XCTAssertFalse(readerClose.exists)
        signalFixture("thinking/done")
        checkBrief(answer)
    }

    func testRenliLimitsLongStreamUntilDetailTap() {
        launchStreamFixture(birthMode: "known")
        sendInRenli("书房一开门就看见屏幕，怎么摆书桌？")
        let brief = "先把屏幕转向侧墙，门口别放高柜。"
        let tail = ["过道宽约一米", "下午光线最强时", "先别换家具"]
        let partial = app.staticTexts["chat.partial"]
        XCTAssertTrue(partial.waitForExistence(timeout: 8))
        XCTAssertEqual(partial.label, brief)
        XCTAssertTrue(app.buttons["chat.stop"].exists)
        assertRenli(tail)
        signalFixture("thinking/done")
        checkBrief(brief)
        assertRenli(tail)
        snapshot("书房-人理简答")
        tap(completedEntries.firstMatch)
        XCTAssertTrue(readerClose.waitForExistence(timeout: 5))
        XCTAssertTrue(readerClose.isHittable)
        let full = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'chat.answer.'")).firstMatch
        XCTAssertTrue(full.label.hasPrefix(brief) && full.label.hasSuffix("先别换家具。"))
        snapshot("书房-天机详细推演")
        closeReader()
        checkBrief(brief)
        assertRenli(tail)
    }

    func testRenliInterviewAndTianjiMixedTypography() {
        launchStreamFixture(birthMode: "known")
        sendInRenli("我是甲木日主，周五有两场面试，怎么安排更稳？")
        let brief = "先约最想去的那家，两场之间至少留 45 分钟。"
        let samples = ["甲木、丙火、戊土、庚金、壬水", "木火土金水", "09:30", "“你解决了什么问题？”", "PPT", "🌿"]
        checkBrief(brief)
        assertRenli(samples)
        snapshot("面试安排-人理短答")
        openDetail(completedEntries.firstMatch, containing: samples[0])
        let detail = app.staticTexts["chat.detail.text"].label
        for sample in samples { XCTAssertTrue(detail.contains(sample), sample) }
        snapshot("面试安排-天机长文与五行字")
        let article = app.scrollViews["chat.star.reading"]
        let first = app.buttons["chat.star.followup.0"]
        for _ in 0..<6 where !first.isHittable { article.swipeUp() }
        XCTAssertTrue(first.isHittable)
        snapshot("面试安排-天机标点数字英文与表情")
        let question = app.staticTexts["chat.star.question"]
        for _ in 0..<6 where !question.isHittable { article.swipeDown() }
        XCTAssertTrue(question.isHittable)
        snapshot("面试安排-回到原问题")
        closeReader()
        checkBrief(brief)
    }

    func testTianjiFiveStemsInQuestionCardAndArticle() {
        launchStreamFixture(birthMode: "known")
        let stems = "甲木、丙火、戊土、庚金、壬水"
        let brief = stems + "在十天干里依次排第一、三、五、七、九位。按传统分法，奇数位属阳。"
        sendInRenli(stems + "为什么都属阳？")
        checkBrief(brief)
        openDetail(completedEntries.firstMatch, containing: stems + "依次对应木火土金水。")
        snapshot("同文五行-展开详情与提问")
        let question = app.staticTexts["chat.star.question"]
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        XCTAssertTrue(question.label.contains(stems))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", brief)).firstMatch.isHittable)
        snapshot("同文五行-完整问答")
        closeReader()
        checkBrief(brief)
    }

    func testStarCompanionAndQuestionFollowSelectedTurn() {
        openStarHistory()
        let question = app.staticTexts["chat.star.question"]
        let first = app.buttons["chat.star.followup.0"]
        let second = app.buttons["chat.star.followup.1"]
        func checkCard(_ id: String, _ prompt: String) {
            let answer = app.staticTexts["chat.answer." + id]
            let node = app.buttons["chat.star.turn." + id]
            waitUI("星轨、所选问题和回答一致", timeout: 6) {
                node.isHittable && answer.isHittable && question.isHittable && question.label.contains(prompt)
            }
            XCTAssertLessThanOrEqual(node.frame.maxY, question.frame.minY + 1)
            XCTAssertLessThanOrEqual(question.frame.maxY, answer.frame.minY + 1)
            XCTAssertLessThanOrEqual(article.frame.maxY, editor.frame.minY + 1)
            XCTAssertFalse(app.buttons["guigui.character"].exists)
            snapshot("天机-所选星和问答-" + id)
            if id == "sa3" {
                revealInArticle(second)
                XCTAssertTrue(first.isHittable)
                XCTAssertFalse(first.frame.intersects(second.frame))
                XCTAssertLessThanOrEqual(max(first.frame.maxY, second.frame.maxY), editor.frame.minY + 1)
            } else {
                XCTAssertFalse(first.exists || second.exists)
            }
        }
        checkCard("sa3", "心浮气躁")
        selectStar("sa2")
        checkCard("sa2", "今天几点出门合适")
        selectStar("sa3", earlier: false)
        checkCard("sa3", "心浮气躁")
        closeReader()
        let role = app.buttons["chat.latest.character"]
        for _ in 0..<5 where !role.isHittable { app.scrollViews.firstMatch.swipeDown() }
        XCTAssertTrue(role.isHittable)
    }

    private var newChat: XCUIElement { app.buttons["chat.new"] }

    private func cancelNewChat() {
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        tap(alert.buttons["chat.new.cancel"].firstMatch, 5)
    }

    private func checkNewChatButton() {
        let add = app.buttons["chat.image.add"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 5))
        XCTAssertTrue(newChat.isHittable && add.isHittable)
        XCTAssertLessThan(newChat.frame.midX, app.frame.midX)
        XCTAssertLessThan(newChat.frame.midY, app.frame.height * 0.25)
        XCTAssertGreaterThan(add.frame.midY, app.frame.midY)
        for control in [app.buttons["home.history"], app.buttons["home.shape"], add] {
            XCTAssertFalse(newChat.frame.intersects(control.frame))
        }
    }

    func testChatNewFromEmptyAndOlderThreadInBothModes() {
        for sky in [false, true] {
            launchStreamFixture(birthMode: "known")
            XCTAssertFalse(star.exists)
            checkNewChatButton()
            XCTAssertTrue(newChat.isEnabled)
            tap(newChat)
            XCTAssertFalse(readerClose.exists)
            XCTAssertFalse(app.alerts.firstMatch.exists)
            XCTAssertFalse(app.buttons["chat.new.confirm"].exists)
            XCTAssertTrue(editor.isHittable)
            signalFixture("history/mixed")
            tap(app.buttons["home.history"])
            tap(app.buttons["history.open.older"])
            XCTAssertTrue(app.staticTexts["chat.answer.ma3"].waitForExistence(timeout: 8))
            if sky {
                openCard("ma2")
                XCTAssertFalse(newChat.isHittable)
                closeReader()
            }
            checkNewChatButton()
            snapshot(sky ? "收回后-新对话与附件" : "人理-新对话与附件")
            tap(newChat)
            XCTAssertTrue(app.staticTexts["chat.answer.ma3"].waitForNonExistence(timeout: 5))
            XCTAssertFalse(app.buttons["chat.latest.character"].exists)
            XCTAssertFalse(readerClose.exists)
            checkNewChatButton()
            editor.tap(); editor.typeText("fresh chat")
            tap(app.buttons["chat.send"])
            checkBrief("新话题从这里开始。")
            tap(app.buttons["home.history"])
            tap(app.buttons["history.open.older"])
            checkBrief("辛苦啦，歇一会儿吧。")
        }
    }

    func testHistorySwitchProtectsDraftAndReselectsCurrentSilently() {
        launchStreamFixture(birthMode: "known")
        signalFixture("history/mixed")
        let current = "好，我在这儿。"
        sendInRenli("我想歇一会儿。")
        checkBrief(current)
        let draft = "keep this draft"
        editor.tap(); editor.typeText(draft)
        let history = app.buttons["home.history"]
        let old = app.buttons["history.open.older"]
        tap(history)
        tap(old)
        tap(app.alerts.buttons["chat.switch.cancel"].firstMatch, 5)
        if old.exists { tap(app.buttons["完成"]) }
        checkBrief(current)
        XCTAssertEqual(editor.value as? String, draft)
        tap(history)
        tap(old)
        tap(app.alerts.buttons["chat.switch.confirm"].firstMatch, 5)
        let answer = "辛苦啦，歇一会儿吧。"
        checkBrief(answer)
        XCTAssertNotEqual(editor.value as? String, draft)
        editor.tap(); editor.typeText(draft)
        tap(history)
        tap(old)
        XCTAssertTrue(old.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        checkBrief(answer)
        XCTAssertEqual(editor.value as? String, draft)
    }

    func testMemorySwitchProtectsDraftAndTargetsExactOlderAnswer() {
        launchStreamFixture(birthMode: "known")
        signalFixture("history/paged")
        sendInRenli("我想歇一会儿。")
        checkBrief("好，我在这儿。")
        let draft = "unfinished reply"
        editor.tap(); editor.typeText(draft)
        tap(app.buttons["home.settings"])
        tap(app.buttons["settings.memory"])
        paste("东窗", into: app.searchFields.firstMatch)
        let hit = app.buttons["memory.hit.ma0"]
        tap(hit)
        tap(app.alerts.buttons["chat.switch.cancel"].firstMatch, 5)
        XCTAssertTrue(hit.isHittable)
        tap(hit)
        tap(app.alerts.buttons["chat.switch.confirm"].firstMatch, 5)
        checkTurn("ma0", "床头避开东窗。")
        XCTAssertEqual(app.staticTexts["chat.detail.text"].label, "先画出床和窗的位置。")
        XCTAssertNotEqual(editor.value as? String, draft)
        closeReader()
        assertRenli(["先画出床", "青梧临窗"])
    }

    func testHistoryNewProtectsDraftOnCancelAndConfirm() {
        openHistory("mixed")
        let answer = "辛苦啦，歇一会儿吧。"
        let history = app.buttons["home.history"]
        let start = app.buttons["history.new"]
        let draft = "keep my draft"
        checkBrief(answer)
        editor.tap(); editor.typeText(draft)
        tap(history)
        tap(start)
        cancelNewChat()
        if start.exists { tap(app.buttons["完成"]) }
        checkBrief(answer)
        XCTAssertEqual(editor.value as? String, draft)
        tap(history)
        tap(start)
        tap(app.alerts.buttons["chat.new.confirm"].firstMatch, 5)
        XCTAssertTrue(start.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["chat.answer.ma3"].waitForNonExistence(timeout: 5))
        XCTAssertNotEqual(editor.value as? String, draft)
        XCTAssertFalse(app.buttons["chat.send"].isEnabled)
        tap(history)
        tap(app.buttons["history.open.older"])
        checkBrief(answer)
        XCTAssertNotEqual(editor.value as? String, draft)
    }

    func testChatNewProtectsTextPhotosAndHourDraft() throws {
        launchStreamFixture(birthMode: "known", ripple: true)
        tap(app.buttons["ripple.ask"])
        let attachment = app.staticTexts["chat.shape.attachment"]
        XCTAssertTrue(attachment.waitForExistence(timeout: 6))
        let original = attachment.label
        let draft = try XCTUnwrap(editor.value as? String)
        XCTAssertFalse(original.isEmpty || draft.isEmpty)
        try attachPhotos([.systemTeal, .systemOrange], expecting: 2)
        tap(newChat)
        cancelNewChat()
        XCTAssertEqual(editor.value as? String, draft)
        XCTAssertEqual(attachment.label, original)
        XCTAssertTrue(app.buttons["chat.image.remove.2"].exists)
        XCTAssertFalse(readerClose.exists || star.exists)
        XCTAssertEqual(editor.value as? String, draft)
        XCTAssertEqual(attachment.label, original)
        XCTAssertTrue(app.buttons["chat.image.remove.2"].exists)
        editor.tap()
        // XCTest may expose a hardware keyboard proxy below the display until an actual key is typed.
        editor.typeText("3")
        editor.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertEqual(editor.value as? String, draft)
        let keyboard = app.keyboards.firstMatch
        let screen = app.frame
        waitUI("软键盘实际显示在屏内", timeout: 6) {
            keyboard.exists && !keyboard.frame.isEmpty && screen.contains(
                CGPoint(x: keyboard.frame.midX, y: keyboard.frame.midY))
        }
        let candidates = app.otherElements["SystemInputAssistantView"].firstMatch
        let top = candidates.exists && candidates.frame.intersects(screen)
            ? min(candidates.frame.minY, keyboard.frame.minY) : keyboard.frame.minY
        let back = app.buttons["ripple.back"]
        let send = app.buttons["chat.send"]
        let controls = [newChat, app.buttons["home.history"], app.buttons["chat.image.add"], editor, back, send,
                        app.buttons["chat.image.preview"], app.buttons["chat.image.preview.2"],
                        app.buttons["chat.image.remove"], app.buttons["chat.image.remove.2"],
                        app.buttons["chat.shape.remove"]]
        XCTAssertLessThanOrEqual(newChat.frame.maxY, app.buttons["chat.image.preview"].frame.minY)
        snapshot("聊天-取消新对话后保留两图和时辰草稿")
        for control in controls {
            XCTAssertTrue(control.isHittable, control.identifier)
            XCTAssertGreaterThanOrEqual(control.frame.minY, 0, control.identifier)
            XCTAssertLessThanOrEqual(control.frame.maxY, top + 1, control.identifier)
        }
        XCTAssertLessThanOrEqual(attachment.frame.maxX, app.buttons["chat.shape.remove"].frame.minX)
        XCTAssertFalse(editor.frame.intersects(send.frame))
        dismissChatKeyboard(resume: false)
        XCTAssertEqual(editor.value as? String, draft)
        tap(newChat)
        tap(app.alerts.buttons["chat.new.confirm"].firstMatch, 5)
        XCTAssertTrue(attachment.waitForNonExistence(timeout: 4))
        XCTAssertFalse(app.buttons["chat.image.remove"].exists || app.buttons["chat.image.remove.2"].exists)
        XCTAssertNotEqual(editor.value as? String, draft)
        XCTAssertFalse(app.buttons["chat.send"].isEnabled)
        editor.tap(); editor.typeText("fresh chat")
        tap(app.buttons["chat.send"])
        checkBrief("新话题从这里开始。")
    }

    func testRenliIdleAndTouchWithoutDailyProps() {
        launchStreamFixture(birthMode: "known")
        let role = app.buttons["guigui.character"]
        let props = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'daily.'"))
        func checkHome() {
            assertRenli(["黄叶书签", "夹入落叶", "留在这页"])
            XCTAssertEqual(props.count, 0)
            XCTAssertTrue(role.isHittable && editor.isHittable && newChat.isHittable)
            XCTAssertFalse(app.buttons["chat.latest.character"].exists)
        }
        checkHome()
        snapshot("人理-空白聊天原待机")
        let idle = role.screenshot().pngRepresentation
        tap(role)
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            role.screenshot().pngRepresentation != idle
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 3), .completed)
        snapshot("人理-点击原角色")
        // Observe the entire 241-frame touch clip at 24 fps, including its return to idle.
        let appeared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: props.firstMatch)
        appeared.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [appeared], timeout: 11), .completed)
        checkHome()
        snapshot("人理-互动后待机")
        XCTAssertFalse(star.exists || readerClose.exists)
        XCTAssertEqual(props.count, 0)
        checkHome()
        app.terminate()
        app.launch()
        waitForHome()
        checkHome()
    }

    func testStarDragsDoNotTapOrDiscardTheOpenConversation() {
        openStarHistory()
        for id in ["sa3", "sa2"] {
            let answer = app.staticTexts["chat.answer." + id]
            let start = answer.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.10, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 100)))
            XCTAssertTrue(answer.isHittable && readerClose.isHittable)
            selectStar(id == "sa3" ? "sa2" : "sa1")
        }
        tap(app.buttons["chat.citations"])
        let quote = app.staticTexts["「重为轻根，静为躁君。」"]
        waitUI("直达出处", timeout: 5) { quote.isHittable }
        editor.tap()
        editor.typeText("keep this draft")
        waitUI("键盘打开后仍能看到引用", timeout: 5) { quote.isHittable }
        closeReader()
        tap(app.buttons["home.history"])
        tap(app.buttons["history.open.older"])
        openCard("sa1")
        tap(app.buttons["chat.citations"])
        waitUI("重选当前记录保留未发草稿与原出处", timeout: 6) {
            quote.isHittable && self.editor.value as? String == "keep this draft"
                && self.app.staticTexts["chat.answer.sa1"].exists
        }
    }

    func testStarFollowupUsesTheHourBeingRead() {
        openHistory("hours")
        checkBrief("庚申时的解读。")
        let old = app.buttons["chat.tianji.ha0"]
        openDetail(old, containing: "己未时的完整推演。")
        checkTurn("ha0", "己未时的解读。")
        XCTAssertTrue(app.staticTexts["chat.ripple.reading"].label.contains("己未时"))
        snapshot("从人理查看较早一轮-己未时原引用")
        closeReader()
        checkBrief("己未时的解读。")
        openDetail(app.buttons["chat.tianji.ha1"], containing: "庚申时的完整推演。")
        XCTAssertTrue(app.staticTexts["chat.ripple.reading"].label.contains("庚申时"))
        selectStar("ha0")
        XCTAssertTrue(app.staticTexts["chat.ripple.reading"].label.contains("己未时"))
        revealInArticle(app.buttons["chat.star.followup.0"])
        tap(app.buttons["chat.star.followup.0"])
        XCTAssertTrue(app.staticTexts["追问的是己未时。"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["chat.issue"].exists)
        XCTAssertTrue(app.staticTexts["chat.ripple.reading"].label.contains("己未时"))
    }

    func testStarTrackReadingLockKeyboardAndReturn() {
        openStarHistory()
        let last = app.staticTexts["chat.answer.sa3"]
        XCTAssertEqual(app.staticTexts.matching(identifier: "chat.answer.sa3").count, 1, app.debugDescription)
        XCTAssertTrue(last.isHittable)
        XCTAssertEqual(app.staticTexts["chat.star.topic"].label, "心境安顿")
        let timeline = app.descendants(matching: .any).matching(identifier: "chat.timeline").firstMatch
        XCTAssertTrue(timeline.isHittable)
        XCTAssertTrue(readerClose.isHittable && app.staticTexts["chat.star.question"].isHittable)
        snapshot("星空常态")
        selectStar("sa2")
        XCTAssertTrue(article.isHittable && timeline.isHittable)
        XCTAssertFalse(app.buttons["chat.latest"].exists)
        article.swipeUp()
        article.swipeDown()
        XCTAssertTrue(app.staticTexts["chat.answer.sa2"].exists)
        selectStar("sa3", earlier: false)
        XCTAssertTrue(last.isHittable)
        XCTAssertTrue(app.staticTexts["chat.detail.text"].waitForExistence(timeout: 4))
        snapshot("星空长文")
        let quote = app.staticTexts["「重为轻根，静为躁君。」"]
        revealInArticle(quote)
        closeReader()
        openCard("sa3")
        XCTAssertTrue(last.isHittable)
        tap(app.buttons["chat.citations"])
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in quote.isHittable }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 5), .completed)
        snapshot("星空出处定位")
        quote.press(forDuration: 0.8)
        tap(app.buttons["复制原文"], 5)
        let draft = "重为轻根，静为躁君。"
        verifyCopiedText(draft)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
        XCTAssertLessThanOrEqual(article.frame.maxY, editor.frame.minY + 1)
        XCTAssertTrue(quote.isHittable)
        snapshot("星空键盘")
        tap(app.buttons["chat.keyboard.dismiss"])
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 4))
        closeReader()
        XCTAssertTrue(last.waitForExistence(timeout: 4))
        XCTAssertFalse(article.exists)
        XCTAssertEqual(editor.value as? String, draft)
        tap(app.buttons["home.companion.expand"])
        tap(app.buttons["home.companion.close"])
        XCTAssertEqual(editor.value as? String, draft)
    }

    func testStarSwitchDuringStreamAndRetry() {
        launchStreamFixture()
        let question = "子月的戊土怎么调候？"
        paste(question, into: editor)
        XCTAssertFalse(star.exists)
        XCTAssertEqual(editor.value as? String, question)
        tap(app.buttons["chat.send"])
        XCTAssertTrue(app.staticTexts["chat.thinking.phase"].waitForExistence(timeout: 5))
        signalFixture("thinking/reading")
        XCTAssertFalse(readerClose.exists)
        assertHidden(["穷通宝鉴", "滴天髓"])
        signalFixture("thinking/text")
        let pending = app.buttons["chat.tianji.pending"]
        XCTAssertTrue(pending.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["chat.partial"].label, "子月看戊土，先辨寒暖。")
        assertRenli(["穷通宝鉴", "滴天髓"])
        XCTAssertTrue(pending.label.contains("展开"))
        tap(pending)
        XCTAssertTrue(readerClose.waitForExistence(timeout: 5))
        XCTAssertTrue(readerClose.isHittable)
        XCTAssertTrue(app.staticTexts["chat.partial"].label.contains("先辨寒暖"))
        signalFixture("thinking/done")
        let answer = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat.answer."))
        XCTAssertTrue(answer.firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(answer.firstMatch.label.contains("有无根气"))
        XCTAssertEqual(answer.count, 1)
        tap(app.buttons["chat.citations"])
        revealInArticle(app.staticTexts["《穷通宝鉴》 · 三冬戊土"])
        editor.tap(); editor.typeText("broken")
        tap(app.buttons["chat.send"])
        XCTAssertTrue(app.staticTexts["chat.issue"].waitForExistence(timeout: 6))
        // A foreground failure must stay manual across a later app switch.
        backgroundAndReturn(drop: false)
        let retryReady = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.app.staticTexts["chat.issue"].exists && self.app.buttons["重试"].isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [retryReady], timeout: 5), .completed)
        XCTAssertFalse(app.buttons["chat.stop"].exists)
        closeReader()
        tap(app.buttons["重试"])
        let recovered = app.staticTexts["收到完整回答：broken"]
        XCTAssertTrue(recovered.waitForExistence(timeout: 7))
        XCTAssertFalse(readerClose.exists)
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in recovered.isHittable }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 4), .completed, app.debugDescription)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", "收到完整回答：broken")).count, 1)
        XCTAssertFalse(app.staticTexts["chat.issue"].exists)
    }

    func testStarHistoryTimelineAndNewQuestion() {
        openHistory("readings")
        openCard("old-44")
        XCTAssertTrue(control("chat.timeline").isHittable)
        selectStar("old-6")
        selectStar("old-4")
        // All loaded professional replies are on the rail, including earlier chat pages.
        selectStar("old-2")
        closeReader()
        waitUI("收回仍定位打开前的卡片", timeout: 5) { self.app.buttons["chat.tianji.old-44"].isHittable }
        openCard("old-44")
        selectStar("old-42")
        signalFixture("reading")
        editor.tap(); editor.typeText("history followup")
        tap(app.buttons["chat.send"])
        XCTAssertTrue(app.staticTexts["收到完整回答：history followup"].waitForExistence(timeout: 6))
        XCTAssertTrue(readerClose.isHittable)
        XCTAssertTrue(app.staticTexts["chat.star.question"].label.contains("history followup"))
    }

    func testStarRippleReconnectAndRemoval() {
        launchStreamFixture(birthMode: "known", ripple: true)
        tap(app.buttons["ripple.ask"])
        let attachment = app.staticTexts["chat.shape.attachment"]
        let original = attachment.label
        let question = editor.value as? String
        XCTAssertFalse(star.exists)
        XCTAssertEqual(attachment.label, original)
        XCTAssertEqual(editor.value as? String, question)
        tap(app.buttons["chat.shape.remove"])
        XCTAssertFalse(attachment.exists)
        XCTAssertFalse(app.buttons["chat.send"].isEnabled)
        tap(app.buttons["ripple.back"])
        openPulse()
        signalFixture("resume/ripple")
        tap(app.buttons["ripple.ask"])
        XCTAssertFalse(readerClose.exists)
        signalFixture("reading")
        tap(app.buttons["chat.send"])
        XCTAssertTrue(app.staticTexts["chat.thinking.phase"].waitForExistence(timeout: 7))
        editor.tap(); editor.typeText("new draft")
        backgroundAndReturn(drop: true)
        let recovered = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat.answer."))
        XCTAssertTrue(recovered.firstMatch.waitForExistence(timeout: 15))
        XCTAssertEqual(recovered.count, 1)
        XCTAssertEqual(editor.value as? String, "new draft")
        dismissChatKeyboard()
        openReading(completedEntries.firstMatch)
        XCTAssertEqual(app.staticTexts["chat.ripple.reading"].label, original)
        closeReader()
        XCTAssertEqual(app.staticTexts["chat.ripple.reading"].label, original)
        XCTAssertEqual(editor.value as? String, "new draft")
        signalFixture("resume/check")
    }

    func testStarManualRetryKeepsExplicitRipple() throws {
        launchStreamFixture(birthMode: "known", ripple: true)
        signalFixture("resume/manual")
        tap(app.buttons["ripple.ask"])
        let attachment = app.staticTexts["chat.shape.attachment"]
        let original = attachment.label
        let question = try XCTUnwrap(editor.value as? String)
        let expected = "收到完整回答：" + question
        XCTAssertFalse(original.isEmpty)
        tap(app.buttons["chat.send"])
        let partial = app.staticTexts["chat.partial"]
        XCTAssertTrue(partial.waitForExistence(timeout: 7))
        XCTAssertFalse(readerClose.exists || app.buttons["chat.tianji.pending"].exists)
        XCTAssertEqual(partial.label, "已收到的前半段")
        signalFixture("resume/drop")
        let issue = app.staticTexts["chat.issue"]
        XCTAssertTrue(issue.waitForExistence(timeout: 7))
        XCTAssertEqual(attachment.label, original)
        XCTAssertEqual(partial.label, "已收到的前半段")
        XCTAssertTrue(app.buttons["重试"].isHittable)
        snapshot("人理断流后重试前的时辰引用")
        tap(app.buttons["重试"])
        let replies = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat.answer."))
        XCTAssertTrue(replies.firstMatch.waitForExistence(timeout: 7))
        XCTAssertEqual(replies.count, 1)
        XCTAssertEqual(replies.firstMatch.label, expected)
        XCTAssertFalse(issue.exists)
        XCTAssertFalse(partial.exists)
        XCTAssertEqual(completedEntries.count, 0)
        XCTAssertEqual(app.staticTexts["chat.ripple.reading"].label, original)
        signalFixture("resume/check")
    }

    func testStarStopEditAndDismissKeyboard() {
        launchStreamFixture()
        signalFixture("reading")
        editor.tap(); editor.typeText("cancel")
        tap(app.buttons["chat.send"])
        XCTAssertTrue(app.staticTexts["chat.partial"].waitForExistence(timeout: 5))
        openReading(app.buttons["chat.tianji.pending"])
        tap(app.buttons["chat.stop"])
        XCTAssertTrue(app.staticTexts["chat.issue"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["chat.partial"].label, "第一段到了🌧️")
        snapshot("星空停止后保留表情")
        tap(app.buttons["重新编辑"])
        XCTAssertEqual(editor.value as? String, "cancel")
        XCTAssertTrue(readerClose.waitForNonExistence(timeout: 5))
        dismissChatKeyboard()
        XCTAssertFalse(article.exists)
        XCTAssertEqual(editor.value as? String, "cancel")
        XCTAssertFalse(app.staticTexts["chat.issue"].exists)
    }

    func testStarNavigationAndFollowups() {
        openStarHistory(observeCompanion: true)
        closeReader()
        let companion = app.buttons["chat.latest.character"]
        let chat = app.scrollViews.firstMatch
        for _ in 0..<5 where !companion.isHittable { chat.swipeDown() }
        XCTAssertTrue(companion.isHittable)
        tap(companion)
        signalFixture("companion/tap")
        tap(app.buttons["home.settings"])
        XCTAssertTrue(app.buttons["settings.profile"].waitForExistence(timeout: 5))
        snapshot("收回后进设置-非聊天页")
        closeSettings()
        tap(app.buttons["home.shape"])
        XCTAssertTrue(app.buttons["shape.back"].waitForExistence(timeout: 8))
        snapshot("收回后进命的形状-非聊天页")
        tap(app.buttons["shape.back"])
        tap(app.buttons["home.birth"])
        XCTAssertTrue(app.buttons["birth.info"].waitForExistence(timeout: 8))
        snapshot("收回后进命盘-非聊天页")
        let backToChat = app.buttons["birth.chat"].firstMatch
        showBirthItem(backToChat)
        tap(backToChat)
        XCTAssertTrue(app.staticTexts["chat.answer.sa3"].waitForExistence(timeout: 6))
        openCard("sa3")
        let reading = app.scrollViews["chat.star.reading"]
        let follow = app.buttons["chat.star.followup.0"]
        XCTAssertTrue(reading.waitForExistence(timeout: 5))
        for _ in 0..<8 where !follow.isHittable { reading.swipeUp() }
        XCTAssertTrue(follow.isHittable)
        let question = follow.label
        signalFixture("reading")
        tap(follow)
        XCTAssertTrue(app.staticTexts["收到完整回答：" + question].waitForExistence(timeout: 6))
        closeReader()
        tap(app.buttons["home.history"])
        tap(app.buttons["history.new"])
        XCTAssertTrue(app.buttons["home.chartAction"].waitForExistence(timeout: 5))
        let entry = app.buttons["home.question.1"]
        let another = entry.label
        tap(entry)
        XCTAssertTrue(app.staticTexts["收到完整回答：" + another].waitForExistence(timeout: 6))
        tap(app.buttons["ripple.back"])
        tap(app.buttons["home.resume"])
        XCTAssertFalse(readerClose.exists)
        XCTAssertTrue(app.staticTexts["收到完整回答：" + another].exists)
    }

    func testStarPhotoRoundTripAndCameraFallback() throws {
        app.resetAuthorizationStatus(for: .camera)
        openStarHistory()
        signalFixture("reading")
        let menu = app.buttons["chat.image.add"]
        tap(menu)
        tap(app.buttons["拍照"])
        let deny = springboard.buttons.matching(NSPredicate(format: "label IN %@", ["不允许", "Don’t Allow", "Don't Allow"])).firstMatch
        if deny.waitForExistence(timeout: 3) { deny.tap() }
        let reason = app.staticTexts.matching(NSPredicate(format: "label IN %@", [
            "此设备的相机不可用，请从相册选择。", "请在系统设置中允许癸癸访问相机，或从相册选择。"])).firstMatch
        XCTAssertTrue(reason.waitForExistence(timeout: 5), app.debugDescription)
        snapshot("GX49-相机软失败")
        tap(app.buttons["知道了"])
        let image = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 64)).image { canvas in
            UIColor.systemIndigo.setFill()
            canvas.fill(CGRect(x: 0, y: 0, width: 48, height: 64))
        }
        let data = try XCTUnwrap(image.pngData())
        board.setItems([[UTType.png.identifier: data]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)])
        func attach() {
            tap(menu)
            let pasteAction = app.buttons.matching(NSPredicate(format: "identifier == 'chat.image.paste' OR label IN %@",
                                                               ["粘贴", "Paste"])).firstMatch
            tap(pasteAction, 4)
            XCTAssertTrue(app.buttons["chat.image.remove"].waitForExistence(timeout: 6))
        }
        attach()
        closeReader()
        XCTAssertTrue(app.buttons["chat.image.remove"].isHittable)
        openCard("sa3")
        tap(app.buttons["chat.image.preview"])
        tap(app.buttons["chat.image.close"])
        tap(app.buttons["chat.image.remove"])
        XCTAssertFalse(app.buttons["chat.send"].isEnabled)
        attach()
        tap(app.buttons["chat.send"])
        waitUI("图片问答已送达", timeout: 8) {
            !self.app.buttons["chat.stop"].exists && self.app.buttons["查看大图"].firstMatch.isHittable
        }
        tap(app.buttons["查看大图"].firstMatch)
        tap(app.buttons["chat.image.close"])
        closeReader()
        if app.buttons["chat.latest"].isHittable { tap(app.buttons["chat.latest"]) }
        XCTAssertTrue(app.buttons["查看大图"].firstMatch.waitForExistence(timeout: 6))
    }

    private func attachPhotos(_ colors: [UIColor], expecting count: Int, replacing position: Int? = nil) throws {
        let items = try colors.map { color in
            let image = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 64)).image { canvas in
                color.setFill()
                canvas.fill(CGRect(x: 0, y: 0, width: 48, height: 64))
            }
            return [UTType.png.identifier: try XCTUnwrap(image.pngData())]
        }
        board.setItems(items, options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)])
        tap(app.buttons["chat.image.add"])
        if let position { tap(app.buttons["更换第 \(position) 张"]) }
        let pasteID = position.map { "chat.image.paste.replace.\($0)" } ?? "chat.image.paste"
        tap(app.buttons.matching(NSPredicate(format: "identifier == %@ OR label IN %@", pasteID,
                                               ["粘贴", "Paste"])).firstMatch, 4)
        if position != nil {
            // iOS can request paste consent again inside the replacement submenu.
            let allow = NSPredicate(format: "label IN %@", ["允许粘贴", "Allow Paste"])
            for host in [springboard, app] {
                let button = host.buttons.matching(allow).firstMatch
                if button.waitForExistence(timeout: 1.5) { button.tap(); break }
            }
        }
        XCTAssertTrue(app.buttons["chat.image.remove.\(count)"].waitForExistence(timeout: 8))
    }

    private func sentPhoto(_ number: Int) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", "查看大图，第 \(number) 张")).firstMatch
    }

    func testThreePhotosStayOnOneRowInChatAndExpandedAnswer() throws {
        launchStreamFixture(birthMode: "empty")
        signalFixture("reading")
        try attachPhotos([.systemIndigo, .systemOrange, .systemGreen], expecting: 3)
        tap(app.buttons["chat.send"])
        XCTAssertTrue(app.staticTexts["请帮我看看这些图片。"].waitForExistence(timeout: 8))
        for starMode in [false, true] {
            if starMode {
                openReading(completedEntries.firstMatch)
            }
            XCTAssertTrue(sentPhoto(3).waitForExistence(timeout: 8))
            let frames = (1...3).map { sentPhoto($0).frame }
            for pair in zip(frames, frames.dropFirst()) {
                XCTAssertEqual(pair.0.midY, pair.1.midY, accuracy: 1)
                XCTAssertLessThan(pair.0.maxX, pair.1.minX)
            }
            XCTAssertTrue(frames.allSatisfy { app.frame.contains($0) })
            tap(sentPhoto(3))
            tap(app.buttons["chat.image.close"])
        }
    }

    func testMultiplePhotosAppendDeleteSwitchAndReopenHistory() throws {
        launchStreamFixture(birthMode: "empty")
        signalFixture("reading")
        sendInRenli("layout")
        XCTAssertTrue(completedEntries.firstMatch.waitForExistence(timeout: 6))
        try attachPhotos([.systemIndigo, .systemRed, .systemGreen], expecting: 3)
        tap(app.buttons["chat.image.remove.2"])
        XCTAssertTrue(app.buttons["chat.image.remove.3"].waitForNonExistence(timeout: 3))
        openReading(completedEntries.firstMatch)
        tap(app.buttons["chat.image.preview.2"])
        tap(app.buttons["chat.image.close"])
        try attachPhotos([.systemOrange, .systemBlue], expecting: 4)
        XCTAssertEqual(app.buttons["chat.image.add"].label, "更换图片")
        try attachPhotos([.systemPink], expecting: 4, replacing: 2)
        let second = app.buttons["chat.image.preview.2"]
        XCTAssertTrue(second.isHittable)
        // Check the actual thumbnail. The old green image also has a valid button.
        let thumbnail = try XCTUnwrap(second.screenshot().image.cgImage)
        let center = CGRect(x: thumbnail.width / 2, y: thumbnail.height / 2, width: 1, height: 1)
        let pixel = try XCTUnwrap(thumbnail.cropping(to: center))
        var rgba = [UInt8](repeating: 0, count: 4)
        try rgba.withUnsafeMutableBytes { data in
            let context = try XCTUnwrap(CGContext(data: data.baseAddress, width: 1, height: 1,
                bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        XCTAssertGreaterThan(rgba[0], 200)
        XCTAssertLessThan(rgba[1], 125)
        closeReader()
        XCTAssertTrue(app.buttons["chat.image.preview.4"].isHittable)
        tap(app.buttons["chat.send"])
        XCTAssertTrue(app.staticTexts["请帮我看看这些图片。"].waitForExistence(timeout: 8))
        tap(sentPhoto(4))
        tap(app.buttons["chat.image.close"])
        waitUI("新一轮四图已完成", timeout: 8) { self.completedEntries.count == 2 }
        openReading(completedEntries.element(boundBy: 1))
        XCTAssertEqual(app.staticTexts["chat.star.question"].label, "请帮我看看这些图片。")
        for index in 1...4 { XCTAssertTrue(sentPhoto(index).waitForExistence(timeout: 6)) }
        tap(sentPhoto(2))
        tap(app.buttons["chat.image.close"])
        closeReader()
        tap(app.buttons["home.history"])
        tap(app.buttons["history.new"])
        XCTAssertFalse(sentPhoto(4).exists)
        tap(app.buttons["home.history"])
        tap(app.buttons["history.open.fixture-1"])
        tap(sentPhoto(3))
        tap(app.buttons["chat.image.close"])
    }

    func testStarMultiPhotoManualRetryKeepsExplicitRipple() throws {
        launchStreamFixture(birthMode: "known", ripple: true)
        signalFixture("resume/manual")
        signalFixture("reading")
        tap(app.buttons["ripple.ask"])
        let original = app.staticTexts["chat.shape.attachment"].label
        XCTAssertFalse(original.isEmpty)
        try attachPhotos([.systemTeal, .systemOrange], expecting: 2)
        snapshot("GX49-两图带引用")
        tap(app.buttons["chat.send"])
        XCTAssertTrue(app.staticTexts["chat.partial"].waitForExistence(timeout: 7))
        signalFixture("resume/drop")
        XCTAssertTrue(app.staticTexts["chat.issue"].waitForExistence(timeout: 7))
        XCTAssertEqual(app.staticTexts["chat.shape.attachment"].label, original)
        openReading(app.buttons["chat.tianji.pending"])
        tap(app.buttons["重试"])
        let answer = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat.answer."))
        XCTAssertTrue(answer.firstMatch.waitForExistence(timeout: 7))
        XCTAssertEqual(answer.count, 1)
        XCTAssertTrue(readerClose.isHittable && article.exists)
        tap(sentPhoto(2))
        tap(app.buttons["chat.image.close"])
        snapshot("GX49-带图重试展开")
        XCTAssertEqual(app.staticTexts["chat.ripple.reading"].label, original)
        signalFixture("resume/check")
    }

    func testStarVoiceCancelAndPhotoLibraryReturn() {
        openStarHistory()
        editor.tap(); editor.typeText("keep this")
        tap(app.buttons["chat.mic"])
        let cancel = app.alerts.buttons["取消"].firstMatch
        if cancel.waitForExistence(timeout: 3) {
            cancel.tap()
        } else {
            let deny = springboard.buttons.matching(NSPredicate(format: "label IN %@", ["不允许", "Don’t Allow", "Don't Allow"])).firstMatch
            if deny.waitForExistence(timeout: 2) { deny.tap() }
            XCTAssertTrue(app.staticTexts["chat.mic.status"].waitForExistence(timeout: 4))
            tap(app.buttons.matching(NSPredicate(format: "label IN %@", ["关闭", "取消"])).firstMatch)
        }
        XCTAssertEqual(editor.value as? String, "keep this")
        tap(app.buttons["chat.image.add"])
        tap(app.buttons["从相册选择"])
        let close = app.buttons.matching(NSPredicate(format: "label IN %@", ["取消", "Cancel", "关闭", "Close"])).firstMatch
        waitUI("相册关闭按钮应可点击", timeout: 8) { close.exists && close.isHittable }
        close.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, "keep this")
        XCTAssertTrue(app.buttons["chat.send"].isEnabled)
    }

    func testStarEditingAndSwitchingPreserveOlderReading() {
        openStarHistory()
        editor.tap(); editor.typeText("broken")
        tap(app.buttons["chat.send"])
        XCTAssertTrue(app.staticTexts["chat.issue"].waitForExistence(timeout: 7))
        selectStar("sa3")
        selectStar("sa2")
        let old = app.staticTexts["chat.answer.sa2"]
        XCTAssertTrue(old.waitForExistence(timeout: 4))
        selectStar("sa3", earlier: false)
        XCTAssertTrue(app.staticTexts["chat.answer.sa3"].waitForExistence(timeout: 4))
        selectStar("sa2")
        XCTAssertTrue(old.waitForExistence(timeout: 4))
        editor.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let question = app.staticTexts["chat.star.question"]
        XCTAssertTrue(app.staticTexts["chat.issue"].label.hasPrefix("最新一轮"))
        XCTAssertTrue(question.isHittable && readerClose.isHittable)
        XCTAssertFalse(question.frame.intersects(editor.frame))
        snapshot("星空小屏键盘与旧轮")
        tap(app.buttons["chat.keyboard.dismiss"])
        XCTAssertTrue(old.isHittable)
        tap(app.buttons["重新编辑"])
        XCTAssertTrue(readerClose.exists && old.isHittable)
        XCTAssertEqual(editor.value as? String, "broken")
        tap(app.buttons["chat.keyboard.dismiss"])
        closeReader()
        openCard("sa2")
        XCTAssertTrue(readerClose.isHittable && old.isHittable)
        selectStar("sa3", earlier: false)
        XCTAssertTrue(app.staticTexts["chat.answer.sa3"].isHittable)
        XCTAssertEqual(editor.value as? String, "broken")
    }

    func testStarRestoresChartAndChannel() {
        launchStreamFixture(birthMode: "known")
        signalFixture("reading")
        tap(app.buttons["home.shape"])
        tap(skyControl("shape.sky.day", ["流日"]), 60)
        tap(nativeChannel("地支"), 40)
        let clock = app.staticTexts["shape.time"]
        let chosen = clock.label
        askForSelectedShape()
        let ref = app.staticTexts["chat.shape.attachment"].label
        XCTAssertTrue(ref.hasPrefix(chosen.prefix(10)) && ref.contains("地支"))
        XCTAssertEqual(editor.value as? String, "为我解答这个信息。")
        XCTAssertFalse(readerClose.exists)
        XCTAssertEqual(app.staticTexts["chat.shape.attachment"].label, ref)
        tap(app.buttons["chat.send"])
        let link = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat.shape.open.")).firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 8))
        XCTAssertTrue(link.label.contains(ref))
        tap(link)
        XCTAssertTrue(nativeChannel("地支").waitForExistence(timeout: 40))
        XCTAssertTrue(nativeChannel("地支").isSelected)
        XCTAssertEqual(clock.label, chosen)
        tap(app.buttons["shape.back"])
        let resume = app.buttons["home.resume"]
        tap(resume)
        openReading(completedEntries.firstMatch)
        XCTAssertTrue(link.label.contains(ref))
        tap(link)
        XCTAssertTrue(nativeChannel("地支").waitForExistence(timeout: 40))
        XCTAssertTrue(nativeChannel("地支").isSelected)
        XCTAssertEqual(clock.label, chosen)
        tap(app.buttons["shape.back"])
        waitUI("从星图返回人理首页并收起天机", timeout: 6) {
            resume.isHittable && !self.readerClose.exists && !self.article.exists
        }
    }

    func testStarStaysBesideHistoryAndQuickEntriesSurviveRelaunch() {
        launchStreamFixture(birthMode: "known")
        let history = app.buttons["home.history"]
        XCTAssertFalse(star.exists || readerClose.exists)
        XCTAssertEqual(app.buttons.matching(identifier: "home.chartAction").count, 1)
        XCTAssertEqual(app.buttons.matching(identifier: "guigui.character").count, 1)
        XCTAssertGreaterThanOrEqual(history.frame.width, 44)
        XCTAssertGreaterThanOrEqual(history.frame.height, 44)
        XCTAssertFalse(history.frame.intersects(app.buttons["home.shape"].frame))
        for id in ["ripple.back", "home.history", "home.shape", "home.birth", "home.settings"] {
            XCTAssertTrue(app.buttons[id].isHittable)
        }
        let chart = app.buttons["home.chartAction"]
        let primary = app.buttons["home.question.2"]
        let question = app.buttons["home.question.0"]
        let other = app.buttons["home.question.1"]
        let sent = question.label
        let untouched = other.label
        tap(chart)
        XCTAssertTrue(app.staticTexts["birth.dayMaster.title"].waitForExistence(timeout: 5))
        tap(app.buttons["返回聊天"].firstMatch)
        XCTAssertTrue(primary.waitForExistence(timeout: 5))
        let substitute = primary.label
        XCTAssertFalse(chart.exists)
        XCTAssertEqual(question.label, sent)
        XCTAssertEqual(other.label, untouched)
        tap(app.buttons["home.settings"])
        closeSettings()
        XCTAssertFalse(chart.exists)
        XCTAssertEqual(primary.label, substitute)
        tap(question)
        XCTAssertTrue(app.staticTexts["收到完整回答：" + sent].waitForExistence(timeout: 12))
        tap(history)
        tap(app.buttons["history.new"])
        XCTAssertFalse(readerClose.exists)
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        let replacement = question.label
        XCTAssertNotEqual(replacement, sent)
        XCTAssertEqual(primary.label, substitute)
        XCTAssertEqual(other.label, untouched)
        app.terminate()
        launchStreamFixture(birthMode: "known")
        XCTAssertFalse(star.exists)
        XCTAssertEqual(question.label, replacement)
        XCTAssertEqual(primary.label, substitute)
        XCTAssertEqual(other.label, untouched)
        XCTAssertFalse(chart.exists)
    }

    func testStarChartEntryAndFirstSuggestion() {
        launchStreamFixture(birthMode: "known")
        XCTAssertFalse(star.exists)
        XCTAssertTrue(app.buttons["home.chartAction"].isHittable)
        tap(app.buttons["home.chartAction"])
        XCTAssertEqual(app.staticTexts["birth.dayMaster.title"].label, "日主 · 甲木")
        tap(app.buttons["birth.dayMaster.ask"])
        let answer = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat.answer.")).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 15))
        XCTAssertTrue(answer.label.contains("我的日主是甲木"))
        tap(app.buttons["home.history"])
        tap(app.buttons["history.new"])
        let entry = app.buttons["home.question.0"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        XCTAssertTrue(entry.isHittable)
        let question = entry.label
        tap(entry)
        XCTAssertTrue(app.staticTexts["收到完整回答：" + question].waitForExistence(timeout: 15))
    }

    func testStarSecondQuickReply() {
        openStarHistory()
        let quick = app.buttons["chat.star.followup.1"]
        revealInArticle(quick)
        let another = quick.label
        signalFixture("reading")
        tap(quick)
        XCTAssertTrue(app.staticTexts["收到完整回答：" + another].waitForExistence(timeout: 7))
    }

    func testStarSingleSentenceOverflowAndShortAnswer() {
        launchStreamFixture()
        signalFixture("reading")
        editor.tap(); editor.typeText("single sentence")
        tap(app.buttons["chat.send"])
        let long = "先把想做的事和已经答应的事分开写下来，看看眼下还能留多少时间给自己，等心里有数了再决定。"
        checkBrief(long)
        let entry = completedEntries.firstMatch
        openReading(entry)
        let answer = app.staticTexts[long]
        let longHeight = answer.frame.height
        XCTAssertTrue(answer.isHittable)
        XCTAssertFalse(app.staticTexts["chat.detail.text"].exists)
        closeReader()
        editor.tap(); editor.typeText("short sentence")
        tap(app.buttons["chat.send"])
        let short = "先想想你最想保留的。"
        checkBrief(short)
        let second = completedEntries.element(boundBy: 1)
        openReading(second)
        XCTAssertTrue(app.staticTexts[short].isHittable)
        let shortHeight = app.staticTexts[short].frame.height
        XCTAssertLessThan(shortHeight, longHeight)
        XCTAssertFalse(app.staticTexts["chat.detail.text"].exists)
        closeReader()
        openReading(second)
        XCTAssertEqual(app.staticTexts[short].frame.height, shortHeight, accuracy: 2)
    }

    func testStarLongStreamSelectionAndCopy() {
        openStarHistory()
        signalFixture("reading")
        signalFixture("followup/large")
        editor.tap()
        let keyboard = app.keyboards.firstMatch
        let dismiss = app.buttons["chat.keyboard.dismiss"]
        let send = app.buttons["chat.send"]
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        waitUI("星空输入框和收起键盘按钮应完整露出", timeout: 4) {
            self.editor.isHittable && dismiss.isHittable && max(self.editor.frame.maxY, dismiss.frame.maxY) <= keyboard.frame.minY + 1
        }
        editor.typeText("Tell me about my chart.")
        XCTAssertEqual(editor.value as? String, "Tell me about my chart.")
        XCTAssertTrue(send.isHittable)
        // XCTest exposes the Chinese candidate bar separately from the key rows.
        let candidates = app.otherElements["SystemInputAssistantView"].firstMatch
        let top = candidates.exists && !candidates.frame.isEmpty
            ? min(candidates.frame.minY, keyboard.frame.minY) : keyboard.frame.minY
        XCTAssertLessThanOrEqual(send.frame.maxY, top + 1)
        XCTAssertLessThan(top - send.frame.maxY, 20)
        snapshot("星空键盘与发送按钮")
        tap(send)
        let partial = app.staticTexts["chat.partial"]
        waitUI("专业长答留在阅读区", timeout: 8) {
            self.readerClose.isHittable && partial.exists && partial.label.hasPrefix("第1轮正文。")
        }
        let large = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            partial.exists && partial.label.count > 4000
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [large], timeout: 20), .completed)
        let value = partial.label
        signalFixture("followup/release/1")
        let article = app.scrollViews["chat.star.reading"]
        let full = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat.answer.")).firstMatch
        XCTAssertTrue(full.waitForExistence(timeout: 8))
        XCTAssertTrue(full.label.hasPrefix(value))
        XCTAssertTrue(full.label.contains("78. "))
        let completeText = full.label
        article.swipeUp()
        XCTAssertTrue(readerClose.isHittable)
        XCTAssertTrue(control("chat.timeline").exists)
        article.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)).press(forDuration: 0.9)
        let copy = app.descendants(matching: .any).matching(NSPredicate(format: "label == '复制全文'")).firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        snapshot("星空长按选字及复制全文")
        copy.tap()
        XCTAssertTrue(full.label.contains("78. "))
        closeReader()
        XCTAssertFalse(article.exists)
        verifyCopiedText(completeText)
    }

    func testStarGrowingAnswerKeepsReadingPoint() {
        launchStreamFixture()
        signalFixture("reading")
        editor.tap(); editor.typeText("growing")
        tap(app.buttons["chat.send"])
        openReading(app.buttons["chat.tianji.pending"])
        let article = app.scrollViews["chat.star.reading"]
        let partial = app.staticTexts["chat.partial"]
        XCTAssertTrue(article.waitForExistence(timeout: 5))
        let top = partial.frame.minY
        article.swipeUp()
        let start = partial.frame.minY
        XCTAssertLessThan(start, top - 100)
        snapshot("星空长文增长前")
        signalFixture("thinking/text")
        let grown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            partial.exists && partial.label.contains("60. ")
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [grown], timeout: 10), .completed)
        XCTAssertTrue(article.waitForExistence(timeout: 5))
        let samePage = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            abs(partial.frame.minY - start) < 12
        }, object: nil)
        let result = XCTWaiter.wait(for: [samePage], timeout: 4)
        let restored = partial.frame.minY
        snapshot("星空长文增长后")
        signalFixture("thinking/done")
        XCTAssertEqual(result, .completed, "原位 \(start)，恢复到 \(restored)")
        XCTAssertTrue(readerClose.isHittable)
    }

    func testStarMissingBirthProfileReturnsToSameChat() {
        var previous: String?
        for (mode, title) in [("empty", "填写生辰资料"), ("unknown", "补全生辰资料")] {
            launchStreamFixture(birthMode: mode)
            XCTAssertFalse(star.exists)
            let entry = app.buttons["home.chartAction"]
            XCTAssertTrue(entry.waitForExistence(timeout: 5))
            XCTAssertEqual(entry.label, title)
            tap(entry)
            XCTAssertTrue(app.buttons["profile.save"].waitForExistence(timeout: 6))
            tap(app.navigationBars.buttons["取消"])
            XCTAssertTrue(entry.waitForExistence(timeout: 5))
            XCTAssertEqual(entry.label, title)
            tap(app.buttons["home.shape"])
            tap(app.buttons["shape.edit"])
            XCTAssertTrue(app.buttons["profile.save"].waitForExistence(timeout: 6))
            tap(app.navigationBars.buttons.matching(NSPredicate(format: "identifier != %@", "profile.save")).firstMatch)
            tap(app.buttons["shape.back"])
            XCTAssertFalse(readerClose.exists)
            let suggestion = app.buttons["home.question.0"]
            let question = suggestion.label
            if let previous {
                XCTAssertNotEqual(question, previous)
                XCTAssertFalse(question.contains("我的盘") || question.contains("我的命盘"))
            }
            previous = question
            tap(suggestion)
            let answer = app.staticTexts["收到完整回答：" + question]
            XCTAssertTrue(answer.waitForExistence(timeout: 8))
            XCTAssertFalse(readerClose.exists)
            let normal = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@",
                                                              "chat.answer.", "收到完整回答：" + question))
            waitUI("回到普通对话后能操作刚才的回答", timeout: 5) {
                !self.readerClose.exists && normal.count == 1 && normal.firstMatch.isHittable
            }
            normal.firstMatch.press(forDuration: 0.9)
            tap(app.buttons["复制全文"], 5)
            tap(app.buttons["chat.citations"])
            let source = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "测试章节")).firstMatch
            XCTAssertTrue(source.waitForExistence(timeout: 5))
            snapshot("缺生辰资料返回普通对话-" + mode)
            app.terminate()
        }
    }

    func testStarChartAndOfficeUseDifferentFollowups() {
        launchStreamFixture(birthMode: "known")
        signalFixture("reading")
        let topic = app.staticTexts["chat.star.topic"]
        var answers = Set<String>()
        for (question, title, suggestions) in [
            ("和朋友合盘，对方没给生辰。", "双人合盘", ["合盘要哪些资料？", "合盘需要时辰吗？"]),
            ("和同事合盘，双方的四柱都给了。", "双人合盘", ["合盘先看什么？", "合盘怎么看差异？"]),
            ("我想看看八字格局", "本命初览", ["日主有什么特点？", "喜用神怎么取？"]),
            ("入户门正对阳台，风水上需要装屏风吗？", "堪舆风水", ["风水上有什么依据？", "怎么调整？"]),
            ("不问办公室，想看卧室风水", "堪舆风水", ["风水上有什么依据？", "怎么调整？"]),
            ("想看卧室风水，不问办公室", "堪舆风水", ["风水上有什么依据？", "怎么调整？"]),
            ("公司办公室格局", "堪舆风水", ["书桌怎么摆？", "怎样改善采光？"])
        ] {
            paste(question, into: editor)
            tap(app.buttons["chat.send"])
            let response = "收到完整回答：" + question
            if !readerClose.exists {
                checkBrief(response)
                openReading(completedEntries.firstMatch)
            }
            XCTAssertTrue(app.staticTexts[response].waitForExistence(timeout: 8))
            XCTAssertEqual(topic.label, title)
            for (i, text) in suggestions.enumerated() {
                let follow = app.buttons["chat.star.followup.\(i)"]
                revealInArticle(follow)
                XCTAssertEqual(follow.label, text)
                tap(follow)
                let reply = app.staticTexts["收到完整回答：" + text]
                XCTAssertTrue(reply.waitForExistence(timeout: 25))
                XCTAssertTrue(answers.insert(reply.identifier).inserted, "不同问题下点同名追问，要生成新的一轮")
                let repeated = NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "chat.star.followup.", text)
                XCTAssertFalse(app.buttons.matching(repeated).firstMatch.exists)
                if title == "双人合盘" {
                    XCTAssertEqual(topic.label, title)
                    XCTAssertEqual(follow.label, "合盘有哪些局限？")
                    XCTAssertEqual(app.buttons["chat.star.followup.\(1 - i)"].label, suggestions[1 - i])
                }
                if i == 0 {
                    let reading = app.scrollViews["chat.star.reading"]
                    XCTAssertTrue(reading.waitForExistence(timeout: 5))
                    let remaining = app.buttons["chat.star.followup.1"]
                    for _ in 0..<4 where !remaining.isHittable { reading.swipeUp() }
                    XCTAssertTrue(remaining.isHittable)
                    XCTAssertEqual(remaining.label, suggestions[1])
                    XCTAssertFalse(app.buttons.matching(repeated).firstMatch.exists)
                }
            }
        }
        XCTAssertEqual(topic.label, "堪舆风水")
    }

    func testWaterGuideAndWidgetReplay() {
        launchStreamFixture(birthMode: "known", guide: true, legacyGuide: true)
        let next = app.buttons["guide.next"]
        XCTAssertTrue(app.staticTexts["你好，我是蓁蓁"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["1/4"].exists)
        snapshot("升级指引-本人精灵")
        tap(app.buttons["guide.gallery"])
        tap(app.buttons["home.spirit.close"])
        XCTAssertTrue(app.staticTexts["你好，我是蓁蓁"].waitForExistence(timeout: 5))
        tap(next)
        XCTAssertTrue(app.staticTexts["和蓁蓁聊聊"].waitForExistence(timeout: 5))
        snapshot("升级指引-带图提问与天机")
        tap(next)
        XCTAssertTrue(app.staticTexts["左滑去合盘"].waitForExistence(timeout: 4))
        snapshot("升级指引-两只精灵")
        tap(app.buttons["guide.back"])
        XCTAssertTrue(app.staticTexts["和蓁蓁聊聊"].waitForExistence(timeout: 4))
        tap(next)
        tap(next)
        XCTAssertTrue(app.staticTexts["右滑看生辰核"].waitForExistence(timeout: 5))
        snapshot("升级指引-流盘与动静")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.staticTexts["4/4"].waitForExistence(timeout: 6))
        tap(app.buttons["guide.widget"])
        let sample = app.buttons["widgetGuide.sample"]
        XCTAssertTrue(sample.waitForExistence(timeout: 6))
        let angle = sample.value as? String
        tap(sample)
        XCTAssertNotEqual(angle, sample.value as? String)
        snapshot("桌面小组件指引")
        tap(app.buttons["widgetGuide.done"])
        XCTAssertTrue(app.staticTexts["4/4"].waitForExistence(timeout: 5))
        tap(next)
        XCTAssertTrue(app.buttons["guide.close"].waitForNonExistence(timeout: 5))
        openPulse()
        tap(app.buttons["ripple.chat"])
        tap(app.buttons["home.settings"])
        tap(app.buttons["settings.widgetGuide"])
        tap(app.buttons["widgetGuide.done"])
        tap(app.buttons["settings.guide"])
        XCTAssertTrue(app.staticTexts["1/7"].waitForExistence(timeout: 5))
        tap(next)
        XCTAssertTrue(app.staticTexts["读自己的命盘"].waitForExistence(timeout: 5))
        tap(app.buttons["guide.close"])
        XCTAssertTrue(app.buttons["ripple.back"].waitForExistence(timeout: 6))
    }

    func testWaterGuideWithoutProfile() {
        launchStreamFixture(birthMode: "empty", guide: true)
        let title = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "你好，我是")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 6))
        let name = String(title.label.suffix(2))
        snapshot("升级指引-未填生日")
        tap(app.buttons["guide.fill"])
        XCTAssertTrue(app.buttons["profile.save"].waitForExistence(timeout: 6))
        tap(app.navigationBars.buttons["取消"])
        XCTAssertTrue(app.staticTexts["你好，我是" + name].waitForExistence(timeout: 6))
        tap(app.buttons["guide.next"])
        XCTAssertTrue(app.staticTexts["和" + name + "聊聊"].waitForExistence(timeout: 5))
        tap(app.buttons["guide.next"])
        tap(app.buttons["guide.next"])
        XCTAssertTrue(app.staticTexts["右滑看生辰核"].waitForExistence(timeout: 6))
        tap(app.buttons["guide.back"])
        XCTAssertTrue(app.staticTexts["左滑去合盘"].waitForExistence(timeout: 5))
        tap(app.buttons["guide.close"])
        XCTAssertTrue(app.buttons["home.spirit.birth"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons["home.spirit.question"].label, "为什么你叫" + name)
        // Test the persisted decision without an argument-domain override or the
        // generic waitForHome helper, which would automatically dismiss the guide.
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        XCTAssertTrue(app.buttons["home.spirit.birth"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["guide.close"].waitForExistence(timeout: 1))
        openPulse()
        XCTAssertTrue(app.buttons["ripple.complete"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["ripple.ask"].exists)
    }

    private func showBirthItem(_ item: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<9 {
            if item.exists && item.isHittable { return }
            app.swipeUp()
        }
        XCTFail("滚动后应能看到目标项目", file: file, line: line)
    }

    private func birthCell(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    func testHomeSuggestedQuestionsUseNormalConversation() {
        launchStreamFixture(birthMode: "empty")
        let questions = ["八字里的日主怎么看？", "大运和流年有什么区别？"]
        let buttons = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "home.question."))
        let input = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        XCTAssertEqual(buttons.count, questions.count)
        for (index, question) in questions.enumerated() {
            let suggestion = app.buttons["home.question." + String(index)]
            XCTAssertTrue(suggestion.waitForExistence(timeout: 6))
            XCTAssertEqual(suggestion.label, question)
            XCTAssertLessThanOrEqual(suggestion.frame.maxY, input.frame.minY + 2)
            XCTAssertLessThan(input.frame.height, app.frame.height * 0.22)
            if index == 0 { snapshot("形状-新首页") }
            tap(suggestion)
            let answer = app.staticTexts.containing(NSPredicate(format: "label == %@", "收到完整回答：" + question)).firstMatch
            XCTAssertTrue(answer.waitForExistence(timeout: 15))
            XCTAssertFalse(readerClose.exists, "旧服务无模式的普通回答仍应可读")
            XCTAssertFalse(completedEntries.firstMatch.exists)
            XCTAssertTrue(app.staticTexts[question].exists)
            XCTAssertEqual(buttons.count, 0)
            if index == 0 {
                tap(app.buttons["home.history"])
                tap(app.buttons["history.new"])
            }
        }
        signalFixture("suggestions/check")
    }

    #if DEBUG
    func testRipplePreview() throws {
        launchStreamFixture(birthMode: "known", ripple: true)
        let period = app.buttons["ripple.period"]
        let chat = app.buttons["ripple.chat"]
        let back = app.buttons["ripple.back"]
        XCTAssertTrue(period.waitForExistence(timeout: 15))
        XCTAssertTrue(period.label.hasPrefix("流日 · "))
        let clarity = app.staticTexts["ripple.clarity"]
        XCTAssertTrue(clarity.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(clarity.frame.minX, app.buttons["home.ripple.info"].frame.maxX)
        XCTAssertFalse(app.buttons["guigui.character"].exists)
        snapshot("水墨首页")
        let orbit = app.webViews.firstMatch
        // Exclude the bright centre. Silver grains should stand out from the
        // ink landscape in every direction, even along a continuous filament.
        let width = 420
        let image = try XCTUnwrap(orbit.screenshot().image.cgImage)
        let pixels = try pixelBytes(image, width: width)
        let height = pixels.count / (4 * width)
        let radius = min(195, height / 2 - 3)
        XCTAssertGreaterThan(radius, 80)
        let offsets = [-2 * width - 2, -2 * width, -2 * width + 2, -2, 2, 2 * width - 2, 2 * width, 2 * width + 2]
        func brightness(_ i: Int) -> Int {
            (Int(pixels[4 * i]) + Int(pixels[4 * i + 1]) + Int(pixels[4 * i + 2])) / 3
        }
        var colored = 0, silver = 0
        for i in 0..<(width * height) {
            let x = i % width - width / 2, y = i / width - height / 2
            let distance = x * x + y * y
            if distance < 80 * 80 || distance > radius * radius { continue }
            let r = pixels[4 * i], g = pixels[4 * i + 1], b = pixels[4 * i + 2]
            if max(r, g, b) - min(r, g, b) > 42 {
                colored += 1
                continue
            }
            let light = brightness(i)
            if light > 110 && offsets.allSatisfy({ brightness(i + $0) < light - 32 }) { silver += 1 }
        }
        XCTAssertLessThan(colored, 200, "轨迹外圈应保持银灰色")
        XCTAssertGreaterThan(silver, 35, "轨迹外圈应有独立的明亮星砂")
        let start = orbit.coordinate(withNormalizedOffset: CGVector(dx: 0.40, dy: 0.48))
        start.press(forDuration: 0.15, thenDragTo: start.withOffset(CGVector(dx: 61, dy: 24)))
        XCTAssertTrue(period.label.hasPrefix("流日 · "))
        tap(app.buttons["home.ripple.info"])
        let close = app.buttons["ripple.verses.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["《道德经》第十五章"].exists)
        XCTAssertTrue(app.staticTexts["《道德经》第二十六章"].exists)
        XCTAssertFalse(app.staticTexts["怎么看生辰核"].exists)
        snapshot("道德经")
        tap(close)
        let guidance = app.staticTexts["ripple.guidance"]
        XCTAssertTrue(guidance.waitForExistence(timeout: 4))
        XCTAssertTrue(["宜动", "宜静"].contains(guidance.label))
        let before = clarity.label
        let dayHour = period.label
        XCTAssertTrue(dayHour.contains("流时 · "))
        XCTAssertGreaterThan(period.frame.midY, app.buttons["home.settings"].frame.maxY)
        XCTAssertLessThan(period.frame.midY, orbit.frame.minY)
        XCTAssertLessThan(period.frame.minX, app.frame.width * 0.1)
        for name in ["流时", "流月", "流年", "流日"] {
            tap(period)
            tap(app.buttons[name].firstMatch)
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", name), object: period)
            XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
            let label = clarity.label
            XCTAssertNotNil(label.range(of: "^清([一二三四五六七八九十]|不足一)成$", options: .regularExpression))
            if name == "流日" && period.label == dayHour {
                XCTAssertEqual(label, before)
            }
        }
        tap(chat)
        XCTAssertTrue(app.buttons["home.history"].waitForExistence(timeout: 5))
        let brief = app.descendants(matching: .any).matching(identifier: "home.dailyFortune").firstMatch
        XCTAssertTrue(brief.waitForExistence(timeout: 10))
        XCTAssertTrue(brief.label.contains("不宜") && brief.label.contains("今日运势"))
        snapshot("问当前精灵")
        tap(back)
        XCTAssertTrue(app.buttons["pulse.home"].waitForExistence(timeout: 6))
        tap(app.buttons["home.birth"])
        XCTAssertTrue(app.staticTexts["我的命盘"].waitForExistence(timeout: 8))
        snapshot("命盘")
        tap(app.buttons["返回首页"])
        tap(app.buttons["home.shape"])
        XCTAssertTrue(app.buttons["shape.sky.toggle"].waitForExistence(timeout: 30))
        snapshot("命的形状")
        tap(app.buttons["shape.back"])
        openPulse()
        tap(period)
        tap(app.buttons["流月"].firstMatch)
        tap(app.buttons["home.shape"])
        askForSelectedShape()
        let input = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        XCTAssertEqual(input.value as? String, "为我解答这个信息。")
        tap(back)
        XCTAssertTrue(app.buttons["pulse.home"].isHittable)
        XCTAssertTrue(period.waitForExistence(timeout: 12))
        XCTAssertTrue(period.label.hasPrefix("流月"))
        tap(chat)
        XCTAssertTrue(app.buttons["移除星图引用"].waitForExistence(timeout: 8))
        XCTAssertEqual(input.value as? String, "为我解答这个信息。")
        tap(back)
    }

    func testRippleAskPinsReadingBeforeSending() {
        launchStreamFixture(birthMode: "known", ripple: true)
        let ask = app.buttons["ripple.ask"]
        XCTAssertTrue(ask.waitForExistence(timeout: 15))
        XCTAssertEqual(ask.label, "问蓁蓁")
        XCTAssertEqual(app.buttons["ripple.chat"].label, "蓁蓁")
        let guidance = app.staticTexts["ripple.guidance"]
        let clarity = app.staticTexts["ripple.clarity"]
        XCTAssertGreaterThan(ask.frame.midY, guidance.frame.midY)
        XCTAssertEqual(ask.frame.midX, app.frame.midX, accuracy: 2)
        let text = "为什么这个时辰\(guidance.label)？\(clarity.label)是什么意思？"
        let suffix = "\(guidance.label) · \(clarity.label)"
        snapshot("问蓁蓁入口")
        tap(ask)
        let field = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        let remove = app.buttons["移除时辰引用"]
        XCTAssertTrue(remove.waitForExistence(timeout: 6))
        XCTAssertEqual(field.value as? String, text)
        let tag = app.staticTexts["chat.shape.attachment"].firstMatch.label
        XCTAssertTrue(tag.hasSuffix(suffix))
        snapshot("时辰引用")
        tap(remove)
        XCTAssertFalse(app.buttons["chat.send"].isEnabled)
        tap(app.buttons["ripple.back"])
        XCTAssertTrue(app.buttons["pulse.home"].isHittable)
        tap(ask)
        tap(app.buttons["chat.send"])
        let saved = app.staticTexts["chat.ripple.reading"]
        XCTAssertTrue(saved.waitForExistence(timeout: 12))
        XCTAssertEqual(saved.label, tag)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat.shape.open.")).firstMatch.exists)
        snapshot("时辰问答回显")
        field.tap()
        field.typeText("ripple followup")
        tap(app.buttons["chat.send"])
        XCTAssertTrue(app.staticTexts["本轮没有重复引用"].waitForExistence(timeout: 8))
    }

    func testRippleWithoutBirthProfile() {
        launchStreamFixture(birthMode: "empty", ripple: true)
        XCTAssertTrue(app.buttons["ripple.complete"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["ripple.period"].exists || app.webViews.firstMatch.exists || app.buttons["ripple.ask"].exists)
        tap(app.buttons["ripple.complete"])
        closeSettings()
        openPulse()
        tap(app.buttons["ripple.chat"])
        XCTAssertTrue(app.buttons["home.question.0"].waitForExistence(timeout: 5))
    }
    #endif

    func testDailyFortuneOnHomeAndReturnFromConversation() {
        launchStreamFixture(birthMode: "known")
        let brief = app.descendants(matching: .any).matching(identifier: "home.dailyFortune").firstMatch
        XCTAssertTrue(brief.waitForExistence(timeout: 15))
        let summary = brief.label
        XCTAssertTrue(summary.contains("今日运势"))
        XCTAssertTrue(summary.contains("分"))
        XCTAssertTrue(summary.contains("不宜"))
        XCTAssertTrue(summary.replacingOccurrences(of: "不宜", with: "").contains("宜"))
        snapshot("每日简报-待机首页")

        tap(app.buttons["guigui.character"].firstMatch)
        XCTAssertEqual(brief.label, summary)
        snapshot("每日简报-点按角色")

        let suggestion = app.buttons["home.question.0"]
        XCTAssertTrue(suggestion.waitForExistence(timeout: 5))
        let question = suggestion.label
        tap(suggestion)
        let reply = app.staticTexts.matching(NSPredicate(format: "label == %@", "收到完整回答：" + question)).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 15))
        XCTAssertTrue(brief.waitForNonExistence(timeout: 3))
        signalFixture("daily/check", expectedBrief: summary)
        snapshot("每日简报-进入问答")

        tap(app.buttons["home.history"])
        tap(app.buttons["history.new"])
        XCTAssertTrue(brief.waitForExistence(timeout: 15))
        XCTAssertEqual(brief.label, summary)
        XCTAssertTrue(suggestion.isHittable)
        XCTAssertFalse(reply.exists)
        snapshot("每日简报-返回新对话首页")
    }

    private func skyControl(_ id: String, _ names: [String]) -> XCUIElement {
        let labels = names.map { NSPredicate(format: "label == %@", $0) }
        let choices = [NSPredicate(format: "identifier == %@", id)] + labels
        return app.webViews.descendants(matching: .any)
            .matching(NSCompoundPredicate(orPredicateWithSubpredicates: choices)).firstMatch
    }

    private func nativeChannel(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@",
                                         "shape.sky.link", name)).firstMatch
    }

    private func askForSelectedShape() {
        let ask = app.buttons["shape.ask"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in ask.exists && ask.isEnabled }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 45), .completed)
        ask.tap()
        XCTAssertTrue(app.buttons["移除星图引用"].waitForExistence(timeout: 8))
    }

    func testShapeAskPrefillsAndSendsTheSelectedChart() {
        launchStreamFixture(birthMode: "known")
        let input = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        let send = app.buttons["chat.send"]
        let prompt = "为我解答这个信息。"
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat.shape.open."))
        let layers = [("day", "流日", "天干"), ("natal", "本命", ""),
                      ("dayun", "大运", "地支"), ("year", "流年", "天干"),
                      ("month", "流月", "地支"), ("hour", "流时", "天干")]
        for (index, layer) in layers.enumerated() {
            tap(app.buttons["home.shape"])
            var tag = "生辰核"
            let (id, name, channel) = layer
            if id != "natal" {
                tap(skyControl("shape.sky." + id, [name]), 60)
                let link = nativeChannel(channel)
                tap(link, 40)
                XCTAssertTrue(link.isSelected)
                let clock = app.staticTexts["shape.time"].label.replacingOccurrences(of: "  ", with: " ")
                let day = clock.prefix(id == "hour" ? 16 : 10)
                let title = app.staticTexts["shape.reading.title"].label.replacingOccurrences(of: " · ", with: "")
                XCTAssertTrue(title.hasPrefix(name))
                tag = [String(day), title, link.label.replacingOccurrences(of: " · ", with: "")].joined(separator: " · ")
            }
            XCTAssertTrue(app.buttons["shape.ask"].waitForExistence(timeout: 6))
            XCTAssertEqual(app.buttons["shape.ask"].label, "问蓁蓁")
            askForSelectedShape()
            XCTAssertEqual(input.value as? String, prompt)
            XCTAssertTrue(send.isEnabled)
            XCTAssertEqual(cards.count, index, "点问蓁蓁后须等待用户确认发送")
            XCTAssertEqual(app.staticTexts["chat.shape.attachment"].firstMatch.label, tag)
            if index == 0 { snapshot("问蓁蓁预填-" + name) }
            tap(send)
            let echoed = cards.matching(NSPredicate(format: "label == %@", tag)).firstMatch
            XCTAssertTrue(echoed.waitForExistence(timeout: 15), "回显应与发送前的标签一致")
            XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", prompt)).count, index + 1)
            XCTAssertFalse(app.buttons["移除星图引用"].exists)
            XCTAssertFalse(send.isEnabled)
        }
    }

    func testShapeAskReopensSelectedDayAndElementInsteadOfToday() {
        launchStreamFixture(birthMode: "known")
        tap(app.buttons["home.shape"])
        tap(skyControl("shape.sky.day", ["流日"]), 60)
        tap(nativeChannel("地支"), 40)
        let clock = app.staticTexts["shape.time"]
        let today = String(clock.label.prefix(10))
        revealYearSlider()
        app.sliders["shape.year"].adjust(toNormalizedSliderPosition: 0.12)
        let sought = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !clock.label.hasPrefix(today) && self.app.buttons["shape.ask"].isEnabled
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [sought], timeout: 25), .completed)
        let selected = clock.label
        expandSkyIfNeeded()
        tap(skyControl("shape.natal.wood", ["木，查看三维分轨"]))
        XCTAssertTrue(skyControl("shape.natal.overview", ["返回总览"]).waitForExistence(timeout: 8))
        askForSelectedShape()
        let tag = app.staticTexts["chat.shape.attachment"].firstMatch.label
        XCTAssertTrue(tag.hasPrefix(selected.prefix(10)) && tag.contains("地支"), tag)
        tap(app.buttons["chat.send"])
        tap(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "chat.shape.open.", tag)).firstMatch)
        XCTAssertTrue(nativeChannel("地支").waitForExistence(timeout: 40))
        XCTAssertTrue(nativeChannel("地支").isSelected)
        XCTAssertEqual(clock.label, selected)
        XCTAssertTrue(app.staticTexts["shape.reading.title"].label.contains("木"))
    }

    func testShapeAskClearsStalePrefillWhenProfileChanges() {
        launchStreamFixture(birthMode: "known")
        tap(app.buttons["home.shape"])
        askForSelectedShape()
        snapshot("问蓁蓁预填-本命")
        XCUIDevice.shared.press(.home)
        signalFixture("birth/empty")
        app.activate()
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !self.app.buttons["移除星图引用"].exists && !self.app.buttons["chat.send"].isEnabled
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 8), .completed)
    }

    func testShapeAskProtectsEditedDraftAndClearsOnlyItsOwnPrefill() {
        launchStreamFixture(birthMode: "known")
        let input = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        let send = app.buttons["chat.send"]
        let entry = app.buttons["home.shape"]
        let remove = app.buttons["移除星图引用"]
        tap(entry)
        tap(app.buttons["shape.back"])
        XCTAssertFalse(remove.exists || send.isEnabled)
        tap(entry)
        askForSelectedShape()
        tap(remove)
        XCTAssertFalse(send.isEnabled)
        tap(entry)
        askForSelectedShape()
        input.typeText(" More")
        let edited = input.value as? String
        XCTAssertTrue(edited?.contains("More") == true)
        tap(remove)
        XCTAssertEqual(input.value as? String, edited)
        tap(entry)
        askForSelectedShape()
        XCTAssertEqual(input.value as? String, edited)
        tap(entry)
        tap(skyControl("shape.sky.month", ["流月"]), 60)
        tap(app.buttons["shape.back"])
        XCTAssertEqual(app.staticTexts["chat.shape.attachment"].firstMatch.label, "生辰核")
        XCTAssertEqual(input.value as? String, edited)
        tap(remove)
        tap(send)
        XCTAssertTrue(app.staticTexts["收到完整回答：" + (edited ?? "")].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat.shape.open.")).firstMatch.exists)
        tap(app.buttons["home.companion.expand"])
        tap(entry)
        askForSelectedShape()
        XCTAssertTrue(input.isHittable)
        tap(app.buttons["home.history"])
        tap(app.buttons["history.new"])
        tap(app.alerts.buttons["chat.new.confirm"].firstMatch, 5)
        XCTAssertFalse(remove.exists || send.isEnabled)
    }

    private func revealYearSlider(file: StaticString = #filePath, line: UInt = #line) {
        let inspector = app.scrollViews["shape.inspector"]
        let slider = app.sliders["shape.year"]
        for _ in 0..<5 {
            let bounds = inspector.frame.intersection(app.frame)
            let safeBottom = min(bounds.maxY, app.frame.maxY - 32)
            let box = slider.frame
            if box.minY >= bounds.minY + 2 && box.maxY <= safeBottom - 2 && slider.isHittable { return }
            let swipeUp = box.maxY > safeBottom - 2
            let start = inspector.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: swipeUp ? 0.75 : 0.24))
            let end = inspector.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: swipeUp ? 0.24 : 0.75))
            start.press(forDuration: 0.10, thenDragTo: end)
        }
        XCTFail("年份滑块未完整进入下方可操作区域，控件 \(slider.frame)，阅读区 \(inspector.frame)", file: file, line: line)
    }

    private func expandSkyIfNeeded() {
        let toggle = app.buttons["shape.sky.toggle"]
        if toggle.label == "展开动力核" {
            tap(toggle)
            waitForExpandedSky()
        }
    }

    private func selectBirthTime() {
        let birth = app.buttons["shape.birthTime"]
        // The sheet can also be dragged down to medium height.
        if !birth.exists || !birth.isHittable {
            let title = app.navigationBars["定位时间"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            title.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)))
        }
        tap(birth)
        tap(app.buttons["shape.apply"])
    }

    private var shapeClock: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd  HH:mm:ss"
        return formatter
    }

    private func waitUI(_ description: String, timeout: TimeInterval = 30,
                        file: StaticString = #filePath, line: UInt = #line, _ condition: @escaping () -> Bool) {
        let observed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [observed], timeout: timeout), .completed, description, file: file, line: line)
    }

    private func waitForExpandedSky() {
        let inspector = app.scrollViews["shape.inspector"]
        let reset = skyControl("shape.natal.reset", ["复位视角", "重置视角"])
        let revealed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            reset.isHittable && abs(inspector.frame.minY - self.app.webViews.firstMatch.frame.maxY) < 10
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [revealed], timeout: 4), .completed)
    }

    private func waitForReadingArea() {
        let inspector = app.scrollViews["shape.inspector"]
        let tabs = skyControl("shape.sky.natal", ["本命", "只看本命"])
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            abs(inspector.frame.minY - tabs.frame.maxY) < 10
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 4), .completed)
    }

    private func checkSkyHeight(_ state: String, file: StaticString = #filePath, line: UInt = #line) {
        let screen = app.frame
        let sky = app.webViews.firstMatch.frame
        let inspector = app.scrollViews["shape.inspector"].frame.intersection(screen)
        XCTAssertGreaterThan(sky.height, screen.height / 2, state + "星图应占屏幕主要区域", file: file, line: line)
        XCTAssertGreaterThanOrEqual(inspector.minY + 1, sky.maxY, "下方内容在星图之后", file: file, line: line)
        XCTAssertGreaterThan(inspector.height, 88, "应留出至少两行原生控件的空间", file: file, line: line)
    }

    func testNatalElementMapAndCoreInteractions() {
        launchStreamFixture(birthMode: "hidden-wood")
        tap(app.buttons["home.shape"])

        func containsParticleCloud(_ shot: XCUIScreenshot) -> Bool {
            // WebKit can expose its controls one frame before its Canvas has been composited.
            guard let image = shot.image.cgImage else { return false }
            let width = 140, height = 280
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                              bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard drawn else { return false }
            // Only sample the graph, excluding the tab bar, mountains and native text.
            var lit = 0
            for y in 72..<166 {
                for x in 12..<128 {
                    let k = (y * width + x) * 4
                    let lo = min(pixels[k], pixels[k + 1], pixels[k + 2])
                    let hi = max(pixels[k], pixels[k + 1], pixels[k + 2])
                    if hi > 55 && hi - lo > 10 { lit += 1 }
                }
            }
            return lit > 20
        }
        func screen(_ name: String) {
            var shot = XCUIScreen.main.screenshot()
            let limit = Date().addingTimeInterval(12)
            while !containsParticleCloud(shot) && Date() < limit {
                Thread.sleep(forTimeInterval: 0.28)
                shot = XCUIScreen.main.screenshot()
            }
            XCTAssertTrue(containsParticleCloud(shot), "截图中应可见实际粒子图")
            checkSkyHeight(name)
            let image = XCTAttachment(screenshot: shot)
            image.name = name
            image.lifetime = .keepAlways
            add(image)
        }
        func press(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertTrue(element.exists || element.waitForExistence(timeout: 15), "应显示星图操作", file: file, line: line)
            element.tap()
        }
        let core = skyControl("shape.natal.core", ["中央生辰核，查看五行合轨"])
        XCTAssertTrue(core.waitForExistence(timeout: 70))
        XCTAssertFalse(skyControl("motion", ["暂停动画", "继续动画", "暂停", "继续"]).exists)
        let compare = skyControl("compare", ["放大中央对照"])
        XCTAssertFalse(compare.exists)
        screen("01-星图总览")
        let back = skyControl("shape.natal.overview", ["返回总览"])
        let grow = skyControl("shape.natal.zoomIn", ["放大轨迹"])
        let reset = skyControl("shape.natal.reset", ["复位视角", "重置视角"])
        for (key, glyph, name) in [("core","核","02-中央合核"), ("wood","木","03-木行分轨"),
                                    ("water","水",""), ("metal","金",""), ("fire","火",""), ("earth","土","")] {
            let entry = key == "core" ? core : skyControl("shape.natal." + key, [glyph + "，查看三维分轨"])
            press(entry)
            XCTAssertTrue(back.exists || back.waitForExistence(timeout: 12))
            press(grow)
            if !name.isEmpty {
                let plot = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ OR label == %@", "shape.natal.cloud", (key == "core" ? "五行合核" : glyph + "行分轨") + "，可旋转缩放")).firstMatch
                if plot.exists && plot.isHittable {
                    let start = plot.coordinate(withNormalizedOffset: CGVector(dx: 0.36, dy: 0.46))
                    let end = plot.coordinate(withNormalizedOffset: CGVector(dx: 0.64, dy: 0.49))
                    start.press(forDuration: 0.12, thenDragTo: end)
                }
                screen(name)
            }
            if reset.exists { press(reset) }
            press(back)
            XCTAssertTrue(core.exists || core.waitForExistence(timeout: 10))
        }

        let title = app.staticTexts["shape.reading.title"]
        let relation = app.staticTexts["shape.reading.caption"]
        for (key, name) in [("dayun", "大运"), ("year", "流年"), ("month", "流月"), ("day", "流日"), ("hour", "流时")] {
            press(skyControl("shape.sky." + key, [name]))
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                title.exists && title.label.contains(name) && compare.isHittable && self.app.buttons["shape.ask"].isEnabled
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 35), .completed, name + "应完成计算")
            for channel in ["天干", "地支"] {
                let button = nativeChannel(channel)
                press(button)
                XCTAssertTrue(button.isSelected)
                XCTAssertTrue(relation.isHittable)
                let source = "\(name)\(channel.suffix(1))\(button.label.suffix(2))"
                XCTAssertTrue(relation.label.contains(source), relation.label)
                screen(name + "-" + channel)
            }
            if key == "month" {
                let selection = relation.label
                press(compare)
                XCTAssertTrue(back.waitForExistence(timeout: 10))
                XCTAssertTrue(nativeChannel("地支").isSelected)
                XCTAssertEqual(relation.label, selection)
                screen("流月-地支对照")
                press(back)
                XCTAssertTrue(compare.waitForExistence(timeout: 8))
            }
        }
        press(skyControl("shape.sky.natal", ["本命", "只看本命"]))
        XCTAssertTrue(core.exists || core.waitForExistence(timeout: 10))
    }

    func testAnnualCoreAndElementRespondToYearChanges() throws {
        startStaticSky()
        let core = skyControl("shape.natal.core", ["中央生辰核，查看五行合轨"])
        tap(skyControl("shape.sky.year", ["流年"]))
        XCTAssertTrue(nativeChannel("天干").waitForExistence(timeout: 45))
        let slider = app.sliders["shape.year"]
        let clock = app.staticTexts["shape.time"]
        let plot = app.webViews.images.firstMatch
        let back = skyControl("shape.natal.overview", ["返回总览"])

        // Only compare rendered particles: exclude glyphs near the canvas edges,
        // the clock, accessibility text and the rest of the native inspector.
        func pixels() throws -> [UInt8] {
            let image = try XCTUnwrap(plot.screenshot().image.cgImage)
            let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                .insetBy(dx: CGFloat(image.width) * 0.09, dy: CGFloat(image.height) * 0.16)
            let center = try XCTUnwrap(image.cropping(to: rect.integral))
            let side = 112
            var data = [UInt8](repeating: 0, count: side * side * 4)
            try data.withUnsafeMutableBytes { buffer in
                let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: side, height: side,
                                                     bitsPerComponent: 8, bytesPerRow: side * 4,
                                                     space: CGColorSpaceCreateDeviceRGB(),
                                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.interpolationQuality = .high
                context.draw(center, in: CGRect(x: 0, y: 0, width: side, height: side))
            }
            return data
        }
        func pixelDifference(_ a: [UInt8], _ b: [UInt8]) -> Double {
            var changed = 0
            for i in stride(from: 0, to: a.count, by: 4) {
                if (0..<3).contains(where: { abs(Int(a[i + $0]) - Int(b[i + $0])) > 12 }) { changed += 1 }
            }
            return Double(changed) / Double(a.count / 4)
        }
        let birth = try XCTUnwrap(ISO8601DateFormatter().date(from: "2000-12-22T01:36:00Z"))
        let birthTime = shapeClock.string(from: birth)
        func waitForReading(_ dateMatches: @escaping (String) -> Bool) {
            let sought = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                dateMatches(clock.label) && self.app.buttons["shape.ask"].isEnabled
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [sought], timeout: 25), .completed)
        }
        func returnToBirth() {
            // The saved birth instant is an exact bookmark across repeated visits, in any observation timezone.
            revealYearSlider()
            tap(app.buttons["shape.locate"])
            selectBirthTime()
            waitForReading { $0 == birthTime }
            expandSkyIfNeeded()
        }
        func seekOtherYear() {
            revealYearSlider()
            slider.adjust(toNormalizedSliderPosition: 0.72)
            waitForReading { $0.contains("-01-01") && $0.prefix(4) != birthTime.prefix(4) }
            expandSkyIfNeeded()
        }
        func waitForPixels(_ accepts: ([UInt8]) -> Bool) throws -> [UInt8] {
            let limit = Date().addingTimeInterval(14)
            var latest = try pixels()
            while !accepts(latest) && Date() < limit {
                Thread.sleep(forTimeInterval: 0.20)
                latest = try pixels()
            }
            return latest
        }

        returnToBirth()
        for (name, entry, title) in [("中央", core, "核"), ("木行", skyControl("shape.natal.wood", ["木，查看三维分轨"]), "木")] {
            tap(entry)
            XCTAssertTrue(back.waitForExistence(timeout: 12))
            tap(skyControl("shape.natal.zoomIn", ["放大轨迹"]))
            let from = plot.coordinate(withNormalizedOffset: CGVector(dx: 0.42, dy: 0.51))
            let to = plot.coordinate(withNormalizedOffset: CGVector(dx: 0.56, dy: 0.48))
            from.press(forDuration: 0.12, thenDragTo: to)
            let a = try pixels()
            Thread.sleep(forTimeInterval: 0.65)
            XCTAssertLessThan(try pixelDifference(a, pixels()), 0.002, "同一时刻的静态画布应稳定")
            let clockA = clock.label
            snapshot("11-" + name + "-时刻A")
            seekOtherYear()
            let b = try waitForPixels { pixelDifference(a, $0) > 0.008 }
            let change = pixelDifference(a, b)
            print("FlowDetailPixels \(name) \(clockA) / \(clock.label) changed=\(change)")
            XCTAssertGreaterThan(change, 0.008, name + "的流年粒子应随跨年调时改变")
            XCTAssertTrue(back.exists)
            XCTAssertTrue(app.staticTexts["shape.reading.title"].label.contains(title), "保留所选详情")
            snapshot("12-" + name + "-时刻B")
            returnToBirth()
            XCTAssertEqual(clock.label, clockA)
            let restored = try waitForPixels { pixelDifference(a, $0) < 0.003 }
            XCTAssertLessThan(pixelDifference(a, restored), 0.003, "同一时刻应恢复原图和手动相机角度")
            tap(back)
        }
    }

    func testShapeFlowDateAndProfileStates() {
        launchStreamFixture(birthMode: "known")
        let entry = app.buttons["home.shape"]
        XCTAssertLessThan(entry.frame.midX, app.buttons["home.birth"].frame.midX)
        let input = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        input.tap(); input.typeText("keep this draft")
        tap(entry)
        let natal = skyControl("shape.natal.core", ["中央生辰核，查看五行合轨"])
        let annual = skyControl("shape.sky.year", ["流年"])
        let inspector = app.scrollViews["shape.inspector"]
        let chart = app.staticTexts["shape.natal.chart.title"]
        let clock = app.staticTexts["shape.time"]
        let year = app.sliders["shape.year"]
        let present = app.buttons["shape.present"]
        let locate = app.buttons["shape.locate"]
        let reading = app.staticTexts["shape.reading.title"]
        XCTAssertTrue(natal.waitForExistence(timeout: 65))
        XCTAssertTrue(chart.waitForExistence(timeout: 30))
        XCTAssertTrue(inspector.exists)
        for (position, pair) in [("年柱", "庚辰"), ("月柱", "戊子"), ("日柱", "甲寅"), ("时柱", "己巳")] {
            for (field, glyph) in zip(["天干", "地支"], pair) {
                let cell = birthCell(position + field)
                XCTAssertTrue(cell.exists || cell.waitForExistence(timeout: 30))
                XCTAssertTrue((cell.value as? String)?.hasPrefix(String(glyph)) == true, position + field)
            }
        }
        XCTAssertFalse(app.buttons["shape.mode.natal"].exists)
        XCTAssertFalse(app.buttons["shape.mode.flow"].exists)
        let corePoint = natal.frame
        let webFrame = app.webViews.firstMatch.frame
        func assertPinned(file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(natal.frame.midY, corePoint.midY, accuracy: 1.5, "中央核固定", file: file, line: line)
            XCTAssertEqual(natal.frame.midX, corePoint.midX, accuracy: 1.5, file: file, line: line)
            let currentWeb = app.webViews.firstMatch.frame
            XCTAssertEqual(currentWeb.minY, webFrame.minY, accuracy: 1.5, "上方图起点固定", file: file, line: line)
            XCTAssertEqual(currentWeb.height, webFrame.height, accuracy: 1.5, "上方图高度固定", file: file, line: line)
        }
        func swipeInspector(up: Bool) {
            let start = inspector.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: up ? 0.84 : 0.19))
            let end = inspector.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: up ? 0.20 : 0.82))
            start.press(forDuration: 0.10, thenDragTo: end)
        }
        let compactHeight = inspector.frame.height
        snapshot("06-本命排盘")
        swipeInspector(up: true)
        waitForReadingArea()
        let toggle = app.buttons["shape.sky.toggle"]
        XCTAssertEqual(toggle.label, "展开动力核")
        XCTAssertGreaterThan(inspector.frame.height, app.frame.height * 0.65)
        XCTAssertGreaterThan(inspector.frame.height, compactHeight * 2)
        XCTAssertTrue(chart.isHittable, "首次上滑从表头开始读")
        XCTAssertTrue(annual.isHittable)
        XCTAssertFalse(natal.exists && natal.isHittable)
        snapshot("10-收起动力核阅读排盘")
        let lastCell = birthCell("时柱神煞")
        let bottom = min(inspector.frame.maxY, app.frame.maxY - 20)
        for _ in 0..<4 where lastCell.frame.maxY > bottom { swipeInspector(up: true) }
        XCTAssertTrue(lastCell.isHittable, "可读到排盘最后一行")
        XCTAssertLessThanOrEqual(lastCell.frame.maxY, bottom + 1, "神煞最后一项应完整可见")
        if !chart.isHittable {
            snapshot("收起后-排盘末行")
            swipeInspector(up: false)
            XCTAssertTrue(chart.isHittable, "先回到表头，再下拉才展开动力核")
        }
        XCTAssertEqual(toggle.label, "展开动力核")
        tap(annual)
        XCTAssertTrue(nativeChannel("天干").waitForExistence(timeout: 45))
        XCTAssertTrue(year.isHittable)
        XCTAssertEqual(toggle.label, "展开动力核", "切换时间层应保持阅读状态")
        tap(skyControl("shape.sky.natal", ["本命", "只看本命"]))
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        expandSkyIfNeeded()
        assertPinned()
        checkSkyHeight("重新展开后")
        tap(annual)
        XCTAssertTrue(clock.waitForExistence(timeout: 30))
        XCTAssertTrue(nativeChannel("天干").waitForExistence(timeout: 45))
        XCTAssertTrue(reading.exists)
        let caption = inspector.staticTexts["shape.reading.caption"]
        XCTAssertTrue(caption.isHittable, "首次看到流年应能直接读到五行核及作用关系")
        XCTAssertTrue(caption.label.contains("核亮起"))
        XCTAssertLessThan(caption.frame.midY, clock.frame.midY)
        revealYearSlider()
        XCTAssertTrue(year.isHittable)
        let timePanel = inspector.frame
        let timeY = clock.frame.midY
        let yearY = year.frame.midY
        func assertTimeRowsStable(file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(inspector.frame.height, timePanel.height, accuracy: 1.5, "横向调年应保持阅读区高度", file: file, line: line)
            XCTAssertEqual(clock.frame.midY, timeY, accuracy: 1.5, "观测时刻位置稳定", file: file, line: line)
            XCTAssertEqual(year.frame.midY, yearY, accuracy: 1.5, "年份滑块位置稳定", file: file, line: line)
            let selectedYear = String(clock.label.prefix(4))
            XCTAssertEqual(year.value as? String, selectedYear + "年", "滑块与观测时刻一致", file: file, line: line)
            XCTAssertEqual(app.staticTexts["shape.year.value"].label, selectedYear, "可见年份与观测时刻一致", file: file, line: line)
        }
        tap(locate)
        XCTAssertTrue(app.buttons["shape.apply"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["shape.birthTime"].isHittable && app.buttons["shape.now"].isHittable,
                      "定位时间首屏应能直接点出生和此刻")
        snapshot("07-定位日期")
        selectBirthTime()
        let birth = ISO8601DateFormatter().date(from: "2000-12-22T01:36:00Z")!
        let birthTime = shapeClock.string(from: birth)
        waitUI("出生时间应与账号保存的上海时钟换算一致") {
            clock.label == birthTime && reading.label.contains("庚辰") && present.isEnabled
        }
        assertTimeRowsStable()
        let birthYearTitle = reading.label
        for position in [0.16, 0.71] {
            revealYearSlider()
            let oldClock = clock.label, oldTitle = reading.label
            year.adjust(toNormalizedSliderPosition: CGFloat(position))
            waitUI("调年后应定位到一月一日，并刷新实际流年干支", timeout: 75) {
                guard clock.label != oldClock, clock.label.contains("-01-01"),
                      let y = Int(clock.label.prefix(4)), reading.label != oldTitle else { return false }
                // January 1 precedes 立春. 1984 is the 甲子 year.
                let index = (y - 1 - 1984) % 60
                let pair = String(Array("甲乙丙丁戊己庚辛壬癸")[index % 10]) + String(Array("子丑寅卯辰巳午未申酉戌亥")[index % 12])
                return reading.label.contains(pair) && self.nativeChannel("天干").exists && self.nativeChannel("地支").exists
            }
            assertTimeRowsStable()
        }
        XCTAssertNotEqual(birthYearTitle, reading.label)
        tap(present)
        waitUI("到此刻后年份和干支应刷新") {
            clock.label.hasPrefix(String(Calendar.current.component(.year, from: Date()))) &&
            self.nativeChannel("天干").exists
        }
        assertTimeRowsStable()
        snapshot("08-当前流年")
        expandSkyIfNeeded()
        XCTAssertTrue(caption.isHittable)
        let captionY = caption.frame.minY
        swipeInspector(up: false)
        XCTAssertEqual(caption.frame.minY, captionY, accuracy: 1.5, "关系始终在详情顶端")
        XCTAssertTrue(nativeChannel("天干").isHittable && nativeChannel("地支").isHittable)
        XCTAssertFalse(caption.label.isEmpty)
        let removed = NSPredicate(format: "identifier IN %@ OR identifier BEGINSWITH %@ OR label IN %@",
                                  ["shape.continuous", "shape.play"], "shape.speed.",
                                  ["连续演化", "连续演化轨迹", "演化速度", "大运速", "年速", "月速", "日速", "时速"])
        XCTAssertFalse(inspector.descendants(matching: .any).matching(removed).firstMatch.exists)
        assertPinned()
        snapshot("09-流年首屏干支说明")
        tap(app.buttons["shape.back"])
        XCTAssertTrue(input.waitForExistence(timeout: 6))
        XCTAssertEqual(input.value as? String, "keep this draft")

        for mode in ["empty", "unknown"] {
            app.terminate()
            launchStreamFixture(birthMode: mode)
            XCTAssertTrue(app.buttons["home.chartAction"].waitForExistence(timeout: 10))
            let draft = "keep " + mode
            input.tap(); input.typeText(draft)
            // The window stays available for filling in missing data. Personal readings stay locked.
            for focused in [true, false] {
                if !focused {
                    input.tap()
                    dismissChatKeyboard(resume: false)
                }
                tap(entry)
                XCTAssertTrue(app.buttons["shape.edit"].waitForExistence(timeout: 8))
                XCTAssertEqual(app.buttons["shape.edit"].label, "填写生辰资料")
                XCTAssertFalse(app.buttons["shape.ask"].isEnabled)
                XCTAssertFalse(natal.exists)
                XCTAssertFalse(annual.exists)
                tap(app.buttons["shape.back"])
                XCTAssertTrue(input.waitForExistence(timeout: 6))
                XCTAssertTrue(input.isEnabled)
                XCTAssertEqual(input.value as? String, draft)
                XCTAssertFalse(readerClose.exists || star.exists)
            }
        }
    }

    func testBirthWindowShowsSourceFieldsAndReturnsToSameChat() {
        launchStreamFixture(birthMode: "known")
        let input = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        input.tap(); input.typeText("chart visit")
        let send = app.buttons["chat.send"]
        if app.keyboards.firstMatch.exists {
            XCTAssertLessThanOrEqual(send.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        }
        tap(send)
        let reply = app.staticTexts.matching(NSPredicate(format: "label == %@", "收到完整回答：chart visit")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 12))
        input.tap(); input.typeText("keep my draft")
        tap(app.buttons["home.birth"])
        XCTAssertTrue(app.buttons["birth.info"].waitForExistence(timeout: 8))
        let date = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "公历", "09:36")).firstMatch
        XCTAssertTrue(date.waitForExistence(timeout: 12))
        snapshot("命盘-基本信息")
        let birthPlace = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "出生地", "上海")).firstMatch
        XCTAssertTrue(birthPlace.exists)
        tap(app.buttons["birth.pillars"])
        for (label, value) in [("年柱天干","庚金"),("月柱地支","子水"),("日柱主星","元男"),("时柱藏干","丙火、庚金、戊土")] {
            let cell = birthCell(label)
            XCTAssertTrue(cell.waitForExistence(timeout: 6))
            XCTAssertEqual(cell.value as? String, value)
        }
        snapshot("命盘-基本排盘")
        let hourSpirits = birthCell("时柱神煞")
        showBirthItem(hourSpirits)
        XCTAssertTrue((hourSpirits.value as? String)?.contains("天厨贵人") == true)
        let avatar = app.buttons["birth.chat"].firstMatch
        showBirthItem(avatar)
        snapshot("命盘-精灵返回入口")
        tap(avatar)
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        XCTAssertEqual(input.value as? String, "keep my draft")
        XCTAssertTrue(reply.exists)
        XCTAssertFalse(app.buttons["birth.pillars"].exists)
        signalFixture("birth/check-single-turn")
    }

    func testBirthInfoAvatarReturnsToChatAndEditedHourRefreshesChart() {
        launchStreamFixture(birthMode: "editable")
        let input = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        input.tap(); input.typeText("chart visit")
        let send = app.buttons["chat.send"]
        if app.keyboards.firstMatch.exists {
            XCTAssertLessThanOrEqual(send.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        }
        tap(send)
        let reply = app.staticTexts.matching(NSPredicate(format: "label == %@", "收到完整回答：chart visit")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 10))
        tap(app.buttons["home.birth"])
        let date = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "公历", "09:36")).firstMatch
        XCTAssertTrue(date.waitForExistence(timeout: 12))
        let avatar = app.buttons["birth.chat"].firstMatch
        showBirthItem(avatar)
        // Scroll to the page end so the reference fields below the character are visible as well.
        app.swipeUp()
        showBirthItem(avatar)
        snapshot("命盘-基本信息与当前精灵")
        tap(avatar)
        XCTAssertTrue(reply.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["birth.info"].exists)
        signalFixture("birth/check-single-turn")

        tap(app.buttons["home.birth"])
        tap(app.buttons["birth.edit"])
        setSwitch("profile.hourKnown", enabled: false)
        tap(app.buttons["profile.save"])
        tap(app.alerts.buttons["先保存"].firstMatch)
        XCTAssertTrue(app.buttons["填写生辰资料"].waitForExistence(timeout: 12))
        tap(app.buttons["birth.pillars"])
        XCTAssertFalse(birthCell("日柱天干").exists)
        tap(app.buttons["返回聊天"])
        XCTAssertTrue(reply.waitForExistence(timeout: 8))
        signalFixture("birth/check-edited-hour")
    }

    func testProfileReadFailureCanRetryAndOpenBothCharts() {
        launchStreamFixture()
        let input = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        input.tap(); input.typeText("interrupt")
        tap(app.buttons["chat.send"])
        XCTAssertTrue(app.staticTexts["chat.issue"].waitForExistence(timeout: 10))
        // Preserve the session and the fixture's 503 response across a cold launch.
        app.terminate()
        app.launch()
        waitForHome()
        tap(app.buttons["home.shape"])
        XCTAssertTrue(app.buttons["重新读取"].waitForExistence(timeout: 8))
        tap(app.buttons["shape.back"])
        tap(app.buttons["home.birth"])
        XCTAssertTrue(app.buttons["重新载入"].waitForExistence(timeout: 8))
        signalFixture("reset")
        signalFixture("birth/known")
        tap(app.buttons["重新载入"])
        checkBirthAndShapeThenReturn()
    }

    func testLegacyBirthWithoutLongitudeOpensLocalCharts() {
        launchStreamFixture(birthMode: "legacy")
        XCTAssertTrue(app.descendants(matching: .any)["home.dailyFortune"].waitForExistence(timeout: 12))
        tap(app.buttons["home.birth"])
        checkBirthAndShapeThenReturn()
        tap(app.buttons["home.birth"])
        tap(app.buttons["birth.edit"])
        tap(app.buttons["profile.save"])
        tap(app.alerts.buttons["先保存"].firstMatch)
        checkBirthAndShapeThenReturn()
    }

    private func checkBirthAndShapeThenReturn() {
        tap(app.buttons["birth.pillars"])
        for (label, value) in [("年柱天干","庚金"), ("月柱地支","子水"), ("日柱主星","元男"), ("时柱藏干","丙火、庚金、戊土")] {
            let cell = birthCell(label)
            XCTAssertTrue(cell.waitForExistence(timeout: 10))
            XCTAssertEqual(cell.value as? String, value)
        }
        tap(app.buttons["返回聊天"])
        tap(app.buttons["home.shape"])
        XCTAssertTrue(skyControl("shape.natal.core", ["中央生辰核，查看五行合轨"]).waitForExistence(timeout: 60))
        tap(app.buttons["shape.back"])
        XCTAssertTrue(app.buttons["home.birth"].waitForExistence(timeout: 8))
    }

    func testMissingBirthDataLocksReadingsButKeepsChat() {
        for mode in ["unknown", "empty"] {
            launchStreamFixture(birthMode: mode)
            XCTAssertTrue(app.buttons["home.chartAction"].waitForExistence(timeout: 10))
            let brief = app.descendants(matching: .any)["home.dailyFortune"]
            XCTAssertTrue(brief.waitForExistence(timeout: 12))
            XCTAssertTrue(brief.label.contains("分") && brief.label.contains("不宜"))
            tap(app.buttons["home.birth"])
            tap(app.buttons["birth.pillars"])
            XCTAssertTrue(app.buttons["填写生辰资料"].waitForExistence(timeout: 8))
            XCTAssertFalse(birthCell("日柱天干").exists)
            tap(app.buttons["返回聊天"])
            tap(app.buttons["home.shape"])
            let edit = app.buttons["shape.edit"]
            XCTAssertTrue(edit.waitForExistence(timeout: 8))
            XCTAssertEqual(edit.label, "填写生辰资料")
            XCTAssertFalse(app.buttons["shape.ask"].isEnabled)
            XCTAssertFalse(app.buttons["shape.sky.toggle"].exists)
            tap(app.buttons["shape.back"])
            tap(app.buttons["home.settings"])
            XCTAssertTrue(app.buttons["settings.favorable"].waitForExistence(timeout: 8))
            XCTAssertFalse(app.buttons["settings.favorable"].isEnabled)
            XCTAssertFalse(app.switches["settings.island"].firstMatch.isEnabled)
            snapshot("资料不全-设置-" + mode)
            closeSettings()
            let q = app.buttons["home.question.0"]
            let text = q.label
            tap(q)
            XCTAssertTrue(app.staticTexts["收到完整回答：" + text].waitForExistence(timeout: 12))
            app.terminate()
        }
    }

    func testImmediateFollowupsAfterLongStreamingAnswersWithKeyboard() {
        exerciseImmediateFollowups(composeDuringStreaming: true)
    }

    func testFollowupsTypedAfterCompletedLongAnswer() {
        exerciseImmediateFollowups(composeDuringStreaming: false)
    }

    func testReopenLongHistoryLoadEarlierAndFollowUp() {
        launchStreamFixture(birthMode: "known")
        signalFixture("history/seed")
        tap(app.buttons["home.history"])
        tap(app.buttons["history.open.older"])
        let area = app.scrollViews.firstMatch
        let last = app.staticTexts["chat.answer.old-44"]
        XCTAssertTrue(last.waitForExistence(timeout: 8))
        let oldest = app.staticTexts["chat.answer.old-2"]
        let earlier = app.buttons["chat.earlier"]
        XCTAssertFalse(oldest.exists)
        for _ in 0..<10 where !earlier.isHittable { area.swipeDown() }
        XCTAssertTrue(earlier.isHittable)
        tap(earlier)
        for _ in 0..<5 where !oldest.isHittable { area.swipeDown() }
        XCTAssertTrue(oldest.isHittable)
        XCTAssertEqual(oldest.label, "历史第2条")
        XCTAssertFalse(star.exists || readerClose.exists)
        XCTAssertEqual(completedEntries.count, 0, "旧服务无模式、无详情的历史不应误作专业问答")
        tap(app.buttons["home.history"])
        tap(app.buttons["history.open.older"])
        XCTAssertTrue(oldest.isHittable)
        XCTAssertFalse(earlier.exists)
        let input = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        input.tap(); input.typeText("history followup")
        tap(app.buttons["chat.send"])
        let answer = app.staticTexts.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label == %@", "chat.answer.", "收到完整回答：history followup")).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 8))
        XCTAssertTrue(answer.isHittable)
        snapshot("连续追问-载入历史后回复")
    }

    private func exerciseImmediateFollowups(composeDuringStreaming: Bool) {
        launchStreamFixture(birthMode: "known")
        if !composeDuringStreaming { signalFixture("followup/large") }
        let questions = ["Tell me about my chart.", "What about this year?", "And this month?", "Can you summarize?"]
        let input = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        let send = app.buttons["chat.send"]
        let partial = app.staticTexts["chat.partial"]
        input.tap(); input.typeText(questions[0])
        tap(send)
        for index in questions.indices {
            let prefix = "第\(index + 1)轮正文。"
            let streamed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                partial.exists && partial.label.hasPrefix(prefix) && partial.label.count >= 250
            }, object: nil)
            assertStreamTransition(streamed, timeout: 12, stage: "第\(index + 1)轮正文")
            // Have the next question composed while waiting for the first answer's
            // done event. This exercises send at the completion/keyboard boundary.
            if composeDuringStreaming && index + 1 < questions.count {
                input.tap(); input.typeText(questions[index + 1])
            }
            signalFixture("followup/release/" + String(index + 1))
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in send.exists }, object: nil)
            assertStreamTransition(ready, timeout: 8, stage: "第\(index + 1)轮输入恢复")
            if index == 0 {
                if !composeDuringStreaming {
                    let full = app.staticTexts.matching(NSPredicate(
                        format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "chat.answer.", prefix)).firstMatch
                    XCTAssertTrue(full.waitForExistence(timeout: 3))
                    XCTAssertTrue(full.label.contains("78. "))
                }
                snapshot(composeDuringStreaming ? "连续追问-键盘已就绪" : "连续追问-完整长文")
            }
            if index + 1 < questions.count {
                if !composeDuringStreaming { input.tap(); input.typeText(questions[index + 1]) }
                send.tap()
            }
        }
        let final = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@",
                                                         "chat.answer.", "第4轮正文。")).firstMatch
        XCTAssertTrue(final.waitForExistence(timeout: 8))
        XCTAssertGreaterThan(final.label.count, 700)
        snapshot("连续追问-第四轮完成")
        signalFixture("followup/check")
        tap(app.buttons["home.history"])
        XCTAssertTrue(app.buttons["history.new"].waitForExistence(timeout: 8))
    }

    private func assertStreamTransition(_ expectation: XCTestExpectation, timeout: TimeInterval, stage: String,
                                        file: StaticString = #filePath, line: UInt = #line) {
        let result = XCTWaiter.wait(for: [expectation], timeout: timeout)
        if result != .completed {
            snapshot("连续追问-超时-" + stage)
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "连续追问-超时的界面元素-" + stage
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
        }
        XCTAssertEqual(result, .completed, stage, file: file, line: line)
    }

    func testThinkingStageRotatesReturnsOnFirstTextAndStops() {
        launchStreamFixture()
        let input = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        let status = app.staticTexts["chat.thinking.status"]
        let character = app.buttons["guigui.character"].firstMatch
        let partial = app.staticTexts["chat.partial"]
        let stop = app.buttons["chat.stop"]
        let citations = app.buttons["chat.citations"]

        input.tap(); input.typeText("winter walk")
        tap(app.buttons["chat.send"])
        XCTAssertTrue(status.waitForExistence(timeout: 8))
        XCTAssertFalse(status.label.contains("《"))
        XCTAssertTrue(character.isHittable)
        XCTAssertTrue(stop.isHittable)
        XCTAssertFalse(partial.exists)
        signalFixture("thinking/reading")
        waitUI("人理保留思考状态，未定模式先隐藏书章", timeout: 8) {
            self.app.staticTexts["chat.thinking.phase"].label == "核对资料"
        }
        assertHidden(["穷通宝鉴", "滴天髓", "三冬戊土"])
        func waitForThinkingClip(_ playing: Bool, timeout: TimeInterval = 12) {
            let playState = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                (character.value as? String == "正在思考") == playing
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [playState], timeout: timeout), .completed)
        }
        waitForThinkingClip(true)
        let expanded = character.frame
        XCTAssertLessThanOrEqual(expanded.maxX, status.frame.minX)
        XCTAssertFalse(app.buttons["chat.latest.character"].exists)
        snapshot("人理思考中-核对资料")
        let firstCaption = status.label
        waitUI("人理思考文案轮换", timeout: 18) { status.label != firstCaption }
        assertHidden(["穷通宝鉴", "滴天髓", "三冬戊土"])
        XCTAssertFalse(partial.exists)
        tap(character)
        XCTAssertTrue(status.exists, "点触互动保留当前思考状态")
        waitForThinkingClip(false)
        waitForThinkingClip(true)

        signalFixture("thinking/text")
        XCTAssertTrue(partial.waitForExistence(timeout: 8))
        XCTAssertTrue(partial.label.contains("冬夜散步"))
        XCTAssertFalse(status.exists)
        XCTAssertTrue(stop.exists, "首段出现时服务端仍未发完")
        XCTAssertFalse(citations.exists)
        XCTAssertFalse(character.exists)
        XCTAssertTrue(app.buttons["chat.latest.character"].isHittable)
        snapshot("人理首段-散步建议")

        signalFixture("thinking/done")
        let full = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat.answer.")).firstMatch
        XCTAssertTrue(full.waitForExistence(timeout: 8))
        XCTAssertTrue(full.label.contains("走到街角"))
        XCTAssertTrue(citations.exists)
        XCTAssertTrue(app.buttons["chat.latest.character"].isHittable)
        XCTAssertFalse(character.exists, "已结束思考，不能同时保留顶部和气泡头像")
        XCTAssertFalse(stop.exists)
        let withAvatar = full.frame.minX
        input.tap(); input.typeText("stopthinking")
        tap(app.buttons["chat.send"])
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertFalse(status.label.contains("《"), "上一轮的书章不能带到下一次等待")
        XCTAssertEqual(full.frame.minX, withAvatar - 56, accuracy: 1, "等待时上一条应让出头像和间距")
        tap(stop)
        let issue = app.staticTexts["chat.issue"]
        XCTAssertTrue(issue.waitForExistence(timeout: 5))
        XCTAssertTrue(issue.label.contains("已停止"))
        XCTAssertFalse(status.exists)
        XCTAssertEqual(full.frame.minX, withAvatar, accuracy: 1, "首字前停止应恢复上一条的头像位置")
        signalFixture("thinking/stopped")
    }

    /// Run with stream_fixture.py listening locally and GUIGUI_STREAM_TEST compiled into both targets.
    func testReadingInCompactChatWithPrefilledReference() {
        launchStreamFixture(birthMode: "known")
        let input = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        paste("接下来一个月我的财运怎么样", into: input)
        tap(app.buttons["chat.send"])
        let summary = "这一个月先看回款。谈好多少钱只是第一步，付款日期和验收条件也要一起定下来。"
        checkBrief(summary)
        let expand = completedEntries.firstMatch
        assertRenli(["盘里财星透出"])
        XCTAssertFalse(app.buttons["chat.citations"].exists)
        XCTAssertFalse(app.staticTexts["chat.detail.text"].exists)
        let shape = app.buttons["home.shape"]
        XCTAssertEqual(shape.label, "命的形状")
        XCTAssertGreaterThanOrEqual(shape.frame.minX, app.frame.midX + 26)
        for id in ["ripple.back", "home.history", "home.shape", "home.birth", "home.settings"] {
            XCTAssertLessThanOrEqual(app.buttons[id].frame.height, 45, id)
        }
        snapshot("专业短答")
        openDetail(expand, containing: "盘里财星透出")
        snapshot("专业详解")
        closeReader()
        checkBrief(summary)
        assertRenli(["盘里财星透出"])
        XCTAssertEqual(completedEntries.count, 1)
        tap(app.buttons["ripple.back"])
        openPulse()
        let ask = app.buttons["ripple.ask"]
        XCTAssertTrue(ask.waitForExistence(timeout: 10))
        tap(ask)
        let remove = app.buttons["chat.shape.remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 6))
        let photo = app.buttons["chat.image.add"]
        XCTAssertLessThanOrEqual(photo.frame.maxX, input.frame.minX + 1)
        XCTAssertLessThanOrEqual(input.frame.maxX, app.buttons["chat.mic"].frame.minX + 1)
        XCTAssertLessThanOrEqual(remove.frame.width, 45)
        snapshot("时辰引用与财运")
        tap(photo)
        XCTAssertTrue(app.buttons["chat.image.library"].waitForExistence(timeout: 3))
    }

    func testShortAnswerWithIndependentCitationsAndAnalysis() {
        launchStreamFixture()
        let input = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        input.tap(); input.typeText("layout")
        tap(app.buttons["chat.send"])
        let detail = completedEntries.firstMatch
        let text = app.staticTexts["chat.detail.text"]
        let citation = app.staticTexts["《阳宅指南》 · 第五开门引路诀"]
        let summary = "你家过道窄，屏风先别买。站在门外看看，开门时要是能一眼看到屋里，可以先试试半透帘，既挡视线也不挤占通道。"
        checkBrief(summary)
        XCTAssertFalse(app.buttons["chat.citations"].exists)
        assertRenli(["门边留出通道", "阳宅指南", "癸癸风水规则", "既辨门时"])
        openDetail(completedEntries.firstMatch, containing: "先看门内外的通路。")
        XCTAssertTrue(text.label.hasSuffix("最后再看采光。"))
        XCTAssertTrue(readerClose.isHittable && text.exists)
        tap(app.buttons["chat.citations"])
        let quote = app.staticTexts["「既辨门时更辨路，内路外路须兼顾」"]
        waitUI("天机直接定位到出处", timeout: 5) { citation.isHittable && quote.isHittable }
        XCTAssertTrue(app.staticTexts["癸癸风水规则 · 入口与通行"].exists)
        XCTAssertFalse(app.staticTexts["《癸癸风水规则》 · 入口与通行"].exists)
        quote.press(forDuration: 0.8)
        XCTAssertTrue(app.buttons["复制原文"].waitForExistence(timeout: 3))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.83)).tap()
        closeReader()
        tap(detail)
        XCTAssertTrue(text.waitForExistence(timeout: 3))
        XCTAssertTrue(text.label.hasSuffix("最后再看采光。"))
        XCTAssertFalse(quote.isHittable, "从详解入口打开时应从长文开头阅读")
        closeReader()
        XCTAssertFalse(text.exists)
        XCTAssertFalse(quote.exists)
        checkBrief(summary)
        assertRenli(["门边留出通道", "阳宅指南", "癸癸风水规则", "既辨门时"])
        XCTAssertEqual(completedEntries.count, 1)
    }

    private func backgroundAndReturn(drop: Bool) {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        if drop { signalFixture("resume/drop") }
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    }

    func testBackgroundReconnectsSameRippleAndKeepsDraft() {
        launchStreamFixture(birthMode: "known", ripple: true)
        signalFixture("resume/ripple")
        tap(app.buttons["ripple.ask"])
        let input = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        let attachment = app.staticTexts["chat.shape.attachment"].firstMatch
        XCTAssertTrue(attachment.waitForExistence(timeout: 10))
        let tag = attachment.label
        let question = input.value as? String ?? ""
        XCTAssertFalse(question.isEmpty)
        tap(app.buttons["chat.send"])
        let phase = app.staticTexts["chat.thinking.phase"]
        let chart = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label == %@", "查看命盘"), object: phase)
        XCTAssertEqual(XCTWaiter.wait(for: [chart], timeout: 8), .completed)
        let elapsed = app.staticTexts["chat.thinking.elapsed"]
        XCTAssertTrue(elapsed.isHittable)
        let tick = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", elapsed.label), object: elapsed)
        XCTAssertEqual(XCTWaiter.wait(for: [tick], timeout: 4), .completed)
        input.tap(); input.typeText("next draft")
        XCTAssertTrue(app.buttons["chat.stop"].isHittable)
        snapshot("等待时编辑下一条")
        backgroundAndReturn(drop: true)
        let answer = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat.answer."))
        XCTAssertTrue(answer.firstMatch.waitForExistence(timeout: 15))
        XCTAssertEqual(answer.firstMatch.label, "收到完整回答：" + question)
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            answer.firstMatch.isHittable && self.app.staticTexts["chat.ripple.reading"].isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 5), .completed)
        XCTAssertEqual(answer.count, 1)
        XCTAssertEqual(app.staticTexts["chat.ripple.reading"].label, tag)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "identifier == %@", "chat.ripple.reading")).count, 1)
        XCTAssertEqual(input.value as? String, "next draft")
        XCTAssertFalse(app.staticTexts["chat.issue"].exists || phase.exists)
        XCTAssertTrue(app.buttons["chat.send"].isEnabled)
        snapshot("后台接回原时辰和草稿")
        signalFixture("resume/check")
    }

    func testStopDuringBackgroundRecoveryCancelsAndStaysStopped() {
        launchStreamFixture()
        signalFixture("resume/stop")
        let input = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        input.tap(); input.typeText("stop replay")
        tap(app.buttons["chat.send"])
        let partial = app.staticTexts["chat.partial"]
        XCTAssertTrue(partial.waitForExistence(timeout: 8))
        backgroundAndReturn(drop: false)
        // iOS can deliver the interrupted stream only after the app has been resumed.
        signalFixture("resume/drop")
        signalFixture("resume/wait")
        XCTAssertEqual(app.staticTexts["chat.thinking.phase"].label, "正在接回回答")
        XCTAssertEqual(partial.label, "已收到的前半段")
        snapshot("接回时保留已读内容")
        XCTAssertFalse(readerClose.exists || app.buttons["chat.tianji.pending"].exists)
        input.tap()
        XCTAssertEqual(app.staticTexts["chat.thinking.phase"].label, "正在接回回答")
        XCTAssertEqual(partial.label, "已收到的前半段")
        dismissChatKeyboard()
        XCTAssertEqual(app.staticTexts["chat.thinking.phase"].label, "正在接回回答")
        XCTAssertEqual(partial.label, "已收到的前半段")
        tap(app.buttons["chat.stop"])
        let issue = app.staticTexts["chat.issue"]
        XCTAssertTrue(issue.waitForExistence(timeout: 5))
        backgroundAndReturn(drop: false)
        XCTAssertTrue(issue.label.contains("已停止生成"))
        XCTAssertTrue(app.buttons["重试"].exists)
        XCTAssertFalse(app.buttons["chat.stop"].exists)
        signalFixture("resume/check")
    }

    func testIncrementalTextScrollStopRetryAndTruncatedStream() throws {
        launchStreamFixture()
        let input = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        let partial = app.staticTexts["chat.partial"]
        let citations = app.buttons["chat.citations"]
        func ask(_ question: String) {
            input.tap(); input.typeText(question); tap(app.buttons["chat.send"])
        }
        func hasText(_ element: XCUIElement, _ text: String, _ timeout: TimeInterval = 6) -> Bool {
            let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text), object: element)
            return XCTWaiter.wait(for: [match], timeout: timeout) == .completed
        }

        ask("scroll")
        XCTAssertTrue(hasText(partial, "第一段到了🌧️")); XCTAssertFalse(citations.exists)
        snapshot("01-首段抵达")
        XCTAssertTrue(hasText(partial, "第35行"))
        let area = app.scrollViews.firstMatch
        let start = area.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.26))
        start.press(forDuration: 0.05, thenDragTo: area.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.82)))
        let latest = app.buttons["chat.latest"]
        XCTAssertTrue(latest.waitForExistence(timeout: 3))
        XCTAssertTrue(hasText(partial, "后续还在继续。", 10))
        XCTAssertTrue(latest.exists, "有新文字时保留用户的阅读位置")
        tap(latest)
        XCTAssertTrue(citations.firstMatch.waitForExistence(timeout: 12))
        tap(citations.firstMatch)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "测试章节")).firstMatch.exists)
        snapshot("02-回答完成和出处")
        for (question, issue) in [("cancel in chat", "已停止生成"), ("broken", "回答传输中断"), ("failed", "测试服务暂忙")] {
            ask(question)
            if question == "cancel in chat" {
                XCTAssertTrue(partial.waitForExistence(timeout: 5)); tap(app.buttons["chat.stop"])
            }
            XCTAssertTrue(hasText(app.staticTexts["chat.issue"], issue))
            if question == "cancel in chat" { snapshot("03-主动停止") }
            tap(app.buttons["重试"])
            let answer = app.staticTexts.containing(NSPredicate(format: "label == %@", "收到完整回答：" + question)).firstMatch
            XCTAssertTrue(answer.waitForExistence(timeout: 10))
            XCTAssertFalse(app.staticTexts["chat.issue"].exists)
        }
        ask("interrupt")
        XCTAssertTrue(hasText(app.staticTexts["chat.issue"], "回答传输中断"))
        ask("next")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label == %@", "收到完整回答：next")).firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["chat.issue"].exists)
    }
    #endif

    #if GUIGUI_LIVE_STREAM_TEST && targetEnvironment(simulator)
    /// A separate opt-in run against the actual service, using a fresh short-lived QA account.
    func testLiveModelStreamsBeforeTheFinalAnswer() throws {
        let account = try fixture()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let username = app.textFields["login.username"]
        guard username.waitForExistence(timeout: 8) else { throw XCTSkip("需使用空白模拟器中的专用测试账号。") }
        paste(account.phone, into: app.textFields["login.phone"])
        paste(account.username, into: username)
        paste(account.password, into: app.secureTextFields["login.password"])
        tap(app.buttons["login.submit"]); waitForHome()
        let input = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        paste("请用四段话写一个雨停后去菜场的小故事，每段约八十个字。", into: input)
        let begin = Date()
        tap(app.buttons["chat.send"])
        let partial = app.staticTexts["chat.partial"]
        XCTAssertTrue(partial.waitForExistence(timeout: 110))
        let first = partial.label
        let elapsed = Date().timeIntervalSince(begin)
        XCTAssertFalse(first.isEmpty)
        XCTAssertTrue(app.buttons["chat.stop"].exists, "模型输出已可见时生成仍在进行")
        snapshot("公网-生成中")
        let completed = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat.answer.")).firstMatch
        XCTAssertTrue(completed.waitForExistence(timeout: 150))
        XCTAssertTrue(completed.label.count > first.count)
        XCTAssertFalse(app.buttons["chat.stop"].exists)
        let note = XCTAttachment(string: "首段可见 \(String(format: "%.2f", elapsed)) s / \(first.count) 字符；完成 \(String(format: "%.2f", Date().timeIntervalSince(begin))) s / \(completed.label.count) 字符。")
        note.name = "公网流式延迟"; note.lifetime = .keepAlways; add(note)
        snapshot("公网-完成")
        tap(app.buttons["home.settings"]); tap(app.buttons["settings.logout"])
    }
    #endif

    func testLiveRankingsForSavedProfile() throws {
        guard ProcessInfo.processInfo.environment["GUIGUI_GX_SAMPLE"] == "1" else {
            throw XCTSkip("仅使用已保存戊日子月样例的独立验收账号。")
        }
        let account = try fixture()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let username = app.textFields["login.username"]
        defer { board.items = [] }
        if username.waitForExistence(timeout: 4) {
            paste(account.phone, into: app.textFields["login.phone"])
            paste(account.username, into: username)
            paste(account.password, into: app.secureTextFields["login.password"])
            tap(app.buttons["login.submit"])
        }
        waitForHome()
        let settings = app.buttons["home.settings"]
        tap(settings)
        if !app.buttons["settings.favorable"].waitForExistence(timeout: 3), settings.isHittable {
            settings.tap()
        }
        let signedIn = app.descendants(matching: .any).matching(identifier: "settings.account").firstMatch
        XCTAssertTrue(signedIn.waitForExistence(timeout: 10))
        XCTAssertEqual(signedIn.value as? String, account.username)
        tap(app.buttons["settings.favorable"])

        func openList(_ id: String) {
            let list = app.buttons["favorable." + id].firstMatch
            for _ in 0..<5 {
                if list.exists && list.isHittable { break }
                app.swipeUp()
            }
            tap(list, 12)
        }
        func contains(_ label: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
        }
        XCTAssertTrue(app.buttons["favorable.current.directions"].firstMatch.waitForExistence(timeout: 100))
        openList("current.directions")
        XCTAssertTrue(contains("第1名").waitForExistence(timeout: 10))
        snapshot("此刻五行方向榜")
        openList("current.directions")
        openList("natal.actions")
        let firstAction = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "第1名", "明甲")
        ).firstMatch
        for _ in 0..<4 {
            if firstAction.exists && firstAction.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(firstAction.waitForExistence(timeout: 10))
        snapshot("本命单动作榜")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tap(app.buttons["settings.logout"])
    }

    func testAccountCharacterChatCitationsProfileAndHistory() throws {
        let account = try fixture()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()

        // A prior successful run always signs out. Never modify a session that
        // is already open, because the simulator may belong to someone else.
        if !app.textFields["login.username"].waitForExistence(timeout: 4) {
            guard app.buttons["home.settings"].waitForExistence(timeout: 20) else { throw XCTSkip("未能确认当前账号。") }
            tap(app.buttons["home.settings"])
            let current = app.descendants(matching: .any).matching(identifier: "settings.account").firstMatch
            guard current.waitForExistence(timeout: 8), current.value as? String == account.username else {
                throw XCTSkip("模拟器已有其他登录会话，保留原状态。")
            }
            tap(app.buttons["settings.logout"])
        }
        XCTAssertTrue(app.textFields["login.username"].waitForExistence(timeout: 20))
        defer { board.items = []; leaveLoggedOut() }
        paste(account.phone, into: app.textFields["login.phone"])
        paste(account.username, into: app.textFields["login.username"])
        paste(account.password, into: app.secureTextFields["login.password"])
        tap(app.buttons["login.submit"])
        board.items = []
        waitForHome(ripple: true)
        // The system may offer to save the password after the first-use guide closes.
        let later = NSPredicate(format: "label IN %@", ["以后", "Not Now"])
        for host in [app, springboard] {
            let button = host.buttons.matching(later).firstMatch
            if button.waitForExistence(timeout: host == app ? 2.5 : 0.5) {
                button.tap()
                XCTAssertTrue(button.waitForNonExistence(timeout: 3))
                break
            }
        }
        tap(app.buttons["ripple.chat"])
        let character = app.buttons["guigui.character"].firstMatch
        XCTAssertTrue(character.waitForExistence(timeout: 10))
        let first = character.screenshot().pngRepresentation
        character.tap()
        Thread.sleep(forTimeInterval: 0.45)
        XCTAssertNotEqual(first, character.screenshot().pngRepresentation, "触摸前后角色应持续绘制")

        tap(app.buttons["home.settings"])
        tap(app.buttons["settings.profile"])
        tap(app.buttons["农历"])
        if app.buttons["profile.confirmDate"].exists { tap(app.buttons["profile.confirmDate"]) }
        setSwitch("profile.hourKnown", enabled: false)
        tap(app.buttons["profile.save"])
        tap(app.alerts.buttons["先保存"].firstMatch)
        XCTAssertTrue(app.buttons["settings.favorable"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["settings.favorable"].isEnabled)
        snapshot("02-时辰未知")
        tap(app.buttons["settings.profile"])
        setSwitch("profile.hourKnown", enabled: true)
        app.swipeUp()
        app.pickerWheels.matching(NSPredicate(format: "value IN %@", ["未填", "男", "女"])).firstMatch.adjust(toPickerWheelValue: "女")
        tap(app.buttons["profile.country"]); tap(app.buttons["中国"])
        tap(app.buttons["profile.province"]); tap(app.buttons["北京市"])
        tap(app.buttons["profile.district"]); tap(app.buttons["海淀区"])
        tap(app.buttons["profile.save"])
        tap(app.buttons["settings.favorable"], 180)
        XCTAssertTrue(app.staticTexts["出生四柱"].waitForExistence(timeout: 15))
        snapshot("03-当前分析")
        tap(app.navigationBars.buttons.element(boundBy: 0))
        setSwitch("settings.haptics", enabled: false)
        setSwitch("settings.haptics", enabled: true)
        setSwitch("settings.island", enabled: true)
        setSwitch("settings.island", enabled: false)
        closeSettings()
        snapshot("01-登录后首页")

        let q = "辛金生在夏天，就一定喜己土吗？"
        let input = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        paste(q, into: input)
        tap(app.buttons["chat.send"])
        let entry = completedEntries.firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 215))
        XCTAssertFalse(readerClose.exists)
        tap(app.buttons["chat.latest.character"])
        tap(entry)
        let reading = app.scrollViews["chat.star.reading"]
        XCTAssertTrue(reading.waitForExistence(timeout: 10))
        let source = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "滴天髓")).firstMatch
        for _ in 0..<10 where !source.isHittable { reading.swipeUp() }
        XCTAssertTrue(source.isHittable)
        snapshot("04-专业回答与展开依据")
        closeReader()
        tap(app.buttons["home.history"])
        tap(app.buttons["history.new"])
        tap(app.buttons["home.history"])
        let archived = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "history.open.", "辛金")).firstMatch
        tap(archived)
        XCTAssertTrue(entry.waitForExistence(timeout: 15))
        tap(app.buttons["home.settings"])
        tap(app.buttons["settings.memory"])
        let search = app.searchFields.firstMatch
        paste("辛金", into: search)
        let results = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "memory.hit."))
        XCTAssertTrue(results.firstMatch.waitForExistence(timeout: 15))
        let professional = results.matching(NSPredicate(format: "label CONTAINS %@", "详细推演")).firstMatch
        tap(professional)
        XCTAssertTrue(reading.waitForExistence(timeout: 15))
        XCTAssertTrue(readerClose.isHittable)
        closeReader()
        tap(app.buttons["home.settings"])
        let logout = app.buttons["settings.logout"]
        for _ in 0..<3 {
            if logout.waitForExistence(timeout: 1) && logout.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(logout.exists && logout.isHittable)
        tap(logout)
        XCTAssertTrue(app.textFields["login.username"].waitForExistence(timeout: 20))
    }
}

#if GUIGUI_STREAM_TEST && targetEnvironment(simulator)
extension GuiguiFlowUITests {
    func testConfirmDetailedBirthLongitude() throws {
        guard ProcessInfo.processInfo.environment["GUIGUI_GEOCODER_TEST"] == "1" else {
            throw XCTSkip("按需使用系统地图服务查询公开地址。")
        }
        launchStreamFixture(birthMode: "address")
        tap(app.buttons["home.chartAction"])
        let button = app.buttons["profile.confirmLongitude"]
        showBirthItem(button)
        tap(button)
        let matched = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@ OR value CONTAINS %@", "Asia/Shanghai", "Asia/Shanghai")).firstMatch
        XCTAssertTrue(matched.waitForExistence(timeout: 18))
        showBirthItem(matched)
        snapshot("系统地图确认经度")
        tap(app.buttons["profile.save"])
        XCTAssertTrue(app.buttons["home.chartAction"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["home.birth"].isEnabled)
        signalFixture("birth/check-address")
    }

    func testPartialProfileKeepsUnconfirmedDateUnknown() {
        launchStreamFixture(birthMode: "empty")
        tap(app.buttons["home.chartAction"])
        tap(app.buttons["农历"])
        XCTAssertTrue(app.buttons["profile.confirmDate"].waitForExistence(timeout: 6))
        snapshot("未确认日期-农历")
        tap(app.buttons["profile.save"])
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        tap(app.alerts.buttons["继续填写"])
        signalFixture("birth/editable")
        tap(app.buttons["profile.save"])
        tap(app.alerts.buttons["先保存"].firstMatch)
        XCTAssertTrue(app.buttons["home.chartAction"].waitForExistence(timeout: 12))
        tap(app.buttons["home.birth"])
        tap(app.buttons["填写生辰资料"])
        XCTAssertTrue(app.buttons["profile.confirmDate"].waitForExistence(timeout: 8))
        signalFixture("birth/check-edited-hour")
    }

    func testDayMasterExplainsActualDayThenOffersQuestion() {
        launchStreamFixture(birthMode: "known")
        tap(app.buttons["home.birth"])
        tap(app.buttons["birth.pillars"])
        let day = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", "birth.dayMaster", "日柱天干")).firstMatch
        tap(day)
        let title = app.staticTexts["birth.dayMaster.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        XCTAssertEqual(title.label, "日主 · 甲木")
        XCTAssertTrue(app.buttons["birth.dayMaster.ask"].isHittable)
        snapshot("排盘-实际日主释义")
        tap(app.buttons["birth.dayMaster.ask"])
        let question = "我的日主是甲木，请结合我的月柱，讲讲这张命盘可以怎样从日主开始读。"
        XCTAssertTrue(app.staticTexts[question].firstMatch.waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["收到完整回答：" + question].firstMatch.waitForExistence(timeout: 15))
    }
}
#endif

#if GUIGUI_STREAM_TEST && targetEnvironment(simulator)
extension GuiguiFlowUITests {
    private struct SkyRaster {
        let rgba: [UInt8]
        let radius: Double
        let angular: [Double]

        init(_ plot: XCUIElement) throws {
            let image = try XCTUnwrap(plot.screenshot().image.cgImage)
            let width = 140, height = max(1, image.height * width / image.width)
            var buffer = [UInt8](repeating: 0, count: width * height * 4)
            try buffer.withUnsafeMutableBytes { bytes in
                let ctx = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: width, height: height,
                    bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                ctx.interpolationQuality = .high
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            rgba = buffer
            var radii = [Double](), angles = Array(repeating: 0.0, count: 18)
            // Keep the pearl-white core and jade dots, excluding the mountain silhouette.
            for y in 0..<(height * 83 / 100) {
                for x in 0..<width {
                    let i = 4 * (y * width + x)
                    let hi = max(buffer[i], buffer[i + 1], buffer[i + 2])
                    let lo = min(buffer[i], buffer[i + 1], buffer[i + 2])
                    guard hi > 55, hi - lo > 10 else { continue }
                    let dx = Double(x) + 0.5 - Double(width) / 2, dy = Double(y) + 0.5 - Double(height) / 2
                    let angle = atan2(dy, dx) + .pi
                    angles[min(17, Int(angle * 18 / (2 * .pi)))] += 1
                    radii.append(hypot(dx, dy))
                }
            }
            XCTAssertGreaterThan(radii.count, 20, "应采到实际轨迹粒子")
            radii.sort()
            radius = radii.isEmpty ? 0 : radii[(radii.count - 1) * 7 / 10]
            angular = angles.map { $0 / Double(max(1, radii.count)) }
        }

        func difference(from other: Self) -> Double {
            guard rgba.count == other.rgba.count else { return 1 }
            var changed = 0
            for i in stride(from: 0, to: rgba.count, by: 4) {
                if (0..<3).contains(where: { abs(Int(rgba[i+$0]) - Int(other.rgba[i+$0])) > 12 }) { changed += 1 }
            }
            return Double(changed * 4) / Double(rgba.count)
        }
        func angularDifference(from other: Self) -> Double {
            zip(angular, other.angular).reduce(0) { $0 + abs($1.0 - $1.1) } / 2
        }
    }

    private func openWoodProfile(_ mode: String) {
        startStaticSky(mode)
        tap(skyControl("shape.natal.wood", ["木，查看三维分轨"]))
        XCTAssertTrue(app.staticTexts["shape.reading.detail"].waitForExistence(timeout: 10))
    }

    func testBirthShapeBirthColorAndActions() throws {
        launchStreamFixture(birthMode: "known")
        let day = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", "birth.dayMaster", "日柱天干")).firstMatch
        let input = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        input.tap(); input.typeText("preserve text")
        let cell = birthCell("月柱地支")
        func checkPillar(_ name: String, normal: Bool) throws {
            XCTAssertTrue(cell.waitForExistence(timeout: 20))
            XCTAssertEqual(cell.value as? String, "子水")
            XCTAssertEqual(day.exists, normal)
            // This is the same table in both windows. Only the standalone chart has blue water glyphs.
            let image = try XCTUnwrap(cell.screenshot().image.cgImage)
            let rgba = try pixelBytes(image, width: image.width)
            var blue = 0, ink = 0
            for i in stride(from: 0, to: rgba.count, by: 4) {
                let r = Int(rgba[i]), g = Int(rgba[i + 1]), b = Int(rgba[i + 2])
                if b - r > 45 && b > 140 { blue += 1 }
                if min(r, g, b) > 140 && max(r, g, b) - min(r, g, b) < 10 { ink += 1 }
            }
            if normal {
                XCTAssertGreaterThan(blue, 10, name)
            } else {
                XCTAssertEqual(blue, 0, name)
                XCTAssertGreaterThan(ink, 10, name)
            }
            snapshot(name)
        }
        tap(app.buttons["home.birth"])
        tap(app.buttons["birth.pillars"])
        try checkPillar("跳转前-普通命盘", normal: true)
        showBirthItem(app.buttons["birth.chat"])
        tap(app.buttons["birth.chat"])
        XCTAssertEqual(input.value as? String, "preserve text")
        tap(app.buttons["home.shape"])
        XCTAssertTrue(skyControl("shape.natal.core", ["中央生辰核，查看五行合轨"]).waitForExistence(timeout: 60))
        try checkPillar("跳转中-展开", normal: false)
        tap(app.buttons["shape.sky.toggle"])
        waitForReadingArea()
        try checkPillar("跳转中-收起", normal: false)
        tap(app.buttons["shape.back"])
        XCTAssertEqual(input.value as? String, "preserve text")
        tap(app.buttons["home.birth"])
        tap(app.buttons["birth.pillars"])
        try checkPillar("跳转后-普通命盘", normal: true)
        tap(day)
        let title = app.staticTexts["birth.dayMaster.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        XCTAssertEqual(title.label, "日主 · 甲木")
        XCTAssertTrue(app.buttons["birth.dayMaster.ask"].isHittable)
    }

    func testConsecutiveLayerSelectionAndPendingAttachment() {
        startStaticSky()
        tap(app.buttons["shape.sky.toggle"])
        waitForReadingArea()
        let layers = [("dayun", "大运"), ("year", "流年"), ("natal", "本命"),
                      ("month", "流月"), ("day", "流日"), ("hour", "流时")]
        let tabs = layers.map { skyControl("shape.sky." + $0.0, [$0.1]) }
        let frames = tabs.map(\.frame)
        // Do not wait for intermediate readings to finish.
        for tab in tabs { tab.tap() }
        let title = app.staticTexts["shape.reading.title"], link = nativeChannel("地支")
        let ask = app.buttons["shape.ask"]
        waitUI("末次选择应落在流时") { title.exists && title.label.hasPrefix("流时") && link.isHittable && ask.isEnabled }
        assertSkyFrames(tabs, frames)
        tap(link)
        waitUI("地支应更新") { link.isSelected && ask.isEnabled }
        let clock = app.staticTexts["shape.time"].label.replacingOccurrences(of: "  ", with: " ")
        let tag = [String(clock.prefix(16)), title.label.replacingOccurrences(of: " · ", with: ""),
                   link.label.replacingOccurrences(of: " · ", with: "")].joined(separator: " · ")
        snapshot("连切六盘-流时地支")
        askForSelectedShape()
        XCTAssertEqual(app.staticTexts["chat.shape.attachment"].firstMatch.label, tag)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat.shape.open.")).count, 0)
        XCTAssertTrue(app.buttons["chat.send"].isEnabled)
        snapshot("连切六盘-仅预填")
        tap(app.buttons["移除星图引用"])
        XCTAssertFalse(app.staticTexts["chat.shape.attachment"].firstMatch.exists)
        XCTAssertFalse(app.buttons["chat.send"].isEnabled)
    }

    func testCancelTimeThenApplyPreLuckAndReturn() {
        startStaticSky()
        tap(skyControl("shape.sky.dayun", ["大运"]))
        let branch = nativeChannel("地支"), stem = nativeChannel("天干")
        let locate = app.buttons["shape.locate"], present = app.buttons["shape.present"]
        let compare = skyControl("compare", ["放大中央对照"])
        let overview = skyControl("shape.natal.overview", ["返回总览"])
        let clock = app.staticTexts["shape.time"], title = app.staticTexts["shape.reading.title"]
        tap(branch, 45)
        tap(compare)
        waitUI("进入大运地支对照") {
            title.label.hasPrefix("本命与大运") && overview.isHittable && branch.isSelected
        }
        let previousTime = clock.label, previousTitle = title.label
        tap(locate)
        tap(app.buttons["shape.birthTime"])
        tap(app.navigationBars["定位时间"].buttons["取消"])
        waitUI("取消后恢复原盘") {
            locate.isHittable && overview.isHittable && branch.isSelected && title.label == previousTitle && clock.label == previousTime
        }
        tap(locate)
        selectBirthTime()
        let caption = app.staticTexts["shape.reading.caption"]
        let formatter = shapeClock
        let birth = ISO8601DateFormatter().date(from: "2000-12-22T01:36:00Z")!
        waitUI("出生时尚未起运") {
            clock.label == formatter.string(from: birth) && caption.exists && caption.label.contains("尚未起运")
        }
        XCTAssertTrue(skyControl("shape.natal.core", ["中央生辰核，查看五行合轨"]).isHittable)
        XCTAssertFalse(branch.exists || stem.exists || compare.exists || overview.exists)
        snapshot("定位出生-未起运")
        let beforeTap = Date().addingTimeInterval(-1) // The displayed clock omits fractional seconds.
        tap(present)
        waitUI("返回此刻恢复对照") {
            guard let observed = formatter.date(from: clock.label) else { return false }
            return observed >= beforeTap && observed <= Date() && branch.exists && branch.isSelected && stem.isHittable && compare.isHittable
        }
    }

    private func pixelBytes(_ image: CGImage, width: Int) throws -> [UInt8] {
        let height = image.height * width / image.width
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        try buffer.withUnsafeMutableBytes { bytes in
            let ctx = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return buffer
    }

    private func orbitPixels(_ element: XCUIElement) throws -> (green: Double, positions: Set<Int>, warm: Double) {
        let screenshot = try XCTUnwrap(element.screenshot().image.cgImage)
        // The element name remains at the bottom even for zero-weight elements.
        // Measure the orbital view only so the green character cannot masquerade as a green orbit.
        let visibleOrbit = CGRect(x: 0, y: 0, width: screenshot.width, height: Int(Double(screenshot.height) * 0.82))
        let image = try XCTUnwrap(screenshot.cropping(to: visibleOrbit))
        let buffer = try pixelBytes(image, width: 300)
        var positions = Set<Int>(), warm = 0
        for i in stride(from: 0, to: buffer.count, by: 4) {
            let r = Int(buffer[i]), g = Int(buffer[i+1]), b = Int(buffer[i+2])
            if g > 48 && g - r > 10 && g - b > 5 { positions.insert(i) }
            if r >= g && g >= b && r - b > 8 && b > 80 { warm += 1 }
        }
        let area = Double(buffer.count / 4)
        return (Double(positions.count) / area, positions, Double(warm) / area)
    }

    func testHiddenWoodContributesVisibleParticlesAndMergedOrbit() throws {
        openWoodProfile("hidden-wood")
        let caption = app.staticTexts["shape.reading.detail"].label
        XCTAssertTrue(caption.contains("年支辰藏乙木") && caption.contains("时支亥藏甲木"), caption)
        XCTAssertFalse(caption.contains("%"))
        let plot = app.webViews.images.firstMatch
        let wood = try orbitPixels(plot)
        XCTAssertGreaterThan(wood.green, 0.001, "应渲染实际的绿色分轨")
        snapshot("16-藏木分轨及来源")

        // A hidden stem has only sparse green grains. Track these directly, excluding
        // both the moving landscape and the fixed element label.
        let finger = plot.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.45))
        finger.press(forDuration: 0.1, thenDragTo: finger.withOffset(CGVector(dx: 75, dy: -30)))
        let turned = try orbitPixels(plot)
        XCTAssertGreaterThan(turned.green, 0.001)
        XCTAssertLessThan(turned.positions.intersection(wood.positions).count, wood.positions.count / 2, "拖动应改变木粒子投影")
        plot.pinch(withScale: 1.4, velocity: 1.4)
        let enlarged = try orbitPixels(plot)
        XCTAssertGreaterThan(enlarged.green, 0.001)
        XCTAssertLessThan(enlarged.positions.intersection(turned.positions).count, turned.positions.count / 2, "双指放大应改变木粒子投影")
        checkSkyHeight("藏干木轨缩放后")
        tap(skyControl("shape.natal.overview", ["返回总览"]))
        XCTAssertTrue(skyControl("shape.natal.core", ["中央生辰核，查看五行合轨"]).waitForExistence(timeout: 8))
        snapshot("五行总览")
        tap(skyControl("shape.natal.core", ["中央生辰核，查看五行合轨"]))
        XCTAssertTrue(app.staticTexts["shape.reading.title"].label.contains("合核"))
        // Static mode preserves the split/merge transition. Wait for its rendered end.
        var prior = try SkyRaster(plot), stableFrames = 0
        let deadline = Date().addingTimeInterval(8)
        while stableFrames < 2 && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.22)
            let next = try SkyRaster(plot)
            stableFrames = next.difference(from: prior) < 0.0006 ? stableFrames + 1 : 0
            prior = next
        }
        XCTAssertEqual(stableFrames, 2)
        let merged = try orbitPixels(plot)
        XCTAssertGreaterThan(merged.warm, 0.001, "合核后仍应看见明亮的暖白轨迹")
        XCTAssertLessThan(merged.green, 0.0001, "合核应收束成统一的银白轨迹")
        snapshot("16-五行合核")
        tap(skyControl("split", ["分开五行"]))
        XCTAssertTrue(app.staticTexts["shape.reading.title"].label.contains("分轨"))
        tap(skyControl("split", ["合为一核"]))
        XCTAssertTrue(app.staticTexts["shape.reading.title"].label.contains("合核"))
        print("WoodOrbit hidden=\(wood.green) rotated=\(turned.green) zoom=\(enlarged.green) merged=\(merged.green) warm=\(merged.warm)")
    }

    func testVisibleWoodReportsItsPillar() throws {
        openWoodProfile("known")
        let caption = app.staticTexts["shape.reading.detail"].label
        XCTAssertTrue(caption.contains("日干甲木"), caption)
        XCTAssertGreaterThan(try orbitPixels(app.webViews.images.firstMatch).green, 0.001)
        snapshot("16-显木分轨及来源")
    }

    func testAbsentNatalWoodStaysAbsentWithWoodInFlow() throws {
        openWoodProfile("no-wood")
        let plot = app.webViews.images.firstMatch
        let caption = app.staticTexts["shape.reading.detail"]
        XCTAssertTrue(caption.label.contains("本命四柱及藏干均未见木"), caption.label)
        XCTAssertLessThan(try orbitPixels(plot).green, 0.0001, "本命缺木时不能产生绿色木轨")
        snapshot("16-本命木为空")
        tap(skyControl("shape.sky.year", ["流年"]))
        XCTAssertTrue(nativeChannel("天干").waitForExistence(timeout: 40))
        revealYearSlider()
        let year = Calendar(identifier: .gregorian).component(.year, from: Date())
        let clock = app.staticTexts["shape.time"]
        let span = CGFloat(year - 1990)
        let slider = app.sliders["shape.year"]
        // Drag from the current-year thumb. Tiny repeat adjust() calls move at least
        // one gesture threshold on compact screens, skipping past both wood years.
        let inset = 18 / slider.frame.width
        let position = inset + CGFloat(2005.5 - 1990) / span * (1 - 2 * inset)
        let start = slider.coordinate(withNormalizedOffset: CGVector(dx: 1 - inset, dy: 0.5))
        let target = slider.coordinate(withNormalizedOffset: CGVector(dx: position, dy: 0.5))
        start.press(forDuration: 0.15, thenDragTo: target)
        let woodFlow = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let y = Int(clock.label.prefix(4)), (2005...2006).contains(y) else { return false }
            return self.nativeChannel("天干").label.contains("木") && self.app.buttons["shape.ask"].isEnabled
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [woodFlow], timeout: 25), .completed, clock.label)
        tap(nativeChannel("天干"))
        XCTAssertTrue(caption.label.contains("本命四柱及藏干均未见木"), caption.label)
        expandSkyIfNeeded()
        snapshot("16-真缺木与木流年")
        tap(skyControl("shape.sky.natal", ["本命","只看本命"]))
        XCTAssertTrue(caption.label.contains("本命四柱及藏干均未见木"), caption.label)
        XCTAssertLessThan(try orbitPixels(plot).green, 0.0001)
    }

    private func startStaticSky(_ mode: String = "known") {
        // Keep the camera and clock fixed for pixel comparisons only.
        app.launchEnvironment["GUIGUI_STILL_SKY"] = "1"
        launchStreamFixture(birthMode: mode)
        let entry = app.buttons["home.shape"]
        tap(entry)
        if !app.buttons["shape.back"].waitForExistence(timeout: 4), entry.exists {
            entry.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(skyControl("shape.natal.core", ["中央生辰核，查看五行合轨"]).waitForExistence(timeout: 70))
    }

    private func assertSkyFrames(_ elements: [XCUIElement], _ frames: [CGRect],
                                 file: StaticString = #filePath, line: UInt = #line) {
        for (element, frame) in zip(elements, frames) {
            let current = element.frame
            for (actual, expected) in [(current.minX,frame.minX),(current.minY,frame.minY),
                                       (current.width,frame.width),(current.height,frame.height)] {
                XCTAssertEqual(actual, expected, accuracy: 1.5, element.label, file: file, line: line)
            }
        }
    }

    func testSkyTiltedElementAndCompactControls() {
        startStaticSky()
        let toggle = app.buttons["shape.sky.toggle"]
        XCTAssertLessThan(app.buttons["shape.back"].frame.maxX, toggle.frame.minX)
        XCTAssertLessThan(toggle.frame.maxX, app.buttons["shape.ask"].frame.minX)
        let inspector = app.scrollViews["shape.inspector"]
        let bottom = inspector.frame.intersection(app.frame).maxY
        let branch = birthCell("年柱地支")
        XCTAssertTrue(branch.waitForExistence(timeout: 15))
        XCTAssertLessThanOrEqual(branch.frame.maxY, bottom + 1)

        let plot = app.webViews.images.firstMatch
        let start = plot.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.25))
        start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 135)))
        let fire = skyControl("shape.natal.fire", ["火，查看三维分轨"])
        snapshot("俯仰-火字与中央核")
        // Tap the lower, labeled part of the node, where it used to overlap the central button.
        fire.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.76)).tap()
        XCTAssertTrue(skyControl("shape.natal.overview", ["返回总览"]).waitForExistence(timeout: 8))
        XCTAssertTrue(plot.label.contains("火行分轨"), plot.label)
        tap(skyControl("shape.sky.month", ["流月"]))
        XCTAssertTrue(nativeChannel("地支").waitForExistence(timeout: 35))
        let slider = app.sliders["shape.year"]
        XCTAssertTrue(slider.isHittable)
        XCTAssertLessThanOrEqual(slider.frame.maxY, bottom + 1)
        XCTAssertTrue(app.buttons["shape.locate"].isHittable)
        snapshot("流月-五行详情与时间")
        tap(toggle)
        waitForReadingArea()
        snapshot("流月-收图阅读")
        revealYearSlider()
        XCTAssertTrue(slider.isHittable && app.buttons["shape.locate"].isHittable)
        tap(toggle)
        waitForExpandedSky()
        XCTAssertTrue(slider.isHittable && nativeChannel("地支").isHittable)
    }

    func testSkyOverviewDraggingAndReadingInspector() throws {
        startStaticSky()
        tap(skyControl("shape.sky.year", ["流年"]))
        XCTAssertTrue(nativeChannel("地支").waitForExistence(timeout: 40))
        tap(nativeChannel("地支"))
        let wood = skyControl("shape.natal.wood", ["木，查看三维分轨"])
        let core = skyControl("shape.natal.core", ["中央生辰核，查看五行合轨"])
        let plot = app.webViews.images.firstMatch
        let toolbar = skyControl("shape.natal.reset", ["复位视角", "重置视角"])
        let fixed = [app.webViews.firstMatch, plot, toolbar, app.buttons["shape.back"]]
        let geometry = fixed.map(\.frame)
        let outer = [wood, skyControl("shape.natal.fire", ["火，查看三维分轨"]),
                     skyControl("shape.natal.water", ["水，查看三维分轨"])]
        let starts = outer.map(\.frame)
        let center = wood.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = center.withOffset(CGVector(dx: 64, dy: -74))
        center.press(forDuration: 0.08, thenDragTo: end)
        XCTAssertTrue(wood.exists && core.exists, "从五行节点起拖应留在总览")
        let shifted = zip(outer, starts).map { item, start in
            hypot(item.frame.midX - start.midX, item.frame.midY - start.midY)
        }
        XCTAssertTrue(shifted.allSatisfy { $0 > 4 }, "木、火、水三个不同节点应随整张星图转动：\(shifted)")
        XCTAssertTrue(app.staticTexts["shape.reading.title"].label.contains("流年"))
        snapshot("手势-流年地支总览已旋转")
        assertSkyFrames(fixed, geometry)
        let beforeBackgroundDrag = try SkyRaster(plot)
        let blank = plot.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.68))
        blank.press(forDuration: 0.08, thenDragTo: blank.withOffset(CGVector(dx: 0, dy: -96)))
        let afterBackgroundDrag = try SkyRaster(plot)
        XCTAssertGreaterThan(afterBackgroundDrag.difference(from: beforeBackgroundDrag), 0.012)
        assertSkyFrames(fixed, geometry)
        XCTAssertEqual(app.buttons["shape.sky.toggle"].label, "收起动力核", "图内上滑只应转动视角")

        func meanOrbitRadius() -> CGFloat {
            let c = core.frame
            return outer.reduce(0) { $0 + hypot($1.frame.midX-c.midX, $1.frame.midY-c.midY) } / CGFloat(outer.count)
        }
        let radius = meanOrbitRadius()
        plot.pinch(withScale: 1.35, velocity: 1.2)
        let expanded = meanOrbitRadius()
        XCTAssertGreaterThan(expanded, 1.08 * radius, "总览缩放应改变五行节点到中央核的距离")
        assertSkyFrames(fixed, geometry)
        plot.pinch(withScale: 0.72, velocity: -1.2)
        let contracted = meanOrbitRadius()
        XCTAssertLessThan(contracted, 0.93 * expanded)
        XCTAssertTrue(nativeChannel("地支").isSelected)
        assertSkyFrames(fixed, geometry)
        print("SkyOverviewRadius \(radius) \(expanded) \(contracted)")

        let inspector = app.scrollViews["shape.inspector"]
        let oldHeight = inspector.frame.height
        let rotatedPositions = outer.map(\.frame)
        inspector.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.76)).press(forDuration: 0.10,
            thenDragTo: inspector.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.24)))
        waitForReadingArea()
        XCTAssertGreaterThan(inspector.frame.height, oldHeight * 2)
        XCTAssertTrue(nativeChannel("地支").isSelected)
        XCTAssertTrue(app.sliders["shape.year"].isHittable)
        snapshot("手势-收起流年保留地支")
        let pull = inspector.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.44))
        pull.press(forDuration: 0.1, thenDragTo: pull.withOffset(CGVector(dx: 0, dy: 120)))
        XCTAssertEqual(app.buttons["shape.sky.toggle"].label, "收起动力核")
        waitForExpandedSky()
        assertSkyFrames(fixed, geometry)
        assertSkyFrames(outer, rotatedPositions)
        tap(wood)
        XCTAssertTrue(skyControl("shape.natal.overview", ["返回总览"]).waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["shape.reading.title"].label.contains("木"))
        tap(app.buttons["shape.ask"])
        let cardText = app.staticTexts.matching(NSPredicate(format:
            "identifier == %@ AND label CONTAINS %@ AND label CONTAINS %@", "chat.shape.attachment", "流年", "地支")).firstMatch
        XCTAssertTrue(cardText.waitForExistence(timeout: 8), "选中流年地支的图仍可带入聊天")
        XCTAssertTrue(app.buttons["移除星图引用"].exists)
        print("SkyOverview nodeMovement=\(shifted) backgroundPixelChange=\(afterBackgroundDrag.difference(from: beforeBackgroundDrag))")
    }

    func testSkyDetailPinchRotateAndResumeAfterInterruption() throws {
        startStaticSky()
        tap(skyControl("shape.natal.core", ["中央生辰核，查看五行合轨"]))
        let plot = app.webViews.images.firstMatch
        let reset = skyControl("shape.natal.reset", ["复位视角","重置视角"])
        let fixed = [app.webViews.firstMatch, plot, skyControl("shape.sky.year", ["流年"]), reset, app.buttons["shape.back"]]
        let frames = fixed.map(\.frame)
        tap(reset)
        let zoomOut = skyControl("shape.natal.zoomOut", ["缩小轨迹"])
        for _ in 0..<4 { tap(zoomOut) }
        Thread.sleep(forTimeInterval: 1.5)
        let seed = try SkyRaster(plot)
        let stable = try SkyRaster(plot)
        XCTAssertLessThan(stable.difference(from: seed), 0.002)
        plot.pinch(withScale: 1.6, velocity: 1.4)
        assertSkyFrames(fixed, frames)
        let larger = try SkyRaster(plot)
        print("SkyPinch before=\(seed.radius) larger=\(larger.radius) angle=\(larger.angularDifference(from: seed))")
        XCTAssertGreaterThan(larger.radius, seed.radius * 1.10, "张开双指应放大粒子轨迹")
        plot.pinch(withScale: 0.40, velocity: -1.6)
        assertSkyFrames(fixed, frames)
        var smaller = try SkyRaster(plot)
        XCTAssertLessThan(smaller.radius, larger.radius * 0.90, "合拢双指应缩小粒子轨迹")
        // At the same zoom limit the static projections should coincide. At different scales
        // the screen clips different outer particles, which biases an angular histogram.
        for _ in 0..<2 where abs(smaller.radius-seed.radius) > 0.5 {
            plot.pinch(withScale: 0.40, velocity: -1.6)
            smaller = try SkyRaster(plot)
        }
        let roundTrip = smaller.difference(from: seed)
        print("SkyRoundTrip before=\(seed.radius) returned=\(smaller.radius) changed=\(roundTrip) angle=\(smaller.angularDifference(from: seed))")
        XCTAssertEqual(smaller.radius, seed.radius, accuracy: 0.75)
        XCTAssertLessThan(roundTrip, 0.003, "缩放回同一尺度时，轨迹应仍是原视角")
        let finger = plot.coordinate(withNormalizedOffset: CGVector(dx: 0.32, dy: 0.43))
        finger.press(forDuration: 0.08, thenDragTo: finger.withOffset(CGVector(dx: 100, dy: 82)))
        let rotated = try SkyRaster(plot)
        XCTAssertGreaterThan(rotated.difference(from: smaller), 0.016, "双指结束后应可直接单指旋转")
        assertSkyFrames(fixed, frames)
        snapshot("手势-双指缩放后单指旋转")

        let port = ProcessInfo.processInfo.environment["GUIGUI_SIMULATOR_CONTACT_PORT"].flatMap(UInt16.init)
        func signalContact(_ path: String) {
            guard let port else { return }
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/\(path)")!)
            request.httpMethod = "POST"
            let confirmed = expectation(description: "Simulator contact " + path)
            URLSession.shared.dataTask(with: request) { _, response, error in
                XCTAssertNil(error)
                XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
                confirmed.fulfill()
            }.resume()
            wait(for: [confirmed], timeout: 10)
        }
        // When a contact fixture is attached, it holds and moves a real touch until the app is in the background.
        signalContact("hold/\(Int(plot.frame.midX))/\(Int(plot.frame.midY))")
        XCUIDevice.shared.press(.home)
        let background = app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended
        signalContact("release")
        XCTAssertTrue(background, "系统 Home 手势应令星图离开前台")
        app.activate()
        XCTAssertTrue(reset.waitForExistence(timeout: 12))
        let returned = try SkyRaster(plot)
        assertSkyFrames(fixed, frames)
        let next = plot.coordinate(withNormalizedOffset: CGVector(dx: 0.60, dy: 0.56))
        next.press(forDuration: 0.08, thenDragTo: next.withOffset(CGVector(dx: -86, dy: 52)))
        let resumed = try SkyRaster(plot)
        XCTAssertGreaterThan(resumed.difference(from: returned), 0.016, "中断返回后第一个单指手势应立即生效")
        assertSkyFrames(fixed, frames)
        print("SkyGesture smaller=\(smaller.radius) rotation=\(rotated.difference(from: smaller)) resume=\(resumed.difference(from: returned))")
        snapshot("手势-中断恢复后可旋转")
    }
}
#endif

#if GUIGUI_STREAM_TEST && targetEnvironment(simulator)
extension GuiguiFlowUITests {
    private var impressionInput: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "impression.input").firstMatch
    }

    private func openImpressionsFromSettings() {
        tap(app.buttons["home.settings"])
        let entry = app.buttons["settings.impressions"]
        let bar = app.navigationBars.firstMatch
        // A fast swipe on SE can leave a hittable row behind the collapsing navigation bar.
        func fullyVisible() -> Bool {
            guard entry.exists && entry.isHittable else { return false }
            let row = entry.frame
            return app.frame.contains(row) && row.minY >= bar.frame.maxY
        }
        _ = entry.waitForExistence(timeout: 2)
        for _ in 0..<6 {
            if fullyVisible() { break }
            let above = entry.exists && entry.frame.minY < bar.frame.maxY
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: above ? 0.48 : 0.76))
            let delta = app.frame.height * (above ? 0.25 : -0.29)
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: delta)),
                        withVelocity: .slow, thenHoldForDuration: 0.25)
        }
        XCTAssertTrue(entry.exists && entry.isHittable)
        XCTAssertTrue(fullyVisible(), "印象入口应整行露在导航栏下方")
        entry.tap()
        XCTAssertTrue(app.buttons["impression.close"].waitForExistence(timeout: 5))
    }

    private func closeImpressions(fromSettings: Bool = false) {
        let close = app.buttons["impression.close"]
        tap(close)
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        if fromSettings { closeSettings() }
        XCTAssertTrue(app.buttons["home.settings"].waitForExistence(timeout: 5))
    }

    private func checkImpressionQuestion(_ text: String) {
        let question = app.staticTexts["impression.question"]
        XCTAssertTrue(question.waitForExistence(timeout: 6))
        XCTAssertEqual(question.label, text)
        for index in 0..<3 {
            XCTAssertTrue(app.buttons["impression.choice.\(index)"].exists)
        }
        // Free text must already be part of the question, without choosing "other".
        XCTAssertTrue(impressionInput.exists)
        XCTAssertTrue(app.buttons["impression.send"].exists)
        XCTAssertFalse(app.buttons["impression.send"].isEnabled)
    }

    func testImpressionsChatInvitationQuoteAndDraft() {
        launchStreamFixture(birthMode: "empty", impressions: true)
        let entry = app.buttons["impression.entry"]
        XCTAssertFalse(entry.exists)
        paste("今天又加班了。", into: editor)
        tap(app.buttons["chat.send"])
        XCTAssertTrue(app.staticTexts["如果能早点走，你想去哪儿？"].waitForExistence(timeout: 8))
        XCTAssertFalse(entry.exists)
        let original = "想去河边坐坐，自己待一会儿。"
        paste(original, into: editor)
        tap(app.buttons["chat.send"])
        let last = app.staticTexts["那就让手机在包里歇会儿，听听水声。"]
        waitUI("人理第二轮回答下出现一处邀请", timeout: 8) {
            last.exists && entry.isHittable && entry.frame.minY >= last.frame.maxY - 1
        }
        XCTAssertEqual(app.buttons.matching(identifier: "impression.entry").count, 1)
        snapshot("印象-对话邀请")
        let draft = "keep this draft"
        editor.tap(); editor.typeText(draft)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        waitUI("人理输入草稿后可以直接点邀请", timeout: 5) { entry.isHittable }
        snapshot("印象-人理键盘与邀请")
        tap(entry)
        checkImpressionQuestion("你说「今天好累」的时候，希望我怎么陪你？")
        XCTAssertTrue(app.staticTexts["我的一个猜想"].exists)
        let note = app.staticTexts["impression.note"]
        let thought = "我猜你想给自己留一段安静的时间，哪怕什么都不做，也不用急着回应谁。"
        XCTAssertEqual(note.label, thought)
        snapshot("印象-邀请进入首屏")
        tap(app.buttons["impression.source"])
        let quote = app.staticTexts["impression.quote"]
        XCTAssertTrue(quote.waitForExistence(timeout: 5))
        XCTAssertEqual(quote.label, "「" + original + "」")
        snapshot("印象-猜想与本人原话")
        tap(app.buttons["impression.confirm"])
        XCTAssertTrue(app.staticTexts["你确认过的"].waitForExistence(timeout: 5))
        closeImpressions()
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, draft)
        XCTAssertFalse(entry.exists)
        snapshot("印象-返回保留对话草稿")

        openImpressionsFromSettings()
        XCTAssertTrue(app.staticTexts["你确认过的"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["impression.question"].exists)
        tap(app.buttons["impression.edit"])
        let field = impressionInput
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, thought)
        field.tap(); field.typeKey("a", modifierFlags: .command); field.typeText("Quiet time")
        tap(app.buttons["impression.send"])
        waitUI("改写后显示自己的表述", timeout: 5) { note.exists && note.label == "Quiet time" }
        tap(app.buttons["impression.dismiss"])
        tap(app.alerts.buttons["不留这条"])
        XCTAssertTrue(note.waitForNonExistence(timeout: 5))
        closeImpressions(fromSettings: true)
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts[original].exists)
        XCTAssertEqual(editor.value as? String, draft)
        XCTAssertFalse(entry.exists)
    }

    func testImpressionsCustomRetryPresetEditAndForget() {
        launchStreamFixture(birthMode: "empty", impressions: true)
        openImpressionsFromSettings()
        checkImpressionQuestion("你说「今天好累」的时候，希望我怎么陪你？")
        let input = impressionInput
        let send = app.buttons["impression.send"]
        waitUI("题卡直接显示自填框", timeout: 5) { input.isHittable }
        snapshot("印象-首题与自填框")
        let custom = "Let me finish first"
        input.tap(); input.typeText(custom)
        let keyboard = app.keyboards.firstMatch
        waitUI("键盘上方可直接发送自填内容", timeout: 5) {
            keyboard.exists && send.isEnabled && send.isHittable && input.isHittable
                && max(send.frame.maxY, input.frame.maxY) <= keyboard.frame.minY + 1
        }
        snapshot("印象-带键盘自填")
        // The Chinese candidate row can cover a hittable button above the keyboard's key rows.
        let candidates = app.otherElements["SystemInputAssistantView"].firstMatch
        let top = candidates.exists && !candidates.frame.isEmpty
            ? min(candidates.frame.minY, keyboard.frame.minY) : keyboard.frame.minY
        let bottom = max(send.frame.maxY, input.frame.maxY)
        print("Impression input \(input.frame), send \(send.frame), keyboard \(keyboard.frame), visible top \(top)")
        signalFixture("impression-test/fail-answer")
        tap(send)
        XCTAssertTrue(app.staticTexts["impression.error"].waitForExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, custom)
        snapshot("印象-保存失败保留自填")
        signalFixture("impression-test/answers", answers: [:])
        tap(send)
        let next = app.buttons["impression.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["impression.feedback"].label, "这句就照你写的留着，随时可以改。")
        XCTAssertFalse(app.staticTexts["impression.question"].exists)
        XCTAssertFalse(app.staticTexts["impression.error"].exists)
        signalFixture("impression-test/answers", answers: ["company": custom])
        tap(next)
        checkImpressionQuestion("有件事咱们没聊完。下次见面，你希望我怎么做？")
        let preset = "给我留个续聊的入口"
        XCTAssertTrue(app.buttons["impression.choice.1"].label.contains(preset))
        tap(app.buttons["impression.choice.1"])
        let followup = app.buttons["impression.answer.followup"]
        XCTAssertTrue(followup.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["impression.feedback"].label, "好，你点了「接着聊」，咱们再继续。")
        XCTAssertFalse(next.exists)
        snapshot("印象-第二题反馈与两条回答")
        signalFixture("impression-test/answers", answers: ["company": custom, "followup": preset])
        closeImpressions(fromSettings: true)

        openImpressionsFromSettings()
        XCTAssertTrue(followup.waitForExistence(timeout: 5))
        XCTAssertTrue(followup.label.contains(preset))
        XCTAssertFalse(app.staticTexts["impression.question"].exists)
        XCTAssertFalse(app.buttons["impression.resume"].exists)
        tap(followup)
        XCTAssertTrue(app.buttons["impression.choice.1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["impression.choice.1"].isSelected)
        tap(app.buttons["impression.choice.0"])
        waitUI("编辑已有回答，不再多问一题", timeout: 5) {
            followup.exists && followup.label.contains("等我自己提")
        }
        signalFixture("impression-test/answers", answers: ["company": custom, "followup": "等我自己提"])
        tap(followup)
        tap(app.buttons["impression.forget"])
        tap(app.alerts.buttons["忘掉这条"])
        XCTAssertTrue(app.buttons["impression.forget"].waitForNonExistence(timeout: 5))
        let company = app.buttons["impression.answer.company"]
        XCTAssertTrue(company.waitForExistence(timeout: 5))
        XCTAssertTrue(company.label.contains(custom))
        XCTAssertFalse(followup.exists)
        signalFixture("impression-test/answers", answers: ["company": custom])
        closeImpressions(fromSettings: true)
        openImpressionsFromSettings()
        XCTAssertTrue(company.waitForExistence(timeout: 5))
        XCTAssertFalse(followup.exists)
        XCTAssertFalse(app.buttons["impression.resume"].exists)
        XCTAssertFalse(app.staticTexts["impression.question"].exists)
        snapshot("印象-忘掉后重开")
        // Finish testing retry and persistence even if the candidate row covered part of the send button.
        XCTAssertLessThanOrEqual(bottom, top + 1, "自填框和发送按钮应完整露在候选栏上方，见「印象-带键盘自填」")
    }

    func testImpressionsUnsentReplySurvivesMidnight() {
        launchStreamFixture(birthMode: "empty", impressions: true)
        openImpressionsFromSettings()
        checkImpressionQuestion("你说「今天好累」的时候，希望我怎么陪你？")
        let original = "Let me finish first"
        impressionInput.tap()
        impressionInput.typeText(original)
        signalFixture("impression-test/tomorrow")
        tap(app.buttons["impression.send"])
        let unsent = app.staticTexts["impression.unsent"]
        XCTAssertTrue(unsent.waitForExistence(timeout: 8))
        XCTAssertEqual(unsent.label, original)
        XCTAssertNotEqual(impressionInput.value as? String, original)
        signalFixture("impression-test/answers", answers: [:])
        snapshot("印象-跨日未发送原文")
        tap(app.buttons["impression.unsent.clear"])
        XCTAssertTrue(unsent.waitForNonExistence(timeout: 5))
        checkImpressionQuestion("有件事咱们没聊完。下次见面，你希望我怎么做？")
        closeImpressions(fromSettings: true)
    }

    func testImpressionsSkipStopAndReopenNextDay() {
        launchStreamFixture(birthMode: "empty", impressions: true)
        openImpressionsFromSettings()
        checkImpressionQuestion("你说「今天好累」的时候，希望我怎么陪你？")
        tap(app.buttons["impression.skip"])
        let resume = app.buttons["impression.resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["impression.question"].exists)
        closeImpressions(fromSettings: true)
        openImpressionsFromSettings()
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["impression.question"].exists)
        tap(resume)
        checkImpressionQuestion("有件事咱们没聊完。下次见面，你希望我怎么做？")
        tap(app.buttons["impression.stop"])
        let finished = app.staticTexts["今天就聊到这里。"]
        XCTAssertTrue(finished.waitForExistence(timeout: 5))
        closeImpressions(fromSettings: true)
        openImpressionsFromSettings()
        XCTAssertTrue(finished.waitForExistence(timeout: 5))
        XCTAssertFalse(resume.exists)
        XCTAssertFalse(app.staticTexts["impression.question"].exists)
        closeImpressions(fromSettings: true)
        signalFixture("impression-test/tomorrow")
        openImpressionsFromSettings()
        checkImpressionQuestion("今天推开家门，你最想看见什么？")
        signalFixture("impression-test/answers", answers: [:])
        snapshot("印象-次日新题")
    }

    func testSpiritBirthInvitationAndNameGalleryStayLocal() {
        launchStreamFixture(birthMode: "empty")
        let invite = app.buttons["home.spirit.birth"]
        let question = app.buttons["home.spirit.question"]
        let role = app.buttons["guigui.character"].firstMatch
        let chart = app.buttons["home.chartAction"]
        let first = app.buttons["home.question.0"]
        waitUI("缺生辰时，提示和姓名问题都能直接点开", timeout: 8) {
            invite.isHittable && question.isHittable && role.isHittable && chart.isHittable && first.isHittable
        }
        let name = role.label, initial = role.frame, original = first.label
        XCTAssertTrue(["蓁蓁", "依依", "夭夭", "烛红", "安如", "知春", "如霜", "小星", "潮生", "癸癸"].contains(name))
        XCTAssertEqual(invite.label, "填写你的真实生辰，找到你的专属小精灵哦～")
        XCTAssertEqual(question.label, "为什么你叫" + name)
        XCTAssertFalse(app.staticTexts["home.greeting"].exists)
        XCTAssertFalse(invite.frame.intersects(initial))
        XCTAssertFalse(question.frame.intersects(chart.frame))
        XCTAssertFalse(question.frame.intersects(first.frame))
        snapshot("GX64-缺生辰与姓名问题")
        tap(invite)
        XCTAssertTrue(app.buttons["profile.save"].waitForExistence(timeout: 6))
        tap(app.navigationBars.buttons["取消"])
        tap(question)
        let close = app.buttons["home.spirit.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 6))
        XCTAssertTrue(app.navigationBars["名字的由来"].exists || app.navigationBars.staticTexts["名字的由来"].exists)
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 6))
        snapshot("GX64-名字的由来")
        tap(close)
        waitUI("关闭图鉴后恢复同一只精灵", timeout: 6) {
            invite.isHittable && question.isHittable && role.isHittable
        }
        XCTAssertEqual(role.label, name)
        XCTAssertEqual(role.frame, initial)
        XCTAssertEqual(first.label, original)
        XCTAssertFalse(app.buttons["home.resume"].exists)
        tap(first)
        XCTAssertTrue(app.staticTexts["收到完整回答：" + original].waitForExistence(timeout: 8))
        tap(app.buttons["home.history"])
        tap(app.buttons["history.new"])
        waitUI("换题后姓名问题仍常驻", timeout: 6) {
            question.isHittable && first.isHittable && invite.isHittable
        }
        XCTAssertNotEqual(first.label, original)
        XCTAssertEqual(question.label, "为什么你叫" + name)
    }

    func testBlankRenliDraftKeepsGreetingAndQuickQuestionWithoutErasingSpaces() {
        launchStreamFixture(birthMode: "empty")
        let greeting = app.buttons["home.spirit.birth"]
        let role = app.buttons["guigui.character"].firstMatch
        let first = app.buttons["home.question.0"]
        waitUI("生辰提示和精灵就绪", timeout: 5) { greeting.isHittable && role.isHittable }
        let initial = role.frame
        editor.tap()
        editor.typeText(" ")
        XCTAssertFalse(app.buttons["chat.send"].isEnabled)
        XCTAssertTrue(greeting.isHittable)
        XCTAssertFalse(app.buttons["home.spirit.question"].exists)
        tap(app.buttons["home.history"])
        tap(app.buttons["完成"])
        waitUI("收键盘后保留生辰提示", timeout: 5) { greeting.isHittable && role.isHittable && first.isHittable }
        XCTAssertEqual(role.frame, initial)
        XCTAssertEqual(editor.value as? String, " ")
        let title = first.label
        tap(first)
        XCTAssertTrue(app.staticTexts["收到完整回答：" + title].waitForExistence(timeout: 8))
        XCTAssertEqual(editor.value as? String, " ")
    }

    func testBlankLinesRestoreRenliLayoutAndRemainEditable() {
        launchStreamFixture(birthMode: "empty")
        let role = app.buttons["guigui.character"].firstMatch
        let first = app.buttons["home.question.0"]
        let second = app.buttons["home.question.1"]
        let send = app.buttons["chat.send"]
        waitUI("人理空态就绪", timeout: 6) { role.isHittable && first.isHittable && second.isHittable }
        let originalRole = role.frame, originalQuestion = first.frame, originalSecond = second.frame
        let originalInput = editor.frame, originalSend = send.frame
        let blank = "　 \n "
        paste(blank, into: editor)
        XCTAssertFalse(send.isEnabled)
        tap(app.buttons["home.history"])
        tap(app.buttons["完成"])
        waitUI("收键盘后快问和原角色可点", timeout: 6) { first.isHittable && second.isHittable && role.isHittable }
        XCTAssertEqual(role.frame, originalRole)
        XCTAssertEqual(first.frame, originalQuestion)
        XCTAssertEqual(second.frame, originalSecond)
        XCTAssertEqual(send.frame, originalSend)
        // At AX5 the text bounds inset by 0.5 pt per edge when the placeholder disappears.
        let input = editor.frame
        XCTAssertEqual(input.minY, originalInput.minY, accuracy: 0.5)
        XCTAssertEqual(input.maxY, originalInput.maxY, accuracy: 0.5)
        XCTAssertEqual(editor.value as? String, blank)
        editor.tap()
        waitUI("重新编辑时保留空白和换行", timeout: 6) {
            self.editor.frame.height > originalInput.height && self.matchesInput(self.editor, blank)
        }
    }

    func testImpressionsHomeKeepsThreeDayQuickQuestions() {
        launchStreamFixture(birthMode: "empty", impressions: true)
        let role = app.buttons["guigui.character"].firstMatch
        let greeting = app.buttons["home.spirit.birth"]
        XCTAssertTrue(greeting.waitForExistence(timeout: 5))
        if greeting.frame.height <= 44 {
            XCTAssertFalse(app.scrollViews["home.greeting.scroll"].exists)
        }
        let initial = role.frame
        XCTAssertGreaterThan(initial.width, 44)
        openImpressionsFromSettings()
        tap(app.buttons["impression.choice.0"])
        XCTAssertTrue(app.buttons["impression.next"].waitForExistence(timeout: 5))
        closeImpressions(fromSettings: true)
        let entry = app.buttons["impression.entry"]
        let first = app.buttons["home.question.0"]
        let second = app.buttons["home.question.1"]
        waitUI("人理空态入口与两条快问都可点", timeout: 6) {
            entry.isHittable && first.isHittable && second.isHittable
        }
        XCTAssertTrue(greeting.isHittable)
        XCTAssertEqual(greeting.label, "填写你的真实生辰，找到你的专属小精灵哦～")
        XCTAssertFalse(app.staticTexts["impression.greeting"].exists)
        XCTAssertTrue(app.buttons["home.spirit.question"].isHittable)
        let returned = role.frame
        XCTAssertEqual(returned.midX, initial.midX, accuracy: 0.5)
        XCTAssertEqual(returned.maxY, initial.maxY, accuracy: 0.5)
        XCTAssertEqual(returned.width, initial.width, accuracy: 0.5)
        XCTAssertEqual(returned.height, initial.height, accuracy: 0.5)
        XCTAssertFalse(entry.frame.intersects(first.frame))
        XCTAssertFalse(entry.frame.intersects(second.frame))
        XCTAssertEqual(first.label, "八字里的日主怎么看？")
        XCTAssertEqual(second.label, "大运和流年有什么区别？")
        snapshot("印象-人理入口与三日快问")
        tap(first)
        XCTAssertTrue(app.staticTexts["收到完整回答：八字里的日主怎么看？"].waitForExistence(timeout: 8))
        tap(app.buttons["home.history"])
        tap(app.buttons["history.new"])
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(first.label, "下班后怎么让自己松口气？")
        tap(entry)
        XCTAssertTrue(app.buttons["impression.resume"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["impression.question"].exists)
        closeImpressions()
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(first.label, "下班后怎么让自己松口气？")
        XCTAssertEqual(second.label, "大运和流年有什么区别？")
        tap(second)
        XCTAssertTrue(app.staticTexts["收到完整回答：大运和流年有什么区别？"].waitForExistence(timeout: 8))
        signalFixture("suggestions/check")
        signalFixture("impression-test/answers", answers: ["company": "先听我讲完"])
    }

    func testImpressionsUnavailableKeepsOriginalChat() {
        launchStreamFixture(birthMode: "empty", impressions: true)
        signalFixture("impression-test/unavailable")
        tap(app.buttons["home.question.0"])
        let first = app.staticTexts["收到完整回答：八字里的日主怎么看？"]
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["impression.entry"].exists)
        openImpressionsFromSettings()
        let issue = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "暂时没能打开")).firstMatch
        XCTAssertTrue(issue.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["impression.question"].exists)
        closeImpressions(fromSettings: true)
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        paste("今天又加班了。", into: editor)
        tap(app.buttons["chat.send"])
        XCTAssertTrue(app.staticTexts["如果能早点走，你想去哪儿？"].waitForExistence(timeout: 8))
        XCTAssertTrue(first.exists)
        XCTAssertFalse(app.buttons["impression.entry"].exists)
    }
}
#endif

#if GUIGUI_STREAM_TEST && targetEnvironment(simulator)
extension GuiguiFlowUITests {
    func testPullCompanionFromConversationAndReturn() {
        launchStreamFixture(birthMode: "empty", observeCompanion: true)
        signalFixture("history/seed")
        tap(app.buttons["home.history"])
        tap(app.buttons["history.open.older"])
        let input = app.descendants(matching: .any).matching(identifier: "chat.input").firstMatch
        input.tap(); input.typeText("history followup")
        tap(app.buttons["chat.send"])
        let reply = app.staticTexts["收到完整回答：history followup"].firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 15))

        let avatars = app.buttons.matching(identifier: "chat.latest.character")
        let avatar = avatars.firstMatch
        let role = app.buttons["guigui.character"].firstMatch
        XCTAssertEqual(avatars.count, 1)
        if !role.waitForNonExistence(timeout: 2) {
            print("GX33[collapsed] role=\(role.frame) hittable=\(role.isHittable) avatar=\(avatar.frame)")
            let previous = continueAfterFailure
            continueAfterFailure = true
            XCTFail("人理回复完成后无障碍树仍有另一个角色")
            continueAfterFailure = previous
        }
        XCTAssertTrue(avatar.isHittable)
        let compact = avatar.frame
        XCTAssertLessThanOrEqual(compact.maxX, reply.frame.minX)
        XCTAssertTrue(compact.minY < reply.frame.maxY && compact.maxY > reply.frame.minY)
        snapshot("人理-只有最新回复左侧有头像")
        tap(avatar)
        let open = app.buttons["home.companion.expand"], close = app.buttons["home.companion.close"]
        XCTAssertTrue(open.isHittable)
        input.tap(); input.typeText("keep my draft")
        let grip = avatar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let distance = min(180, app.frame.maxY - avatar.frame.midY - 10)
        XCTAssertGreaterThan(distance, 45)
        grip.press(forDuration: 0.10, thenDragTo: grip.withOffset(CGVector(dx: 4, dy: distance)))
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        let expanded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in role.frame.height > compact.height * 1.8 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expanded], timeout: 5), .completed)
        // Tap the part of the screen occupied by the composer when collapsed.
        // The keyboard must remain dismissed and the interaction stage stay open.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.26, dy: 0.94)).tap()
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        XCTAssertTrue(close.isHittable)
        snapshot("问答后下拉-人物互动大屏")
        tap(close)
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, "keep my draft")
        XCTAssertTrue(reply.exists)

        let transcript = app.scrollViews.firstMatch
        XCTAssertTrue(transcript.exists)
        transcript.swipeDown()
        XCTAssertTrue(open.exists && !close.exists, "正文下滑应只滚动原对话")
        let answers = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat.answer."))
        let anchor = answers.allElementsBoundByIndex.first { $0.isHittable && $0.frame.midY < transcript.frame.maxY - 40 }
        XCTAssertNotNil(anchor)
        guard let anchor else { return }
        let oldY = anchor.frame.midY
        XCTAssertTrue(open.isHittable)
        tap(open)
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        let push = role.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        push.press(forDuration: 0.12, thenDragTo: push.withOffset(CGVector(dx: 0, dy: -216)))
        XCTAssertTrue(close.isHittable, "精灵上的上滑只引导视线")
        let outside = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: role.frame.minX / 2, dy: role.frame.midY))
        XCTAssertFalse(role.frame.contains(outside.screenPoint))
        outside.press(forDuration: 0.12, thenDragTo: outside.withOffset(CGVector(dx: 0, dy: -150)))
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        XCTAssertEqual(anchor.frame.midY, oldY, accuracy: 2, "返回后保留阅读位置")
        signalFixture("companion/check")
        XCTAssertEqual(input.value as? String, "keep my draft")
        snapshot("收回人物大屏-保留原对话和草稿")
        let latest = app.buttons["chat.latest"]
        XCTAssertTrue(latest.isHittable)
        let viewport = transcript.frame
        let button = latest.frame
        let overlap = button.intersection(viewport)
        let area = overlap.isNull ? 0 : overlap.width * overlap.height
        print("GX33[latest] button=\(button) viewport=\(viewport) gap=\(button.minY - viewport.maxY) area=\(area)")
        // Equal edges can differ by a few floating-point units on a 3x display.
        XCTAssertEqual(area, 0, accuracy: 1e-7, "回到最新不能遮住正在阅读的消息")
        XCTAssertFalse(latest.frame.intersects(app.buttons["home.history"].frame))
        tap(latest)
        XCTAssertTrue(reply.isHittable)
        XCTAssertEqual(input.value as? String, "keep my draft")
        snapshot("人理-点回到最新后定位原答")
        tap(app.buttons["home.settings"])
        XCTAssertTrue(app.buttons["完成"].firstMatch.waitForExistence(timeout: 5))
    }
}
#endif

#if GUIGUI_STREAM_TEST && targetEnvironment(simulator)
extension GuiguiFlowUITests {
    private func control(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func checkRenliHome(file: StaticString = #filePath, line: UInt = #line) {
        let greeting = control("home.greeting")
        let role = app.buttons["guigui.character"]
        let quick = app.buttons["home.question.0"]
        waitUI("回到可操作的人理首页", timeout: 10, file: file, line: line) {
            greeting.exists && role.isHittable && quick.isHittable && self.editor.isHittable
                && self.app.buttons["home.pulse"].isHittable && self.app.buttons["home.pair"].isHittable
        }
        XCTAssertFalse(readerClose.exists, file: file, line: line)
        XCTAssertFalse(role.frame.intersects(greeting.frame), file: file, line: line)
        XCTAssertLessThanOrEqual(quick.frame.maxY, editor.frame.minY + 1, file: file, line: line)
    }

    private func horizontalPan(x: CGFloat, y: CGFloat, by dx: CGFloat) {
        let source = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
        print("GX49 pan", x, y, dx)
        source.press(forDuration: 0.08, thenDragTo: source.withOffset(CGVector(dx: dx, dy: 0)),
                     withVelocity: .default, thenHoldForDuration: 0.12)
    }

    func testOnlyCurrentPageExposesNavigation() {
        launchStreamFixture(birthMode: "known")
        func verify(_ visible: [String], hidden: [String]) {
            for id in visible {
                let items = app.buttons.matching(identifier: id)
                XCTAssertEqual(items.count, 1, "只能读到当前页的 " + id)
                XCTAssertTrue(items.firstMatch.isHittable, id)
            }
            for id in hidden { XCTAssertFalse(app.buttons[id].exists, "屏幕外仍能读到 " + id) }
        }
        let shared = ["home.settings", "home.birth", "home.shape"]
        let center = ["home.pulse", "home.pair", "home.history"]
        let pulse = ["pulse.home", "ripple.chat", "ripple.ask"]
        let pair = ["pair.home", "pair.add"]
        checkRenliHome()
        verify(shared + center, hidden: pulse + pair)
        openPulse()
        waitUI("动静载入") { self.app.buttons["ripple.ask"].isHittable }
        verify(shared + pulse, hidden: center + pair)
        tap(app.buttons["pulse.home"])
        checkRenliHome()
        tap(app.buttons["home.pair"])
        XCTAssertTrue(app.buttons["pair.home"].waitForExistence(timeout: 6))
        verify(pair, hidden: shared + center + pulse)
        tap(app.buttons["pair.home"])
        checkRenliHome()
        verify(shared + center, hidden: pulse + pair)
    }

    func testRenliCharacterPanAndTap() {
        launchStreamFixture(birthMode: "known", observeCompanion: true)
        checkRenliHome()
        let role = app.buttons["guigui.character"]
        let initial = role.frame
        XCTAssertFalse(app.buttons["home.spirit.birth"].exists)
        XCTAssertEqual(role.label, "蓁蓁")
        XCTAssertEqual(app.buttons["home.spirit.question"].label, "为什么你叫蓁蓁")
        snapshot("GX64-本人精灵")
        for direction: CGFloat in [1, -1] {
            horizontalPan(x: initial.midX, y: initial.midY, by: app.frame.width * 0.4 * direction)
            let back = app.buttons[direction > 0 ? "pulse.home" : "pair.home"]
            XCTAssertFalse(back.exists, "从精灵身上横拖不应翻页")
            checkRenliHome()
            snapshot(direction > 0 ? "GX64-精灵右拖" : "GX64-精灵左拖")
        }
        let origin = role.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        origin.press(forDuration: 0.12, thenDragTo: origin.withOffset(CGVector(dx: 0, dy: -120)))
        XCTAssertEqual(role.frame, initial)
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: initial.midX, dy: initial.midY)).tap()
        snapshot("GX64-原坐标点按")
        signalFixture("companion/tap")
    }

    func testRenliSlidesBothWaysAndKeepsCharacterTarget() {
        launchStreamFixture(birthMode: "known", observeCompanion: true)
        checkRenliHome()
        let role = app.buttons["guigui.character"]
        let initial = role.frame
        let width = app.frame.width
        print("GX49 role", initial, "bubble", control("home.greeting").frame, "editor", editor.frame)
        snapshot("GX49-人理")
        horizontalPan(x: width * 0.12, y: initial.midY, by: width * 0.4)
        XCTAssertTrue(app.buttons["pulse.home"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 12))
        waitUI("生辰核载入后可以提问", timeout: 10) { self.app.buttons["ripple.ask"].isHittable }
        snapshot("GX49-动静")
        let orbit = app.webViews.firstMatch
        // Drag the sphere itself, then turn the page from the empty area next to the calendar.
        orbit.swipeLeft()
        XCTAssertTrue(app.buttons["pulse.home"].isHittable)
        horizontalPan(x: width * 0.75, y: app.buttons["pulse.home"].frame.midY, by: -width * 0.4)
        checkRenliHome()
        horizontalPan(x: width * 0.88, y: initial.midY, by: -width * 0.4)
        XCTAssertTrue(app.buttons["pair.home"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["pair.add"].isHittable)
        snapshot("GX49-合盘待选")
        horizontalPan(x: width * 0.12, y: app.frame.midY, by: width * 0.4)
        checkRenliHome()
        horizontalPan(x: width * 0.12, y: initial.midY, by: width * 0.4)
        waitUI("再次右滑可以进入动静") { self.app.buttons["ripple.ask"].isHittable }
        snapshot("GX49-再次动静")
        tap(app.buttons["pulse.home"])
        checkRenliHome()
        tap(app.buttons["home.pair"])
        tap(app.buttons["pair.home"])
        checkRenliHome()
        XCTAssertEqual(role.frame, initial)
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: initial.midX, dy: initial.midY)).tap()
        snapshot("GX49-原坐标点按")
        signalFixture("companion/tap")
    }

    func testRenliBackResumesDraftAndHistoryOpensSelectedThread() {
        launchStreamFixture(birthMode: "known")
        signalFixture("history/mixed")
        sendInRenli("我想歇一会儿。")
        checkBrief("好，我在这儿。")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 4))
        snapshot("GX49-对话收键盘")
        tap(app.buttons["ripple.back"])
        checkRenliHome()
        snapshot("GX49-有对话回人理")
        let previous = app.staticTexts["好，我在这儿。"].firstMatch
        let stillPresent = !previous.waitForNonExistence(timeout: 3)
        if stillPresent {
            print("GX49 role prior answer", previous.identifier, previous.frame, previous.isHittable)
        }
        XCTAssertFalse(stillPresent, "回到首页后旧回合不能被读到")
        tap(app.buttons["home.resume"])
        checkBrief("好，我在这儿。")
        let draft = "unfinished draft"
        editor.tap()
        editor.typeText(draft)
        tap(app.buttons["home.history"])
        tap(app.buttons["history.home"])
        XCTAssertTrue(app.buttons["home.resume"].waitForExistence(timeout: 6))
        snapshot("GX49-有草稿回人理")
        XCTAssertEqual(editor.value as? String, draft)
        tap(app.buttons["home.resume"])
        checkBrief("好，我在这儿。")
        XCTAssertEqual(editor.value as? String, draft)
        tap(app.buttons["home.history"])
        tap(app.buttons["history.open.older"])
        let confirm = app.alerts.buttons["chat.switch.confirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        snapshot("GX49-切历史前确认")
        confirm.tap()
        XCTAssertTrue(app.buttons["history.open.older"].waitForNonExistence(timeout: 5))
        snapshot("GX49-指定历史")
        checkBrief("辛苦啦，歇一会儿吧。")
        XCTAssertNotEqual(editor.value as? String, draft)
        tap(app.buttons["home.settings"])
        tap(app.buttons["settings.home"])
        checkRenliHome()
        tap(app.buttons["home.resume"])
        checkBrief("辛苦啦，歇一会儿吧。")
        snapshot("GX49-接着聊指定历史")
    }
}
#endif

#if GUIGUI_STREAM_TEST && targetEnvironment(simulator)
extension GuiguiFlowUITests {
    // On a short screen the centre of a vertical swipe is the month wheel.
    // Scroll the form along its outer margin. Verify values again after choosing the location.
    private func revealPairField(_ item: XCUIElement, towardsTop: Bool = false,
                                 file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<12 {
            if item.exists && item.isHittable && item.frame.midY >= (towardsTop ? app.frame.height * 0.2 : 44) && item.frame.midY < app.frame.height - 44 { return }
            let a = app.coordinate(withNormalizedOffset: CGVector(dx: 0.028, dy: towardsTop ? 0.39 : 0.78))
            let b = app.coordinate(withNormalizedOffset: CGVector(dx: 0.028, dy: towardsTop ? 0.78 : 0.39))
            a.press(forDuration: 0.08, thenDragTo: b, withVelocity: .slow, thenHoldForDuration: 0.15)
        }
        XCTFail("滚动表单未到目标控件", file: file, line: line)
    }

    private func pairWheel(_ suffix: String) -> XCUIElement {
        app.pickerWheels.matching(NSPredicate(format: "value ENDSWITH %@", suffix)).firstMatch
    }

    private func checkPairBirthday() {
        let wheels = ["年", "月", "日"].map { pairWheel($0).value as? String }
        XCTAssertEqual(wheels, ["1996 年", "4 月", "20 日"])
    }

    private func setPairWheel(_ unit: String, _ value: String) {
        let wheel = pairWheel(unit)
        revealPairField(wheel)
        wheel.adjust(toPickerWheelValue: value)
        waitUI("滚轮停在" + value, timeout: 4) { wheel.value as? String == value }
    }

    private func setPairTime(_ hour: String) {
        revealPairField(app.switches["profile.hourKnown"].firstMatch)
        setSwitch("profile.hourKnown", enabled: true)
        setPairWheel("时", hour)
        setPairWheel("分", "05 分")
        XCTAssertEqual(pairWheel("时").value as? String, hour)
        XCTAssertEqual(pairWheel("分").value as? String, "05 分")
    }

    // All additions go through the public form. No app sandbox writes or preloaded people.
    private func addPairPerson(_ name: String, hour: String?) {
        tap(app.buttons["pair.add"])
        let field = control("pair.editor.name")
        paste(name, into: field)
        field.typeText("\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 4))
        snapshot("GX49-添加资料-" + (hour ?? "未知"))
        tap(app.buttons["农历"])
        XCTAssertTrue(control("profile.lunarYear").waitForExistence(timeout: 4))
        tap(app.buttons["公历"])
        setPairWheel("年", "1996 年")
        setPairWheel("月", "4 月")
        setPairWheel("日", "20 日")
        checkPairBirthday()
        snapshot("GX49-拨准日期-" + (hour ?? "未知"))
        if let hour {
            setPairTime(hour)
        } else {
            revealPairField(app.switches["profile.hourKnown"].firstMatch)
            setSwitch("profile.hourKnown", enabled: false)
        }
        let gender = app.pickerWheels.matching(NSPredicate(format: "value IN %@", ["未填", "男", "女"])).firstMatch
        revealPairField(gender)
        gender.adjust(toPickerWheelValue: "女")
        XCTAssertEqual(gender.value as? String, "女")
        for (field, choice) in [("country", "中国"), ("province", "北京市"), ("district", "海淀区")] {
            let selector = app.buttons["profile." + field]
            revealPairField(selector)
            tap(selector)
            tap(app.buttons[choice])
        }
        let district = app.buttons["profile.district"]
        waitUI("地区已选定", timeout: 6) {
            district.label.contains("海淀区") || (district.value as? String)?.contains("海淀区") == true
        }
        snapshot("GX49-出生地区-" + (hour ?? "未知"))
        revealPairField(pairWheel("月"), towardsTop: true)
        checkPairBirthday()
        snapshot("GX49-保存前公历-" + (hour ?? "未知"))
        tap(app.buttons["pair.editor.save"])
        if hour == nil {
            tap(app.alerts.buttons["pair.editor.savePartial"].firstMatch)
        }
        XCTAssertTrue(control("pair.editor.name").waitForNonExistence(timeout: 5))
    }

    // Remove only the rows appended by this test in the local stream fixture.
    private var pairRowCount: Int {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'pair.person.'")).count
    }

    private func removeAddedPairRows(_ name: String, after original: Int, count: Int) {
        XCTAssertGreaterThan(original, 0)
        XCTAssertEqual(pairRowCount, original + count)
        tap(app.buttons["pair.slot.1"])
        XCTAssertFalse(app.buttons["pair.delete.0"].exists)
        for index in (original..<(original + count)).reversed() {
            let row = app.buttons["pair.delete." + String(index)]
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            XCTAssertTrue(row.label.hasPrefix("删除" + name))
            tap(row)
            tap(app.alerts.buttons["pair.delete.confirm"].firstMatch)
            XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        }
        tap(app.buttons["pair.pick.cancel"])
        XCTAssertEqual(pairRowCount, original)
        XCTAssertTrue(app.buttons["pair.person.0"].exists)
    }

    private func assertTotal(_ id: String) throws -> Int {
        let total = control(id)
        XCTAssertTrue(total.waitForExistence(timeout: 10))
        let title = total.label + " " + (total.value as? String ?? "")
        let number = try XCTUnwrap(title.split(whereSeparator: { !$0.isNumber }).first.flatMap { Int($0) })
        XCTAssertTrue((0...100).contains(number))
        XCTAssertFalse(app.buttons[id].exists)
        assertHidden(["合盘分解", "分数解释", "评分说明", "方向分", "权重", "评分公式", "算法说明"])
        return number
    }

    private func checkPairConversation(firstReply: XCUIElement) throws {
        let feed = control("pair.followup.scroll"), toggle = control("pair.followup.toggle")
        let input = control("pair.followup.input"), total = control("pair.total")
        let change = app.buttons["pair.change"]
        let question = "能举个周末安排的例子吗？"
        let keyboard = app.keyboards.firstMatch, reading = control("pair.reading")
        func keyboardOnScreen() -> Bool {
            keyboard.exists && keyboard.frame.intersection(app.frame).height > 100
        }
        // Loading the calligraphy font can reflow the reading between turns.
        // Check adjacent edges in the current layout, not a Y captured before typing.
        func readingVisible() -> Bool {
            guard total.exists, reading.exists, change.isHittable, toggle.isHittable else { return false }
            let card = reading.frame, ring = total.frame, handle = toggle.frame, body = feed.frame
            return !ring.isEmpty && body.height > 0 && ring.minY >= card.minY - 1
                && ring.maxY <= min(card.maxY, handle.minY) + 1
                && abs(card.maxY - handle.minY) <= 1 && abs(handle.maxY - body.minY) <= 1
        }
        func expanded(from before: CGRect) -> Bool {
            guard !total.exists, !reading.exists || reading.frame.height == 0, toggle.isHittable else { return false }
            let body = feed.frame
            return abs(toggle.frame.maxY - body.minY) <= 1
                && body.height > before.height + 44 && body.minY < before.minY - 44
        }
        func restoreReading() {
            tap(toggle)
            waitUI("收起后总分完整，解读、手柄和正文依次衔接", timeout: 6, readingVisible)
            XCTAssertEqual(control("pair.result.0").label, "马雨霖")
            XCTAssertEqual(control("pair.result.1").label, "我")
        }
        func expandFromText() -> CGRect {
            let before = feed.frame
            let from = feed.coordinate(withNormalizedOffset: CGVector(dx: 0.47, dy: 0.79))
            from.press(forDuration: 0.06, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -feed.frame.height * 0.69)),
                       withVelocity: .slow, thenHoldForDuration: 0.12)
            waitUI("上滑收起上方合盘，问答可见高度增加", timeout: 6) {
                expanded(from: before)
            }
            // Accessibility frames reach their destination before the ink and text finish moving.
            Thread.sleep(forTimeInterval: 0.4)
            return before
        }
        if !total.exists { restoreReading() }
        XCTAssertTrue(readingVisible())
        _ = expandFromText()
        XCTAssertEqual(firstReply.label, "先让对方说完，再说你最在意的那件事。")
        assertHidden(["向 AI 发送两组四柱和问题", "存入对话记录"])
        snapshot("GX50-上滑阅读")
        paste(question, into: input)
        if !keyboardOnScreen() { input.tap() }
        waitUI("软键盘已在屏内", timeout: 5, keyboardOnScreen)
        restoreReading()
        XCTAssertTrue(keyboardOnScreen())
        XCTAssertEqual(input.value as? String, question)
        snapshot("GX50-键盘中收起")
        XCTAssertEqual(try assertTotal("pair.total"), 30)
        let withKeyboard = feed.frame
        tap(toggle)
        waitUI("再次展开仍可发送原草稿", timeout: 6) {
            expanded(from: withKeyboard) && self.app.buttons["pair.followup.send"].isHittable
        }
        XCTAssertEqual(input.value as? String, question)
        XCTAssertTrue(keyboardOnScreen())
        XCTAssertLessThanOrEqual(input.frame.maxY, keyboard.frame.minY + 1)
        snapshot("GX50-键盘中重开")
        tap(app.buttons["pair.followup.send"])
        let answer = app.staticTexts.matching(NSPredicate(
            format: "identifier == %@ AND label ENDSWITH %@", "pair.followup.answer", "给彼此留一点余地。")).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 10))
        XCTAssertTrue(answer.label.hasPrefix("比如，甲方想趁周末去看展"))
        waitUI("发送后键盘退出可视区", timeout: 5) { !keyboardOnScreen() }
        let prompt = app.staticTexts[question]
        func atStart() -> Bool {
            guard prompt.exists, answer.exists else { return false }
            let viewport = feed.frame, row = prompt.frame, top = answer.frame.minY
            guard row.height > 0, row.minY >= viewport.minY - 1, row.maxY <= viewport.maxY + 1,
                  row.maxY <= top + 1 else { return false }
            let line = max(22, ceil(UIFont.preferredFont(forTextStyle: .body).lineHeight))
            // At AX5 a two-line question can fill the compact reader on its own.
            if row.height + 6 + line > viewport.height && readingVisible() {
                // The divider, stack spacing and top inset occupy 12 pt before this question.
                return row.minY <= viewport.minY + 13 && top <= row.maxY + 7
            }
            return top + line <= viewport.maxY
        }
        waitUI("问题和首行回答初始可读", timeout: 5, atStart)
        snapshot("GX50-长答开头")
        if !total.exists { restoreReading() }
        waitUI("折叠时从完整问题开始，有空间时首行回答也须可读", timeout: 5, atStart)
        snapshot("GX50-折叠长答")
        let folded = expandFromText()
        snapshot("GX50-长答上滑停稳")
        XCTAssertTrue(atStart(), "首次上滑展开不能带走当前问题和首段回答")
        for _ in 0..<18 {
            if answer.frame.maxY <= feed.frame.maxY + 1 { break }
            feed.swipeUp()
        }
        XCTAssertGreaterThan(answer.frame.maxY, feed.frame.minY)
        XCTAssertLessThanOrEqual(answer.frame.maxY, feed.frame.maxY + 1)
        XCTAssertLessThanOrEqual(feed.frame.maxY, input.frame.minY + 1)
        signalFixture("pair/continued")
        snapshot("GX50-长答末行")

        // Return through the thread, without restoring the card via the handle.
        let identity = control("pair.followup.identity")
        func visibleIdentity() -> Bool {
            guard identity.exists else { return false }
            let row = identity.frame, viewport = feed.frame
            return row.height > 0 && row.minY >= viewport.minY - 1 && row.maxY <= viewport.maxY + 1
        }
        for _ in 0..<18 {
            if visibleIdentity() { break }
            feed.swipeDown()
        }
        XCTAssertTrue(visibleIdentity())
        XCTAssertTrue(expanded(from: folded))
        let parties = identity.label.filter { !$0.isWhitespace && !"·：:，,".contains($0) }
        XCTAssertEqual(parties, "甲方马雨霖乙方我")
        XCTAssertEqual(firstReply.label, "先让对方说完，再说你最在意的那件事。")
        snapshot("GX50-回到历史开头")
        restoreReading()
        XCTAssertEqual(try assertTotal("pair.total"), 30)
    }

    func testPairIncompleteThenCompleteSwapAndRetryFollowup() throws {
        launchStreamFixture(birthMode: "known")
        signalFixture("pair/watch")
        tap(app.buttons["home.pair"])
        tap(app.buttons["pair.add"])
        tap(app.buttons["pair.editor.cancel"])
        let original = pairRowCount
        addPairPerson("马雨霖", hour: nil)
        let start = app.buttons["pair.start"]
        XCTAssertTrue(app.buttons["pair.edit.1"].waitForExistence(timeout: 5))
        XCTAssertFalse(start.isEnabled)
        XCTAssertFalse(control("pair.total").exists)
        snapshot("GX49-缺时")
        tap(app.buttons["pair.edit.1"])
        let birthInfo = "公历 1996 年 4 月 20 日 · 中国 北京市 海淀区"
        XCTAssertTrue(app.staticTexts[birthInfo].waitForExistence(timeout: 5))
        setPairTime("23 时")
        snapshot("GX49-补23时")
        tap(app.buttons["pair.editor.save"])
        waitUI("补齐资料后可合盘", timeout: 6) { start.isHittable && start.isEnabled }
        func verifySeats(swapped: Bool) {
            let me = app.buttons[swapped ? "pair.activate.1" : "pair.activate.0"]
            let friend = app.buttons[swapped ? "pair.activate.0" : "pair.activate.1"]
            XCTAssertTrue(me.label.hasSuffix("我，庚辰，戊子，甲寅，己巳"))
            XCTAssertTrue(friend.label.hasSuffix("马雨霖，丙子，壬辰，戊子，壬子"))
        }
        verifySeats(swapped: false)
        snapshot("GX49-已就位")
        tap(start)
        XCTAssertTrue(app.buttons["pair.skip"].waitForExistence(timeout: 3))
        let before = try assertTotal("pair.total")
        XCTAssertEqual(before, 30)
        XCTAssertEqual(control("pair.result.0").label, "我")
        XCTAssertEqual(control("pair.result.1").label, "马雨霖")
        assertHidden(["向 AI 发送两组四柱和问题", "存入对话记录"])
        XCTAssertTrue(control("pair.followup.toggle").isHittable)
        snapshot("GX49-自然融合")
        control("pair.total").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertEqual(try assertTotal("pair.total"), before)
        snapshot("GX49-点过总分")
        tap(app.buttons["pair.change"])
        tap(app.buttons["pair.swap"])
        verifySeats(swapped: true)
        snapshot("GX49-交换")
        tap(start)
        tap(app.buttons["pair.skip"])
        XCTAssertEqual(try assertTotal("pair.total"), before)
        XCTAssertEqual(control("pair.result.0").label, "马雨霖")
        XCTAssertEqual(control("pair.result.1").label, "我")
        let input = control("pair.followup.input")
        let send = app.buttons["pair.followup.send"]
        let answer = control("pair.followup.answer")
        showBirthItem(input)
        paste("可以列出合盘分数的计算公式吗？", into: input)
        tap(send)
        XCTAssertTrue(answer.waitForExistence(timeout: 6))
        snapshot("GX49-本地答复")
        signalFixture("pair/local")
        tap(app.buttons["pair.change"])
        tap(start)
        tap(app.buttons["pair.skip"])
        XCTAssertEqual(try assertTotal("pair.total"), before)
        showBirthItem(input)
        paste("意见不同时，怎么把话说开？", into: input)
        if !app.keyboards.firstMatch.exists { input.tap() }
        let keyboard = app.keyboards.firstMatch
        let visible = keyboard.waitForExistence(timeout: 4) && keyboard.frame.height > 100
        let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screen.name = visible ? "GX49-追问软键盘" : "GX49-追问未见软键盘"
        screen.lifetime = .keepAlways
        add(screen)
        XCTAssertTrue(visible)
        XCTAssertLessThanOrEqual(input.frame.maxY, keyboard.frame.minY + 1)
        XCTAssertLessThanOrEqual(send.frame.maxY, keyboard.frame.minY + 1)
        tap(send)
        XCTAssertTrue(control("pair.followup.error").waitForExistence(timeout: 8))
        snapshot("GX49-首次失败")
        tap(app.buttons["pair.followup.retry"])
        let success = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@", "pair.followup.answer", "先让对方说完")).firstMatch
        XCTAssertTrue(success.waitForExistence(timeout: 10))
        XCTAssertFalse(control("pair.followup.error").exists)
        signalFixture("pair/retried")
        snapshot("GX49-重试成功")
        try checkPairConversation(firstReply: success)
        tap(app.buttons["pair.change"])
        removeAddedPairRows("马雨霖", after: original, count: 1)
        tap(app.buttons["pair.home"])
        checkRenliHome()
    }
}
#endif

#if GUIGUI_STREAM_TEST && targetEnvironment(simulator)
extension GuiguiFlowUITests {
    private func askLocalPair(_ question: String) {
        paste(question, into: editor)
        tap(app.buttons["chat.send"])
        let original = control("chat.pair.question")
        XCTAssertTrue(original.waitForExistence(timeout: 6))
        XCTAssertEqual(original.label, question)
    }

    func testPairChatFromBothModesUsesSamePeople() throws {
        launchStreamFixture(birthMode: "known")
        signalFixture("pair/watch")
        tap(app.buttons["home.pair"])
        XCTAssertTrue(app.buttons["pair.start"].waitForExistence(timeout: 6))
        let friend = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'pair.person.' AND label == '马雨霖'")).firstMatch
        let original = pairRowCount
        let created = !friend.exists
        if created { addPairPerson("马雨霖", hour: "23 时") }
        XCTAssertTrue(friend.waitForExistence(timeout: 6))
        tap(app.buttons["pair.home"])
        let query = "我和马雨霖的缘分怎么样？"
        var previous: Int?
        for sky in [false, true] {
            if sky {
                signalFixture("history/star")
                tap(app.buttons["home.history"])
                tap(app.buttons["history.open.older"])
                openCard("sa3")
            }
            XCTAssertEqual(readerClose.exists, sky)
            askLocalPair(query)
            snapshot(sky ? "GX49-天机点名" : "GX49-人理点名")
            XCTAssertEqual(control("chat.pair.people").label, "我 与 马雨霖")
            XCTAssertFalse(control("chat.pair.answer").label.isEmpty)
            let total = try assertTotal("chat.pair.total")
            XCTAssertEqual(total, 30)
            if let previous { XCTAssertEqual(total, previous) }
            previous = total
            let open = app.buttons["chat.pair.open"]
            showBirthItem(open)
            tap(open)
            XCTAssertEqual(try assertTotal("pair.total"), total)
            XCTAssertEqual(control("pair.result.0").label, "我")
            XCTAssertEqual(control("pair.result.1").label, "马雨霖")
            snapshot(sky ? "GX49-天机转合盘" : "GX49-人理转合盘")
            tap(app.buttons["pair.home"])
            if sky {
                tap(app.buttons["home.resume"])
                openCard("sa3")
            }
            askLocalPair("我和马雨霖的缘分怎么样？别用已保存的盘。")
            XCTAssertTrue(control("chat.pair.declined").waitForExistence(timeout: 4))
            snapshot(sky ? "GX49-天机拒用" : "GX49-人理拒用")
            XCTAssertFalse(control("chat.pair.total").exists || app.buttons["chat.pair.open"].exists)
            tap(app.buttons["chat.pair.close"])
            if sky { closeReader() }
        }
        askLocalPair("我和马雨霖，改成林青和苏禾合盘")
        XCTAssertTrue(app.buttons["chat.pair.edit"].waitForExistence(timeout: 6))
        XCTAssertFalse(control("chat.pair.total").exists)
        snapshot("GX49-改口缺人")
        signalFixture("pair/local")
        if created {
            tap(app.buttons["chat.pair.close"])
            tap(app.buttons["ripple.back"])
            tap(app.buttons["home.pair"])
            removeAddedPairRows("马雨霖", after: original, count: 1)
        }
    }

    func testPairSameNameRequiresChoiceAndDisallowsSamePerson() throws {
        launchStreamFixture(birthMode: "known")
        signalFixture("pair/watch")
        tap(app.buttons["home.pair"])
        XCTAssertTrue(app.buttons["pair.person.0"].waitForExistence(timeout: 6))
        let original = pairRowCount
        addPairPerson("何青", hour: "08 时")
        tap(app.buttons["pair.clear.0"])
        XCTAssertTrue(app.buttons["pair.person.0"].exists)
        addPairPerson("何青", hour: "23 时")
        let upper = app.buttons["pair.slot.0"], lower = app.buttons["pair.slot.1"]
        XCTAssertTrue(upper.label.contains("23:05") && lower.label.contains("08:05"))
        let start = app.buttons["pair.start"]
        tap(start)
        tap(app.buttons["pair.skip"])
        _ = try assertTotal("pair.total")
        XCTAssertTrue(control("pair.result.0").label.contains("23:05"))
        XCTAssertTrue(control("pair.result.1").label.contains("08:05"))
        snapshot("GX49-同名两人")
        let follow = control("pair.followup.input")
        showBirthItem(follow)
        paste("我的分数呢？", into: follow)
        tap(app.buttons["pair.followup.send"])
        let correction = control("pair.followup.answer")
        XCTAssertTrue(correction.waitForExistence(timeout: 5))
        snapshot("GX49-两位他人追问本人")
        XCTAssertFalse(correction.label.contains("合盘总分"))
        let asksToConfirm = correction.label.contains("重新选人") || correction.label.contains("确认合盘")
            || (correction.label.contains("没有你") && correction.label.contains("选"))
        signalFixture("pair/local")
        tap(app.buttons["pair.change"])
        tap(upper)
        let seated = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'pair.pick.' AND label CONTAINS '08:05'")).firstMatch
        snapshot("GX49-另选上盘")
        XCTAssertTrue(seated.waitForExistence(timeout: 5))
        XCTAssertFalse(seated.isEnabled)
        tap(app.buttons["pair.pick.0"])
        XCTAssertTrue(upper.label.contains("我"))
        tap(app.buttons["pair.home"])
        askLocalPair("我与何青合盘")
        let first = app.buttons["chat.pair.choose.0"], second = app.buttons["chat.pair.choose.1"]
        XCTAssertTrue(first.waitForExistence(timeout: 5) && second.exists)
        XCTAssertNotEqual(first.label, second.label)
        XCTAssertFalse(control("chat.pair.total").exists)
        snapshot("GX49-同名选择")
        tap(second)
        XCTAssertTrue(control("chat.pair.people").label.contains("23:05"))
        _ = try assertTotal("chat.pair.total")
        signalFixture("pair/local")
        tap(app.buttons["chat.pair.close"])
        tap(app.buttons["home.pair"])
        removeAddedPairRows("何青", after: original, count: 2)
        XCTAssertTrue(asksToConfirm, "当前两人不含本人，追问自己的分数时应提醒重新确认人选")
    }
}
#endif

#if GUIGUI_STREAM_TEST && targetEnvironment(simulator)
extension GuiguiFlowUITests {
    func testTianjiInlineDeskAndFollowup() { checkDeskConversation(long: true) }
    func testTianjiInlineShortAndFollowup() { checkDeskConversation(long: false) }

    // The fixture responds only after an actual send. Nothing opens or selects a turn for the app.
    private func checkDeskConversation(long: Bool) {
        let question = long ? "门在左后方，右边是窗，背后还总有人走来走去。从风水上看，怎么摆好？" : "从风水上看，工位怎么摆好？"
        let close = app.buttons["chat.star.close"]
        let article = control("chat.star.reading")
        let detail = control("chat.detail.text")
        let send = app.buttons["chat.send"]
        let prefix = long ? "GX55-长-" : "GX55-短-"
        func frame(_ step: String) {
            Thread.sleep(forTimeInterval: 0.65)
            snapshot(prefix + step)
        }
        func submit(_ text: String) {
            paste(text, into: editor)
            XCTAssertTrue(send.isHittable && send.isEnabled)
            send.tap()
        }
        func ordinary(_ text: String) {
            let reply = app.staticTexts.matching(NSPredicate(
                format: "identifier BEGINSWITH 'chat.answer.' AND label == %@", text)).firstMatch
            waitUI("同一时间线出现普通回答", timeout: 8) { reply.exists && reply.isHittable && !close.exists }
        }
        func reading(_ text: String) {
            waitUI("星空定位到本轮内容", timeout: 8) {
                close.exists && close.isHittable && article.exists && detail.exists && detail.label.contains(text)
                    && !self.app.buttons["chat.stop"].exists
            }
        }
        func collapse(to card: XCUIElement, origin: CGPoint) {
            tap(close)
            waitUI("收回后可以操作原卡", timeout: 6) { !close.exists && !article.exists && card.isHittable }
            Thread.sleep(forTimeInterval: 0.5)
            XCTAssertEqual(card.frame.minX, origin.x, accuracy: 1, "原卡水平位置")
            XCTAssertEqual(card.frame.minY, origin.y, accuracy: 1, "收回后原消息不应跳位")
        }

        launchStreamFixture(birthMode: "known")
        XCTAssertFalse(star.exists, "统一时间线无需先选模式")
        snapshot("GX55-开始")
        submit("新工位背后就是过道。今天一下午，我都快把自己转成陀螺了。")
        ordinary("你这脖子先加上班了。是不是脚步一近，就以为有人来找你？")
        XCTAssertEqual(completedEntries.count, 0)
        frame("日常")
        submit(question)
        waitUI("首答停留在聊天里", timeout: 8) {
            self.completedEntries.count == 1 && self.completedEntries.firstMatch.isHittable
        }
        frame("首答")
        let firstID = completedEntries.firstMatch.identifier
        let first = app.buttons[firstID]
        XCTAssertTrue((first.value as? String)?.contains("远岫") == true)
        XCTAssertFalse(close.exists || article.exists)
        Thread.sleep(forTimeInterval: 1.6)
        let firstOrigin = first.frame.origin
        first.tap()
        reading("风水里说的")
        frame("展开")
        if long {
            XCTAssertTrue(detail.label.contains("这个位置就挺适合你。"))
            let more = app.buttons["chat.star.more"]
            article.swipeUp()
            frame("下读")
            for _ in 0..<6 where more.exists && more.label.contains("继续阅读") {
                article.swipeUp()
            }
            frame("末段")
        }
        paste("可桌子挪不动呢？", into: editor)
        XCTAssertTrue(send.isHittable && send.isEnabled)
        frame("追问输入")
        send.tap()
        reading("桌子照旧")
        frame("追问")
        let id = String(firstID.dropFirst("chat.tianji.".count))
        tap(app.buttons["chat.star.turn." + id])
        reading("风水里说的")
        frame("回看")
        if !long {
            // Even when the selected star changes, close to the card that opened the sky.
            let followup = app.buttons.matching(NSPredicate(
                format: "identifier BEGINSWITH 'chat.star.turn.' AND identifier != %@", "chat.star.turn." + id)).firstMatch
            tap(followup)
            reading("桌子照旧")
        }
        collapse(to: first, origin: firstOrigin)
        frame("收回")

        let next = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'chat.tianji.' AND identifier != %@ AND identifier != 'chat.tianji.pending'", firstID)).firstMatch
        if next.exists {
            XCTAssertGreaterThanOrEqual(next.frame.minY, first.frame.maxY, "追问排在原卡之后")
        }
        // The first scroll view can be the offscreen pair picker. Drag inside the visible chat.
        for _ in 0..<3 where !next.exists || !next.isHittable {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.66, dy: 0.68))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.66, dy: 0.32))
            start.press(forDuration: 0.1, thenDragTo: end)
        }
        XCTAssertTrue(next.isHittable)
        XCTAssertTrue((next.value as? String)?.contains("寸景") == true)
        frame("寸景")
        let nextOrigin = next.frame.origin
        next.tap()
        reading("桌子照旧")
        frame("再开")
        collapse(to: next, origin: nextOrigin)
        frame("再收")
        submit("先不聊风水了，打印机也在我旁边，卡了三回，全来找我。")
        ordinary("好家伙，换个工位，还给你兼了个维修岗。")
        signalFixture("desk/verify", expectedBrief: question)
        frame("续聊")
        Thread.sleep(forTimeInterval: 1.2)
        snapshot("GX55-结束")
    }
}
#endif
