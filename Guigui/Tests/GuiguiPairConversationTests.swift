import XCTest
@testable import Guigui

final class GuiguiPairConversationTests: XCTestCase {
    private typealias Query = GuiguiPairConversation
    private let people = [("self", "我"), ("m", "马雨霖"), ("x", "许清和"), ("l", "林青"), ("s", "苏禾")]

    private func check(_ text: String, _ first: Query.Party, _ second: Query.Party, after previous: Query? = nil,
                       file: StaticString = #filePath, line: UInt = #line) {
        let result = Query.resolve(text, people: people, previous: previous)
        XCTAssertNil(result?.notice, text, file: file, line: line)
        XCTAssertEqual(result?.first, first, text, file: file, line: line)
        XCTAssertEqual(result?.second, second, text, file: file, line: line)
    }

    func testNamesAndCorrections() {
        for text in ["能不能给我和马雨霖合盘？", "能不能帮我和马雨霖合盘？", "请替我跟马雨霖合盘",
                     "麻烦帮我与马雨霖", "可不可以给我和马雨霖看看缘分？"] {
            check(text, .selected("self"), .selected("m"))
        }
        check("替我看看林青和苏禾合盘", .selected("l"), .selected("s"))
        for q in ["我和马雨霖缘分如何", "我和马雨霖的缘分怎么样？", "我和马雨霖的缘分怎么样？别急着下结论。"] {
            check(q, .selected("self"), .selected("m"))
        }
        check("帮我看看我和唐枫合不合", .selected("self"), .named("唐枫"))
        check("马雨霖和我合盘", .selected("m"), .selected("self"))
        check("我和我的缘分怎么样？", .selected("self"), .choose)
        check("许清和与马雨霖", .selected("x"), .selected("m"))
        check("许清和和马雨霖合盘", .selected("x"), .selected("m"))
        check("我和马雨霖，改成林青和苏禾合盘", .selected("l"), .selected("s"))
    }

    func testNeverPickByOrderOrReuseAChangedSubject() throws {
        let mine = try XCTUnwrap(Query.resolve("我和马雨霖合盘", people: people))
        check("他们几分？", .choose, .choose, after: mine)
        check("那她们怎么相处？", .choose, .choose, after: mine)
        check("这两人几分？", .selected("self"), .selected("m"), after: mine)
        let reversed = try XCTUnwrap(Query.resolve("马雨霖和我合盘", people: people))
        check("他俩合不合？", .choose, .choose, after: reversed)
        check("她俩几分？", .choose, .choose, after: reversed)
        let both = people + [("m2", "马雨霖")]
        var query = try XCTUnwrap(Query.resolve("我和马雨霖合盘", people: both.reversed()))
        XCTAssertEqual(query.second, .named("马雨霖"))
        query.choose("m2", forFirst: false)
        check("那我们几分？", .selected("self"), .selected("m2"), after: query)
        check("换成林青呢？", .selected("l"), .choose, after: query)
        check("换成林青和苏禾呢？", .selected("l"), .selected("s"), after: query)
        check("我和张明合不合", .selected("self"), .named("张明"), after: query)
        let changed = Query.resolve("我和张明合不合", people: people + [("z", "张明")], previous: query)
        XCTAssertEqual(changed?.first, .selected("self"))
        XCTAssertEqual(changed?.second, .selected("z"))
        check("那苏禾几分？", .selected("s"), .choose, after: query)
        check("换个人", .choose, .choose, after: query)
        let two = try XCTUnwrap(Query.resolve("林青和苏禾合盘", people: people))
        check("他们要注意什么？", .selected("l"), .selected("s"), after: two)
        check("我呢", .selected("self"), .choose, after: two)
        check("那我们几分？", .selected("self"), .choose, after: two)
        let others = try XCTUnwrap(Query.resolve("林青和马雨霖", people: people))
        check("他们几分？", .selected("l"), .selected("m"), after: others)
        check("我俩几分？", .selected("self"), .choose, after: others)
        check("我俩怎么相处？", .selected("self"), .choose, after: others)
        check("我们怎么相处？", .selected("self"), .choose, after: others)
        check("我的分数呢？", .selected("self"), .choose, after: others)
        check("马雨霖和我合盘", .selected("m"), .selected("self"), after: two)
    }

    func testOnlyTotalAndLocalDeclines() throws {
        let pair = try XCTUnwrap(Query.resolve("我和马雨霖合盘多少分？", people: people))
        XCTAssertTrue(pair.totalOnly)
        XCTAssertNil(pair.notice)
        let follow = try XCTUnwrap(Query.resolve("那我们几分？", people: people, previous: pair))
        XCTAssertTrue(follow.totalOnly)
        XCTAssertEqual(follow.first, .selected("self"))
        XCTAssertEqual(follow.second, .selected("m"))
        for q in ["不要把这两个人的盘发出去", "这两个人的盘别发出去", "不要把这两个人的资料发出去",
                  "不要使用双方的八字", "别再用那两人的资料", "请不要把两个人的资料传出去",
                  "不要用林青的盘", "林青和苏禾合盘，不要用林青的盘。",
                  "我和马雨霖的缘分怎么样？别用已保存的盘。", "合盘分怎么分解？", "这个分数怎么算的？"] {
            let blocked = try XCTUnwrap(Query.resolve(q, people: people, previous: pair), q)
            XCTAssertNotNil(blocked.notice, q)
            XCTAssertEqual(blocked.first, .choose, q)
            XCTAssertEqual(blocked.second, .choose, q)
        }
    }

    func testUnrelatedConversationKeepsOriginalRoute() {
        let pair = Query.resolve("我和马雨霖缘分如何", people: people)
        for q in ["别看我的八字，陪我聊聊", "先别看我的盘，聊聊今天的工作。", "别用生辰，陪我聊聊。",
                  "这份资料不用了，帮我写一封辞职信", "这个资料不用了，帮我写一封辞职信",
                  "我和马雨霖今天吵架了", "我和妈妈散步了", "我和马雨霖，今天去散步了",
                  "高考分数多少", "开会还有几分钟", "语文和数学的分数", "这个会影响睡眠吗？", "我想换工作",
                  "合盘要哪些资料？", "合盘先看什么？", "不看合盘，想换工作",
                  "翻译“我和林青合不合”", "结合盘面看事业",
                  "和朋友合盘，对方没给生辰。", "和同事合盘，双方的四柱都给了。",
                  "我和林青合盘，甲子 乙丑 丙寅 丁卯，庚午 辛未 壬申 癸酉"] {
            XCTAssertNil(Query.resolve(q, people: people), q)
            XCTAssertNil(Query.resolve(q, people: people, previous: pair), q)
        }
    }

    private func row(_ role: String, _ text: String, id: String? = nil, detail: String? = nil) throws -> GuiguiMessage {
        var fields: [String: Any] = ["id": UUID().uuidString, "role": role, "content": text, "citations": [],
                                     "created_at": "2026-12-01", "answer_mode": "tianji"]
        fields["client_id"] = id
        fields["detail"] = detail
        return try JSONDecoder().decode(GuiguiMessage.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    func testOnlyGeneratedPairFollowupsMaskBreakdownsOnRead() throws {
        let columns = "\n甲方：甲子 乙丑 丙寅 丁卯\n乙方：庚午 辛未 壬申 癸酉\n怎么开口？"
        let hidden = "甲方→乙方：37，乙方→甲方：26。"
        let safe = "先请对方说完。"
        for side in ["", "，甲方是我", "，乙方是我"] {
            let question = "合盘（不用账号档案\(side)）" + columns
            let rows = try [row("user", question, id: "a"), row("assistant", hidden, id: "b"),
                            row("assistant", hidden, id: "a", detail: safe),
                            row("user", question), row("assistant", safe, detail: hidden),
                            row("user", "手写合盘" + columns), row("assistant", hidden),
                            row("user", question.replacingOccurrences(of: " 丁卯", with: "")), row("assistant", hidden),
                            row("user", question), row("assistant", "合盘总分 68 分")]
            let result = Query.displayHistory(rows)
            XCTAssertEqual(result.map(\.id), rows.map(\.id))
            XCTAssertEqual(result[0].content, question)
            XCTAssertEqual(result[1].content, hidden)
            XCTAssertTrue(result[2].content.contains("相处"))
            XCTAssertEqual(result[2].detail, safe)
            XCTAssertEqual(result[2].answerMode, .tianji)
            XCTAssertEqual(result[2].clientID, "a")
            XCTAssertEqual(result[4].content, safe)
            XCTAssertNil(result[4].detail)
            XCTAssertEqual(result[6].content, hidden)
            XCTAssertEqual(result[8].content, hidden)
            XCTAssertEqual(result[10].content, rows[10].content)
            XCTAssertEqual(rows[2].content, hidden)
            XCTAssertEqual(rows[4].detail, hidden)
        }
    }

    @MainActor func testLocalSheetKeepsDraftWithPhotosAndResetsOnSwitch() {
        let chat = GuiguiChatStore()
        let text = "我和唐枫合不合"
        chat.draft = text
        let images = [Data([1, 2]), Data([3, 4])]
        chat.draftImages = images
        XCTAssertTrue(chat.handlePair(text, people: []))
        XCTAssertEqual(chat.draft, text)
        XCTAssertEqual(chat.draftImages, images)
        XCTAssertNotNil(chat.pairInquiry?.notice)
        chat.draftImages = []
        XCTAssertTrue(chat.handlePair(text, people: []))
        XCTAssertTrue(chat.pairPresented)
        XCTAssertTrue(chat.draft.isEmpty)
        XCTAssertTrue(chat.messages.isEmpty)
        XCTAssertFalse(chat.sending)
        chat.startNew()
        XCTAssertNil(chat.pairInquiry)
        XCTAssertTrue(chat.handlePair(text, people: []))
        chat.clear()
        XCTAssertNil(chat.pairInquiry)
    }
}
