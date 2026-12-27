import Foundation

/// The chart observation is local. The everyday example is a question to try,
/// never a claim about either person's character or past.
struct GuiguiPairAdvice: Equatable {
    let summary: String
    let suggestion: String
    let avoid: String

    static func make(_ first: GuiguiPairPerson, _ second: GuiguiPairPerson) -> Self {
        guard first.id != second.id, first.isComplete, second.isComplete else { return incomplete }
        return make(first.pillars, second.pillars)
    }

    private static let incomplete = Self(
        summary: "请先核对两人的四柱。", suggestion: "确认两份资料都填好了。", avoid: "拿猜的时辰代填。"
    )

    static func make(_ first: [String], _ second: [String]) -> Self {
        guard valid(first), valid(second),
              let x = first[2].first, let y = second[2].first,
              let left = first[2].last, let right = second[2].last,
              let a = NatalElement(symbol: x), let b = NatalElement(symbol: y) else { return incomplete }
        if first[2] == second[2] {
            return Self(summary: "两人都是\(first[2])日。同样说想静一静，有人想独处，有人想找个人安静地坐一会儿。",
                        suggestion: "问一句「要我陪你坐会儿吗？」", avoid: "把想安静听成不想见面。")
        }
        if left == right {
            return Self(summary: "两人的日支都是\(left)，日干不同。两个人都说「晚一点」，一个可能指晚半小时，一个想的是晚饭后。",
                        suggestion: "把「晚一点」说成「七点见，行吗？」", avoid: "还没约定就让人等着。")
        }
        let branchPair = String([left, right])
        func containsPair(_ pairs: [String]) -> Bool {
            pairs.contains(branchPair) || pairs.contains(String(branchPair.reversed()))
        }
        if containsPair(["子午", "丑未", "寅申", "卯酉", "辰戌", "巳亥"]) {
            return Self(summary: "日支\(left)和\(right)在命理里叫「相冲」。约人没约成，先问清是那天没空，还是对去处没兴趣。",
                        suggestion: "问问「换个时间，还是换个地方？」", avoid: "把一次改约当成拒绝。")
        }
        if containsPair(["子丑", "寅亥", "卯戌", "辰酉", "巳申", "午未"]) {
            return Self(summary: "日支\(left)和\(right)是六合中的一对。一起安排周末，哪怕一拍即合，也给彼此留点改主意的余地。",
                        suggestion: "先定一件都想做的事。", avoid: "顺手把两个人的一天都排满。")
        }
        if a == b {
            return Self(summary: "两人的日干都属\(a.rawValue)。一起做决定时，不妨先各想一个办法，再看看想到一块儿没有。",
                        suggestion: "一人说一个最想保留的细节。", avoid: "一句「随便」就替对方做主。")
        }

        // NatalElement.allCases follows the generating cycle.
        let elements = NatalElement.allCases
        let stems = "两人的日干是\(x)\(a.rawValue)和\(y)\(b.rawValue)"
        if let i = elements.firstIndex(of: a), let j = elements.firstIndex(of: b),
           abs(i - j) == 1 || abs(i - j) == elements.count - 1 {
            return Self(summary: "\(stems)，五行相生。想帮对方一把，有时候先听人把话说完就够了。",
                        suggestion: "问问「要不要一起想个办法？」", avoid: "话没听完就替人拿主意。")
        }
        return Self(summary: "\(stems)，五行相克。一起办事时，可以先商量好，哪些事各自定，哪些得两个人点头。",
                    suggestion: "比如一人挑地方，花费一起定。", avoid: "先订好了才问对方愿不愿意。")
    }

    static func valid(_ pillars: [String]) -> Bool {
        pillars.count == 4 && pillars.allSatisfy {
            $0.count == 2 && $0.first.map(BirthPalette.stems.contains) == true &&
                $0.last.map(BirthPalette.branches.contains) == true
        }
    }
}
