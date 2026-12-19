import Foundation

struct GuiguiProfile: Codable, Equatable {
    var calendar = "solar"
    var year = 2000
    var month = 1
    var day = 1
    var leap_month = false
    var hour_known = false
    var hour: Int?
    var minute: Int?
    var birthplace = ""
    var birth_longitude: Double?
    var gender = ""
    var birth_timezone: String? = "Asia/Shanghai"
    var pillars: [String: String]?
    // Older profiles always required a birthday. New drafts must explicitly confirm it.
    var date_known: Bool?
    var birth_country: String?
    var birth_province: String?
    var birth_city: String?
    var birth_district: String?
    var birth_address: String?

    private func missingFields(requireLongitude: Bool) -> [String] {
        var fields: [String] = []
        if date_known == false { fields.append("出生日期") }
        if !hour_known || !(0...23).contains(hour ?? -1) || !(0...59).contains(minute ?? -1) {
            fields.append("出生时分")
        }
        if !["male", "female"].contains(gender) { fields.append("性别") }
        func empty(_ value: String?) -> Bool { (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if empty(birthplace) {
            fields.append("出生地")
        } else if !empty(birth_country) && (empty(birth_province) || empty(birth_city) || (birth_country == "CN" && empty(birth_district))) {
            fields.append("出生地区")
        } else {
            if birth_timezone.flatMap(TimeZone.init(identifier:)) == nil { fields.append("时区") }
            if requireLongitude && !(-180...180).contains(birth_longitude ?? .infinity) { fields.append("经度") }
        }
        return fields
    }

    var missingBirthFields: [String] { missingFields(requireLongitude: true) }
    var isComplete: Bool { missingBirthFields.isEmpty }

    // Before the region editor, longitude was optional. Civil-time pillars and
    // the orbit use the recorded time zone. Never infer a coordinate for saving.
    var canDisplayChart: Bool {
        let legacy = birth_country == nil && birth_longitude == nil
        return missingFields(requireLongitude: !legacy).isEmpty
    }

    var incompleteNotice: String {
        if canDisplayChart {
            return "可按出生地钟表时间查看命盘和命的形状。补全经度后可带图提问、查看喜用并使用灵动岛。"
        }
        return "还缺" + missingBirthFields.joined(separator: "、") + "。可以继续聊天，首页显示通用运势。补全后可查看个人命盘、命的形状和喜用，并使用灵动岛。"
    }

    mutating func prepareForSave() {
        date_known = date_known ?? true
        if date_known == false {
            year = 2000; month = 1; day = 1; leap_month = false
        }
        if !hour_known { hour = nil; minute = nil }
        if calendar == "solar" { leap_month = false }
        birth_timezone = birth_timezone ?? ""
        pillars = nil
    }
}

struct GuiguiAlternative: Decodable {
    let elements: [String]
    let primary: [String]
    let secondary: [String]
}

struct GuiguiReading: Decodable {
    struct Baseline: Decodable {
        let primary_god: String
        let secondary_god: String
    }
    struct Action: Decodable {
        let rank: Int
        let name: String
        let delta_J: String
    }
    struct Direction: Decodable {
        let rank: Int
        let elements: [String]
        let V: String
        let pure: Bool

        var displayName: String {
            elements.isEmpty ? "不另加五行" : elements.joined(separator: "、")
        }
    }

    let status: String
    let explanation: String
    let alternatives: [GuiguiAlternative]
    let citations: [GuiguiCitation]
    let at: String?
    let algorithm_version: String?
    let baseline: Baseline?
    let actions: [Action]?
    let directions: [Direction]?
}

struct GuiguiAnalysis: Decodable {
    let status: String
    let message: String?
    let natal: GuiguiReading?
    let current: GuiguiReading?
    let citations: [GuiguiCitation]
}
