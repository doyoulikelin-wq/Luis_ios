import Foundation

/// 本命四柱的双人合盘。调用方负责区分人物身份，同盘不必然是同一人。
enum GuiguiPairScore {
    static func total(_ first: [String], _ second: [String]) -> Int? {
        guard let a = parse(first), let b = parse(second) else { return nil }
        // 与离线基准一致，先固定浮点累加顺序，再对相同的两人做一次双向结算。
        let reversed = second.joined() < first.joined()
        let x = chart(reversed ? b : a)
        let y = chart(reversed ? a : b)
        let links = interactions(x, y)
        let xy = transmit(from: x, to: y, links: links)
        let yx = transmit(from: y, to: x, links: links)
        let u = direction(to: y, incoming: xy, returning: yx)
        let v = direction(to: x, incoming: yx, returning: xy)
        return (3 * min(u, v) + max(u, v) + 2) / 4
    }
}

private extension GuiguiPairScore {
    // GX-Peer-1.0 仅四柱、等量接触。表按甲至癸、子至亥、木火土金水排列。
    struct Pillar {
        let stem: Int
        let branch: Int
    }

    static let stems = Array("甲乙丙丁戊己庚辛壬癸")
    static let branches = Array("子丑寅卯辰巳午未申酉戌亥")
    static let cycle: [[UInt8]: Pillar] = {
        var result: [[UInt8]: Pillar] = [:]
        for i in 0..<60 {
            let p = Pillar(stem: i % 10, branch: i % 12)
            let text = String([stems[p.stem], branches[p.branch]])
            result[Array(text.utf8)] = p
        }
        return result
    }()

    static func parse(_ columns: [String]) -> [Pillar]? {
        guard columns.count == 4 else { return nil }
        let p = columns.compactMap { cycle[Array($0.utf8)] }
        guard p.count == 4 else { return nil }
        let month = (2 * p[0].stem + 2 + (p[1].branch + 10) % 12) % 10
        let hour = (2 * p[2].stem + p[3].branch) % 10
        // 分早晚子时，晚子可按次日日干起时。
        let lateZi = p[3].branch == 0 && p[3].stem == (2 * p[2].stem + 2) % 10
        guard p[1].stem == month, p[3].stem == hour || lateZi else { return nil }
        return p
    }

    static let positions = [0.75, 1, 1, 0.75]
    static let hidden = "癸 己癸辛 甲丙戊 乙 戊乙癸 丙庚戊 丁己 己丁乙 庚壬戊 辛 戊辛丁 壬甲"
        .split(separator: " ").map { row in row.map { stems.firstIndex(of: $0)! } }
    static let shares: [[Double]] = [[], [1], [7/12, 5/12], [7/15, 1/3, 1/5]]
    static let seasons = [
        [1.5, 1.25, 0.5, 0.75, 1], [1, 1.5, 1.25, 0.5, 0.75], [0.75, 1, 1.5, 1.25, 0.5],
        [0.5, 0.75, 1, 1.5, 1.25], [1.25, 0.5, 0.75, 1, 1.5]
    ]
    static let climate = [-1.5, -1.25, -0.25, 0.25, 0.25, 1.25, 1.5, 1.25, 0.25, -0.25, 0.5, -1.25]
    static let thermal = [0.2, 0, 1, 0.5, 0, 0, -0.2, -0.2, -0.6, -0.5]
    static let targets = [
        "丁庚 丁庚 丙癸 庚丁 庚丁 癸庚 癸庚 癸庚 丁庚 丁庚 癸丁 庚丁",
        "丙戊 丙甲 丙癸 丙癸 丙癸 癸辛 癸辛 癸甲 丙癸 丙癸 癸甲 丙戊",
        "甲戊 甲壬 壬庚 壬庚 壬甲 壬庚 壬庚 壬庚 壬甲 壬甲 甲壬 甲戊",
        "甲庚 甲庚 庚甲 庚甲 甲庚 甲庚 壬甲 甲壬 甲庚 甲庚 甲庚 甲庚",
        "丙甲 丙甲 丙癸 丙癸 甲丙 甲癸 壬甲 癸甲 丙甲 丙癸 甲癸 丙甲",
        "丙戊 丙甲 丙庚 丙癸 丙甲 癸辛 癸辛 癸辛 丙癸 丙癸 甲癸 丙甲",
        "丁甲 丙甲 丙甲 丁甲 甲丁 壬戊 壬庚 壬甲 丁甲 丁甲 甲壬 丁丙",
        "丙壬 丙壬 己壬 壬甲 壬甲 壬庚 壬己 壬庚 壬甲 壬甲 壬甲 丙壬",
        "戊丙 丙甲 庚丙 庚戊 甲庚 壬辛 庚癸 辛甲 戊丁 甲庚 甲丙 戊丙",
        "丙辛 丙辛 辛丙 庚辛 丙辛 辛壬 庚壬 庚辛 丁甲 辛丙 辛甲 丙庚"
    ].map { row in
        row.split(separator: " ").map { pair in pair.map { stems.firstIndex(of: $0)! } }
    }

    struct Rule {
        let rate: Double
        let target: Int?
        let fallback: Int?
    }

    static let rules: [String: [Rule]] = {
        var table: [String: [Rule]] = [:]
        func add(_ labels: String, _ rate: Double, target: Int? = nil, fallback: Int? = nil) {
            let rule = Rule(rate: rate, target: target, fallback: fallback)
            for label in labels.split(separator: " ") {
                table[String(label.sorted()), default: []].append(rule)
            }
        }
        add("子午 丑未 寅申 卯酉 辰戌 巳亥", 1/2)
        add("子卯 寅巳 巳申 丑戌 戌未 辰辰 午午 酉酉 亥亥", 1/4)
        add("子未 丑午 寅巳 卯辰 申亥 酉戌 子酉 午卯 辰丑 戌未", 1/6)
        for (pair, element) in ["子丑":2, "寅亥":0, "卯戌":1, "辰酉":3, "巳申":4, "午未":1] {
            add(pair, 1/3, target: element)
        }
        for (triple, stem) in ["亥卯未":1, "寅午戌":3, "巳酉丑":7, "申子辰":9,
                               "寅卯辰":0, "巳午未":2, "申酉戌":6, "亥子丑":8] {
            add(triple, 1/4, target: stem/2, fallback: stem)
        }
        add("寅巳申 丑戌未", 1/4)
        return table
    }()

    // 每次调用独立建盘。相同的干支在不同位置各有自己的份额，用节点身份区分。
    final class Node {
        let slot: Int
        let symbol: Character
        var parts: [(stem: Int, mass: Double)]
        var mass: Double
        var demand = 0.0
        var scale: Double { demand > 2 * mass / 3 ? (2 * mass / 3) / demand : 1 }
        var keep: Double { 1 - min(2/3, demand / mass) }

        init(_ symbol: Character, _ indices: [Int], slot: Int, season: [Double]) {
            self.slot = slot
            self.symbol = symbol
            parts = indices.enumerated().map { i, s in
                (s, positions[slot] * season[s/2] * shares[indices.count][i])
            }
            mass = parts.reduce(0) { $0 + $1.mass }
        }
    }

    struct Chart {
        let day: Int
        let month: Int
        let season: [Double]
        let visible: [Node]
        let hidden: [Node]
        var vector = [Double](repeating: 0, count: 10)
        var roots = [Double](repeating: 0, count: 5)
        var mass = 0.0
    }

    struct Link {
        let nodes: [Node]
        let rule: Rule
        let amount: Double
    }

    // 原局按柱位距离衰减。跨盘只结算同时涉及双方的关系，距离因子固定为 1/2。
    static func interactions(_ a: Chart, _ b: Chart? = nil) -> [Link] {
        let s = a.visible + (b?.visible ?? [])
        let z = a.hidden + (b?.hidden ?? [])
        var links: [Link] = []
        func distance(_ i: Int, _ j: Int) -> Double { 1 / Double(j - i) }
        func add(_ nodes: [Node], _ rule: Rule) {
            let d: Double
            if b != nil {
                d = 0.5
            } else if nodes.count == 2 {
                d = distance(nodes[0].slot, nodes[1].slot)
            } else {
                let i = nodes[0].slot, j = nodes[1].slot, k = nodes[2].slot
                d = (distance(i,j) + distance(j,k) + distance(i,k)) / 3
            }
            let inverse = nodes.reduce(0.0) { $0 + 1 / $1.mass }
            let amount = rule.rate * d * Double(nodes.count) / inverse
            for node in nodes { node.demand += amount }
            links.append(Link(nodes: nodes, rule: rule, amount: amount))
        }
        for i in z.indices {
            for j in (i+1)..<z.count {
                if b == nil || (i < 4 && j >= 4) {
                    let x = s[i].parts[0].stem, y = s[j].parts[0].stem
                    if abs(x-y) == 5 {
                        add([s[i], s[j]], Rule(rate: 1/3, target: (min(x,y)+2)%5, fallback: nil))
                    }
                    let key = String([z[i].symbol, z[j].symbol].sorted())
                    for rule in rules[key] ?? [] { add([z[i], z[j]], rule) }
                }
                for k in (j+1)..<z.count where b == nil || (i < 4 && k >= 4) {
                    let key = String([z[i].symbol, z[j].symbol, z[k].symbol].sorted())
                    for rule in rules[key] ?? [] { add([z[i], z[j], z[k]], rule) }
                }
            }
        }
        return links
    }

    static func redirect(_ mass: Double, for link: Link, to chart: Chart, natal: Bool, into out: inout [Double]) {
        guard let e = link.rule.target else { return }
        let witnesses = chart.visible.filter { node in
            node.parts[0].stem / 2 == e && !link.nodes.contains { $0 === node }
        }
        if natal, let fallback = link.rule.fallback {
            if witnesses.isEmpty, chart.season[e] >= 0.75 { out[fallback] += mass }
        } else if !(chart.season[e] > 1 || (chart.season[e] >= 0.75 && chart.roots[e] >= 0.75)) {
            return
        }
        let total = witnesses.reduce(0.0) { $0 + $1.mass }
        for w in witnesses { out[w.parts[0].stem] += mass * w.mass / total }
    }

    static func chart(_ p: [Pillar]) -> Chart {
        let month = p[1].branch
        let season = seasons[[4,2,0,0,2,1,1,2,3,3,2,4][month]]
        let visible = p.enumerated().map { i, col in
            Node(stems[col.stem], [col.stem], slot: i, season: season)
        }
        let covered = p.enumerated().map { i, col in
            Node(branches[col.branch], hidden[col.branch], slot: i, season: season)
        }
        var c = Chart(day: p[2].stem, month: month, season: season, visible: visible, hidden: covered)
        let links = interactions(c)
        // 所有转换共用原始份额，保留量单独进入跨盘传递。
        let conversions = links.map { link in
            Double(link.nodes.count) * link.amount * link.nodes.reduce(1.0) { min($0, $1.scale) }
        }
        var vector = c.vector
        for (index, node) in (visible + covered).enumerated() {
            let keep = node.keep
            for i in node.parts.indices {
                node.parts[i].mass *= keep
                let (stem, value) = node.parts[i]
                vector[stem] += value
                if index >= 4 { c.roots[stem/2] += value }
            }
            node.mass = node.parts.reduce(0.0) { $0 + $1.mass }
            c.mass += node.mass
            node.demand = 0
        }
        for (link, mass) in zip(links, conversions) {
            redirect(mass, for: link, to: c, natal: true, into: &vector)
        }
        c.vector = vector
        return c
    }

    static func transmit(from source: Chart, to target: Chart, links: [Link]) -> [Double] {
        var v = [Double](repeating: 0, count: 10)
        for node in source.visible + source.hidden {
            for (stem, mass) in node.parts { v[stem] += mass * node.keep }
            for link in links where link.nodes.contains(where: { $0 === node }) {
                redirect(link.amount * node.scale, for: link, to: target, natal: false, into: &v)
            }
        }
        return v.map { $0 / source.mass }
    }

    static func elements(_ v: [Double]) -> [Double] {
        [0,2,4,6,8].map { v[$0] + v[$0+1] }
    }

    static func rates(_ v: [Double]) -> [Double] {
        let e = elements(v)
        let g = [0,2,4,6,8].map { 1.1 * v[$0] + 0.9 * v[$0+1] }
        return e.indices.map { i in
            let previous = g[(i+4)%5]
            let loss = 0.25 * (e[(i+1)%5] + g[(i+3)%5]) + 0.125 * e[(i+2)%5]
            return 0.25 * previous / (1 + previous + e[i]) - 0.5 * loss / (1 + loss)
        }
    }

    // 生克网络先预测再校正，五项效用由接收方自己的月令加权。
    static func utility(_ c: Chart, _ u: [Double]) -> Double {
        let r = rates(u)
        let next = rates(u.indices.map { u[$0] * (1 + r[$0/2]) })
        let h = u.indices.map { u[$0] * (1 + (r[$0/2] + next[$0/2]) / 2) }
        let pair = targets[c.day][c.month]
        let p = h[pair[0]], q = h[pair[1]]
        let t = climate[c.month] + h.indices.reduce(0.0) { $0 + h[$1] * thermal[$1] }
        let warmth = abs(t) > 0.25 ? 0.25 - abs(t) : 0.125 - 2 * t * t
        let e = elements(h), d = c.day / 2
        let total = e.reduce(0, +)
        let resource = e[(d+4)%5], wealth = e[(d+2)%5], authority = e[(d+3)%5]
        let rho = (e[d] + resource) / total
        let flow = (2 * (e[(d+1)%5] * wealth + authority * resource) - wealth * resource / (1 + authority)) / (total * total)
        let structure = 3 * rho * (1-rho) + 0.25 * flow
        let capacity = -2 * max(0, 1/3 - rho, rho - 2/3)
        let weights: [Double]
        switch branches[c.month] {
        case "亥","子","丑","巳","午","未": weights = [9,3,4,2,2]
        case "寅","申","戌": weights = [7,3,3,5,2]
        default: weights = [5,3,1,9,2]
        }
        let terms = [p/(p+1), q/(q+0.75), warmth, structure, capacity]
        return terms.indices.reduce(0.0) { $0 + terms[$1] * weights[$1] / 20 }
    }

    // 双人反馈的闭式定点，依次与独处及五次等量轮换的均值比较。
    static func direction(to c: Chart, incoming: [Double], returning: [Double]) -> Int {
        let ratio = 0.1 / (1 - 0.1)
        let m = ratio * incoming.reduce(0, +), n = ratio * returning.reduce(0, +)
        let signal = incoming.indices.map { i in
            ratio * ((1+m) * incoming[i] + m * returning[i]) / (1+m+n)
        }
        let base = utility(c, c.vector)
        let gains = [0,2,4,6,8].map { k in
            let trial = c.vector.indices.map { c.vector[$0] + c.mass * signal[($0+k)%10] }
            return utility(c, trial) - base
        }
        let fit = min(gains[0], gains[0] - gains.reduce(0, +) / 5)
        return Int((50 + 50 * fit / (0.016 + abs(fit))).rounded())
    }
}
