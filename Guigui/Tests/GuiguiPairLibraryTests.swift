import CryptoKit
import XCTest
@testable import Guigui

final class GuiguiPairLibraryTests: XCTestCase {
    private let sample = GuiguiProfile(year: 1995, month: 10, day: 9, hour_known: true, hour: 9, minute: 36,
                                      birthplace: "中国 北京市 海淀区", birth_longitude: 116.2977, gender: "female",
                                      birth_timezone: "Asia/Shanghai", date_known: true, birth_country: "CN",
                                      birth_province: "北京市", birth_city: "北京市", birth_district: "海淀区")

    private func identity(_ name: String = "example", phone: String? = "+12025550101",
                          token: String = "session-a", role: String = "user") -> GuiguiPairAccount? {
        GuiguiPairAccount(GuiguiSession(token: token, expires_at: "", username: name, phone: phone, role: role))
    }

    private func folder() -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    @MainActor
    func testAccountsHaveSeparatePrivateHistoryAndLiveOwner() throws {
        let root = folder()
        let library = GuiguiPairLibrary(directory: root)
        XCTAssertEqual(library.people.map(\.id), ["self"])
        XCTAssertFalse(library.people[0].isComplete)
        XCTAssertThrowsError(try library.save(nil, name: "林", profile: sample))
        let first = try XCTUnwrap(identity("example-account-A"))
        let second = try XCTUnwrap(identity("example-account-B"))
        library.sync(account: first, profile: nil)
        let a = try library.save(nil, name: "林", profile: sample)
        var owner = sample
        owner.birth_address = "测试本人专用标记"
        owner.hour = 23
        library.sync(account: first, profile: owner)
        XCTAssertEqual(library.people[0].name, "我")
        XCTAssertEqual(library.people[0].pillars, ["乙亥", "丙戌", "甲戌", "甲子"])
        XCTAssertEqual(library.people[1], a)
        XCTAssertThrowsError(try library.remove("self"))
        XCTAssertThrowsError(try library.save(library.people[0], name: "林", profile: sample))
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        let file = try XCTUnwrap(files.first)
        XCTAssertFalse(file.lastPathComponent.contains("example-account-A"))
        let payload = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        XCTAssertFalse(payload.contains("example-account-A"))
        XCTAssertFalse(payload.contains("测试本人专用标记"))
        XCTAssertEqual(try root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        library.sync(account: nil, profile: nil)
        XCTAssertEqual(library.people.map(\.id), ["self"])
        XCTAssertFalse(library.people[0].isComplete)
        library.sync(account: second, profile: nil)
        XCTAssertEqual(library.people.count, 1)
        XCTAssertThrowsError(try library.save(a, name: "林", profile: sample))
        let b = try library.save(nil, name: "林", profile: sample)
        XCTAssertNotEqual(a.id, b.id)
        let relaunched = GuiguiPairLibrary(directory: root)
        relaunched.sync(account: first, profile: nil)
        XCTAssertEqual(Array(relaunched.people.dropFirst()), [a])
        try relaunched.erase(for: first)
        relaunched.sync(account: second, profile: nil)
        XCTAssertEqual(Array(relaunched.people.dropFirst()), [b])
        relaunched.sync(account: first, profile: nil)
        XCTAssertEqual(relaunched.people.count, 1)
    }

    @MainActor
    func testReusedUsernameNeverSelectsAnotherPhonesArchive() throws {
        let root = folder()
        let first = try XCTUnwrap(identity())
        let second = try XCTUnwrap(identity(phone: "+12025550102", token: "session-b"))
        let library = GuiguiPairLibrary(directory: root)
        library.sync(account: first, profile: sample)
        let a = try library.save(nil, name: "陈", profile: sample)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first)
        XCTAssertFalse(file.lastPathComponent.contains("example"))
        XCTAssertFalse(file.lastPathComponent.contains("2025550101"))
        let bytes = try Data(contentsOf: file)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("2025550101"))
        let old = SHA256.hash(data: Data("example".utf8)).map { String(format: "%02x", $0) }.joined()
        let oldFile = root.appending(path: old + ".json")
        try bytes.write(to: oldFile)

        library.sync(account: nil, profile: nil)
        library.sync(account: second, profile: nil)
        XCTAssertEqual(library.people.map(\.id), ["self"])
        XCTAssertThrowsError(try library.save(a, name: "陈", profile: sample))
        let b = try library.save(nil, name: "陈", profile: sample)
        let reentry = try XCTUnwrap(identity("Ｅxample", phone: "+1 (202) 555-0101", token: "renewed"))
        library.sync(account: reentry, profile: nil)
        XCTAssertEqual(Array(library.people.dropFirst()), [a])
        try library.erase(for: second)
        XCTAssertEqual(Array(library.people.dropFirst()), [a])
        library.sync(account: second, profile: nil)
        XCTAssertEqual(library.people.count, 1)
        XCTAssertThrowsError(try library.remove(b.id))
        library.sync(account: first, profile: nil)
        XCTAssertEqual(Array(library.people.dropFirst()), [a])
        try library.erase(for: first)
        XCTAssertEqual(try Data(contentsOf: oldFile), bytes)
        library.sync(account: nil, profile: nil)
        library.sync(account: first, profile: nil)
        XCTAssertEqual(library.people.map(\.id), ["self"])
    }

    @MainActor
    func testMissingIdentityResetsMemoryAndCannotWrite() throws {
        let library = GuiguiPairLibrary(directory: folder())
        let original = try XCTUnwrap(identity())
        library.sync(account: original, profile: sample)
        let saved = try library.save(nil, name: "林", profile: sample)
        for bad in [identity(""), identity(phone: nil), identity(phone: "  "), identity(phone: "••••0101"),
                    identity(phone: "+8610000000000"), identity(role: "unknown"), identity(token: "")] {
            XCTAssertNil(bad)
            library.sync(account: bad, profile: sample)
            XCTAssertEqual(library.people.map(\.id), ["self"])
            XCTAssertFalse(library.people[0].isComplete)
            XCTAssertThrowsError(try library.remove(saved.id))
            XCTAssertThrowsError(try library.save(nil, name: "孟", profile: sample))
            library.sync(account: original, profile: sample)
            XCTAssertEqual(Array(library.people.dropFirst()), [saved])
        }
    }

    @MainActor
    func testDuplicateNamesResolveByIdAcrossCompletionAndRemoval() throws {
        let library = GuiguiPairLibrary(directory: folder())
        library.sync(account: identity(), profile: sample)
        let owner = library.people[0]
        for name in [" ", " 我 ", "本人", "我自己"] {
            XCTAssertThrowsError(try library.save(nil, name: name, profile: sample))
        }
        var unknown = sample
        unknown.hour_known = false
        let first = try library.save(nil, name: " 林 ", profile: unknown)
        XCTAssertEqual(first.profile.missingBirthFields, ["出生时分"])
        XCTAssertNil(first.profile.hour)
        XCTAssertEqual(first.pillars, ["乙亥", "丙戌", "癸酉", ""])
        XCTAssertFalse(first.isComplete)
        let second = try library.save(nil, name: "林", profile: sample)
        XCTAssertEqual(library.people[1].label, "林 · 时辰待补")
        XCTAssertEqual(second.label, "林 · 09:36")
        XCTAssertThrowsError(try library.save(first, name: "林", profile: sample))
        var fixed = first.profile
        fixed.hour_known = true
        fixed.hour = 22
        fixed.minute = 59
        let updated = try library.save(first, name: "林", profile: fixed)
        XCTAssertEqual(updated.id, first.id)
        XCTAssertTrue(updated.isComplete)
        XCTAssertEqual(updated.pillars, ["乙亥", "丙戌", "癸酉", "癸亥"])
        XCTAssertEqual(library.people[2], second)
        XCTAssertThrowsError(try library.save(first, name: "林", profile: unknown))
        try library.remove(second.id)
        XCTAssertEqual(library.people[1].label, "林")
        XCTAssertEqual(library.people[0], owner)
        XCTAssertThrowsError(try library.remove(second.id))
        XCTAssertThrowsError(try library.save(second, name: "林", profile: fixed))
        try library.remove(first.id)
        library.sync(account: nil, profile: nil)
        library.sync(account: identity(), profile: sample)
        XCTAssertEqual(library.people, [owner])
    }

    @MainActor
    func testUnconfirmedFieldsAndLeapMonth() throws {
        let library = GuiguiPairLibrary(directory: folder())
        library.sync(account: identity(), profile: nil)
        var draft = GuiguiProfile(hour_known: true, birth_timezone: nil, date_known: false)
        draft.pillars = ["year": "庚辰"]
        let saved = try library.save(nil, name: "苏", profile: draft)
        XCTAssertEqual(saved.profile.missingBirthFields, ["出生日期", "出生时分", "性别", "出生地"])
        XCTAssertEqual(saved.pillars, ["", "", "", ""])
        XCTAssertNil(saved.profile.pillars)
        var lunar = sample
        lunar.calendar = "lunar"
        lunar.month = 8
        lunar.day = 15
        lunar.leap_month = true
        let person = try library.save(saved, name: "苏", profile: lunar)
        XCTAssertEqual(person.pillars, ["乙亥", "丙戌", "癸酉", "丁巳"])
        XCTAssertTrue(person.isComplete)
        XCTAssertThrowsError(try library.save(nil, name: "苏", profile: sample))
        lunar.year = 1996
        XCTAssertThrowsError(try library.save(person, name: "苏", profile: lunar))
        var missing = sample
        missing.birth_timezone = nil
        missing.birth_longitude = nil
        let incomplete = try library.save(nil, name: "吴", profile: missing)
        XCTAssertFalse(incomplete.isComplete)
        XCTAssertEqual(incomplete.pillars, ["", "", "", ""])
    }

    @MainActor
    func testTimeZoneAndDSTUseRealClockComponents() throws {
        let library = GuiguiPairLibrary(directory: folder())
        library.sync(account: identity(), profile: nil)
        var ny = GuiguiProfile(year: 2024, month: 2, day: 4, hour_known: true, hour: 3, minute: 27,
                               birthplace: "New York City", birth_longitude: -74.00597, gender: "male",
                               birth_timezone: "America/New_York", date_known: true,
                               birth_country: "US", birth_province: "New York", birth_city: "New York City")
        let before = try library.save(nil, name: "示例", profile: ny)
        XCTAssertEqual(before.pillars, ["癸卯", "乙丑", "戊戌", "甲寅"])
        ny.minute = 28
        let after = try library.save(before, name: "示例", profile: ny)
        XCTAssertEqual(after.pillars, ["甲辰", "丙寅", "戊戌", "甲寅"])
        for (month, day, hour) in [(3, 10, 2), (11, 3, 1)] {
            ny.month = month
            ny.day = day
            ny.hour = hour
            XCTAssertThrowsError(try library.save(after, name: "示例", profile: ny))
            XCTAssertEqual(library.people[1], after)
        }
    }

    @MainActor
    func testUnreadableArchiveIsNotOverwritten() throws {
        let root = folder()
        let library = GuiguiPairLibrary(directory: root)
        library.sync(account: identity(), profile: sample)
        _ = try library.save(nil, name: "陈", profile: sample)
        let url = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first)
        let damaged = Data("[".utf8)
        try damaged.write(to: url)
        library.sync(account: nil, profile: nil)
        library.sync(account: identity(), profile: sample)
        XCTAssertEqual(library.people.map(\.id), ["self"])
        XCTAssertThrowsError(try library.save(nil, name: "张", profile: sample))
        XCTAssertEqual(try Data(contentsOf: url), damaged)
    }
}
