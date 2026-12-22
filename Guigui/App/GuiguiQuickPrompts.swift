import Foundation

struct GuiguiQuickPrompts {
    private struct Deck: Codable {
        // nil keeps the original title, including the current day's live suggestion.
        var slots: [Int?] = [nil, nil, nil]
        var next = 0

        mutating func replace(_ slot: Int, count: Int) {
            // Skip all three visible titles when wrapping, including the one just tapped.
            while slots.contains(next) { next = (next + 1) % count }
            slots[slot] = next
            next = (next + 1) % count
        }
    }

    private struct Round: Codable {
        var start: Date?
        var renli = Deck()
        var tianji = Deck()
    }

    private let key: String
    private let defaults: UserDefaults
    private let calendar: Calendar
    private var round = Round()

    init(username: String, defaults: UserDefaults = .standard, now: Date = .now, calendar: Calendar = .autoupdatingCurrent) {
        #if GUIGUI_STREAM_TEST && targetEnvironment(simulator)
        // Fixture tests share a login, but must only share progress on relaunch within the same test.
        let username = username + (ProcessInfo.processInfo.environment["GUIGUI_PROMPT_TEST_ID"] ?? "")
        #endif
        key = "guigui.quickPrompts.v1." + username
        self.defaults = defaults
        self.calendar = calendar
        refresh(now: now)
    }

    var showsDayMaster: Bool { round.renli.slots[0] == nil }

    func asksTianji(slot: Int) -> Bool { slot != 0 && round.renli.slots[slot] == nil }

    func titles(star: Bool, suitable: String?) -> [String] {
        let initial: [String]
        if !star {
            initial = ["从日主读我的盘", "八字里的日主怎么看？", "大运和流年有什么区别？"]
        } else if let item = suitable?.trimmingCharacters(in: .whitespacesAndNewlines), !item.isEmpty {
            initial = ["从日主读我的盘", "今天为什么宜\(item)？", "这个时辰要注意什么？"]
        } else {
            initial = ["从日主读我的盘", "这个时辰适合做什么？", "这周有什么要留意的？"]
        }
        let deck = star ? round.tianji : round.renli
        let pool = star ? Self.tianji : Self.renli
        return initial.indices.map { i in deck.slots[i].map { pool[$0] } ?? initial[i] }
    }

    mutating func use(slot: Int, star: Bool, now: Date = .now) {
        guard (0..<3).contains(slot) else { return }
        refresh(now: now)
        // Resolve both day boundaries in the same local time zone, even after travel.
        if round.start == nil { round.start = now }
        // Only the original chart action is shared. Its replacements belong to their own modes.
        let shared = slot == 0 && showsDayMaster
        if !star || shared { round.renli.replace(slot, count: Self.renli.count) }
        if star || shared { round.tianji.replace(slot, count: Self.tianji.count) }
        defaults.set(try? JSONEncoder().encode(round), forKey: key)
    }

    mutating func refresh(now: Date = .now) {
        round = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Round.self, from: $0) } ?? Round()
        guard let start = round.start else { return }
        let today = calendar.startOfDay(for: now)
        let elapsed = calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: today)
        if (elapsed.day ?? 0) >= 3 {
            round = Round()
            defaults.removeObject(forKey: key)
        }
    }

    private static let renli = [
        "下班后怎么让自己松口气？", "朋友突然冷淡了，怎么开口问？",
        "周末一个人去哪儿逛逛？", "事情太多，先做哪件好？",
        "怎么拒绝临时加来的活？", "想学个新爱好，从哪开始？",
        "总拿自己和别人比，怎么办？", "和家人意见不合怎么聊？",
        "今天想做顿简单的晚饭", "拖了很久的事怎么重新开始？",
        "见到喜欢的人就紧张怎么办？", "怎么跟室友商量分家务？",
        "想少刷手机，空下来做什么？", "换了新环境怎么交朋友？",
        "脑子里很乱，陪我捋一捋吧", "出门旅行怎么少带点东西？",
        "怎么夸人听起来更真诚？", "工作没劲头时怎么找回状态？",
        "想给自己留点独处的时间", "怎么安慰遇到挫折的朋友？",
        "周一早上怎么过得从容些？", "总怕说错话，怎么放轻松？",
        "想把房间收拾得更舒服", "好久没联系，怎么打个招呼？",
        "怎么安排一次轻松的约会？", "今天做砸了一件事，很懊恼",
        "想读书却坐不住，怎么办？", "开会时怎么讲清自己的想法？",
        "送朋友什么小礼物有心意？", "怎么和伴侣说我需要陪伴？",
        "想换工作，先想清楚什么？", "通勤路上怎么过得有趣点？",
        "怎么开始写第一篇日记？", "别人误会了我，该怎么解释？",
        "忙了一整天，怎么犒劳自己？", "陪我回顾一下这周的小收获"
    ]

    private static let tianji = [
        "月令为什么会影响日主强弱？", "书桌背对门，风水上怎么调？",
        "五行缺什么就要补什么吗？", "入户门正对窗有什么讲究？",
        "十神里的正印代表什么？", "卧室床头靠窗怎么布置？",
        "哪些地支能组成六合？", "客厅沙发靠哪面墙合适？",
        "八字里的用神怎么找？", "租房看风水先看哪几处？",
        "天干和地支各看什么？", "玄关狭长，怎么摆鞋柜？",
        "流月和原局怎么一起看？", "卧室镜子朝哪儿比较好？",
        "比肩和劫财有什么区别？", "厨房和卫生间相对怎么办？",
        "地支里的藏干怎么看？", "小户型怎么判断住宅中心？",
        "八字里的食神是什么意思？", "阳台堆满东西有何讲究？",
        "换大运的时间怎么算？", "办公室座位怎么选靠山？",
        "地支相冲一定不好吗？", "横梁在床上方怎么调整？",
        "命理里说的通根是什么？", "餐桌放在过道旁合适吗？",
        "正官和七杀怎么区分？", "房子坐向是按哪扇门看？",
        "时柱在命盘里起什么作用？", "家里采光弱，风水上怎么看？",
        "八字中的调候是什么意思？", "卧室门正对床尾怎么摆？",
        "流年遇到伏吟是什么意思？", "书房的文昌位怎么找？",
        "天干相合一定会化吗？", "选楼层时风水看哪些因素？"
    ]
}
