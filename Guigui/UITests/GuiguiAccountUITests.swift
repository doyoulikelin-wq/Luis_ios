#if GUIGUI_STREAM_TEST && targetEnvironment(simulator)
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
        if !get("login.username").waitForExistence(timeout: 2), get("home.settings").waitForExistence(timeout: 8) {
            logout()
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
        if !item.exists { XCTAssertTrue(item.waitForExistence(timeout: 15), file: file, line: line) }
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
        let entry = get("home.settings")
        XCTAssertTrue(entry.waitForExistence(timeout: 15))
        dismissSystemPasswordPrompt()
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
        dismissKeyboard()
        tap(get("login.submit"))
    }
    private func screenshot(_ name: String) {
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = name; capture.lifetime = .keepAlways; add(capture)
    }

    private func service(_ path: String, token: String? = nil, body: [String: String]? = nil) async throws -> (Int, [String: Any]) {
        let port = try XCTUnwrap(ProcessInfo.processInfo.environment["GUIGUI_STREAM_TEST_PORT"])
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/guigui/api/v1/" + path))
        var req = URLRequest(url: url)
        if let token { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let body {
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(body)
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
        XCTAssertTrue(get("home.settings").waitForExistence(timeout: 15))
        dismissSystemPasswordPrompt()
        tap(get("home.birth"))
        if !get("birth.edit").waitForExistence(timeout: 3), get("home.birth").isHittable { tap(get("home.birth")) }
        XCTAssertTrue(get("birth.edit").waitForExistence(timeout: 8))
        tap(app.buttons["返回聊天"])
        XCTAssertTrue(get("home.settings").waitForExistence(timeout: 8))
        let draft = "A draft before reviewing accounts"
        type("chat.input", draft)
        openManagement()
        tap(get("admin.exit"))
        XCTAssertTrue(get("chat.input").waitForExistence(timeout: 8))
        XCTAssertEqual(get("chat.input").value as? String, draft)
        openManagement()
        // Administration is an in-memory route. Restoring the signed-in account always reopens its normal home.
        app.terminate(); app.launch()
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
        tap(get("settings.logout"))
    }
}
#endif
