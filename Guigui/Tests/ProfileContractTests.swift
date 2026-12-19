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
        XCTAssertEqual(progress.captions[1], "癸癸正在核对入口与通行")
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

private final class SessionProtocol: URLProtocol {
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

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer renewal-test")
        var status = 200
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
        case "messages" where request.httpMethod == "GET":
            body = """
            {"messages":[
                {"id":"old","role":"user","content":"旧消息","citations":[],"created_at":""},
                {"id":"photo","role":"user","content":"看图","citations":[],"created_at":"","image_id":"image-1","shape_context":null}
            ]}
            """
        case "messages" where request.httpMethod == "POST":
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
            status = 503
            body = "Gateway error"
        default:
            XCTFail("Unexpected request: \(url.path)")
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
final class SessionRenewalTests: XCTestCase {
    private func withChat(profile: SessionProtocol.ProfileReply = .empty,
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

    private func requestBodies() throws -> [[String: Any]] {
        try SessionProtocol.posts.withLock { $0 }.map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: $0) as? [String: Any])
        }
    }

    func testImageHistoryRetryAndTextIsolation() async throws {
        try await withChat { store in
            let image = Data([0xff, 0xd8, 0xff, 0xd9])
            store.draftImage = image
            await store.open(GuiguiConversation(id: "fixture", title: "聊天", created_at: "", updated_at: ""))
            XCTAssertNil(store.draftImage)
            XCTAssertEqual(store.messages.map(\.image_id), [nil, "image-1"])
            XCTAssertNil(store.messages.last?.localImage)

            store.draftImage = image
            await store.send()
            XCTAssertNil(store.draftImage)
            XCTAssertEqual(store.messages.last?.localImage, image)
            XCTAssertNotNil(store.failedDraft)
            await store.send(retrying: true)
            XCTAssertEqual(store.messages.count, 3)
            store.editFailed()
            XCTAssertEqual(store.messages.count, 2)
            XCTAssertEqual(store.draftImage, image)
            XCTAssertTrue(store.draft.isEmpty)

            await store.send(question: "普通提问")
            XCTAssertEqual(store.draftImage, image)
            XCTAssertNil(store.messages.last?.localImage)
            let posts = try self.requestBodies()
            guard posts.count == 3 else { return XCTFail("Expected image, retry and text requests") }
            let id = try XCTUnwrap(posts[0]["client_id"] as? String)
            for post in posts.prefix(2) {
                XCTAssertEqual(post["client_id"] as? String, id)
                XCTAssertEqual(post["image_jpeg"] as? String, image.base64EncodedString())
                XCTAssertTrue(post["shape_context"] is NSNull)
            }
            XCTAssertEqual(posts[2]["content"] as? String, "普通提问")
            XCTAssertNil(posts[2]["image_jpeg"])
            store.startNew()
            XCTAssertNil(store.draftImage)
            XCTAssertNil(store.failedDraft)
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
            store.draftImage = newImage
            XCTAssertFalse(store.canEditFailed)
            store.editFailed()
            XCTAssertEqual(store.draftImage, newImage)
            XCTAssertTrue(store.draft.isEmpty)
            XCTAssertEqual(store.failedDraft, "第一条")

            store.draftImage = nil
            store.editFailed()
            XCTAssertEqual(store.draft, "第一条")
            XCTAssertNil(store.failedDraft)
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
