import SwiftUI

enum GuiguiTopicClassifier {
    private struct Rule {
        let label: String
        let pattern: NSRegularExpression

        init(_ label: String, _ pattern: String) {
            self.label = label
            self.pattern = try! NSRegularExpression(pattern: pattern)
        }

        func matches(_ text: String) -> Bool {
            pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }
    }

    private static let examContext = "学业|考运|考试|考研|考博|保研|考公|国考|省考|升学|招生|复试|留学|考证"
    private static let interviewExam = Rule("考运", examContext)
    private static let exams = examContext + "|上岸|读书|学习|论文|成绩"
    private static let romance = "感情|恋爱|桃花|姻缘|婚姻|结婚|分手|复合|暧昧|暗恋|伴侣|相亲|正缘"
    private static let pairRomance = romance + "|爱情|情侣|恋人|夫妻|[男女]朋友"

    // The order of both lists matters when a question mentions several dates or topics.
    private static let periods: [Rule] = [
        Rule("流年", #"流年|今年|明年|后年|全年|20\d{2}年"#),
        Rule("流月", #"流月|这个?月|本月|下个?月|接下来一个月|\d{1,2}月"#),
        Rule("今日", #"今日|今天"#),
        Rule("流日", #"明日|明天|后天|流日"#),
        Rule("大运", #"大运"#)
    ]

    private static let subjects: [(rule: Rule, title: String)] = [
        (Rule("财势", #"财[运势]|正财|偏财|回款|赚钱|收入|投资|副业|谈单"#), "财势进退"),
        (Rule("情缘", #"感情|恋爱|桃花|姻缘|婚姻"#), "情缘桃花"),
        (Rule("事业", #"事业|工作|职场|跳槽|升职|晋升"#), "事业仕途"),
        (Rule("避忌", #"避坑|避忌|忌讳|注意|风险"#), "避忌提醒"),
        (Rule("调养", #"健康|身体|睡眠|精力"#), "身心调养"),
        (Rule("考运", exams), "学业考运"),
    ]

    private static let topics: [Rule] = [
        Rule("时辰解读", #"时辰|流时|宜动|宜静|清[一二三四五六七八九十\d]?成|清浊|此刻|眼下"#),
        Rule("今日运势", #"(?:今天|今日|本日).{0,6}(?:运势|运气|简报|分数|宜忌|怎么样|如何)"#),
        Rule("流日推演", #"流日|日柱|干支|(?:明天|明日|后天|昨天|昨日|\d{1,2}月\d{1,2}[日号]).{0,6}(?:运势|运气|如何|怎么样|顺)"#),
        Rule("流月走势", #"流月|(?:这个?月|本月|下个?月|接下来一个月|\d{1,2}月).{0,6}(?:运势|走势|怎么样|如何)"#),
        Rule("流年总览", #"流年|年运|(?:今年|明年|去年|后年|20\d{2}年).{0,6}(?:运势|运程|怎么样|如何|整体)"#),
        Rule("大运格局", #"大运|起运|换运|交运|十年运|人生阶段"#),
        Rule("择日择时", #"择日|择时|挑日子|选日子|选时辰|吉日|好日子"#
            + #"|什么时候.{0,6}(?:适合|合适|好|聊|谈|签|动|开口)"#
            + #"|(?:几点|什么时候|什么时间|哪个时间|什么时段|哪个时段)[^，。！？；,!?;\r\n]{0,6}(?:出门|出发|动身|签约|签合同|合适|适合|为宜|更好|最好|比较好)"#
            + #"|适合.{0,8}(?:聊|谈|签|动|约|开业|领证|搬家|见)"#),
        Rule("财势进退", #"财[运势星库]|赚钱|回款|涨薪|加薪|收入|偏财|正财|投资|理财|生意|报价|付款|分期|钱|发财|副业|客户|成单|谈单"#),
        Rule("事业仕途", #"事业|工作|职场|跳槽|升职|晋升|创业|项目|老板|领导|同事|求职|上班|离职|行业|发展|前途"#),
        Rule("情缘桃花", romance + "|对象"),
        Rule("学业考运", exams),
        Rule("身心调养", #"健康|身体|睡眠|失眠|好睡|精力|疲惫|累|养生|饮食|作息|调理"#),
        Rule("心境安顿", #"静心|先缓缓|心浮|气躁|焦虑|内耗|烦躁|郁闷|难过|委屈|压力|迷茫|崩溃|静不下|emo|不开心|安慰|心情|情绪"#),
        Rule("人际往来", #"人际|贵人|小人|朋友|家人|父母|沟通|关系|社交|边界|婉拒|拒绝|话术|背锅|相处"#),
        // A physical layout takes precedence over generic 方位 or 注意什么. 格局 alone refers to the chart.
        Rule("堪舆风水", #"(?:空间|室内|住宅|房[间屋子]|家[里中居]|我家|书房|厨房|餐厅|办公[室区])的?(?:格局|布局)"#
            + #"|(?:户型|工位|书桌|床头|卧室|客厅|大门|家具)[^，。！？；,!?;\r\n]{0,6}(?:格局|布局|方位|方向|朝向)"#),
        Rule("出行迁徙", #"出行|旅游|旅行|出差|搬家|迁居|换城市|远行|方位"#),
        Rule("避忌提醒", #"避坑|避忌|避开|忌讳|禁忌|注意什么|小心什么|风险|防备|犯冲|冲克|太岁|踩雷"#),
        Rule("抉择参谋", #"抉择|选择|二选一|纠结|该不该|要不要|还是|拿不定|权衡|取舍|排个轻重|第一步"#),
        Rule("堪舆风水", #"风水|堪舆|户型|工位|书桌|床头|卧室|客厅|大门|朝向|摆件|绿植|采光"#),
        Rule("穿搭器物", #"穿搭|穿什么|颜色|幸运色|配饰|首饰|佩戴|水晶|手串|取名|名字"#),
        Rule("本命初览", #"日主|日元|四柱|八字|命盘|原局|本命|身强|身弱|旺衰|十神|格局"#),
        Rule("喜用取法", #"喜用|用神|喜神|忌神|补什么五行|喜什么五行|方向榜|单动作榜"#),
        Rule("星图观象", #"命的形状|生辰核|星图|藏干粒子|合核|轨迹"#),
        Rule("典籍释义", #"什么是|什么叫|区别|意思|原理|出处|典籍|原文|子平真诠|三命通会|滴天髓|道德经"#),
        Rule("资料排盘", #"生辰资料|出生时间|出生地|经度|时区|真太阳时|排盘"#),
        Rule("日常闲叙", #"(?i)^(?:你好|嗨|hi|hello|在吗|早安|晚安|哈哈|谢谢)|吃什么|午饭|晚饭|天气|干嘛|陪我"#)
    ]

    static func title(for question: String, continuing previous: String? = nil) -> String {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        // A time-only follow-up inherits its subject, never the previous time range.
        let period = periods.first(where: { $0.matches(text) })
        let subjectText = previous ?? text
        // The other person and an unknown birth hour describe the pair, not the subject.
        if subjectText.contains("盘") {
            let request = subjectText
                .replacingOccurrences(of: "合个盘", with: "合盘")
                .replacingOccurrences(of: "合一下盘", with: "合盘")
                .replacingOccurrences(
                    of: #"结合盘|合盘先?不[问看谈算做]了|(?:不要|不用|不想|不|别)再?[问看谈算做是]?(?:合盘|\#(pairRomance))"#,
                    with: "", options: .regularExpression)
            if request.contains("合盘") {
                guard request.range(of: pairRomance, options: .regularExpression) != nil else { return "双人合盘" }
                return period.map { $0.label + "情缘" } ?? "情缘桃花"
            }
        }
        // 工作经历 can occur in an academic interview, 学习经历 in a job interview.
        if subjectText.contains("面试") {
            let exam = interviewExam.matches(subjectText)
            return period.map { $0.label + (exam ? "考运" : "事业") } ?? (exam ? "学业考运" : "事业仕途")
        }
        if period != nil || previous != nil,
           let subject = subjects.first(where: { $0.rule.matches(subjectText) }) {
            // A week has no chart layer. Keep the subject without implying a month or year.
            return period.map { $0.label + subject.rule.label } ?? subject.title
        }
        // Reuse the standard period titles for a general fortune follow-up like “那明天呢？”.
        let continuesFortune = previous.map { $0.contains("运势") || $0.contains("运气") } ?? false
        let topicText = continuesFortune ? text + "运势" : text
        return topics.first(where: { $0.matches(topicText) })?.label ?? "随问随解"
    }

    // The day inks need to remain legible even where the paper fades into the hills.
    private static let dayColors: [String: Color] = [
        "木": Color(red: 0, green: 50/255, blue: 26/255),
        "火": Color(red: 92/255, green: 9/255, blue: 12/255),
        "土": Color(red: 72/255, green: 32/255, blue: 13/255),
        "金": Color(red: 56/255, green: 42/255, blue: 0),
        "水": Color(red: 5/255, green: 41/255, blue: 93/255)
    ]

    private static let nightColors: [String: Color] = [
        "木": Color(red: 122/255, green: 204/255, blue: 158/255),
        "火": Color(red: 245/255, green: 140/255, blue: 125/255),
        "土": Color(red: 204/255, green: 160/255, blue: 117/255),
        "金": Color(red: 240/255, green: 209/255, blue: 122/255),
        "水": Color(red: 135/255, green: 181/255, blue: 252/255)
    ]

    static func styled(_ text: String, scheme: ColorScheme = .dark) -> AttributedString {
        let colors = scheme == .dark ? nightColors : dayColors
        var result = AttributedString(text)
        var previous: Character = " "
        var linked = false
        for i in text.indices {
            let glyph = text[i]
            defer { previous = glyph }
            guard let element = BirthPalette.glyphElements[glyph] else {
                // Carry the relation through 木生火, without tinting an ordinary 生火做饭.
                linked = linked && (glyph == "生" || glyph == "克")
                continue
            }
            let next = text.index(after: i)
            linked = shouldTint(glyph, after: previous, before: next == text.endIndex ? " " : text[next], linked: linked)
            guard linked, let start = AttributedString.Index(i, within: result),
                  let end = AttributedString.Index(next, within: result) else { continue }
            result[start..<end].foregroundColor = colors[element]
        }
        return result
    }

    private static func shouldTint(_ glyph: Character, after prev: Character, before next: Character, linked: Bool) -> Bool {
        let stems = BirthPalette.stems, branches = BirthPalette.branches
        if stems.contains(glyph) {
            if glyph == "癸" && (prev == "癸" || next == "癸") { return false }
            if glyph == "己" && prev == "自" { return false }
            return branches.contains(next) || "木火土金水日干支柱时月年".contains(next) || "日主干".contains(prev)
        }
        if branches.contains(glyph) {
            if glyph == "辰" && prev == "时" { return false }
            if glyph == "未" && "来填知详定必曾免".contains(next) { return false }
            if glyph == "午" && ("上中下".contains(prev) || "后前饭休餐".contains(next)) { return false }
            let followsPillar = linked && (stems.contains(prev) || branches.contains(prev))
            if glyph == "子" && !followsPillar {
                if "孩日桌椅房儿".contains(prev) { return false }
                return branches.contains(next) || "水时月年柱".contains(next)
            }
            return followsPillar || branches.contains(next)
                || "木火土金水时日柱支".contains(next) || prev == "双"
        }
        switch glyph {
        case "水" where "温清喝开茶墨薪流风".contains(prev) || "平果杯面波".contains(next): return false
        case "火" where "烟灯柴防".contains(prev) || "锅车山花".contains(next): return false
        case "金" where "资现奖佣定押本".contains(prev) || "额钱融条".contains(next): return false
        case "木" where "树草花".contains(prev) || "头马板".contains(next): return false
        case "土" where "泥本乡".contains(prev) || "地豆".contains(next): return false
        default: break
        }
        return linked || "喜忌补旺弱缺属五".contains(prev)
            || "气旺燥润锐重行性克生相得培济泄耗助木火土金水".contains(next)
    }
}
