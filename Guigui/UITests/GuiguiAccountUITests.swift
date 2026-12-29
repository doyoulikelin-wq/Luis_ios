#if GUIGUI_STREAM_TEST && targetEnvironment(simulator)
import CryptoKit
import XCTest
import UIKit
import UniformTypeIdentifiers

/// Exercise the real account service against a disposable local database. This run is explicitly opt-in.
final class GuiguiAccountUITests: XCTestCase {
    private let app = XCUIApplication()
    private let publicName = "newAccountQA"
    private let userPhone = "13900000003"
    private let passphrase = "AccountFixturePass773!"
    private let adminPhone = "13900000004"

    override func setUpWithError() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        guard env["GUIGUI_ISOLATED_ACCOUNT_TEST"] == "1", let port = env["GUIGUI_STREAM_TEST_PORT"] else {
            throw XCTSkip("仅使用独立的本地账号数据库。")
        }
        app.launchEnvironment["GUIGUI_STREAM_TEST_PORT"] = port
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        if !get("login.username").waitForExistence(timeout: 3) {
            if get("guide.close").waitForExistence(timeout: 3) { tap(get("guide.close")) }
            if get("home.settings").waitForExistence(timeout: 6) { logout() }
        }
    }

    private func get(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
    private func reveal(_ item: XCUIElement) {
        for _ in 0..<4 {
            if item.exists && item.isHittable { return }
            app.swipeUp()
        }
    }
    private func tap(_ item: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        guard item.exists || item.waitForExistence(timeout: 12) else {
            XCTFail("未找到 \(item)", file: file, line: line); return
        }
        if !item.isHittable {
            dismissSystemPasswordPrompt()
            reveal(item)
        }
        item.tap()
    }
    private func type(_ id: String, _ text: String) {
        // The password suggestion keyboard can overlap the next row in compact height.
        dismissKeyboard()
        let field = get(id)
        if field.exists, field.elementType != .secureTextField, field.value as? String == text { return }
        tap(field)
        if let value = field.value as? String, !value.isEmpty, value != field.placeholderValue {
            field.typeKey("a", modifierFlags: [.command])
            field.typeKey(XCUIKeyboardKey.delete.rawValue, modifierFlags: [])
        }
        // iOS Password AutoFill can replace partially typed test keystrokes with a suggestion.
        // A single paste also keeps secret values out of the XCTest action log.
        if field.elementType == .secureTextField {
            UIPasteboard.general.setItems([[UTType.plainText.identifier: text]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(20)])
            field.typeKey("v", modifierFlags: [.command])
            func hasText() -> Bool { (field.value as? String)?.count == text.count && field.value as? String != field.placeholderValue }
            if !hasText() {
                field.press(forDuration: 1.1)
                let paste = NSPredicate(format: "label IN %@", ["粘贴", "Paste"])
                let action = app.descendants(matching: .any).matching(paste).firstMatch
                if action.waitForExistence(timeout: 2) { action.tap() }
            }
            let allow = NSPredicate(format: "label IN %@", ["允许粘贴", "Allow Paste"])
            for host in [app, XCUIApplication(bundleIdentifier: "com.apple.springboard")] {
                let button = host.buttons.matching(allow).firstMatch
                if button.exists { button.tap() }
            }
            if !hasText() {
                // Password entry prompts can finish animating after the first paste.
                field.tap()
                field.typeKey("a", modifierFlags: [.command])
                field.typeKey("v", modifierFlags: [.command])
            }
            if !hasText() {
                field.tap()
                field.typeKey("a", modifierFlags: [.command])
                field.typeText(text)
            }
            XCTAssertTrue(hasText(), "测试凭据应完整录入，实际长度：\((field.value as? String)?.count ?? -1)")
            UIPasteboard.general.items = []
        } else {
            field.typeText(text)
            XCTAssertEqual(field.value as? String, text, id + " 应完整录入")
        }
    }
    private func dismissKeyboard() {
        let close = app.buttons["login.hideKeyboard"]
        if close.exists { close.tap() }
    }
    private func dismissSystemPasswordPrompt() {
        let later = NSPredicate(format: "label IN %@", ["以后", "Not Now"])
        for host in [app, XCUIApplication(bundleIdentifier: "com.apple.springboard")] {
            let button = host.buttons.matching(later).firstMatch
            if button.waitForExistence(timeout: host == app ? 2.5 : 0.5) {
                button.tap()
                _ = button.waitForNonExistence(timeout: 3)
                return
            }
        }
    }
    private func openSettings() {
        dismissSystemPasswordPrompt()
        let entry = get("home.settings")
        if !entry.exists || !entry.isHittable, get("guide.close").waitForExistence(timeout: 8) { tap(get("guide.close")) }
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        tap(entry)
        if !app.navigationBars["设置"].waitForExistence(timeout: 3) && entry.isHittable { tap(entry) }
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 8))
    }
    private func openManagement() {
        XCTAssertFalse(get("admin.inbox").exists)
        openSettings()
        XCTAssertTrue(get("settings.profile").exists)
        tap(get("settings.admin"))
        XCTAssertTrue(get("admin.inbox").waitForExistence(timeout: 12))
        XCTAssertTrue(get("admin.exit").exists)
    }

    private func logout() {
        openSettings()
        reveal(get("settings.logout"))
        tap(get("settings.logout"))
        XCTAssertTrue(get("login.phone").waitForExistence(timeout: 15))
    }
    private func login(_ phone: String, _ username: String, _ password: String) {
        type("login.phone", phone)
        type("login.username", username)
        type("login.password", password)
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists {
            get("login.password").typeText("\n")
            _ = keyboard.waitForNonExistence(timeout: 3)
        }
        dismissKeyboard()
        tap(get("login.submit"))
    }
    private func screenshot(_ name: String) {
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = name; capture.lifetime = .keepAlways; add(capture)
    }

    private func service(_ path: String, token: String? = nil, body: [String: Any]? = nil, method: String = "POST") async throws -> (Int, [String: Any]) {
        let port = try XCTUnwrap(ProcessInfo.processInfo.environment["GUIGUI_STREAM_TEST_PORT"])
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/guigui/api/v1/" + path))
        var req = URLRequest(url: url)
        if let token { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let body {
            req.httpMethod = method
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        return (try XCTUnwrap((response as? HTTPURLResponse)?.statusCode),
                try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]))
    }

    private func interactionCount(for username: String, managerToken: String) async throws -> Int {
        let (status, directory) = try await service("manage/users?q=" + username, token: managerToken)
        XCTAssertEqual(status, 200)
        let entries = try XCTUnwrap(directory["items"] as? [[String: Any]])
        return try XCTUnwrap(entries.first { $0["username"] as? String == username }?["interaction_count"] as? Int)
    }

    @MainActor func testOfflineRelaunchResumesWithoutEnteringCredentials() async throws {
        let phone = "139" + String(Int.random(in: 10000000...99999999))
        let name = "resume" + phone.suffix(7)
        let (status, _) = try await service("register", body: ["phone": phone, "username": name, "password": passphrase])
        XCTAssertEqual(status, 200)
        login(phone, name, passphrase)
        openSettings()
        let port = try XCTUnwrap(app.launchEnvironment["GUIGUI_STREAM_TEST_PORT"])
        app.terminate()
        app.launchEnvironment["GUIGUI_STREAM_TEST_PORT"] = "0"
        app.launch()
        XCTAssertTrue(get("session.retry").waitForExistence(timeout: 18))
        XCTAssertFalse(get("login.username").exists)

        app.terminate()
        app.launchEnvironment["GUIGUI_STREAM_TEST_PORT"] = port
        app.launch()
        XCTAssertTrue(get("home.settings").waitForExistence(timeout: 15))
        XCTAssertFalse(get("login.username").exists)
    }

    @MainActor func testCurrentCityTwelveHoursPreservesBirthplace() async throws {
        let phone = "139" + String(Int.random(in: 10000000...99999999))
        let name = "city" + phone.suffix(7)
        let (_, account) = try await service("register", body: ["phone": phone, "username": name, "password": passphrase])
        let token = try XCTUnwrap(account["token"] as? String)
        let birth: [String: Any] = [
            "calendar": "solar", "year": 2000, "month": 1, "day": 1, "leap_month": false, "date_known": true,
            "hour_known": true, "hour": 12, "minute": 0, "gender": "female",
            "birthplace": "中国 上海市 黄浦区", "birth_country": "CN", "birth_province": "上海市",
            "birth_city": "上海市", "birth_district": "黄浦区", "birth_timezone": "Asia/Shanghai", "birth_longitude": 121.48442,
            "pillars": ["year": "己卯", "month": "丙子", "day": "戊午", "hour": "戊午"]
        ]
        let (_, saved) = try await service("profile", token: token, body: ["profile": birth], method: "PUT")
        let revision = try XCTUnwrap(saved["profile_revision"] as? String)
        let (guide, _) = try await service("guide", token: token, body: ["guide_completed": true], method: "PUT")
        XCTAssertEqual(guide, 200)
        app.terminate()
        let identity = Data("\(name)\0+86\(phone)".utf8)
        let guideID = SHA256.hash(data: identity).map { String(format: "%02x", $0) }.joined()
        app.launchArguments += ["-guigui.spiritGuide.v2." + guideID, "YES"]
        app.launch()
        login(phone, name, passphrase)
        openSettings()
        tap(get("settings.currentCity"))
        guard app.staticTexts["尚未设置当前城市"].waitForExistence(timeout: 5) else {
            return XCTFail("新账号应能打开尚未设置的当前城市")
        }
        func enter(_ text: String, in field: XCUIElement) {
            defer { UIPasteboard.general.items = [] }
            for _ in 0..<2 {
                UIPasteboard.general.setItems([[UTType.plainText.identifier: text]], options: [.localOnly: true])
                tap(field)
                _ = app.keyboards.firstMatch.waitForExistence(timeout: 2)
                field.typeKey("a", modifierFlags: .command)
                field.typeKey("v", modifierFlags: .command)
                if field.value as? String == text { return }
            }
            XCTFail("未能输入测试文字")
        }
        enter("杭州", in: app.searchFields.firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS '杭州市'")).firstMatch)
        guard app.alerts["将杭州市设为当前城市？"].waitForExistence(timeout: 5) else { return XCTFail("缺少杭州确认框") }
        screenshot("01-确认杭州")
        tap(app.alerts.buttons["保存"])
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
        screenshot("02-当前城市")
        tap(app.navigationBars.buttons["完成"])
        XCTAssertTrue(get("chat.input").waitForExistence(timeout: 8))
        let question = "按我所在的城市给出今天十二时辰宜忌"
        enter(question, in: get("chat.input"))
        tap(get("chat.send"))
        let detail = get("chat.detail.text")
        let entry = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'chat.tianji.' AND identifier != 'chat.tianji.pending'")).firstMatch
        let close = get("chat.star.close")
        guard entry.waitForExistence(timeout: 25) else { return XCTFail("未收到可展开的城市短答") }
        XCTAssertFalse(close.exists)
        XCTAssertEqual(entry.label, "展开")
        XCTAssertTrue(app.staticTexts[question].exists)
        let summary = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'chat.answer.'")).firstMatch
        let today = DateFormatter()
        today.locale = Locale(identifier: "zh_CN")
        today.timeZone = TimeZone(identifier: "Asia/Shanghai")
        today.dateFormat = "yyyy年MM月dd日"
        let header = "杭州市当地 " + today.string(from: Date())
        XCTAssertTrue(summary.label.hasPrefix(header), summary.label)
        XCTAssertFalse(detail.exists)
        let original = summary.label
        screenshot("03-城市短答")
        tap(entry)
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        let text = detail.label
        XCTAssertTrue(text.hasPrefix(header) && text.contains("Asia/Shanghai"))
        let rows = text.components(separatedBy: "\n").filter { $0.contains("时 · 宜") }
        XCTAssertEqual(rows.count, 12)
        for (i, (branch, row)) in zip("子丑寅卯辰巳午未申酉戌亥", rows).enumerated() {
            let span = String(format: "%02d:00–%02d:00", (2*i+23)%24, 2*i+1)
            XCTAssertTrue(row.hasPrefix(span) && row.contains("\(branch)时 · 宜") && row.contains("，忌"), row)
        }
        screenshot("04-十二时辰上")
        app.scrollViews["chat.star.reading"].swipeUp()
        screenshot("05-十二时辰下")
        tap(close)
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertFalse(detail.exists)
        XCTAssertEqual(summary.label, original)
        tap(entry)
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        XCTAssertEqual(detail.label, text)
        screenshot("05b-星空十二时辰")
        tap(close)
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertEqual(summary.label, original)
        XCTAssertFalse(detail.exists)
        let (_, after) = try await service("profile", token: token)
        XCTAssertEqual(after["profile_revision"] as? String, revision)
        XCTAssertEqual(after["profile"] as? NSDictionary, birth as NSDictionary)
        openSettings()
        tap(get("settings.profile"))
        reveal(get("profile.district"))
        XCTAssertTrue(get("profile.district").isHittable)
        screenshot("06-出生地复核")
    }

    @MainActor func testGuideSkipStaysWithTheAccount() async throws {
        let phone = "139" + String(Int.random(in: 10000000...99999999))
        let name = "skip" + phone.suffix(7)
        let (_, first) = try await service("register", body: ["phone": phone, "username": name, "password": passphrase])
        let token = try XCTUnwrap(first["token"] as? String)
        login(phone, name, passphrase)
        tap(get("guide.close"))
        XCTAssertTrue(get("home.spirit.birth").waitForExistence(timeout: 8))
        let (_, profile) = try await service("profile", token: token)
        XCTAssertEqual(profile["guide_completed"] as? Bool, false)
        logout()
        login(phone, name, passphrase)
        XCTAssertTrue(get("home.spirit.birth").waitForExistence(timeout: 10))
        XCTAssertFalse(get("guide.close").waitForExistence(timeout: 1))
        logout()

        let other = "138" + String(Int.random(in: 10000000...99999999))
        let otherName = "next" + other.suffix(7)
        _ = try await service("register", body: ["phone": other, "username": otherName, "password": passphrase])
        login(other, otherName, passphrase)
        XCTAssertTrue(app.staticTexts["1/7"].waitForExistence(timeout: 12))
        tap(get("guide.close"))
        logout()
    }

    @MainActor func testGuideProfilePersistenceAndReplay() async throws {
        let phone = "139" + String(Int.random(in: 10000000...99999999))
        let name = "guide" + phone.suffix(7)
        let credentials = ["phone": phone, "username": name, "password": passphrase]
        let (_, registered) = try await service("register", body: credentials)
        let token = try XCTUnwrap(registered["token"] as? String)
        let (_, original) = try await service("profile", token: token)
        XCTAssertEqual(original["guide_completed"] as? Bool, false)
        login(phone, name, passphrase)
        dismissSystemPasswordPrompt()
        XCTAssertTrue(get("guide.fill").waitForExistence(timeout: 12))
        if !get("guide.fill").isHittable { dismissSystemPasswordPrompt() }
        XCTAssertTrue(app.staticTexts["1/7"].exists)
        screenshot("首次指引")
        tap(get("guide.fill"))
        screenshot("公历与生辰")
        tap(get("profile.confirmDate"))
        let toggle = app.switches["profile.hourKnown"].firstMatch
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        let gender = app.pickerWheels.matching(NSPredicate(format: "value == %@", "未填")).firstMatch
        reveal(gender)
        gender.adjust(toPickerWheelValue: "女")
        screenshot("出生日期与性别")
        reveal(get("profile.country"))
        tap(get("profile.country")); tap(app.buttons["中国"])
        tap(get("profile.province")); tap(app.buttons["北京市"])
        reveal(get("profile.district"))
        tap(get("profile.district")); tap(app.buttons["海淀区"])
        reveal(get("profile.longitude"))
        screenshot("区县经度")
        tap(get("profile.save"))
        XCTAssertTrue(get("guide.gallery").waitForExistence(timeout: 12))
        XCTAssertEqual(get("guide.fill").label, "核对资料")
        let title = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "你好，我是")).firstMatch
        let nameAfterSave = String(title.label.suffix(2))
        XCTAssertEqual(nameAfterSave.count, 2)
        tap(get("guide.next"))
        XCTAssertTrue(get("guide.1").waitForExistence(timeout: 12))
        screenshot("命盘指引")
        tap(get("guide.next"))
        XCTAssertTrue(get("guide.2").waitForExistence(timeout: 5))
        screenshot("命的形状指引")
        tap(get("guide.next"))
        XCTAssertTrue(get("guide.4").waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["和" + nameAfterSave + "聊聊"].exists)
        screenshot("聊天指引")
        for id in ["guide.7", "guide.6", "guide.3"] {
            tap(get("guide.next"))
            XCTAssertTrue(get(id).waitForExistence(timeout: 5))
        }
        screenshot("新用户-历史与回看")
        tap(get("guide.widget"))
        XCTAssertTrue(get("widgetGuide.sample").waitForExistence(timeout: 5))
        screenshot("首次添加桌面小组件")
        tap(get("widgetGuide.done"))
        XCTAssertTrue(app.staticTexts["7/7"].waitForExistence(timeout: 5))
        tap(get("guide.next"))
        XCTAssertTrue(get("home.shape").waitForExistence(timeout: 8))
        XCTAssertTrue(get("home.birth").isEnabled && get("home.shape").isEnabled)
        XCTAssertEqual(get("home.spirit.question").label, "为什么你叫" + nameAfterSave)
        // The guide closes locally before the asynchronous completion reaches the fixture.
        var (_, saved) = try await service("profile", token: token)
        for _ in 0..<15 {
            if saved["guide_completed"] as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(100))
            (_, saved) = try await service("profile", token: token)
        }
        XCTAssertEqual(saved["guide_completed"] as? Bool, true)
        let p = try XCTUnwrap(saved["profile"] as? [String: Any])
        XCTAssertEqual(p["birth_country"] as? String, "CN")
        XCTAssertEqual(p["birth_province"] as? String, "北京市")
        XCTAssertEqual(p["birth_district"] as? String, "海淀区")
        XCTAssertEqual(p["birth_timezone"] as? String, "Asia/Shanghai")
        XCTAssertEqual(p["gender"] as? String, "female")
        XCTAssertEqual(p["date_known"] as? Bool, true)
        XCTAssertEqual(p["hour_known"] as? Bool, true)
        XCTAssertNotNil(p["birth_longitude"] as? Double)
        XCTAssertEqual((p["pillars"] as? [String:String])?.count, 4)
        app.terminate(); app.launch()
        tap(get("home.pulse"))
        XCTAssertTrue(get("ripple.ask").waitForExistence(timeout: 12))
        XCTAssertFalse(get("guide.fill").exists)
        tap(get("pulse.home"))
        openSettings()
        tap(get("settings.guide"))
        XCTAssertTrue(app.staticTexts["1/7"].waitForExistence(timeout: 6))
        tap(get("guide.close"))
        XCTAssertTrue(get("home.birth").waitForExistence(timeout: 8))
        let (_, after) = try await service("profile", token: token)
        XCTAssertEqual(saved["profile_revision"] as? String, after["profile_revision"] as? String)
        XCTAssertEqual(after["guide_completed"] as? Bool, true)
        logout()
    }

    @MainActor func testRegistrationAnalyticsOptOutReloginAndDeletion() async throws {
        XCTAssertTrue(get("login.username").waitForExistence(timeout: 20))
        tap(app.buttons["注册"])
        type("login.phone", userPhone); type("login.username", publicName); type("login.password", passphrase)
        dismissKeyboard()
        XCTAssertTrue(get("login.submit").isEnabled)
        XCTAssertFalse(get("register.consent").exists)
        XCTAssertFalse(get("register.privacy").exists)
        tap(get("login.submit"))
        openSettings()
        XCTAssertFalse(get("settings.admin").exists)
        XCTAssertFalse(get("settings.privacy").exists)
        let usage = app.switches["settings.analytics"]
        reveal(usage)
        XCTAssertTrue(usage.waitForExistence(timeout: 15))
        XCTAssertEqual(usage.value as? String, "1")
        let env = ProcessInfo.processInfo.environment
        let (_, manager) = try await service("login", body: ["phone": adminPhone, "username": try XCTUnwrap(env["GUIGUI_LOCAL_MANAGER_NAME"]),
                                                             "password": try XCTUnwrap(env["GUIGUI_LOCAL_MANAGER_PASSWORD"])])
        let managerToken = try XCTUnwrap(manager["token"] as? String)
        var count = 0
        for _ in 0..<12 {
            count = try await interactionCount(for: publicName, managerToken: managerToken)
            if count > 0 { break }
            try await Task.sleep(for: .milliseconds(500))
        }
        XCTAssertGreaterThan(count, 0, "开启状态应能从后台查到用户在首页或设置的实际操作")
        let (_, member) = try await service("login", body: ["phone": userPhone, "username": publicName, "password": passphrase])
        let token = try XCTUnwrap(member["token"] as? String)
        for path in ["manage/users", "manage/recovery-requests"] {
            let (status, _) = try await service(path, token: token)
            XCTAssertEqual(status, 403)
        }
        usage.coordinate(withNormalizedOffset: CGVector(dx: 0.90, dy: 0.5)).tap()
        let disabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '0'"), object: usage)
        XCTAssertEqual(XCTWaiter.wait(for: [disabled], timeout: 10), .completed)
        tap(app.buttons["完成"])
        logout()

        login(userPhone, publicName, passphrase)
        openSettings()
        XCTAssertFalse(get("settings.admin").exists)
        reveal(app.switches["settings.analytics"])
        XCTAssertEqual(app.switches["settings.analytics"].value as? String, "0")
        let remaining = try await interactionCount(for: publicName, managerToken: managerToken)
        XCTAssertEqual(remaining, 0, "关闭后应清空之前的点击，同时忽略重登后的操作")
        reveal(get("settings.delete")); tap(get("settings.delete")); type("delete.password", passphrase)
        tap(get("delete.submit")); tap(app.alerts.buttons["取消"])
        XCTAssertTrue(get("delete.submit").exists)
        tap(get("delete.submit")); tap(app.alerts.buttons["确认永久注销"].firstMatch)
        XCTAssertTrue(get("login.phone").waitForExistence(timeout: 15))
        login(userPhone, publicName, passphrase)
        XCTAssertTrue(get("login.error").waitForExistence(timeout: 15))
        XCTAssertFalse(get("home.settings").exists)
    }

    func testMigratedLegacyIdentityDenied() async throws {
        let env = ProcessInfo.processInfo.environment
        let port = try XCTUnwrap(env["GUIGUI_STREAM_TEST_PORT"])
        let base = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/guigui/api/v1"))
        var me = URLRequest(url: base.appendingPathComponent("me"))
        me.setValue("Bearer " + (try XCTUnwrap(env["GUIGUI_LOCAL_LEGACY_TOKEN"])), forHTTPHeaderField: "Authorization")
        let (_, sessionResponse) = try await URLSession.shared.data(for: me)
        XCTAssertEqual((sessionResponse as? HTTPURLResponse)?.statusCode, 401)
        var login = URLRequest(url: base.appendingPathComponent("login"))
        login.httpMethod = "POST"
        login.setValue("application/json", forHTTPHeaderField: "Content-Type")
        login.httpBody = try JSONSerialization.data(withJSONObject: ["username": "legacyChart", "phone": "13900000008",
            "password": try XCTUnwrap(env["GUIGUI_LOCAL_LEGACY_PASSWORD"])])
        let (_, loginResponse) = try await URLSession.shared.data(for: login)
        XCTAssertEqual((loginResponse as? HTTPURLResponse)?.statusCode, 401)
    }

    func testAdministratorReadsUserAndHistoricalAccounts() throws {
        let env = ProcessInfo.processInfo.environment
        login(adminPhone, try XCTUnwrap(env["GUIGUI_LOCAL_MANAGER_NAME"]), try XCTUnwrap(env["GUIGUI_LOCAL_MANAGER_PASSWORD"]))
        dismissSystemPasswordPrompt()
        if get("guide.close").waitForExistence(timeout: 4) { tap(get("guide.close")) }
        XCTAssertTrue(get("home.birth").waitForExistence(timeout: 8))
        XCTAssertTrue(get("home.birth").isEnabled && get("home.shape").isEnabled)
        XCTAssertTrue(get("home.settings").waitForExistence(timeout: 8))
        XCTAssertTrue(get("chat.input").waitForExistence(timeout: 8))
        let draft = "A draft before reviewing accounts"
        type("chat.input", draft)
        openManagement()
        tap(get("admin.exit"))
        XCTAssertTrue(get("chat.input").waitForExistence(timeout: 8))
        XCTAssertEqual(get("chat.input").value as? String, draft)
        openManagement()
        // Administration is an in-memory route. Restoring the signed-in account always reopens its normal home.
        app.terminate(); app.launch()
        if get("guide.close").waitForExistence(timeout: 4) { tap(get("guide.close")) }
        XCTAssertTrue(get("home.settings").waitForExistence(timeout: 15))
        openManagement()
        let memberName = "readingQA"
        let member = get("admin.user." + memberName)
        tap(member)
        if !app.navigationBars[memberName].waitForExistence(timeout: 3), member.isHittable { tap(member) }
        XCTAssertTrue(app.navigationBars[memberName].waitForExistence(timeout: 8))
        tap(get("admin.birth"))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '未填'")).firstMatch.waitForExistence(timeout: 8))
        reveal(get("admin.activity")); tap(get("admin.activity"))
        screenshot("管理员-用户详情")
        tap(app.navigationBars.buttons.element(boundBy: 0))
        tap(get("admin.user.legacyChart"))
        tap(get("admin.birth"))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '上海'")).firstMatch.waitForExistence(timeout: 8))
        reveal(get("admin.conversations")); tap(get("admin.conversations"))
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS '留档对话'")).firstMatch)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '合成测试提问'")).firstMatch.waitForExistence(timeout: 8))
        screenshot("管理员-归档问答")
        for _ in 0..<3 { tap(app.navigationBars.buttons.element(boundBy: 0)) }

        tap(get("admin.settings")); tap(get("settings.logout"))
    }

    func testAccountRecoveryViaSharedLogin() throws {
        let env = ProcessInfo.processInfo.environment
        let managerName = try XCTUnwrap(env["GUIGUI_LOCAL_MANAGER_NAME"])
        let managerPassword = try XCTUnwrap(env["GUIGUI_LOCAL_MANAGER_PASSWORD"])
        let original = try XCTUnwrap(env["GUIGUI_LOCAL_MEMBER_PASSWORD"])
        let replacement = "FutureFixturePass386!"
        let requestText = "Please contact me tomorrow to recover my account."
        let memberName = "readingQA", phone = "13900000005"
        XCTAssertTrue(get("login.username").waitForExistence(timeout: 20))
        tap(get("login.recover"))
        type("login.phone", phone)
        type("login.username", memberName)
        type("recovery.message", requestText)
        dismissKeyboard()
        tap(get("login.submit"))
        XCTAssertTrue(get("recovery.receipt").waitForExistence(timeout: 10))
        tap(app.buttons["返回登录"])
        // Start a separate clean launch to represent the manager opening their own device.
        app.terminate(); app.launch()
        login(adminPhone, managerName, managerPassword)
        let inbox = get("admin.inbox"), adminSettings = get("admin.settings")
        openManagement()
        XCTAssertTrue(get("home.settings").waitForNonExistence(timeout: 5), "管理模式稳定后，辅助功能也只能访问当前模式")
        tap(inbox)
        tap(get("admin.request." + memberName))
        XCTAssertTrue(get("admin.request.message").waitForExistence(timeout: 8))
        XCTAssertTrue(get("admin.request.message").label.contains(requestText))
        screenshot("管理员-密码找回留言")
        type("admin.reset.password", replacement)
        tap(get("admin.reset.submit"))
        XCTAssertTrue(get("admin.request.done").waitForExistence(timeout: 12))
        tap(app.buttons["已处理"].firstMatch)
        XCTAssertTrue(get("admin.request." + memberName).waitForExistence(timeout: 12))
        tap(app.navigationBars.buttons.element(boundBy: 0))
        tap(adminSettings)
        tap(get("settings.logout"))
        XCTAssertTrue(get("login.phone").waitForExistence(timeout: 15))
        login(phone, memberName, original)
        XCTAssertTrue(get("login.error").waitForExistence(timeout: 15))
        login(phone, memberName, replacement)
        openSettings()
        XCTAssertFalse(get("admin.inbox").exists)
        XCTAssertFalse(get("settings.admin").exists)
        reveal(get("settings.logout"))
        tap(get("settings.logout"))
        XCTAssertTrue(get("login.phone").waitForExistence(timeout: 15))
    }
}
#endif
