import SwiftUI
import XCTest
@testable import Guigui

final class StarTopicTests: XCTestCase {
    func testTimeOnlyFollowupUsesTheNewPeriod() {
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "那下个月呢？", continuing: "今年财运如何？"), "流月财势")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "明天呢？", continuing: "今天工作怎么样？"), "流日事业")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "下周呢？", continuing: "最近偏财如何？"), "财势进退")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "明年呢？", continuing: "有晋升机会吗？"), "流年事业")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "今天呢？", continuing: "昨天运气如何？"), "今日运势")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "那明天呢？", continuing: "今天工作运势好吗？"), "流日事业")
    }

    private func reply(_ id: String, mode: String = "tianji") throws -> GuiguiMessage {
        let json = """
        {"id":"a\(id)","role":"assistant","content":"回答","answer_mode":"\(mode)","citations":[],"created_at":""}
        """
        return try JSONDecoder().decode(GuiguiMessage.self, from: Data(json.utf8))
    }

    func testConsecutivePeriodChangesKeepTheSubjectUntilItChangesOrReturnsToChat() throws {
        var messages: [GuiguiMessage] = []
        func add(_ question: String, mode: String = "tianji") throws {
            let id = String(messages.count)
            messages.append(GuiguiMessage(pending: "u" + id, content: question))
            messages.append(try reply(id, mode: mode))
        }
        try add("最近财运怎么样？")
        try add("那下个月呢？")
        try add("下周呢？")
        try add("明年呢？")
        try add("事业怎么样？")
        try add("后年呢？")
        try add("按我的八字分析今天的运势。")
        try add("那明天呢？")
        try add("下个月呢？")
        try add("明年呢？")
        try add("今天感觉运势不太好。", mode: "renli")
        try add("明天呢？")
        try add("我和同事合个盘，想看工作上怎么配合。")
        try add("明年呢？")
        try add("只看我自己的工作。")
        try add("明年呢？")
        let turns = GuiguiStarTurn.pair(messages, pendingReference: nil, startedAt: nil)
        XCTAssertEqual(turns.map(\.topic), ["财势进退", "流月财势", "财势进退", "流年财势",
                                            "事业仕途", "流年事业", "今日运势", "流日推演",
                                            "流月走势", "流年总览", "日常闲叙", "随问随解",
                                            "双人合盘", "双人合盘", "事业仕途", "流年事业"])
    }

    func testPairDirectionsKeepTheOriginalSubjectWhileStreamingAndInHistory() throws {
        let root = "甲方和乙方合盘，双方的四柱都给了。"
        var messages = [GuiguiMessage(pending: "q", content: root), try reply("0")]
        let followups = ["刚才这两个人，哪个方向是偏财，哪个方向是七杀？我有点绕。",
                         "反过来呢？", "换个方向怎么算？", "那明年呢？",
                         "甲方看乙方是偏财，还是乙方看甲方？", "反过来，乙看甲是什么十神？"]
        for question in followups {
            let id = String(messages.count)
            messages.append(GuiguiMessage(pending: "q" + id, content: question))
            let pending = GuiguiStarTurn.pair(messages, pendingReference: nil, startedAt: .now).last
            XCTAssertEqual(pending?.topic, "双人合盘", question)
            XCTAssertEqual(pending?.previousQuestion, root)
            messages.append(try reply(id))
        }
        let history = GuiguiStarTurn.pair(messages, pendingReference: nil, startedAt: nil)
        XCTAssertEqual(history.map(\.topic), Array(repeating: "双人合盘", count: followups.count + 1))
    }

    func testPairDirectionRequiresAnAdjacentPairAndAnActualComparison() throws {
        let root = GuiguiMessage(pending: "q", content: "和朋友合个盘。")
        let pair = [root, try reply("0")]
        func topic(_ question: String, after prior: [GuiguiMessage]) throws -> String? {
            let messages = prior + [GuiguiMessage(pending: "q1", content: question), try reply("1")]
            return GuiguiStarTurn.pair(messages, pendingReference: nil, startedAt: nil).last?.topic
        }
        let comparison = "哪个方向是偏财，哪个是七杀？"
        let compared = pair + [GuiguiMessage(pending: "qc", content: comparison), try reply("c")]
        for question in [comparison, "刚才那两人，谁是对方的正印？", "甲看乙、乙看甲分别是什么十神？",
                         "我看他和他看我，十神一样吗？", "乙看甲为什么是偏财？", "为什么甲看乙是七杀？",
                         "反过来是偏财还是七杀？", "反过来是七杀还是偏财？",
                         "乙看甲为什么是偏财？先看乙方这边。", "乙看甲为什么是偏财？只看乙方。"] {
            for prior in [pair, compared] {
                XCTAssertEqual(try topic(question, after: prior), "双人合盘", question)
            }
        }
        for (question, expected) in [
            ("偏财是什么？", "财势进退"), ("这两个人今年谁偏财运更好？", "流年财势"),
            ("只看我的偏财和七杀。", "财势进退"), ("我看他的偏财运。", "财势进退"),
            ("反过来是偏财运更好吗？", "财势进退"), ("换个人看他的收入。", "财势进退"),
            ("换个方向看看工作。", "事业仕途"), ("我想问感情。", "情缘桃花"),
            ("甲看乙是什么十神暂时不问了，先看看我的工作。", "事业仕途"),
            ("甲看乙是七杀还是正官先不聊了，看看我今年的工作。", "流年事业"),
            ("甲看乙是什么十神？另问我的工作。", "事业仕途"),
            ("甲看乙是什么十神我懂了，换个问题，我今年工作怎么样？", "流年事业"),
            ("甲看乙是什么十神？现在只想看我自己的财运。", "财势进退"),
            ("甲看乙是什么十神？先看我的工作。", "事业仕途"),
            ("不问谁是对方的偏财，只问我自己的收入。", "财势进退"),
            ("“甲看乙是偏财”只是例句。解释一下偏财。", "财势进退")
        ] {
            for prior in [pair, compared] {
                XCTAssertEqual(try topic(question, after: prior), expected, question)
            }
        }
        let work = GuiguiMessage(pending: "q2", content: "工作呢？")
        let gap = try JSONDecoder().decode(GuiguiMessage.self, from: Data("""
        {"id":"gap","role":"system","content":"","citations":[],"created_at":""}
        """.utf8))
        for prior in [[], [root], [root, try reply("0", mode: "renli")], pair + [gap], pair + [work, try reply("2")]] {
            XCTAssertEqual(try topic(comparison, after: prior), "财势进退")
            XCTAssertEqual(try topic("反过来呢？", after: prior), "随问随解")
        }
    }

    func testPairQuestionDoesNotAssumeRomanceOrAWorkReading() {
        for text in ["我和朋友合盘，她没给我生辰。", "我和同事合盘，不要用我的档案。",
                     "想跟同事合个盘", "我和朋友合一下盘，时辰不清楚。",
                     "用本人的八字和对方合盘，时辰不清楚。", "朋友合盘看相处，不问感情。",
                     "甲方和乙方合盘，双方的四柱都给了。", "时辰不明能合盘吗？", "和普通朋友合盘，别看爱情。"] {
            XCTAssertEqual(GuiguiTopicClassifier.title(for: text), "双人合盘", text)
        }
        for (text, title) in [("情侣合盘想看恋爱", "情缘桃花"), ("和朋友合盘，看看今年的感情", "流年情缘"),
                              ("情侣合个盘看恋爱", "情缘桃花"), ("先不合一下盘，只看我八字", "本命初览"),
                              ("朋友相处怎么沟通？", "人际往来"), ("我跟同事怎么分工？", "事业仕途"),
                              ("合盘先不看了，只看工作。", "事业仕途"), ("结合盘面看事业", "事业仕途"),
                              ("不看合盘，看看我的八字", "本命初览"), ("这个时辰宜做什么？", "时辰解读")] {
            XCTAssertEqual(GuiguiTopicClassifier.title(for: text), title, text)
        }
    }

    func testAllStandardTitles() {
        let examples = [
            ("现在清八成，为什么宜动？", "时辰解读"), ("今天简报多少分？", "今日运势"),
            ("12月25日运气怎么样？", "流日推演"), ("下个月走势如何？", "流月走势"),
            ("2027年整体如何？", "流年总览"), ("我什么时候换运？", "大运格局"),
            ("今晚适合约人谈事吗？", "择日择时"), ("还有两笔回款没到。", "财势进退"),
            ("想换个行业。", "事业仕途"), ("近期感情怎么样？", "情缘桃花"),
            ("考研能上岸吗？", "学业考运"), ("总是失眠。", "身心调养"),
            ("今天心浮气躁，静不下来。", "心境安顿"), ("怎样婉拒朋友？", "人际往来"),
            ("想去外地出差。", "出行迁徙"), ("这周有什么要避开的坑？", "避忌提醒"),
            ("这两件事怎么取舍？", "抉择参谋"), ("书桌朝向怎么摆？", "堪舆风水"),
            ("我适合戴什么配饰？", "穿搭器物"), ("我的日主是什么？", "本命初览"),
            ("我喜什么五行？", "喜用取法"), ("生辰核上的粒子呢？", "星图观象"),
            ("这句出自《滴天髓》吗？", "典籍释义"), ("出生时间填错了", "资料排盘"),
            ("  HELLO，癸癸！\n", "日常闲叙"), ("帮我翻译一段话", "随问随解")
        ]
        for (question, expected) in examples {
            XCTAssertEqual(GuiguiTopicClassifier.title(for: question), expected, question)
        }
        XCTAssertEqual(GuiguiTopicClassifier.title(for: ""), "随问随解")
    }

    func testChartPatternAndPhysicalLayoutHaveDifferentTopics() {
        for question in ["我想看看八字", "我想看看八字格局", "命盘的格局怎么看？", "四柱格局", "格局"] {
            XCTAssertEqual(GuiguiTopicClassifier.title(for: question), "本命初览", question)
        }
        for question in ["卧室格局", "我家房子的格局怎么样？", "空间布局", "家具方向",
                         "书房格局", "厨房格局", "餐厅格局", "公司办公室格局", "办公区的布局怎么样？",
                         "书桌怎么摆？", "卧室布局要注意什么？", "书桌放在哪个方位合适？", "床头朝向"] {
            XCTAssertEqual(GuiguiTopicClassifier.title(for: question), "堪舆风水", question)
        }
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "在办公室聊八字格局"), "本命初览")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "公司发展格局如何？"), "事业仕途")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "办公室的工作适合我吗？"), "事业仕途")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "办公室里的人际关系如何？"), "人际往来")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "大运格局"), "大运格局")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "今年八字格局对事业有何影响？"), "流年事业")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "出行方位怎么选？"), "出行迁徙")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "从家里出发哪个方位好？"), "出行迁徙")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "这周要注意什么？"), "避忌提醒")
    }

    func testInterviewTopicUsesExamContextAndKeepsItForTimeFollowups() {
        let question = "我是甲木日主，周五有两场面试，怎么安排更稳？"
        XCTAssertEqual(GuiguiTopicClassifier.title(for: question), "事业仕途")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "两家公司面试怎么选？"), "事业仕途")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "公司面试会问学习经历吗？"), "事业仕途")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "今天面试怎么样？"), "今日事业")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "那明天呢？", continuing: question), "流日事业")
        for context in ["考研", "升学", "国考", "考公", "复试"] {
            let exam = "\(context)面试怎么准备？"
            XCTAssertEqual(GuiguiTopicClassifier.title(for: exam), "学业考运", exam)
            XCTAssertEqual(GuiguiTopicClassifier.title(for: "那明天呢？", continuing: exam), "流日考运", exam)
        }
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "明天复试怎么样？"), "流日考运")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "考研面试怎么讲工作经历？"), "学业考运")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "明天国考面试该注意什么？"), "流日考运")
    }

    func testChoosingATimeVersusAskingForTheClock() {
        for question in ["今天几点出门合适？", "明天几点出发？", "什么时间签约？",
                         "送礼选在什么时间比较合适？", "几点去签合同好？", "哪个时段动身更好？"] {
            XCTAssertEqual(GuiguiTopicClassifier.title(for: question), "择日择时", question)
        }
        for question in ["现在几点了？", "现在是什么时间？", "今天几点？", "现在几点了？出门记得带伞。"] {
            XCTAssertEqual(GuiguiTopicClassifier.title(for: question), "随问随解", question)
        }
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "你好，现在几点了？"), "日常闲叙")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "今天谈单几点出门合适？"), "今日财势")
    }

    func testTimeAndSubjectTakePrecedenceOverGeneralTopics() {
        let periods = [("今年", "流年"), ("下个月", "流月"), ("今天", "今日"), ("明日", "流日"), ("大运", "大运")]
        let subjects = [("财运", "财势"), ("桃花", "情缘"), ("跳槽", "事业"),
                        ("风险", "避忌"), ("睡眠", "调养"), ("考试", "考运")]
        for (time, prefix) in periods {
            for (subject, suffix) in subjects {
                let question = "\(time)的\(subject)怎么样？"
                XCTAssertEqual(GuiguiTopicClassifier.title(for: question), prefix + suffix, question)
            }
        }
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "今天和明年，工作和收入有什么变化？"), "流年财势")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "你好，明天哪个时辰适合签约？"), "时辰解读")
        XCTAssertEqual(GuiguiTopicClassifier.title(for: "日柱和日主有什么区别？"), "流日推演")
    }

    private let wood = Color(red: 122/255, green: 204/255, blue: 158/255)
    private let fire = Color(red: 245/255, green: 140/255, blue: 125/255)
    private let earth = Color(red: 204/255, green: 160/255, blue: 117/255)
    private let metal = Color(red: 240/255, green: 209/255, blue: 122/255)
    private let water = Color(red: 135/255, green: 181/255, blue: 252/255)

    private func check(_ parts: [(String, Color?)], line: UInt = #line) {
        var expected = AttributedString()
        for (text, tint) in parts {
            var segment = AttributedString(text)
            if let tint { segment.foregroundColor = tint }
            expected.append(segment)
        }
        let input = parts.map(\.0).joined()
        XCTAssertEqual(GuiguiTopicClassifier.styled(input), expected, line: line)
    }

    func testOnlySemanticCharactersReceiveForegroundColor() {
        check([("癸癸说，", nil), ("丁", fire), ("卯", wood), ("日", nil), ("癸", water), ("卯", wood),
               ("时，", nil), ("甲木", wood), ("遇", nil), ("庚金", metal), ("和", nil), ("戊土", earth),
               ("。", nil), ("水", water), ("润", nil), ("土", earth), ("培，", nil), ("火", fire), ("气渐退。", nil)])
        check([("双", nil), ("卯", wood), ("、", nil), ("亥子", water), ("时，", nil),
               ("丙午", fire), ("、", nil), ("辛酉", metal), ("、", nil), ("己未", earth)])
        check([("木", wood), ("生", nil), ("火", fire), ("，", nil), ("水", water), ("克", nil), ("火", fire)])
    }

    func testElementContrastOnDayPaperAndOriginalNightColors() {
        let sample = "甲木、丙火、戊土、庚金、壬水"
        let night = GuiguiTopicClassifier.styled(sample, scheme: .dark)
        XCTAssertEqual(night, GuiguiTopicClassifier.styled(sample))
        let day = GuiguiTopicClassifier.styled(sample, scheme: .light)
        let colors = day.runs.compactMap { $0[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] }
        XCTAssertEqual(colors.count, 5)
        XCTAssertEqual(Set(colors).count, 5)

        func luminance(_ color: Color) -> Float {
            let c = color.resolve(in: EnvironmentValues())
            return 0.2126 * c.linearRed + 0.7152 * c.linearGreen + 0.0722 * c.linearBlue
        }
        let paper = InkChatPalette(star: true, dark: false).paper.resolve(in: EnvironmentValues())
        // 46 pt header on the tallest 320 pt card, with the top quarter fading from 45%.
        let firstLine = 0.76 * (0.45 + 0.55 * 46 / 80)
        for opacity in [firstLine, 0.76, 0.94, 1.0] {
            // Black under the translucent paper gives the darkest composite. Reduce Transparency uses 1.
            let background = Color(red: Double(paper.red) * opacity, green: Double(paper.green) * opacity,
                                   blue: Double(paper.blue) * opacity)
            for color in colors {
                XCTAssertGreaterThanOrEqual((luminance(background) + 0.05) / (luminance(color) + 0.05),
                                            4.5, "\(color) at paper opacity \(opacity)")
            }
        }
    }

    func testOrdinaryWordsAndUnrelatedTextKeepCallerStyle() {
        for text in ["癸癸，什么时候有时间？未来的时辰未定，出生时辰未填。",
                     "上午喝温水，午饭后买水果，午后休息，下午时间留给自己。",
                     "风水、清水、茶水、水平、薪水、流水、火锅、火车、烟火、灯火、火花。",
                     "现金、资金、押金、奖金、定金、金额、金融、木头、树木、土豆、土地、泥土。",
                     "照顾孩子时也要照顾自己，申请的日子未必记得。",
                     "孩子未归，房子未装修。晚上生火做饭，不要喝生水。", ""] {
            XCTAssertEqual(GuiguiTopicClassifier.styled(text), AttributedString(text), text)
            XCTAssertEqual(GuiguiTopicClassifier.styled(text, scheme: .light), AttributedString(text), text)
        }
    }

    func testStreamingPrefixCanGainAndLoseColorAcrossAFragmentBoundary() {
        let prefix = String(repeating: "👨‍👩‍👧‍👦 先喝一杯温水。\r\n", count: 200) + "🌙"
        check([(prefix + "丁", nil)])
        check([(prefix, nil), ("丁", fire), ("卯", wood), ("时", nil)])
        check([(prefix + "缺", nil), ("水", water)])
        check([(prefix + "缺水果", nil)])
    }
}
