import Combine
import CryptoKit
import Foundation

// Only the signed-in session supplies these fields. Never reuse a username-only
// file: a deleted username can belong to a different person after registration.
struct GuiguiPairAccount: Equatable {
    fileprivate let key: String

    init?(_ session: GuiguiSession?) {
        guard let session, session.isRegistered, !session.token.isEmpty, let phone = session.phone else { return nil }
        let name = session.username.trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCompatibilityMapping
        guard (2...32).contains(name.unicodeScalars.count),
              name.range(of: #"^[\p{L}\p{N}._-]+$"#, options: .regularExpression) != nil,
              name.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        // Match the server's canonical account name and international phone format.
        let canonical = name.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        var number = phone.trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCompatibilityMapping.filter { !" ()-".contains($0) }
        if number.range(of: #"^1[3-9][0-9]{9}$"#, options: .regularExpression) != nil { number = "+86" + number }
        let format = number.hasPrefix("+86") ? #"^\+861[3-9][0-9]{9}$"# : #"^\+[1-9][0-9]{7,14}$"#
        guard number.range(of: format, options: .regularExpression) != nil else { return nil }
        let bytes = Data("pair-v2\0\(canonical)\0\(number)".utf8)
        key = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}

struct GuiguiPairPerson: Identifiable, Equatable, Codable {
    let id: String
    let name: String
    var label = ""
    let profile: GuiguiProfile
    let pillars: [String]

    // Labels depend on the other people currently in the list.
    private enum CodingKeys: CodingKey { case id, name, profile, pillars }

    var isSelf: Bool { id == "self" }
    var isComplete: Bool { profile.isComplete && pillars.count == 4 && pillars.allSatisfy { $0.count == 2 } }

    private static let blank = ["", "", "", ""]

    static func owner(_ profile: GuiguiProfile?) -> Self {
        let value = profile ?? GuiguiProfile(birth_timezone: nil, date_known: false)
        let columns = (try? natal(value)) ?? blank
        return Self(id: "self", name: "我", label: "我", profile: value, pillars: columns)
    }

    // Calculate only from the selected person's civil time, never from the active account's chart.
    static func natal(_ p: GuiguiProfile) throws -> [String] {
        let missing = p.missingBirthFields
        guard p.date_known != false, let zone = p.birth_timezone, TimeZone(identifier: zone) != nil,
              !missing.contains("出生地"), !missing.contains("出生地区") else { return blank }
        let known = !missing.contains("出生时分")
        let chart = try CalendarEngine.calculate(calendar: p.calendar, year: p.year, month: p.month, day: p.day,
                                                 leapMonth: p.leap_month, hour: known ? p.hour : nil,
                                                 minute: known ? p.minute : nil, birthZone: zone, gender: p.gender)
        return [chart.year, chart.month, chart.day, chart.hour ?? ""]
    }

    private var civil: BirthPickerDate? {
        guard profile.date_known != false else { return nil }
        let d = BirthPickerDate(profile)
        return profile.calendar == "lunar" ? try? d.converted(to: "solar") : d
    }

    private var clock: String? {
        guard profile.hour_known, let h = profile.hour, let m = profile.minute else { return nil }
        return String(format: "%02d:%02d", h, m)
    }

    func duplicates(_ other: Self) -> Bool {
        guard name == other.name, pillars == other.pillars, civil == other.civil else { return false }
        if let a = clock, let b = other.clock, a != b { return false }
        if let a = profile.birth_timezone, let b = other.profile.birth_timezone, a != b { return false }
        if let a = profile.birth_city, let b = other.profile.birth_city, a != b { return false }
        return true
    }

    var clues: [String] {
        let date = civil
        return [date.map { "\($0.year)年生" } ?? "日期待补",
                date.map { "\($0.month)月\($0.day)日" } ?? "",
                clock ?? "时辰待补", profile.birth_city ?? ""] + pillars
    }
}

@MainActor
final class GuiguiPairLibrary: ObservableObject {
    @Published private(set) var people: [GuiguiPairPerson] = [.owner(nil)]
    private let directory: URL
    private var account: GuiguiPairAccount?
    private var readFailed = false

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "PairLibrary", directoryHint: .isDirectory)) {
        self.directory = directory
    }

    private func file(for account: GuiguiPairAccount) -> URL {
        directory.appending(path: account.key + ".json")
    }

    func sync(account: GuiguiPairAccount?, profile: GuiguiProfile?) {
        guard let account else {
            self.account = nil
            readFailed = false
            people = [.owner(nil)]
            return
        }
        if self.account == account, !readFailed {
            let value = profile ?? GuiguiProfile(birth_timezone: nil, date_known: false)
            if people[0].profile != value { people[0] = .owner(profile) }
            return
        }
        self.account = account
        let owner = GuiguiPairPerson.owner(profile)
        readFailed = false
        do {
            let data = try Data(contentsOf: file(for: account))
            let records = try JSONDecoder().decode([GuiguiPairPerson].self, from: data)
            guard Set(records.map(\.id)).count == records.count,
                  records.allSatisfy({ !$0.isSelf && $0.pillars.count == 4 }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            people = [owner] + labeled(records)
        } catch CocoaError.fileReadNoSuchFile {
            people = [owner]
        } catch {
            // A locked or unreadable file must not be overwritten by an empty list.
            readFailed = true
            people = [owner]
        }
    }

    private func labeled(_ records: [GuiguiPairPerson]) -> [GuiguiPairPerson] {
        var result = records
        for indices in Dictionary(grouping: records.indices, by: { records[$0].name }).values {
            if indices.count == 1, let i = indices.first {
                result[i].label = records[i].name
                continue
            }
            let clues = indices.map { records[$0].clues }
            for (position, index) in indices.enumerated() {
                let unique = clues[position].enumerated().first { column, value in
                    !value.isEmpty && clues.filter { $0[column] == value }.count == 1
                }
                let hint = unique?.element ?? "同名\(position + 1)"
                result[index].label = records[index].name + " · " + hint
            }
        }
        return result
    }

    private func persist(_ others: [GuiguiPairPerson]) throws {
        guard let account else { throw GuiguiFailure.local("请先登录。") }
        guard !readFailed else { throw GuiguiFailure.local("未能读取本机合盘资料，请解锁设备后重试。") }
        do {
            if others.isEmpty {
                try erase(for: account)
                return
            }
            // Use the app's private container, outside the widget group and device backups.
            var folder = directory
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try folder.setResourceValues(flags)
            let data = try JSONEncoder().encode(others)
            try data.write(to: file(for: account), options: [.atomic, .completeFileProtection])
        } catch {
            throw GuiguiFailure.local("未能更新本机合盘资料，请稍后再试。")
        }
        people = [people[0]] + labeled(others)
    }

    func save(_ person: GuiguiPairPerson?, name input: String, profile: GuiguiProfile) throws -> GuiguiPairPerson {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !["我", "我自己", "本人"].contains(name) else {
            throw GuiguiFailure.local("请给这位朋友填一个称呼。")
        }
        var others = Array(people.dropFirst())
        let index: Int
        if let person {
            guard let i = others.firstIndex(where: { $0.id == person.id }), others[i].profile == person.profile,
                  others[i].name == name else { throw GuiguiFailure.local("人选已变化，请重新选择。") }
            index = i
        } else {
            index = others.count
        }
        var p = profile
        if p.hour == nil || p.minute == nil { p.hour_known = false }
        p.prepareForSave()
        try BirthPickerDate.validateForSave(p)
        try Self.checkLocalTime(p)
        let saved = GuiguiPairPerson(id: person?.id ?? UUID().uuidString, name: name, profile: p,
                                     pillars: try GuiguiPairPerson.natal(p))
        guard !others.contains(where: { $0.id != saved.id && saved.duplicates($0) }) else {
            throw GuiguiFailure.local("这位同名人选的生辰资料已经保存，请直接选择或换个称呼。")
        }
        if index == others.count { others.append(saved) } else { others[index] = saved }
        try persist(others)
        return people[index + 1]
    }

    // CalendarEngine rejects skipped wall times. An autumn clock change can also
    // make a valid set of clock components identify two different instants.
    private static func checkLocalTime(_ p: GuiguiProfile) throws {
        guard p.date_known == true, p.hour_known, let h = p.hour, let m = p.minute,
              let zone = p.birth_timezone.flatMap(TimeZone.init(identifier:)) else { return }
        var date = BirthPickerDate(p)
        if p.calendar == "lunar" { date = try date.converted(to: "solar") }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let match = DateComponents(year: date.year, month: date.month, day: date.day, hour: h, minute: m, second: 0)
        let start = date.civilDate.addingTimeInterval(-86400)
        let first = cal.nextDate(after: start, matching: match, matchingPolicy: .strict, repeatedTimePolicy: .first)
        let last = cal.nextDate(after: start, matching: match, matchingPolicy: .strict, repeatedTimePolicy: .last)
        if first != last {
            throw BirthCalendarError("出生地调钟时这个时间出现了两次，请核对，或先关闭「知道出生时辰」。")
        }
    }

    func remove(_ id: String) throws {
        guard let index = people.firstIndex(where: { $0.id == id && !$0.isSelf }) else {
            throw GuiguiFailure.local("请选择要删除的本机人选。")
        }
        var remaining = people
        remaining.remove(at: index)
        try persist(Array(remaining.dropFirst()))
    }

    func erase(for account: GuiguiPairAccount) throws {
        do { try FileManager.default.removeItem(at: file(for: account)) }
        catch CocoaError.fileNoSuchFile { }
        catch { throw GuiguiFailure.local("本机合盘资料未能删除。") }
        if self.account == account {
            readFailed = false
            people = [people[0]]
        }
    }
}
