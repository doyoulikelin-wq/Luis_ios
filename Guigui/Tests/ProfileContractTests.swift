import XCTest
@testable import Guigui

final class ProfileContractTests: XCTestCase {
    private let fixture = GuiguiProfile(year: 2000, month: 12, day: 22, hour_known: true, hour: 9, minute: 36,
        birthplace: "中国 上海市 浦东新区", birth_longitude: 121.544854, gender: "male",
        birth_timezone: "Asia/Shanghai", date_known: true, birth_country: "CN", birth_province: "上海市",
        birth_city: "上海市", birth_district: "浦东新区", birth_address: "世纪大道")

    func testAnalysisSurvivesCompletedAnswerAndHistoryAlongsideLegacyMessages() throws {
        let user = #"{"id":"u","role":"user","content":"床头怎么摆？","citations":[],"created_at":""}"#
        let old = #"{"id":"old","role":"assistant","content":"你好","citations":[],"created_at":""}"#
        let answer = #"{"id":"a","role":"assistant","content":"先看实墙。","detail":"床头靠实墙，避开门口动线。","citations":[{"book":"测试规则","chapter":"卧室"}],"created_at":""}"#
        let decoder = JSONDecoder()
        let completed = try decoder.decode(GuiguiAPI.Answer.self, from: Data(#"{"user_message":\#(user),"message":\#(answer)}"#.utf8))
        let history = try decoder.decode(GuiguiAPI.Messages.self, from: Data(#"{"messages":[\#(old),\#(user),\#(answer)]}"#.utf8))
        XCTAssertNil(history.messages.first?.detail)
        for message in [completed.message, try XCTUnwrap(history.messages.last)] {
            XCTAssertEqual(message.content, "先看实墙。")
            XCTAssertEqual(message.detail, "床头靠实墙，避开门口动线。")
            XCTAssertEqual(message.citations.first?.chapter, "卧室")
        }
    }

    @MainActor
    func testStreamSkipsOnlyWhitespaceBeforeTheFirstVisibleDelta() {
        let stream = GuiguiStreamingText()
        stream.append(" \n")
        XCTAssertTrue(stream.text.isEmpty)
        let first = "子月看戊土，先辨寒暖。"
        stream.append(first)
        XCTAssertEqual(stream.renliSummary, first)
        stream.append(" \n\n")
        stream.append("  还要结合原局看火有无根气。")
        stream.flush()
        XCTAssertEqual(stream.text, first + " \n\n  还要结合原局看火有无根气。")

        stream.reset()
        stream.append("\t")
        let hundred = "  " + String(repeating: "春", count: 97) + "。"
        stream.append(hundred)
        XCTAssertEqual(stream.text, hundred)
        XCTAssertEqual(stream.renliSummary, hundred)
    }

    func testCitationsDistinguishRulesFromBooksAndPreserveQuotes() throws {
        let sources = """
        [
            {"book":"阳宅指南","chapter":"第五开门引路诀","source_kind":"classic","quote":"既辨门时更辨路，内路外路须兼顾"},
            {"book":"癸癸风水规则","chapter":"入口与通行"},
            {"book":"居住建议","chapter":"床位","source_kind":"rule"},
            {"book":"道德经","chapter":"第十五章"}
        ]
        """
        let citations = try JSONDecoder().decode([GuiguiCitation].self, from: Data(sources.utf8))
        XCTAssertEqual(citations.map(\.title), ["《阳宅指南》", "癸癸风水规则", "居住建议", "《道德经》"])
        XCTAssertEqual(citations[0].quote, "既辨门时更辨路，内路外路须兼顾")
        XCTAssertNil(citations[3].quote)
        let progress = GuiguiThinkingProgress(phase: .reading, sources: citations)
        let captions = progress.captions(spiritName: "潮生")
        XCTAssertEqual(captions[0], "潮生正在查看《阳宅指南》·第五开门引路诀")
        XCTAssertEqual(captions[1], "潮生正在核对入口与通行")
        XCTAssertEqual(progress.captions(spiritName: "安如")[1], "安如正在核对入口与通行")
        XCTAssertEqual(citations[1].title, "癸癸风水规则")
    }

    func testThinkingCaptionsUseCurrentSpiritWithoutChangingSourceText() {
        for phase in [GuiguiThinkingProgress.Phase.understanding, .chart, .reading, .composing] {
            let progress = GuiguiThinkingProgress(phase: phase)
            XCTAssertTrue(progress.captions(spiritName: "小星").first?.hasPrefix("小星正在") == true)
        }
        let source = GuiguiCitation(book: "合成书名", chapter: "癸癸与日干", source_kind: nil, quote: nil)
        let reading = GuiguiThinkingProgress(phase: .reading, sources: [source])
        XCTAssertEqual(reading.captions(spiritName: "蓁蓁"), [
            "蓁蓁正在查看《合成书名》·癸癸与日干", "蓁蓁正在梳理这段文字和你问题的关系"
        ])
        let retry = GuiguiThinkingProgress(phase: .reconnecting)
        XCTAssertEqual(retry.captions(spiritName: "蓁蓁"), ["正在查看上次提问的进度，无需重新发送"])
    }

    func testProfileFieldRoundTripAndAllChartInputsAgree() throws {
        var draft = fixture
        draft.prepareForSave()
        let p = try JSONDecoder().decode(GuiguiProfile.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(p, fixture)
        XCTAssertTrue(p.isComplete)
        let birthZone = try XCTUnwrap(p.birth_timezone)
        let details = try CalendarEngine.birthDetails(p)
        let shape = try CalendarEngine.orbitInput(p)
        let chart = try CalendarEngine.calculate(calendar: p.calendar, year: p.year, month: p.month,
            day: p.day, leapMonth: p.leap_month, hour: p.hour, minute: p.minute, birthZone: birthZone, gender: p.gender)
        let expected = ["庚辰", "戊子", "甲寅", "己巳"]
        XCTAssertEqual([chart.year, chart.month, chart.day, try XCTUnwrap(chart.hour)], expected)
        XCTAssertEqual(shape.pillars, expected)
        XCTAssertEqual(details.pillars.map { ($0?.stem ?? "") + ($0?.branch ?? "") }, expected)
        XCTAssertEqual(shape.gender, fixture.gender)
        XCTAssertEqual(p, fixture)
    }

    func testEachMissingFieldBlocksAndOldDerivedValuesAreRemoved() {
        let omissions: [(inout GuiguiProfile) -> Void] = [
            { $0.date_known = false }, { $0.hour_known = false }, { $0.hour = nil },
            { $0.minute = nil }, { $0.gender = "" }, { $0.birthplace = " " },
            { $0.birth_timezone = nil }, { $0.birth_timezone = "Wrong/Zone" },
            { $0.birth_longitude = nil }, { $0.birth_longitude = 181 }
        ]
        for omit in omissions {
            var draft = fixture
            draft.pillars = ["day": "甲寅"]
            omit(&draft)
            draft.prepareForSave()
            XCTAssertFalse(draft.isComplete)
            XCTAssertFalse(draft.canDisplayChart)
            XCTAssertNil(draft.pillars)
        }
        var old = fixture
        old.date_known = nil
        old.birth_country = nil
        old.birth_longitude = 0
        old.hour = 0
        old.minute = 0
        XCTAssertTrue(old.isComplete)
        old.birth_longitude = nil
        XCTAssertTrue(old.canDisplayChart)
        XCTAssertFalse(old.isComplete)
        old.prepareForSave()
        XCTAssertTrue(old.canDisplayChart)
        old.date_known = false
        XCTAssertFalse(old.canDisplayChart)
        old.date_known = true
        old.birth_timezone = nil
        XCTAssertFalse(old.canDisplayChart)
    }
}

#if GUIGUI_STREAM_TEST && targetEnvironment(simulator)
import os
import Combine

final class SessionProtocol: URLProtocol {
    enum Reply {
        case offline, renewed(String), gateway(Int), rejected
    }
    static let reply = OSAllocatedUnfairLock<Reply>(initialState: .offline)
    // Mirror test_shape_chat.py's PROFILE and DAILY so both suites exercise the same turn.
    static let revision = "ba0b44b89d6a549e18f50d49141255123513327e7003d4ab08279b49111a03ac"
    enum ProfileReply {
        case empty, unavailable, saved(String)
    }
    static let profile = OSAllocatedUnfairLock<ProfileReply>(initialState: .empty)
    static let posts = OSAllocatedUnfairLock<[Data]>(initialState: [])
    enum Delivery { case disconnected, completed, unavailable, pending(XCTestExpectation), events(String) }
    static let delivery = OSAllocatedUnfairLock<Delivery>(initialState: .unavailable)
    static let cancelReply = OSAllocatedUnfairLock<Bool?>(initialState: nil)
    static let impressions = OSAllocatedUnfairLock<[(Int, String)]>(initialState: [])
    static let addedHistory = OSAllocatedUnfairLock<String>(initialState: "")
    static let historyOffline = OSAllocatedUnfairLock<Bool>(initialState: false)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    private func capturePost() {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = stream.read(&buffer, maxLength: 4096)
                if count <= 0 { break }
                data.append(contentsOf: buffer.prefix(count))
            }
        }
        Self.posts.withLock { [data] in $0.append(data) }
    }

    override func startLoading() {
        let url = request.url!
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer renewal-test")
        var status = 200
        var headers: [String: String]?
        let body: String
        switch url.lastPathComponent {
        case "me":
            switch Self.reply.withLock({ $0 }) {
            case .offline:
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
                return
            case let .renewed(expiry):
                body = #"{"username":"fixture","phone":"00000000000","role":"user","expires_at":"\#(expiry)"}"#
            case let .gateway(code):
                status = code
                body = "Gateway error"
            case .rejected:
                status = 401
                body = #"{"error":{"code":"session_expired","message":"登录已过期"}}"#
            }
        case "profile":
            switch Self.profile.withLock({ $0 }) {
            case .empty:
                body = #"{"profile":null,"guide_completed":true}"#
            case .unavailable:
                status = 503
                body = "Gateway error"
            case .saved(let revision):
                body = """
                {"profile_revision":"\(revision)","guide_completed":true,"profile":{
                    "calendar":"solar","year":2000,"month":1,"day":1,"gender":"female","birthplace":"上海",
                    "birth_longitude":121.47,"birth_timezone":"Asia/Shanghai","hour_known":true,
                    "hour":12,"minute":0,"leap_month":false,
                    "pillars":{"year":"己卯","month":"丙子","day":"戊午","hour":"戊午"}}}
                """
            }
        case "analysis": body = #"{"status":"ok","citations":[]}"#
        case "consent": body = #"{"enabled":false}"#
        case "cancel":
            XCTAssertEqual(request.httpMethod, "POST")
            if let cancelled = Self.cancelReply.withLock({ $0 }) {
                body = #"{"ok":true,"cancelled":\#(cancelled)}"#
            } else {
                status = 404
                body = "{}"
            }
        case "impressions":
            let offset = TimeZone.current.secondsFromGMT() / 60
            if request.httpMethod == "GET" {
                XCTAssertEqual(url.query, "offset=\(offset)")
            } else {
                XCTAssertEqual(request.httpMethod, "POST")
                capturePost()
            }
            (status, body) = Self.impressions.withLock {
                guard !$0.isEmpty else {
                    XCTFail("Unexpected impression request")
                    return (500, "{}")
                }
                return $0.removeFirst()
            }
        case "resume-fixture" where request.httpMethod == "DELETE", "logout" where request.httpMethod == "POST":
            body = #"{"ok":true}"#
        case "search" where request.httpMethod == "GET":
            body = """
            {"messages":[
                {"id":"protected","conversation_id":"fixture","role":"assistant","content":"合成回答","answer_mode":"tianji"},
                {"id":"normal","conversation_id":"fixture","role":"assistant","content":"正常聊天","answer_mode":"renli"}
            ]}
            """
        case "messages" where request.httpMethod == "GET":
            if Self.historyOffline.withLock({ $0 }) {
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
                return
            }
            body = """
            {"messages":[
                {"id":"old","role":"user","content":"旧消息","citations":[],"created_at":""},
                {"id":"photo","role":"user","content":"看图","citations":[],"created_at":"","image_id":"image-1","shape_context":null}
                \(Self.addedHistory.withLock { $0 })
            ]}
            """
        case "messages" where request.httpMethod == "POST":
            capturePost()
            switch Self.delivery.withLock({ $0 }) {
            case .events(let frames):
                headers = ["Content-Type": "text/event-stream"]
                body = frames
            case .pending(let posted):
                posted.fulfill()
                return
            case .disconnected:
                client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
                return
            case .completed:
                body = """
                {"user_message":{"id":"u","role":"user","content":"看这张图","citations":[],"created_at":""},
                 "message":{"id":"a","role":"assistant","content":"已完成","citations":[],"created_at":""}}
                """
            case .unavailable:
                status = 503
                body = "Gateway error"
            }
        default:
            XCTFail("Unexpected request: \(url.path)")
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
final class SessionRenewalTests: XCTestCase {
    func withChat(profile: SessionProtocol.ProfileReply = .empty,
                  perform: (GuiguiStore) async throws -> Void) async throws {
        SessionProtocol.profile.withLock { $0 = profile }
        let original = GuiguiAPI.session
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SessionProtocol.self]
        GuiguiAPI.session = URLSession(configuration: config)
        defer {
            GuiguiAPI.session.invalidateAndCancel()
            GuiguiAPI.session = original
            GuiguiVault.remove()
            SessionProtocol.posts.withLock { $0.removeAll() }
            SessionProtocol.delivery.withLock { $0 = .unavailable }
            SessionProtocol.cancelReply.withLock { $0 = nil }
            SessionProtocol.impressions.withLock { $0.removeAll() }
            SessionProtocol.addedHistory.withLock { $0 = "" }
            SessionProtocol.profile.withLock { $0 = .empty }
        }
        let expiry = "2099-01-01T00:00:00Z"
        SessionProtocol.reply.withLock { $0 = .renewed(expiry) }
        try GuiguiVault.save(GuiguiSession(token: "renewal-test", expires_at: expiry,
                                          username: "fixture", phone: "00000000000", role: "user"))
        let store = GuiguiStore()
        defer { store.birth.clearSchedule() }
        await store.start()
        let ready = expectation(description: "Mock profile and consent loaded")
        let observer = store.$profileLoaded.combineLatest(store.$consentLoaded)
            .first { $0.0 && $0.1 }.sink { _ in ready.fulfill() }
        await fulfillment(of: [ready], timeout: 5)
        observer.cancel()

        if case .saved = profile {
            let analyzed = expectation(description: "Initial chart loaded")
            let response = store.birth.$analysis.compactMap { $0 }.first().sink { _ in analyzed.fulfill() }
            await fulfillment(of: [analyzed], timeout: 10)
            response.cancel()
        }
        try await perform(store)
    }

    func requestBodies() throws -> [[String: Any]] {
        try SessionProtocol.posts.withLock { $0 }.map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: $0) as? [String: Any])
        }
    }

    func testProfessionalDisconnectAndRetryStayInRenliUntilDetailTap() async throws {
        try await withChat { store in
            let thread = GuiguiConversation(id: "fixture", title: "测试", created_at: "", updated_at: "")
            await store.open(thread)
            SessionProtocol.delivery.withLock {
                $0 = .events("""
                event: progress
                data: {"phase":"reading","sources":[{"book":"合成书","chapter":"合成章"}]}

                event: delta
                data: {"text":"先留出通道","answer_mode":"tianji"}

                \n
                """)
            }
            let checking = store.chat.$pendingMode.sink { mode in
                if mode == .tianji {
                    // @Published emits immediately before assignment, while the
                    // preceding unclassified reading phase is still on screen.
                    XCTAssertEqual(store.chat.renliProgress?.phase, .reading)
                    XCTAssertNil(store.chat.renliProgress?.sources)
                    store.chat.keepReading()
                }
            }
            await store.send(question: "合成问题")
            checking.cancel()
            XCTAssertEqual(store.chat.displayMode, .renli)
            XCTAssertEqual(store.chat.pendingMode, .tianji)
            XCTAssertEqual(store.streaming.renliSummary, "先留出通道")
            XCTAssertNotNil(store.failedDraft)
            let questionID = try XCTUnwrap(store.messages.last?.id)
            XCTAssertTrue(store.chat.openTianji(questionID))
            XCTAssertEqual(store.chat.displayMode, .tianji)
            XCTAssertEqual(store.chat.starPosition.expanded, .answer)
            store.chat.show(.renli)
            store.draft = "下一问"
            store.draftImages = [Data([4, 5])]
            SessionProtocol.delivery.withLock { $0 = .completed }
            await store.send(retrying: true)
            XCTAssertEqual(store.messages.last?.answerMode, .tianji)
            XCTAssertEqual(store.messages.last?.renliSummary, "已完成")
            XCTAssertEqual(store.chat.displayMode, .renli)
            XCTAssertNil(store.chat.starPosition.expanded)
            XCTAssertNil(store.chat.pendingMode)
            XCTAssertTrue(store.chat.openTianji("a"))
            XCTAssertEqual(store.chat.starPosition.expanded, .answer)
            XCTAssertEqual(store.draft, "下一问")
            XCTAssertEqual(store.draftImages, [Data([4, 5])])
            let posts = try self.requestBodies()
            XCTAssertEqual(posts.count, 2)
            XCTAssertEqual(posts.first?["client_id"] as? String, posts.last?["client_id"] as? String)
            store.startNew()
            XCTAssertEqual(store.chat.displayMode, .tianji)
            XCTAssertNil(store.chat.starPosition.expanded)
            XCTAssertNil(store.thread)
            XCTAssertTrue(store.draft.isEmpty && store.draftImages.isEmpty && store.messages.isEmpty)
            store.chat.show(.renli)
            SessionProtocol.addedHistory.withLock {
                $0 = #",{"id":"a","role":"assistant","content":"已完成","citations":[],"created_at":""}"#
            }
            await store.open(thread)
            XCTAssertEqual(store.messages.last?.answerMode, .tianji)
            store.chat.clear()
            await store.open(thread)
            XCTAssertNil(store.messages.last?.answerMode)
        }
    }

    func testRetryFromOpenTianjiAnswerKeepsTheFailedTurnExpanded() async throws {
        try await withChat { store in
            await store.open(GuiguiConversation(id: "fixture", title: "测试", created_at: "", updated_at: ""))
            SessionProtocol.delivery.withLock {
                $0 = .events("""
                event: delta
                data: {"text":"先留出通道","answer_mode":"tianji"}

                \n
                """)
            }
            let first = store.streaming.$text.filter { !$0.isEmpty }.sink { _ in
                guard let id = store.messages.last?.id else { return XCTFail("Missing pending question") }
                XCTAssertTrue(store.chat.openTianji(id))
            }
            await store.send(question: "屏风怎么放？")
            first.cancel()
            XCTAssertNotNil(store.failedDraft)
            let id = try XCTUnwrap(store.messages.last?.id)
            let position = store.chat.starPosition
            XCTAssertEqual(position.openedTurnID, id)
            XCTAssertEqual(position.expanded, .answer)
            XCTAssertEqual(store.chat.tianjiCardID, id)
            position.saveOffset(94, for: id)

            SessionProtocol.delivery.withLock { $0 = .completed }
            await store.send(retrying: true)
            XCTAssertNil(store.failedDraft)
            XCTAssertEqual(store.chat.displayMode, .tianji)
            XCTAssertEqual(store.chat.starPosition.openedTurnID, id)
            XCTAssertEqual(store.chat.starPosition.expanded, .answer)
            XCTAssertEqual(store.chat.starPosition.readingOffset, 94)
            XCTAssertEqual(store.chat.tianjiCardID, "a")
            XCTAssertEqual(try self.requestBodies().compactMap { $0["client_id"] as? String }, [id, id])
        }
    }

    func testProfessionalProgressIsNotReopenedAfterAManualReturn() async throws {
        try await withChat { store in
            await store.open(GuiguiConversation(id: "fixture", title: "测试", created_at: "", updated_at: ""))
            SessionProtocol.delivery.withLock {
                $0 = .events("""
                event: progress
                data: {"phase":"reading","answer_mode":"tianji","sources":[{"book":"合成书","chapter":"合成章"}]}

                event: delta
                data: {"text":"首段"}

                event: delta
                data: {"text":"续段","answer_mode":"tianji"}

                event: done
                data: {"user_message":{"id":"u","role":"user","content":"问题","citations":[],"created_at":""},"message":{"id":"a","role":"assistant","content":"回退回答","answer_mode":"renli","citations":[],"created_at":""}}

                \n
                """)
            }
            let first = store.streaming.$text.filter { $0 == "首段" }.sink { _ in
                XCTAssertEqual(store.chat.displayMode, .renli)
                XCTAssertEqual(store.chat.renliProgress?.phase, .reading)
                XCTAssertNil(store.chat.renliProgress?.sources)
                guard let id = store.messages.last?.id else { return XCTFail("Missing pending question") }
                XCTAssertTrue(store.chat.openTianji(id))
                XCTAssertEqual(store.chat.displayMode, .tianji)
                XCTAssertEqual(store.chat.starPosition.expanded, .answer)
                store.chat.show(.renli)
            }
            await store.send(question: "问题")
            first.cancel()
            XCTAssertEqual(store.chat.starPosition.expanded, .answer)
            XCTAssertEqual(try self.requestBodies().count, 1)
            XCTAssertEqual(store.chat.displayMode, .renli)
            XCTAssertEqual(store.messages.last?.id, "a")
            XCTAssertEqual(store.messages.last?.answerMode, .tianji)
        }
    }

    func testEditingOnlyInterruptedReadingReturnsToConversationWithOriginalDraft() async throws {
        try await withChat { store in
            await store.open(GuiguiConversation(id: "fixture", title: "测试", created_at: "", updated_at: ""))
            SessionProtocol.delivery.withLock {
                $0 = .events("""
                event: delta
                data: {"text":"先看过道","answer_mode":"tianji"}

                \n
                """)
            }
            let question = "屏风怎么摆？"
            await store.send(question: question)
            let id = try XCTUnwrap(store.messages.last?.id)
            XCTAssertEqual(store.failedDraft, question)
            XCTAssertTrue(store.chat.openTianji(id))
            XCTAssertEqual(store.chat.displayMode, .tianji)
            store.editFailed()
            XCTAssertEqual(store.draft, question)
            XCTAssertNil(store.failedDraft)
            XCTAssertFalse(store.messages.contains { $0.id == id })
            XCTAssertEqual(store.chat.displayMode, .renli)
            XCTAssertNil(store.chat.tianjiCardID)
            XCTAssertNil(store.chat.starPosition.openedTurnID)
            XCTAssertNil(store.chat.starPosition.expanded)
            XCTAssertEqual(try self.requestBodies().count, 1)
        }
    }

    func testOrdinaryReplyReturnsWhileDraftingButDoesNotDisplaceExplicitHistoryReading() async throws {
        try await withChat { store in
            SessionProtocol.addedHistory.withLock {
                $0 = """
                ,{"id":"q","role":"user","content":"原题","citations":[],"created_at":""},
                {"id":"a","role":"assistant","content":"原答","answer_mode":"tianji","citations":[],"created_at":""}
                """
            }
            await store.open(GuiguiConversation(id: "fixture", title: "测试", created_at: "", updated_at: ""))
            for i in 1...2 {
                XCTAssertTrue(store.chat.openTianji("a"))
                SessionProtocol.delivery.withLock {
                    $0 = .events("""
                    event: progress
                    data: {"phase":"reading"}

                    event: done
                    data: {"user_message":{"id":"u\(i)","role":"user","content":"聊日常","citations":[],"created_at":""},"message":{"id":"r\(i)","role":"assistant","content":"好呀","answer_mode":"renli","citations":[],"created_at":""}}

                    \n
                    """)
                }
                let progress = store.chat.$thinkingProgress.first { $0?.phase == .reading }.sink { _ in
                    XCTAssertNil(store.chat.pendingMode)
                    XCTAssertEqual(store.chat.displayMode, .tianji)
                    // A pre-classification reading signal alone is not a user-selected older turn.
                    store.chat.keepReading()
                    store.draft = "下一条\(i)"
                    if i == 2 {
                        XCTAssertTrue(store.chat.openTianji("a"))
                        store.chat.starPosition.saveOffset(85, for: "q")
                    }
                }
                await store.send(question: "聊日常")
                progress.cancel()
                XCTAssertEqual(store.messages.last?.answerMode, .renli)
                XCTAssertEqual(store.messages.last?.id, "r\(i)")
                XCTAssertEqual(store.draft, "下一条\(i)")
                if i == 1 {
                    XCTAssertEqual(store.chat.displayMode, .renli)
                    XCTAssertNil(store.chat.tianjiCardID)
                } else {
                    XCTAssertEqual(store.chat.displayMode, .tianji)
                    XCTAssertEqual(store.chat.tianjiCardID, "a")
                    XCTAssertEqual(store.chat.starPosition.readingOffset, 85)
                }
            }
            XCTAssertEqual(try self.requestBodies().count, 2)
        }
    }

    func testDoneOnlyProfessionalFollowUpAndExplicitStarNavigation() async throws {
        try await withChat { store in
            await store.open(GuiguiConversation(id: "fixture", title: "测试", created_at: "", updated_at: ""))
            func reply(_ id: Int, mode: String = "tianji") {
                SessionProtocol.delivery.withLock {
                    $0 = .events("""
                    event: done
                    data: {"user_message":{"id":"q\(id)","role":"user","content":"问题\(id)","citations":[],"created_at":""},"message":{"id":"a\(id)","role":"assistant","content":"合成回答\(id)","answer_mode":"\(mode)","citations":[],"created_at":""}}

                    \n
                    """)
                }
            }
            for index in 1...2 {
                reply(index)
                await store.send(question: "问题\(index)")
                XCTAssertEqual(store.chat.displayMode, .renli)
                XCTAssertEqual(store.messages.last?.answerMode, .tianji)
            }
            XCTAssertTrue(store.chat.openTianji("a1"))
            XCTAssertEqual(store.chat.tianjiCardID, "a1")
            XCTAssertEqual(store.chat.starPosition.past, "q1")
            XCTAssertEqual(store.chat.starPosition.expanded, .answer)
            store.chat.starPosition.saveOffset(75, for: "q1")
            reply(3)
            await store.send(question: "问题3")
            XCTAssertEqual(store.chat.displayMode, .tianji)
            // The new article follows the latest reply, but collapse still returns to the tapped card.
            XCTAssertEqual(store.messages.last?.id, "a3")
            XCTAssertEqual(store.chat.tianjiCardID, "a1")
            XCTAssertNil(store.chat.starPosition.past)
            XCTAssertNil(store.chat.starPosition.readingOffset)
            XCTAssertNil(store.chat.starPosition.expanded)
            reply(4, mode: "renli")
            await store.send(question: "问题4")
            XCTAssertEqual(store.chat.displayMode, .renli)
            XCTAssertNil(store.chat.tianjiCardID)
            XCTAssertEqual(try self.requestBodies().count, 4)
        }
    }

    func testSearchHitRefreshesMissingTurnWithoutLosingDraftOrOpeningLatest() async throws {
        try await withChat { store in
            let thread = GuiguiConversation(id: "fixture", title: "测试", created_at: "", updated_at: "")
            await store.open(thread)
            store.draft = "保留草稿"
            let hits = try await store.searchMemory("合成")
            XCTAssertEqual(hits.map(\.answerMode), [.tianji, .renli])
            SessionProtocol.addedHistory.withLock {
                $0 = """
                ,{"id":"q","role":"user","content":"问题","citations":[],"created_at":""},
                {"id":"protected","role":"assistant","content":"合成回答","citations":[],"created_at":""},
                {"id":"other","role":"user","content":"后一个问题","citations":[],"created_at":""},
                {"id":"normal","role":"assistant","content":"正常聊天","citations":[],"created_at":""}
                """
            }
            let id = try XCTUnwrap(hits.first?.id)
            await store.chat.open(thread, store: store, targetAnswer: id)
            XCTAssertEqual(store.chat.displayMode, .renli)
            XCTAssertEqual(hits.first?.renliSummary, "合成回答")
            XCTAssertTrue(store.chat.openTianji(id))
            XCTAssertEqual(store.chat.tianjiCardID, id)
            XCTAssertEqual(store.chat.starPosition.past, "q")
            XCTAssertEqual(store.chat.starPosition.expanded, .answer)
            XCTAssertEqual(store.messages.first(where: { $0.id == id })?.answerMode, .tianji)
            XCTAssertEqual(store.draft, "保留草稿")
        }
    }

    func testFailedSwitchKeepsExpandedTurnAndOffsetUntilHistoryLoads() async throws {
        try await withChat { store in
            let a = GuiguiConversation(id: "a", title: "A", created_at: "", updated_at: "")
            let b = GuiguiConversation(id: "b", title: "B", created_at: "", updated_at: "")
            SessionProtocol.addedHistory.withLock {
                $0 = """
                ,{"id":"q","role":"user","content":"原题","citations":[],"created_at":""},
                {"id":"answer","role":"assistant","content":"原答","answer_mode":"tianji","citations":[],"created_at":""},
                {"id":"later","role":"user","content":"后续问题","citations":[],"created_at":""},
                {"id":"latest","role":"assistant","content":"后续回复","citations":[],"created_at":""}
                """
            }
            await store.open(a)
            XCTAssertTrue(store.chat.openTianji("answer"))
            let selection = store.selection
            store.chat.starPosition.saveOffset(180, for: "q")
            store.draft = "保留草稿"

            SessionProtocol.historyOffline.withLock { $0 = true }
            await store.open(b)
            SessionProtocol.historyOffline.withLock { $0 = false }
            XCTAssertNotNil(store.error)
            XCTAssertFalse(store.loadingMessages)
            XCTAssertEqual(store.thread?.id, a.id)
            XCTAssertEqual(store.selection, selection)
            XCTAssertEqual(store.chat.starPosition.past, "q")
            XCTAssertEqual(store.chat.starPosition.openedTurnID, "q")
            XCTAssertEqual(store.chat.starPosition.expanded, .answer)
            XCTAssertEqual(store.chat.starPosition.readingOffset, 180)
            XCTAssertEqual(store.chat.tianjiCardID, "answer")
            XCTAssertEqual(store.draft, "保留草稿")

            store.error = nil
            SessionProtocol.addedHistory.withLock { $0 = "" }
            await store.open(b)
            XCTAssertEqual(store.thread?.id, b.id)
            XCTAssertNotEqual(store.selection, selection)
            XCTAssertNil(store.chat.starPosition.past)
            XCTAssertNil(store.chat.starPosition.openedTurnID)
            XCTAssertNil(store.chat.starPosition.expanded)
            XCTAssertNil(store.chat.starPosition.readingOffset)
            XCTAssertNil(store.chat.tianjiCardID)
            XCTAssertTrue(store.draft.isEmpty)
        }
    }

    func testMemoryJumpWhileSendingRequiresOnlyTianjiAnswersToBeLocal() async throws {
        try await withChat { store in
            let thread = GuiguiConversation(id: "fixture", title: "测试", created_at: "", updated_at: "")
            for synced in [false, true] {
                if synced {
                    SessionProtocol.addedHistory.withLock {
                        $0 = #",{"id":"protected","role":"assistant","content":"合成回答","answer_mode":"tianji","citations":[],"created_at":""}"#
                    }
                }
                await store.open(thread)
                let posted = self.expectation(description: "Waiting for done")
                SessionProtocol.delivery.withLock { $0 = .pending(posted) }
                let job = Task { await store.send(question: "问题") }
                await self.fulfillment(of: [posted], timeout: 4)
                let hits = try await store.searchMemory("合成")
                XCTAssertTrue(store.sending)
                store.startNew()
                XCTAssertEqual(store.thread?.id, thread.id)
                XCTAssertEqual(hits.map(store.chat.canOpenMemory), [synced, true])
                if synced { XCTAssertTrue(store.chat.openTianji("protected")) }
                store.chat.clear()
                await job.value
            }
        }
    }

    func testStopUsesCancellationResultWithoutRegenerating() async throws {
        try await withChat { store in
            await store.open(GuiguiConversation(id: "fixture", title: "聊天", created_at: "", updated_at: ""))
            let cases: [(Bool?, String)] = [
                (false, "已停止接收，回答可能已完成，可在历史中查看"),
                (true, "已停止生成"),
                (nil, "已停止接收，未能确认服务端已停止。")
            ]
            for (index, pair) in cases.enumerated() {
                let posted = self.expectation(description: "Message submitted")
                SessionProtocol.delivery.withLock { $0 = .pending(posted) }
                SessionProtocol.cancelReply.withLock { $0 = pair.0 }
                let send = Task { await store.send(question: "问题") }
                await self.fulfillment(of: [posted], timeout: 4)
                store.stopAnswer()
                XCTAssertEqual(store.turnIssue, "已停止接收，正在确认取消结果。")
                let confirmed = self.expectation(description: pair.1)
                let change = store.chat.$turnIssue.first { $0 == pair.1 }.sink { _ in confirmed.fulfill() }
                await self.fulfillment(of: [confirmed], timeout: 4)
                change.cancel()
                await send.value
                XCTAssertEqual(try self.requestBodies().count, index + 1)
                XCTAssertEqual(store.failedDraft, "问题")
            }
        }
    }

    func testReselectFetchesOnlyMatchingCompletedTurnAndLeavesNextDraftAlone() async throws {
        let revision = SessionProtocol.revision
        try await withChat(profile: .saved(revision)) { store in
            let thread = GuiguiConversation(id: "fixture", title: "聊天", created_at: "", updated_at: "")
            await store.open(thread)
            let selection = store.selection
            let posted = self.expectation(description: "已送达")
            SessionProtocol.delivery.withLock { $0 = .pending(posted) }
            SessionProtocol.cancelReply.withLock { $0 = false }
            let scope = try XCTUnwrap(store.shapeScope)
            let chart = GuiguiShapeContext(mode: "explicit", profile_revision: revision, layer: "natal",
                observed_at: "2023-12-26T04:00:00Z", timezone: "Asia/Shanghai", screen: "map")
            store.rememberShape(chart, scope: scope, explicit: true)
            store.draft = "同一句"
            let send = Task { await store.send() }
            await self.fulfillment(of: [posted], timeout: 4)
            store.stopAnswer()
            await send.value
            let request = try XCTUnwrap(self.requestBodies().first)
            let client = try XCTUnwrap(request["client_id"] as? String)
            let json = String(decoding: try JSONEncoder().encode(chart), as: UTF8.self)
            XCTAssertEqual(request["shape_context"] as? NSDictionary, try GuiguiAPI.json(chart) as NSDictionary)
            store.removeShape()
            store.rememberShape(chart, scope: scope, explicit: true)
            store.draft = "下一条"
            let image = Data([0xff, 0xd8, 0xff, 0xd9])
            store.draftImages = [image]
            func addReply(to id: String) {
                SessionProtocol.addedHistory.withLock {
                    $0 = """
                    ,{"id":"u","role":"user","content":"同一句","citations":[],"created_at":"","shape_context":\(json)},
                    {"id":"a","role":"assistant","content":"已保存的回答","client_id":"\(id)","citations":[],"created_at":""}
                    """
                }
            }
            addReply(to: "other")
            await store.open(thread)
            XCTAssertEqual(store.failedDraft, "同一句")
            XCTAssertEqual(store.messages.last?.id, client)
            addReply(to: client)
            await store.open(thread)
            XCTAssertEqual(store.messages.last?.content, "已保存的回答")
            XCTAssertNil(store.failedDraft)
            XCTAssertNil(store.turnIssue)
            XCTAssertEqual(store.draft, "下一条")
            XCTAssertEqual(store.draftImages, [image])
            XCTAssertEqual(store.selection, selection)
            XCTAssertEqual(try self.requestBodies().count, 1)
            // A newly attached copy of the same chart must survive the old request completing.
            XCTAssertEqual(store.shapeCandidate, chart)
            SessionProtocol.delivery.withLock { $0 = .completed }
            await store.send()
            let next = try XCTUnwrap(self.requestBodies().last)
            XCTAssertNotNil(next["image_jpeg"])
            XCTAssertEqual(next["shape_context"] as? NSDictionary, try GuiguiAPI.json(chart) as NSDictionary)
        }
    }

    func testReloadedHistoryUpdatesImplicitReferenceButRespectsDraftChoices() async throws {
        let revision = SessionProtocol.revision
        try await withChat(profile: .saved(revision)) { store in
            func reload(_ id: String, _ shape: GuiguiShapeContext?) async throws {
                let value = String(decoding: try JSONEncoder().encode(shape), as: UTF8.self)
                SessionProtocol.addedHistory.withLock {
                    $0 += """
                    ,{"id":"u\(id)","role":"user","content":"看看","citations":[],"created_at":"","shape_context":\(value)},
                    {"id":"a\(id)","role":"assistant","content":"回复","citations":[],"created_at":""}
                    """
                }
                await store.open(GuiguiConversation(id: "fixture", title: "聊天", created_at: "", updated_at: id))
            }
            func reference(_ layer: String) -> GuiguiShapeContext {
                GuiguiShapeContext(mode: "explicit", profile_revision: revision, layer: layer,
                    observed_at: "2023-12-26T04:00:00Z", timezone: "Asia/Shanghai", screen: layer == "ripple" ? "ripple" : "map")
            }
            try await reload("1", reference("year"))
            let scope = try XCTUnwrap(store.shapeScope)
            XCTAssertEqual(store.shapeCandidate?.layer, "year")
            store.draft = "下一条"
            try await reload("2", reference("ripple"))
            XCTAssertNil(store.shapeCandidate)
            try await reload("3", reference("day"))
            XCTAssertEqual(store.shapeCandidate?.layer, "day")
            XCTAssertEqual(store.shapeCandidate?.mode, "implicit")
            try await reload("4", nil)
            XCTAssertNil(store.shapeCandidate)
            store.rememberShape(reference("year"), scope: scope, explicit: true)
            try await reload("5", reference("day"))
            XCTAssertEqual(store.shapeCandidate, reference("year"))
            store.removeShape()
            try await reload("6", reference("day"))
            XCTAssertNil(store.shapeCandidate)
            XCTAssertEqual(store.messages.last?.id, "a6")
            XCTAssertEqual(store.draft, "下一条")
        }
    }

    func testConfirmedLeaveDiscardsOnlyTheUnsentExplicitReference() async throws {
        let revision = SessionProtocol.revision
        try await withChat(profile: .saved(revision)) { store in
            let a = GuiguiConversation(id: "a", title: "A", created_at: "", updated_at: "")
            let b = GuiguiConversation(id: "b", title: "B", created_at: "", updated_at: "")
            let manual = GuiguiShapeContext(mode: "explicit", profile_revision: revision, layer: "year",
                observed_at: "2023-12-26T04:00:00Z", timezone: "Asia/Shanghai", screen: "map")
            let prior = GuiguiShapeContext(profile_revision: revision, layer: "day",
                observed_at: "2023-12-25T04:00:00Z", timezone: "Asia/Shanghai", screen: "map")
            let shape = String(decoding: try JSONEncoder().encode(prior), as: UTF8.self)
            let history = #",{"id":"u","role":"user","content":"看看","citations":[],"created_at":"","shape_context":\#(shape)}"#
            func open(_ thread: GuiguiConversation) async {
                SessionProtocol.addedHistory.withLock { $0 = thread.id == b.id ? history : "" }
                await store.open(thread)
            }

            await open(a)
            store.rememberShape(manual, scope: try XCTUnwrap(store.shapeScope), explicit: true)
            await open(a)
            XCTAssertEqual(store.shapeCandidate, manual)
            SessionProtocol.addedHistory.withLock { $0 = ",{}" } // A failed read must not discard the draft.
            await store.open(b)
            XCTAssertEqual(store.thread?.id, a.id)
            XCTAssertEqual(store.shapeCandidate, manual)
            XCTAssertEqual(store.draft, manual.prefill)

            store.startNew()
            await open(a)
            XCTAssertNil(store.shapeCandidate)
            XCTAssertTrue(store.draft.isEmpty)

            await open(b)
            XCTAssertEqual(store.shapeCandidate, prior)
            store.rememberShape(manual, scope: try XCTUnwrap(store.shapeScope), explicit: true)
            XCTAssertEqual(store.shapeCandidate, manual)
            await open(a)
            await open(b)
            XCTAssertEqual(store.shapeCandidate, prior)
            store.removeShape()
            await open(a)
            await open(b)
            XCTAssertNil(store.shapeCandidate)
        }
    }

    func testHistoricalQuestionReplacesAnImplicitChartWithoutLosingANewSelection() async throws {
        let revision = SessionProtocol.revision
        try await withChat(profile: .saved(revision)) { store in
            await store.open(GuiguiConversation(id: "fixture", title: "聊天", created_at: "", updated_at: ""))
            let scope = try XCTUnwrap(store.shapeScope)
            let year = GuiguiShapeContext(profile_revision: revision, layer: "year",
                observed_at: "2023-12-27T04:00:00Z", timezone: "Asia/Shanghai", screen: "map")
            let hour = GuiguiShapeContext(mode: "explicit", profile_revision: revision, layer: "ripple",
                observed_at: "2023-12-26T04:00:00Z", timezone: "Asia/Shanghai", screen: "ripple")
            SessionProtocol.delivery.withLock { $0 = .completed }
            store.rememberShape(year, scope: scope, explicit: false)
            await store.send(question: "这个时辰宜做什么？", reference: hour)
            store.draft = "为什么会这样？"
            await store.send()
            let posts = try self.requestBodies()
            guard posts.count == 2 else { return XCTFail("Expected two requests") }
            XCTAssertEqual(posts[0]["shape_context"] as? NSDictionary, try GuiguiAPI.json(hour) as NSDictionary)
            XCTAssertNil(posts[1]["shape_context"])
            store.rememberShape(year, scope: scope, explicit: true)
            await store.send(question: "这个时辰宜做什么？", reference: hour)
            XCTAssertEqual(store.shapeCandidate?.layer, "year")
            XCTAssertEqual(store.shapeCandidate?.mode, "explicit")
        }
    }

    func testImmediateRetryAfterCancelMissUsesSameIDAndClearsNotice() async throws {
        try await withChat { store in
            await store.open(GuiguiConversation(id: "fixture", title: "聊天", created_at: "", updated_at: ""))
            let posted = self.expectation(description: "Message submitted")
            SessionProtocol.delivery.withLock { $0 = .pending(posted) }
            SessionProtocol.cancelReply.withLock { $0 = false }
            let send = Task { await store.send(question: "看这张图") }
            await self.fulfillment(of: [posted], timeout: 4)
            store.stopAnswer()
            SessionProtocol.delivery.withLock { $0 = .completed }
            await store.send(retrying: true)
            await send.value
            let posts = try self.requestBodies()
            XCTAssertEqual(posts.count, 2)
            XCTAssertEqual(try XCTUnwrap(posts.first?["client_id"] as? String), posts.last?["client_id"] as? String)
            XCTAssertEqual(store.messages.last?.content, "已完成")
            XCTAssertNil(store.turnIssue)
        }
    }

    func testBackgroundNetworkLossWaitsForActivationAndReplaysSameImage() async throws {
        try await checkBackgroundImageReplay(images: [Data([0xff, 0xd8, 0xff, 0xd9])])
    }

    func testBackgroundImageBatchReplaysWithExplicitReference() async throws {
        try await checkBackgroundImageReplay(images: [Data([0xff, 0xd8, 1, 0xff, 0xd9]), Data([0xff, 0xd8, 2, 0xff, 0xd9])])
    }

    private func checkBackgroundImageReplay(images: [Data]) async throws {
        let revision = SessionProtocol.revision
        try await withChat(profile: images.count == 1 ? .empty : .saved(revision)) { store in
            await store.open(GuiguiConversation(id: "fixture", title: "聊天", created_at: "", updated_at: ""))
            let shape = GuiguiShapeContext(mode: "explicit", profile_revision: revision, layer: "day",
                observed_at: "2023-12-27T04:00:00Z", timezone: "Asia/Shanghai", screen: "map",
                pillar: "己未", channel: "stem", target_slot: 2)
            if images.count > 1 {
                store.rememberShape(shape, scope: try XCTUnwrap(store.shapeScope), explicit: true)
            }
            let question = images.count == 1 ? "看这张图" : "对比这两张图"
            store.draft = question
            store.draftImages = images
            SessionProtocol.delivery.withLock { $0 = .disconnected }
            let paused = expectation(description: "Wait for the foreground before replay")
            let progress = store.chat.$thinkingProgress.first { $0?.phase == .reconnecting }.sink { _ in paused.fulfill() }
            store.chat.setBackground(true)
            let send = Task { await store.send() }
            await fulfillment(of: [paused], timeout: 5)
            progress.cancel()
            XCTAssertTrue(store.sending)
            XCTAssertNil(store.failedDraft)
            XCTAssertEqual(try self.requestBodies().count, 1)
            store.draft = "下一条"
            SessionProtocol.delivery.withLock { $0 = .completed }
            store.chat.setBackground(false)
            await send.value
            let bodies = try self.requestBodies()
            XCTAssertEqual(bodies.count, 2)
            let id = try XCTUnwrap(bodies.first?["client_id"] as? String)
            for body in bodies {
                XCTAssertEqual(body["client_id"] as? String, id)
                XCTAssertEqual(body["continue_in_background"] as? Bool, true)
                XCTAssertEqual(body["content"] as? String, question)
                if images.count == 1 {
                    XCTAssertEqual(body["image_jpeg"] as? String, images[0].base64EncodedString())
                    XCTAssertNil(body["image_jpegs"])
                    XCTAssertTrue(body["shape_context"] is NSNull)
                } else {
                    XCTAssertNil(body["image_jpeg"])
                    XCTAssertEqual(body["image_jpegs"] as? [String], images.map { $0.base64EncodedString() })
                    XCTAssertEqual(body["shape_context"] as? NSDictionary, try GuiguiAPI.json(shape) as NSDictionary)
                }
            }
            XCTAssertEqual(store.messages.map(\.id), ["old", "photo", "u", "a"])
            XCTAssertEqual(store.draft, "下一条")
            XCTAssertNil(store.turnIssue)
            XCTAssertFalse(store.sending)
        }
    }

    func testForegroundNetworkLossDoesNotReplayOnSubsequentBackgrounding() async throws {
        try await withChat { store in
            await store.open(GuiguiConversation(id: "fixture", title: "聊天", created_at: "", updated_at: ""))
            SessionProtocol.delivery.withLock { $0 = .disconnected }
            await store.send(question: "前台提问")
            store.chat.setBackground(true)
            store.chat.setBackground(false)
            XCTAssertEqual(try self.requestBodies().count, 1)
            XCTAssertEqual(store.failedDraft, "前台提问")
            XCTAssertFalse(store.sending)
        }
    }

    func testImageHistoryRetryAndTextIsolation() async throws {
        try await withChat { store in
            let image = Data([0xff, 0xd8, 0xff, 0xd9])
            store.draftImages = [image]
            await store.open(GuiguiConversation(id: "fixture", title: "聊天", created_at: "", updated_at: ""))
            XCTAssertTrue(store.draftImages.isEmpty)
            XCTAssertEqual(store.messages.map(\.image_id), [nil, "image-1"])
            XCTAssertEqual(store.messages.last?.localImages, [])

            store.draftImages = [image]
            await store.send()
            XCTAssertTrue(store.draftImages.isEmpty)
            XCTAssertEqual(store.messages.last?.localImages, [image])
            XCTAssertNotNil(store.failedDraft)
            await store.send(retrying: true)
            XCTAssertEqual(store.messages.count, 3)
            store.editFailed()
            XCTAssertEqual(store.messages.count, 2)
            XCTAssertEqual(store.draftImages, [image])
            XCTAssertTrue(store.draft.isEmpty)

            await store.send(question: "普通提问")
            XCTAssertEqual(store.draftImages, [image])
            XCTAssertEqual(store.messages.last?.localImages, [])
            let posts = try self.requestBodies()
            guard posts.count == 3 else { return XCTFail("Expected image, retry and text requests") }
            let id = try XCTUnwrap(posts[0]["client_id"] as? String)
            for post in posts.prefix(2) {
                XCTAssertEqual(post["client_id"] as? String, id)
                XCTAssertEqual(post["image_jpeg"] as? String, image.base64EncodedString())
                XCTAssertNil(post["image_jpegs"])
                XCTAssertEqual(post["content"] as? String, "请帮我看看这张图片。")
                XCTAssertTrue(post["shape_context"] is NSNull)
            }
            XCTAssertEqual(posts[2]["content"] as? String, "普通提问")
            XCTAssertNil(posts[2]["image_jpeg"])
            XCTAssertNil(posts[2]["image_jpegs"])
            store.startNew()
            XCTAssertTrue(store.draftImages.isEmpty)
            XCTAssertNil(store.failedDraft)
        }
    }

    func testOrderedImagesRetryEditHistoryAndAccountIsolation() async throws {
        try await withChat { store in
            let images = (1...4).map { Data([0xff, 0xd8, UInt8($0), 0xff, 0xd9]) }
            SessionProtocol.addedHistory.withLock {
                $0 = #",{"id":"many","role":"user","content":"多图","citations":[],"created_at":"","image_id":"b","image_ids":["b","a","d","c"]}"#
            }
            let thread = GuiguiConversation(id: "fixture", title: "聊天", created_at: "", updated_at: "")
            await store.open(thread)
            XCTAssertEqual(store.messages.last?.imageIDs, ["b", "a", "d", "c"])
            XCTAssertEqual(store.messages.last?.image_id, "b")
            store.draftImages = images
            SessionProtocol.delivery.withLock { $0 = .disconnected }
            await store.send()
            XCTAssertEqual(store.messages.last?.localImages, images)
            XCTAssertTrue(store.draftImages.isEmpty)
            store.draftImages = [images[2]]
            await store.open(thread)
            await store.send(retrying: true)
            let posts = try self.requestBodies()
            XCTAssertEqual(posts.count, 2)
            let id = try XCTUnwrap(posts.first?["client_id"] as? String)
            for post in posts {
                XCTAssertEqual(post["client_id"] as? String, id)
                XCTAssertEqual(post["content"] as? String, "请帮我看看这些图片。")
                XCTAssertNil(post["image_jpeg"])
                XCTAssertEqual(post["image_jpegs"] as? [String], images.map { $0.base64EncodedString() })
                XCTAssertTrue(post["shape_context"] is NSNull)
            }
            XCTAssertFalse(store.canEditFailed)
            XCTAssertEqual(store.draftImages, [images[2]])
            store.draftImages = []
            store.editFailed()
            XCTAssertEqual(store.draftImages, images)
            XCTAssertTrue(store.draft.isEmpty)
            store.chat.clear()
            XCTAssertTrue(store.draftImages.isEmpty)
            XCTAssertTrue(store.messages.isEmpty)
            XCTAssertNil(store.failedDraft)
        }
    }

    func testOversizedImageBatchKeepsDraftAndSendsNothing() async throws {
        try await withChat { store in
            await store.open(GuiguiConversation(id: "fixture", title: "聊天", created_at: "", updated_at: ""))
            let image = Data([0xff, 0xd8, 0xff, 0xd9])
            for images in [Array(repeating: image, count: 5), [image, Data(count: 2 * 1024 * 1024 + 1)]] {
                store.draftImages = images
                await store.send()
                XCTAssertEqual(store.draftImages, images)
                XCTAssertNotNil(store.error)
                store.error = nil
            }
            XCTAssertTrue(try self.requestBodies().isEmpty)
        }
    }

    func testStoppedQuickQuestionReplacesWhitespaceOnlyOnEdit() async throws {
        try await withChat { store in
            await store.open(GuiguiConversation(id: "fixture", title: "聊天", created_at: "", updated_at: ""))
            let posted = self.expectation(description: "快问已发送")
            SessionProtocol.delivery.withLock { $0 = .pending(posted) }
            let question = "八字里的日主怎么看？"
            store.draft = " "
            let send = Task { await store.send(question: question) }
            await self.fulfillment(of: [posted], timeout: 4)
            XCTAssertEqual(store.draft, " ")
            store.stopAnswer()
            await send.value
            XCTAssertTrue(store.canEditFailed)
            XCTAssertEqual(store.draft, " ")
            XCTAssertEqual(store.failedDraft, question)
            store.editFailed()
            XCTAssertEqual(store.draft, question)
            XCTAssertNil(store.failedDraft)
            XCTAssertEqual(try self.requestBodies().count, 1)
        }
    }

    func testFailedEditProtectsReselectedReferenceAfterErasingPrefill() async throws {
        let revision = SessionProtocol.revision
        try await withChat(profile: .saved(revision)) { store in
            await store.open(GuiguiConversation(id: "fixture", title: "聊天", created_at: "", updated_at: ""))
            let scope = try XCTUnwrap(store.shapeScope)
            let chart = GuiguiShapeContext(mode: "explicit", profile_revision: revision, layer: "year",
                observed_at: "2023-12-26T04:00:00Z", timezone: "Asia/Shanghai", screen: "map")
            store.rememberShape(chart, scope: scope, explicit: true)
            await store.send()
            XCTAssertTrue(store.canEditFailed)
            store.rememberShape(chart, scope: scope, explicit: true)
            store.draft = "　\n"
            XCTAssertFalse(store.canEditFailed)
            store.editFailed()
            XCTAssertEqual(store.shapeCandidate, chart)
            XCTAssertEqual(store.draft, "　\n")
            XCTAssertEqual(store.failedDraft, chart.prefill)
        }
    }

    func testEditingFailedTurnPreservesNewTextAndImage() async throws {
        try await withChat { store in
            await store.open(GuiguiConversation(id: "fixture", title: "聊天", created_at: "", updated_at: ""))
            store.draft = "第一条"
            await store.send()
            XCTAssertTrue(store.canEditFailed)

            store.draft = "新的输入"
            XCTAssertFalse(store.canEditFailed)
            store.editFailed()
            XCTAssertEqual(store.draft, "新的输入")
            XCTAssertEqual(store.failedDraft, "第一条")

            store.draft = ""
            let newImage = Data([0xff, 0xd8, 0xff, 0xd9])
            store.draftImages = [newImage]
            XCTAssertFalse(store.canEditFailed)
            store.editFailed()
            XCTAssertEqual(store.draftImages, [newImage])
            XCTAssertTrue(store.draft.isEmpty)
            XCTAssertEqual(store.failedDraft, "第一条")

            store.draftImages = []
            store.editFailed()
            XCTAssertEqual(store.draft, "第一条")
            XCTAssertNil(store.failedDraft)
        }
    }

    func testRetryKeepsOriginalCityAndNewTurnsUseLatestSetting() async throws {
        try await withChat { store in
            let username = try XCTUnwrap(store.session?.username)
            let original = GuiguiCurrentCity.saved(for: username)
            defer { GuiguiCurrentCity.save(original, for: username) }
            let hz = GuiguiCurrentCity(country: "CN", province: "浙江省", city: "杭州市")
            let la = GuiguiCurrentCity(country: "US", province: "California", city: "Los Angeles")
            await store.open(GuiguiConversation(id: "fixture", title: "聊天", created_at: "", updated_at: ""))
            GuiguiCurrentCity.save(hz, for: username)
            await store.send(question: "今天十二时辰宜忌")
            GuiguiCurrentCity.save(la, for: username)
            await store.send(retrying: true)
            await store.send(question: "当地几点")
            GuiguiCurrentCity.save(nil, for: username)
            await store.send(question: "普通提问")
            let bodies = try self.requestBodies()
            let cities = bodies.map { $0["current_city"] as? [String: String] }
            XCTAssertEqual(cities.map { $0?["city"] }, ["杭州市", "杭州市", "Los Angeles", nil])
            XCTAssertEqual(cities.first ?? nil, ["country": "CN", "province": "浙江省", "city": "杭州市"])
            XCTAssertNil(bodies.last?["current_city"])
        }
    }

    func testRetryFreezesTransmittedReferenceAcrossProfileOutages() async throws {
        let revision = SessionProtocol.revision
        try await withChat(profile: .saved(revision)) { store in
            await store.open(GuiguiConversation(id: "fixture", title: "聊天", created_at: "", updated_at: ""))
            let scope = try XCTUnwrap(store.shapeScope)
            let shape = GuiguiShapeContext(profile_revision: revision, layer: "day",
                observed_at: "2023-12-27T04:00:00Z", timezone: "Asia/Shanghai", screen: "map",
                pillar: "己未", channel: "stem", target_slot: 2)
            for initiallyOnline in [true, false] {
                store.rememberShape(shape, scope: scope, explicit: false)
                store.draft = "帮我解释一下复利"
                SessionProtocol.profile.withLock { $0 = initiallyOnline ? .saved(revision) : .unavailable }
                await store.send()
                XCTAssertNotNil(store.failedDraft)
                SessionProtocol.profile.withLock { $0 = initiallyOnline ? .unavailable : .saved(revision) }
                await store.send(retrying: true)
            }
            let posts = try self.requestBodies()
            guard posts.count == 4 else { return XCTFail("Expected two initial sends and two retries") }
            let ids = try posts.map { try XCTUnwrap($0["client_id"] as? String) }
            XCTAssertEqual(ids[0], ids[1])
            XCTAssertEqual(ids[2], ids[3])
            XCTAssertNotEqual(ids[0], ids[2])
            for post in posts {
                XCTAssertEqual(post["content"] as? String, "帮我解释一下复利")
            }
            let expected = try GuiguiAPI.json(shape) as NSDictionary
            for post in posts.prefix(2) {
                XCTAssertEqual(post["shape_context"] as? NSDictionary, expected)
            }
            for post in posts.suffix(2) {
                XCTAssertNil(post["shape_context"])
            }

            store.rememberShape(shape, scope: scope, explicit: true)
            store.draft = "为我解答这个信息。"
            await store.send()
            let submitted = try self.requestBodies()
            XCTAssertEqual(submitted.count, 5)
            let attached = try XCTUnwrap(submitted.last?["shape_context"] as? [String: Any])
            XCTAssertEqual(attached["mode"] as? String, "explicit")
            XCTAssertEqual(attached["profile_revision"] as? String, revision)
            SessionProtocol.profile.withLock { $0 = .saved("changed") }
            await store.send(retrying: true)
            XCTAssertNotNil(store.failedDraft)
            XCTAssertEqual(try self.requestBodies().count, 5, "An outdated explicit reference must not be resent")
        }
    }

    func testOfflineLaunchForegroundRenewalAndRevocation() async throws {
        let original = GuiguiAPI.session
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SessionProtocol.self]
        GuiguiAPI.session = URLSession(configuration: config)
        defer {
            GuiguiAPI.session.invalidateAndCancel()
            GuiguiAPI.session = original
            GuiguiVault.remove()
        }

        // Earlier builds cached a fixed deadline that may already have passed locally.
        let saved = GuiguiSession(token: "renewal-test", expires_at: "2000-01-01T00:00:00Z",
                                  username: "fixture", phone: "00000000000", role: "user")
        try GuiguiVault.save(saved)
        let store = GuiguiStore()
        SessionProtocol.reply.withLock { $0 = .offline }
        await store.start()
        XCTAssertFalse(store.checking)
        XCTAssertTrue(store.canRetryRestore)
        XCTAssertNotNil(store.restoreIssue)
        XCTAssertEqual(try GuiguiVault.load()?.token, saved.token)
        for status in [503, 401] {
            SessionProtocol.reply.withLock { $0 = .gateway(status) }
            await store.start()
            XCTAssertTrue(store.canRetryRestore)
            XCTAssertEqual(try GuiguiVault.load()?.token, saved.token)
        }

        let renewed = ISO8601DateFormatter().string(from: Date().addingTimeInterval(90 * 86400))
        SessionProtocol.reply.withLock { $0 = .renewed(renewed) }
        await store.onForeground()
        XCTAssertFalse(store.canRetryRestore)
        XCTAssertEqual(store.session?.expires_at, renewed)
        XCTAssertEqual(try GuiguiVault.load()?.expires_at, renewed)
        let ready = expectation(description: "Profile and consent loaded after reconnection")
        let observer = store.$profileLoaded.combineLatest(store.$consentLoaded)
            .first { $0.0 && $0.1 }.sink { _ in ready.fulfill() }
        await fulfillment(of: [ready], timeout: 5)
        observer.cancel()

        store.draft = "未发送的提问"
        SessionProtocol.reply.withLock { $0 = .offline }
        await store.onForeground()
        XCTAssertEqual(store.session?.token, saved.token)
        XCTAssertEqual(try GuiguiVault.load()?.expires_at, renewed)
        XCTAssertEqual(store.draft, "未发送的提问")

        let later = ISO8601DateFormatter().string(from: Date().addingTimeInterval(91 * 86400))
        SessionProtocol.reply.withLock { $0 = .renewed(later) }
        await store.onForeground()
        XCTAssertEqual(store.session?.expires_at, later)
        XCTAssertEqual(try GuiguiVault.load()?.expires_at, later)
        XCTAssertEqual(store.draft, "未发送的提问")

        SessionProtocol.reply.withLock { $0 = .rejected }
        await store.onForeground()
        XCTAssertNil(store.session)
        XCTAssertNil(try GuiguiVault.load())
        XCTAssertFalse(store.canRetryRestore)
        XCTAssertTrue(store.draft.isEmpty)

        try GuiguiVault.save(saved)
        let cold = GuiguiStore()
        await cold.start()
        XCTAssertNil(cold.session)
        XCTAssertFalse(cold.canRetryRestore)
        XCTAssertNil(try GuiguiVault.load())
    }

    func testPreRegistrationCacheIsRetired() async throws {
        defer { GuiguiVault.remove() }
        let legacy = GuiguiSession(token: "legacy", expires_at: "2099-01-01T00:00:00Z", username: "fixture")
        try GuiguiVault.save(legacy)
        let store = GuiguiStore()
        await store.start()
        XCTAssertNil(store.session)
        XCTAssertFalse(store.canRetryRestore)
        XCTAssertNil(try GuiguiVault.load())
    }
}
#endif
