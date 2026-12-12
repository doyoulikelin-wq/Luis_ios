import Foundation

/// The exact short reading shown at home and sent with a question about it.
struct GuiguiDailyFortune: Codable, Equatable {
    let day: String
    let timezone: String
    let score: Int
    let suitable: [String]
    let avoid: [String]

    var scoreText: String {
        let digits = Array("零一二三四五六七八九")
        let units = score % 10
        return String(digits[score / 10]) + "十" + (units == 0 ? "" : String(digits[units])) + "分"
    }

    /// The first pair follows the twelve day officers (建除满平定执破危成收开闭).
    /// The second follows the day stem's relation to the natal day master.
    private static let dayThemes: [(Int, String, String)] = [
        (77, "写下计划", "多头开工"), (74, "整理房间", "拖延小事"),
        (79, "约见故友", "凡事包揽"), (72, "梳理思路", "急于求成"),
        (81, "列好清单", "临时改约"), (76, "专心一事", "反复纠结"),
        (62, "整理书桌", "仓促开局"), (66, "留点余地", "草率决定"),
        (84, "收尾旧事", "逞强硬撑"), (78, "核对账目", "冲动购物"),
        (83, "轻装出行", "匆忙出门"), (70, "静心读书", "勉强应酬")
    ]
    private static let personalThemes: [(String, String)] = [
        ("走访亲友", "争论长短"), ("坦诚交流", "意气用事"),
        ("动手创作", "久坐不动"), ("分享心得", "急着反驳"),
        ("主动沟通", "随口答应"), ("回信问候", "说话太满"),
        ("慢慢散步", "过度劳累"), ("适时婉拒", "熬夜赶工"),
        ("静坐片刻", "熬夜闲聊"), ("温习旧课", "分心做事")
    ]

    static func make(day: String, month: String, natalDay: String?, zone: TimeZone) -> Self {
        let stems = Array("甲乙丙丁戊己庚辛壬癸")
        let branches = Array("子丑寅卯辰巳午未申酉戌亥")
        // Day and month come from the bundled calendar, in the same order as the chart.
        let stem = stems.firstIndex(of: day.first!)!
        let branch = branches.firstIndex(of: day.last!)!
        let monthly = branches.firstIndex(of: month.last!)!
        let theme = dayThemes[(branch - monthly + 12) % 12]
        var points = theme.0
        var detail = personalThemes[stem]
        if let natalDay, let master = natalDay.first.flatMap(stems.firstIndex),
           let seat = natalDay.last.flatMap(branches.firstIndex) {
            let relation = (stem / 2 - master / 2 + 5) % 5
            let samePolarity = stem % 2 == master % 2
            detail = personalThemes[relation * 2 + (samePolarity ? 0 : 1)]
            // A display scale for peer, expression, wealth, restraint and support.
            // These points are independent of the GX action-ranking scores.
            points += [1, 4, 2, -4, 5][relation]
            if (branch + seat) % 12 == 1 { points += 6 }
            if abs(branch - seat) == 6 { points -= 7 }
            if (branch + seat) % 12 == 7 { points -= 3 }
        }
        return Self(day: day, timezone: zone.identifier, score: points,
                    suitable: [theme.1, detail.0], avoid: [theme.2, detail.1])
    }
}
