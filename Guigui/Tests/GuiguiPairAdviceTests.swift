import XCTest
@testable import Guigui

final class GuiguiPairAdviceTests: XCTestCase {
    private let a = ["丙戌", "庚子", "己亥", "甲戌"]
    private let b = ["辛酉", "丁酉", "乙卯", "丁亥"]

    func testActualDaysAndActionsWithoutRatings() {
        func read(_ day: String) -> GuiguiPairAdvice {
            GuiguiPairAdvice.make(a, [b[0], b[1], day, b[3]])
        }
        let same = read("己亥"), clash = read("丁巳"), joined = read("甲寅")
        XCTAssertTrue(same.summary.contains("己亥"))
        XCTAssertTrue(clash.summary.contains("相冲"))
        XCTAssertTrue(joined.summary.contains("六合"))
        XCTAssertTrue(read("乙卯").summary.contains("己土和乙木"))
        XCTAssertTrue(read("丙辰").summary.contains("相生"))
        XCTAssertTrue(read("戊午").summary.contains("都属土"))
        XCTAssertNotEqual(clash.suggestion, joined.suggestion)
        XCTAssertNotEqual(same.avoid, joined.avoid)
        for day in ["己亥", "乙亥", "丁巳", "甲寅", "乙卯", "丙辰", "戊午"] {
            let r = read(day)
            XCTAssertNil((r.summary + r.suggestion + r.avoid).range(
                of: #"得分|分数|合盘分|方向分|[0-9%％]|权重|公式|注定|一定会"#, options: .regularExpression))
        }
    }

    func testOrderAndIncompleteData() {
        let left = GuiguiPairAdvice.make(a, b)
        let right = GuiguiPairAdvice.make(b, a)
        XCTAssertTrue(right.summary.contains("乙木和己土"))
        XCTAssertEqual(left.suggestion, right.suggestion)
        XCTAssertEqual(left.avoid, right.avoid)
        let partial = Array(b.dropLast())
        XCTAssertTrue(GuiguiPairAdvice.make(a, partial).summary.contains("核对"))
        for broken in [partial, partial + [""], partial + ["丁亥\n原始资料"]] {
            guard case .local = GuiguiPairQuestion.prepare("怎么相处？", first: a, second: broken,
                                                          selfSide: nil, names: []) else {
                return XCTFail("缺柱或混入原始资料时不能发送")
            }
        }
    }

    func testAnonymousReadablePairAndNoImplicitOwner() {
        let question = "两人合伙开店，意见不同时先商量什么？"
        XCTAssertEqual(GuiguiPairQuestion.prepare(question, first: a, second: b, selfSide: nil, names: ["小禾", "明远"]),
                       .send("合盘（不用账号档案）\n甲方：丙戌 庚子 己亥 甲戌\n乙方：辛酉 丁酉 乙卯 丁亥\n" + question))
        XCTAssertEqual(GuiguiPairQuestion.prepare("我怎么说？", first: b, second: a, selfSide: "乙方", names: []),
                       .send("合盘（不用账号档案，乙方是我）\n甲方：辛酉 丁酉 乙卯 丁亥\n乙方：丙戌 庚子 己亥 甲戌\n我怎么说？"))
        for q in ["我跟他呢", "我们合适吗", "小 禾先开口好吗", "我的生日是1998年5月1日", "再加个甲子日呢？"] {
            guard case .local = GuiguiPairQuestion.prepare(q, first: a, second: b, selfSide: nil, names: ["小禾"]) else {
                return XCTFail("不应携带当前双盘发送 \(q)")
            }
        }
    }

    func testLocalBoundariesAndOrdinaryFollowups() {
        for q in ["给我分解一下", "解释一下这个分数", "合盘怎么算的", "按什么公式？", "方向分是多少",
                  "为什么才２９ 分？", "分低就没缘分了吗？", "不用之前的档案", "别再上传我的生辰",
                  "不看盘了", "换个人合盘", "改成我和他", "把乙方换成同事"] {
            XCTAssertNotNil(GuiguiPairQuestion.localReply(q), q)
        }
        for q in ["该怎么约时间？", "聊几分钟再走会尴尬吗", "两人有缘分吗", "能不能换个时间再谈？",
                  "别用术语，说说两人的日柱", "我们得分开住吗？", "先听我说十分钟好吗？"] {
            XCTAssertNil(GuiguiPairQuestion.localReply(q), q)
        }
    }

    func testTotalStaysOnDeviceAndFollowsOnlyTheSelectedPair() throws {
        let names = ["马雨霖", "小禾"]
        let total = try XCTUnwrap(GuiguiPairScore.total(a, b))
        let expected = GuiguiPairQuestion.Delivery.local("合盘总分 \(total) 分")
        func ask(_ q: String, me: Bool, all: [String]? = nil) -> GuiguiPairQuestion.Delivery {
            GuiguiPairQuestion.prepare(q, first: a, second: b, selfSide: me ? "甲方" : nil,
                                       names: all ?? names, selectedNames: [me ? "我" : "小禾", "马雨霖"])
        }
        for q in ["我和马雨霖合盘多少分？", "那我们几分？", "他们的总分呢？", "合盘总分是多少？"] {
            XCTAssertTrue(GuiguiPairQuestion.isTotalOnly(q), q)
            XCTAssertNil(GuiguiPairQuestion.localReply(q), q)
            XCTAssertEqual(ask(q, me: !q.hasPrefix("他们")), expected, q)
        }
        for q in ["我的分数呢？", "我几分", "本人的总分"] {
            let result = GuiguiPairQuestion.prepare(q, first: a, second: b, selfSide: nil,
                                                    names: ["同名", "同名"], selectedNames: ["同名", "同名"])
            XCTAssertEqual(result, .local("请先确认合盘的两个人，再看总分。"), q)
            XCTAssertFalse(GuiguiPairQuestion.isTotalOnly(q), q)
            XCTAssertNotNil(GuiguiPairQuestion.localReply(q), q)
        }
        let breakdown = "我的分数怎么算？"
        XCTAssertEqual(ask(breakdown, me: false), .local(try XCTUnwrap(GuiguiPairQuestion.localReply(breakdown))))
        XCTAssertEqual(ask("马雨霖和小禾几分?", me: false), expected)
        XCTAssertNotEqual(ask("我和马雨霖合盘多少分？", me: true, all: names + ["马雨霖"]), expected)
        for q in ["我和小禾合盘多少分", "阿河和马雨霖几分", "我们俩几分", "那我呢？", "我和她呢？"] {
            guard case .local(let line) = ask(q, me: false) else { return XCTFail(q) }
            XCTAssertFalse(line.contains("合盘总分"), q)
        }
        for q in ["问分项", "为何只有74分", "分数怎么算", "权重", "谁影响谁", "不用我的档案，我们几分？",
                  "换人看总分", "他们几分？怎么计算的？", "给我合盘分解和总分"] {
            XCTAssertFalse(GuiguiPairQuestion.isTotalOnly(q), q)
            XCTAssertNotNil(GuiguiPairQuestion.localReply(q), q)
            guard case .local(let line) = ask(q, me: false) else { return XCTFail(q) }
            XCTAssertFalse(line.contains("合盘总分"), q)
        }
        guard case .send = ask("约会晚十分钟，该怎么说？", me: true) else { return XCTFail("分钟不是评分") }
    }

    func testRefusalAndRedesignatedPeopleNeverAttachThePreviousPair() {
        func prepare(_ text: String, selfSide: String? = "甲方") -> GuiguiPairQuestion.Delivery {
            GuiguiPairQuestion.prepare(text, first: a, second: b, selfSide: selfSide,
                                       names: ["马雨霖", "苏禾"], selectedNames: [selfSide == nil ? "苏禾" : "我", "马雨霖"])
        }
        for q in ["不要把我们的盘发出去", "别用之前的盘", "不要把这两个人的盘发出去", "这两个人的盘别发出去", "两人的盘不用了，先聊别的",
                  "不要上传他们的四柱", "不发这两份资料，还能看总分吗"] {
            XCTAssertNotNil(GuiguiPairQuestion.localReply(q), q)
            guard case .local = prepare(q) else { return XCTFail(q) }
        }
        for q in ["我和张明合不合", "张明跟我合适吗？", "张明和小闻能在一起吗", "那我跟小夏呢？",
                  "再看下阿白和阿果的关系", "杨安与宋园合盘", "把甲方换成阿明", "那约翰和林子呢？", "张明和陈佳"] {
            for owner: String? in ["甲方", "乙方", nil] {
                guard case .local(let line) = prepare(q, selfSide: owner) else { return XCTFail(q) }
                XCTAssertFalse(line.contains("合盘总分"), q)
            }
        }
        for q in ["我和他沟通时意见不同怎么办", "我不想主动道歉，怎么办", "他和我吵起来时，谁先停一下？",
                  "我与她的合盘，适合一起创业吗？", "甲方和乙方该怎么分工？", "约会晚十分钟，要提前告诉他吗？"] {
            guard case .send = prepare(q) else { return XCTFail(q) }
        }
    }

    func testOmittedSpeakerAndCancelledSubmission() {
        func delivery(_ text: String) -> GuiguiPairQuestion.Delivery {
            GuiguiPairQuestion.prepare(text, first: a, second: b, selfSide: "甲方",
                                       names: ["马雨霖"], selectedNames: ["我", "马雨霖"])
        }
        for q in ["和张明合盘", "跟张明的缘分怎么样", "与张明合不合？", "这次先看看跟小夏的合盘",
                  "张明合盘", "那小林的合盘呢", "改问林安", "单看吴方的八字", "和张明几分？"] {
            guard case .local(let reply) = delivery(q), !reply.contains("合盘总分") else { return XCTFail(q) }
        }
        for q in ["这次先不发了", "算了，先别发送了。", "还是不发吧", "请先别发", "现在暂时不要传了"] {
            XCTAssertNotNil(GuiguiPairQuestion.localReply(q), q)
            guard case .local = delivery(q) else { return XCTFail(q) }
        }
        for q in ["和他意见不同怎么办", "这次我先不给他发消息，行吗？", "跟她说话要注意什么",
                  "与对方商量时间怎么开口？", "我们的合盘里有什么值得留意？", "这份合盘怎么看沟通？", "先和好再谈预算行吗？"] {
            guard case .send = delivery(q) else { return XCTFail(q) }
        }
    }

    func testDirectionalComparisonNeverSendsCharts() {
        for q in ["甲方对乙方还是乙方对甲方更高？", "我对她、她对我，哪边更低？", "甲→乙是多少？"] {
            XCTAssertNotNil(GuiguiPairQuestion.localReply(q), q)
            XCTAssertFalse(GuiguiPairQuestion.isTotalOnly(q))
            guard case .local = GuiguiPairQuestion.prepare(q, first: a, second: b, selfSide: "甲方", names: []) else {
                return XCTFail("不能发送 \(q)")
            }
        }
        for q in ["甲方对乙方说话太急怎么办", "甲方对乙方要求太高了吗？", "甲方对乙方说晚十分钟可以吗？"] {
            XCTAssertNil(GuiguiPairQuestion.localReply(q), q)
            guard case .send = GuiguiPairQuestion.prepare(q, first: a, second: b, selfSide: "甲方", names: []) else {
                return XCTFail("普通相处问题被拦截 \(q)")
            }
        }
    }

    func testHistoryAllowsASingleTotalAndOrdinaryConversation() {
        for body in ["甲方→乙方：37，乙方→甲方：26。", "甲方对乙方是三十七，反向为二十六。",
                     "甲方 → 乙方更高。", "合盘总分 29 分，较低的一项占 75%。",
                     "两个方向一高一低，甲方这一边得到的支持偏少。", "甲方对乙方的分更高，乙方对甲方的分低。",
                     "两个方向都偏低。", "合盘分数解释", "甲方 37 分，乙方 26 分。", "得分按两个方向加权计算。", "合盘分偏低，因为两人不合。", "方向分分别是 38 和 83。"] {
            XCTAssertTrue(GuiguiPairQuestion.containsBreakdown(body), body)
        }
        for body in ["合盘总分 74 分", "两人合盘 68 分。周末可以一起去走走。", "甲方对乙方说话太急，先停一下。",
                     "甲方对乙方的要求更高，可以先谈分工。", "甲方→乙方：想一起去吗？",
                     "以乙方日主乙看甲方日干己，是偏财。", "甲方对乙方说，十分钟后过来。", "甲方 10 分钟后到，乙方可以晚些到。", "按出资比例分工，甲方先拿 30%。",
                     "约会晚十分钟，提前打声招呼。"] {
            XCTAssertFalse(GuiguiPairQuestion.containsBreakdown(body), body)
        }
    }

    func testStopScopeAndAffirmativeRequests() {
        for q in ["这次先别发了", "暂时不要发", "先别算", "先不算了", "可不可以别用之前的盘？"] {
            XCTAssertNotNil(GuiguiPairQuestion.localReply(q), q)
            guard case .local = GuiguiPairQuestion.prepare(q, first: a, second: b, selfSide: "甲方", names: []) else {
                XCTFail(q)
                continue
            }
        }
        for names in [["马雨霖", "马雨霖"], ["马雨霖", "苏禾"]] {
            let selected = names[0] == names[1] ? "马雨霖" : "苏禾"
            guard case .local = GuiguiPairQuestion.prepare("能不能帮我和马雨霖合盘？", first: a, second: b,
                                                          selfSide: "甲方", names: names, selectedNames: ["我", selected]) else {
                return XCTFail("同名或重新点名必须先确认")
            }
        }
        for q in ["能不能帮我和马雨霖合盘？", "可不可以看看这份合盘？", "能不能看看我们俩的合盘？"] {
            XCTAssertNil(GuiguiPairQuestion.localReply(q), q)
            let prepared = GuiguiPairQuestion.prepare(q, first: a, second: b, selfSide: "甲方", names: ["马雨霖"],
                                                       selectedNames: ["我", "马雨霖"])
            if case .send(let content) = prepared {
                XCTAssertFalse(content.contains("马雨霖"))
            } else {
                XCTFail("应继续当前两人的匿名提问：\(q)")
            }
        }
    }

    func testHistorySideLabelsAndTwoScores() {
        for line in ["甲方这边是37分，乙方那边是26分。", "乙方的得分为二十六分。", "第一项 37 分，第二项 26 分。",
                     "两项分别为37和26分。", "两边的分数分别是37、26。", "乙方这一侧是 26 分。", "甲方这边是37，乙方那边是26。"] {
            XCTAssertTrue(GuiguiPairQuestion.containsBreakdown(line), line)
        }
        for line in ["甲方这边是37分钟，乙方那边是26分钟。", "合盘总分 29 分。", "乙方晚到一刻钟，甲方留十分钟等。"] {
            XCTAssertFalse(GuiguiPairQuestion.containsBreakdown(line), line)
        }
    }

    func testStopVerbsAndMessagesBetweenPeople() {
        for q in ["我不想发了", "我不想算了", "可以不发吗？", "我不愿意再发送了。", "能不能先不算？", "我不愿再算了", "能不能先不发了好吗？"] {
            XCTAssertNotNil(GuiguiPairQuestion.localReply(q), q)
            guard case .local = GuiguiPairQuestion.prepare(q, first: a, second: b, selfSide: "甲方", names: []) else {
                XCTFail(q)
                continue
            }
        }
        for q in ["我不想给他发送消息，怎么办？", "不给他发消息合适吗？", "我不想给她发信息，怎么办？", "我不想算谁付出了更多", "能不能帮我算算这份合盘？"] {
            XCTAssertNil(GuiguiPairQuestion.localReply(q), q)
            guard case .send = GuiguiPairQuestion.prepare(q, first: a, second: b, selfSide: "甲方", names: []) else {
                XCTFail(q)
                continue
            }
        }
    }

    func testScoreMeaningWithoutPointUnits() {
        for line in ["甲方对乙方的分值更高", "甲方占60%，乙方占40%", "这个合盘分是较低一方的三倍加上另一方再除以四",
                     "乙方的评分比甲方低。", "甲方的分值较低。", "甲方占六成，乙方占四成。",
                     "乙方占比为百分之四十，甲方占比为百分之六十。", "合盘总分按较低的一项乘以三，再加上另一项。"] {
            XCTAssertTrue(GuiguiPairQuestion.containsBreakdown(line), line)
            XCTAssertNotNil(GuiguiPairQuestion.localReply(line), line)
        }
        for line in ["合盘总分 68 分。", "甲方对乙方的期望更高。", "甲方日主属火，乙方日主属土。",
                     "甲方八字里木占六成。", "合盘看的是两个人的八字，日柱可以一起看。", "甲方比乙方早到十分钟。"] {
            XCTAssertFalse(GuiguiPairQuestion.containsBreakdown(line), line)
        }
    }

    func testPairAliasesMustReferToDifferentSelectedPeople() {
        func prepare(_ q: String, _ side: String?) -> GuiguiPairQuestion.Delivery {
            GuiguiPairQuestion.prepare(q, first: a, second: b, selfSide: side, names: [])
        }
        for (q, side) in [("我和甲方合盘", "甲方"), ("乙方跟我合适吗", "乙方"), ("甲方与甲方如何相处？", nil),
                          ("我是乙方，我们在一起合适吗？", "甲方"), ("和他合盘", nil), ("他们俩合盘", "乙方"),
                          ("我跟他的朋友合盘", "甲方"), ("本人合盘", nil)] {
            guard case .local = prepare(q, side) else { XCTFail(q); continue }
        }
        for (q, side) in [("我和甲方合盘", "乙方"), ("乙方跟我合适吗", "甲方"), ("乙方和甲方如何相处？", nil),
                          ("他和她的合盘怎么看？", nil), ("甲方是我同事，怎么配合？", "乙方"), ("我是乙方，和他意见不同怎么办？", "乙方")] {
            guard case .send = prepare(q, side) else { XCTFail(q); continue }
        }
    }

    func testCompleteReplyAndUnsolicitedScoring() throws {
        func message(_ body: String) throws -> GuiguiMessage {
            let data = try JSONSerialization.data(withJSONObject: [
                "id": "m", "created_at": "", "role": "assistant", "content": "短答", "detail": body, "citations": []
            ])
            return try JSONDecoder().decode(GuiguiMessage.self, from: data)
        }
        let text = "甲方说有空，乙方想先约时间。\n\n可以问问哪天方便。"
        for ordinary in [text, "甲方可以先付 30%，剩下的怎么分再商量。", "甲方午时出生，不能只看五行占比。",
                         "可以约 9 点 15 分在楼下见。", "约在十八时零五分，九点十五分再联系。", "甲方 09 时 05 分到，乙方十点二十分到。",
                         "给 41 分钟，留出路上的时间。", "这次给 41 元，因为上次少付了五角。", "差了四十一分钱。"] {
            XCTAssertFalse(GuiguiPairQuestion.containsBreakdown(ordinary), ordinary)
            XCTAssertEqual(try GuiguiPairQuestion.answer(message(ordinary)), ordinary)
        }
        for hidden in ["甲方对乙方的分值更高", "甲方占60%，乙方占40%", "这个合盘分是较低一方的三倍加上另一方再除以四",
                       "这次给 41 分，主要是因为沟通不够。", "我打四十一分，理由是配合不足。", "沟通 41 分，主要看回应。",
                       "约 9 点 15 分见，这次给 41 分，主要是因为沟通不够。", "合盘总分 41 分。主要是因为沟通不够。"] {
            XCTAssertTrue(GuiguiPairQuestion.containsBreakdown(hidden), hidden)
            XCTAssertNotEqual(try GuiguiPairQuestion.answer(message(hidden)), hidden)
        }
        let total = "合盘总分 80 分。"
        XCTAssertFalse(GuiguiPairQuestion.containsBreakdown(total))
        XCTAssertNotEqual(try GuiguiPairQuestion.answer(message(total)), total)
        let answer = try GuiguiPairQuestion.answer(message("合盘 88 分，甲方占比 70%。"))
        XCTAssertFalse(answer.contains("88"))
        XCTAssertFalse(answer.contains("占比"))
        XCTAssertFalse(try GuiguiPairQuestion.answer(message("甲方→乙方：37，乙方→甲方：26。")).contains("37"))
    }
}
