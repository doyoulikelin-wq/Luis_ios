import Foundation

struct GuiguiBirthOverview: Decodable {
    struct Term: Decodable {
        let name: String
        let epochMs: Double
    }
    let solar, lunar, zodiac, age, nominalAge, designation, commander: String
    let constellation, mansion, fetalOrigin, voidBranches, lifePalace, fetalBreath, bodyPalace, lifeGua, termInterval: String
    let previousTerm, nextTerm: Term
}

struct GuiguiHiddenStem: Decodable {
    let stem, element, star: String
}

struct GuiguiBirthPillar: Decodable {
    let stem, branch, stemElement, branchElement, mainStar, stage, selfStage, voidBranches, naYin: String
    let hiddenStems: [GuiguiHiddenStem]
    let spirits: [String]
}

struct GuiguiBirthDetails {
    let overview: GuiguiBirthOverview
    let pillars: [GuiguiBirthPillar?]
    let previousTerm, nextTerm, trueSolar: String

    var dayMaster: String {
        guard let day = pillars[2] else { return "待定" }
        return day.stem + day.stemElement
    }

    var yinYang: String {
        let yangSymbols = Set("甲丙戊庚壬子寅辰午申戌")
        let symbols = pillars.compactMap { $0 }.flatMap { Array($0.stem + $0.branch) }
        let yang = symbols.filter(yangSymbols.contains).count
        let prefix = pillars[3] == nil ? "已知三柱" : "四柱"
        return "\(prefix) · \(yang) 阳 \(symbols.count - yang) 阴"
    }

    var strength: String {
        guard let month = pillars[1], let day = pillars[2] else { return "待定" }
        // 旺相休囚死 by month-branch element, treating all four earth months as earth.
        let cycle = ["木", "火", "土", "金", "水"]
        guard let season = cycle.firstIndex(of: month.branchElement),
              let element = cycle.firstIndex(of: day.stemElement) else { return "待定" }
        let state = ["旺", "相", "死", "囚", "休"][(element - season + cycle.count) % cycle.count]
        return "\(month.branch)月 · \(day.stemElement)\(state)（按月支五行）"
    }

    var pattern: String {
        guard let month = pillars[1], let principal = month.hiddenStems.first else { return "待定" }
        let visible = [pillars[0], pillars[1], pillars[3]].compactMap { $0?.stem }
        let appearing = month.hiddenStems.filter { visible.contains($0.stem) }.map { $0.stem + $0.star }
        let basis = "月令本气为" + principal.stem + principal.element + "，属" + principal.star
        if !appearing.isEmpty { return basis + "；" + appearing.joined(separator: "、") + "透干。" }
        return basis + (pillars[3] == nil ? "。时干未详。" : "。月支藏干均未透出。")
    }
}

enum GuiguiBirthplace {
    // Approximate city centres, degrees east. Manual birth coordinates take priority.
    static let cities: [(name: String, zone: String, longitude: Double)] = [
        ("北京", "Asia/Shanghai", 116.40), ("上海", "Asia/Shanghai", 121.47),
        ("广州", "Asia/Shanghai", 113.26), ("成都", "Asia/Shanghai", 104.07),
        ("乌兰浩特", "Asia/Shanghai", 122.08), ("香港", "Asia/Hong_Kong", 114.17),
        ("台北", "Asia/Taipei", 121.56), ("新加坡", "Asia/Singapore", 103.82),
        ("东京", "Asia/Tokyo", 139.69), ("伦敦", "Europe/London", -0.13),
        ("纽约", "America/New_York", -74.01), ("洛杉矶", "America/Los_Angeles", -118.24)
    ]
    static func city(_ name: String) -> (name: String, zone: String, longitude: Double)? {
        let parts = name.split(whereSeparator: { $0.isWhitespace || $0 == "·" || $0 == "，" })
        let leaf = parts.last.map(String.init) ?? ""
        let short = leaf.hasSuffix("市") ? String(leaf.dropLast()) : leaf
        if let match = cities.first(where: { $0.name == short }) { return match }
        if ["内蒙古自治区兴安盟乌兰浩特市", "内蒙古兴安盟乌兰浩特市"].contains(leaf) {
            return cities.first { $0.name == "乌兰浩特" }
        }
        return nil
    }

    private static let locations: [String: [String: Double]] = {
        guard let url = Bundle.main.url(forResource: "birth-longitudes", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let places = try? JSONDecoder().decode([String: [String: Double]].self, from: data) else { return [:] }
        return places
    }()

    static func offlineLongitude(_ place: String, zone: String) -> Double? {
        guard let names = locations[zone] else { return nil }
        let text = place.trimmingCharacters(in: .whitespacesAndNewlines)
        if let match = names[text] { return match }
        let leaf = text.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "，·")))
            .last ?? text
        let town = leaf.replacingOccurrences(of: "^.+(?:省|自治区|特别行政区)", with: "", options: .regularExpression)
        return names[town] ?? (town.hasSuffix("市") ? names[String(town.dropLast())] : nil)
    }

    static func referenceLongitude(_ place: String, zone: String) -> Double? {
        if let entry = city(place), entry.zone == zone { return entry.longitude }
        return offlineLongitude(place, zone: zone)
    }

    static func apparentSolarTime(_ moment: Date, longitude: Double) -> Date {
        // NOAA General Solar Position Calculations. The resulting Date represents
        // solar-clock components in UTC, including any change of calendar date.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let ordinal = utc.ordinality(of: .day, in: .year, for: moment)!
        let days = utc.range(of: .day, in: .year, for: moment)!.count
        let c = utc.dateComponents([.hour, .minute, .second], from: moment)
        let hour = Double(c.hour!) + Double(c.minute!) / 60 + Double(c.second!) / 3600
        let gamma = 2 * Double.pi / Double(days) * (Double(ordinal - 1) + (hour - 12) / 24)
        let correction = 229.18 * (0.000075 + 0.001868 * cos(gamma) - 0.032077 * sin(gamma)
                                    - 0.014615 * cos(2 * gamma) - 0.040849 * sin(2 * gamma))
        return moment.addingTimeInterval((4 * longitude + correction) * 60)
    }
}
