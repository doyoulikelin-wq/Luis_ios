import SwiftUI
import JavaScriptCore

// All three wheels represent a civil date. Changing the birthplace must not
// shift that date across midnight. Lunar months use lunar-js's negative leap ID.
struct BirthPickerDate: Equatable {
    let year: Int
    let month: Int
    let day: Int

    static let civil: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    init(_ form: GuiguiProfile) {
        self.init(year: form.year, month: form.leap_month ? -form.month : form.month, day: form.day)
    }

    init(_ date: Date, in zone: TimeZone = civil.timeZone) {
        let parts = Self.civil.dateComponents(in: zone, from: date)
        self.init(year: parts.year!, month: parts.month!, day: parts.day!)
    }

    var civilDate: Date {
        Self.civil.date(from: DateComponents(year: year, month: month, day: day))!
    }

    func applying(to profile: GuiguiProfile, calendar: String, confirmed: Bool?) -> GuiguiProfile {
        var updated = profile
        updated.calendar = calendar
        updated.year = year
        updated.month = abs(month)
        updated.leap_month = month < 0
        updated.day = day
        updated.date_known = confirmed
        return updated
    }

    func converted(to calendar: String) throws -> Self {
        let context = try CalendarEngine.context()
        context.exception = nil
        let conversion = calendar == "lunar"
            ? "Solar.fromYmd(\(year),\(month),\(day)).getLunar()"
            : "Lunar.fromYmd(\(year),\(month),\(day)).getSolar()"
        let script = "(d => [d.getYear(), d.getMonth(), d.getDay()])(\(conversion))"
        guard let parts = context.evaluateScript(script)?.toArray() as? [Int], parts.count == 3 else {
            throw BirthCalendarError("无法转换日期，请重新选择。")
        }
        guard parts[0] >= 1901 else { throw BirthCalendarError("对应的农历早于 1901 年，请使用公历。") }
        return Self(year: parts[0], month: parts[1], day: parts[2])
    }

    struct LunarMonth {
        let number: Int
        let days: Int

        var title: String { (number < 0 ? "闰" : "") + "\(abs(number)) 月" }
    }

    static func lunarMonths(_ year: Int, through today: Self) throws -> [LunarMonth] {
        let context = try CalendarEngine.context()
        context.exception = nil
        let script = "LunarYear.fromYear(\(year)).getMonthsInYear().map(m => [m.getMonth(), m.getDayCount()])"
        guard let values = context.evaluateScript(script)?.toArray() as? [[Int]], !values.isEmpty else {
            throw BirthCalendarError("无法载入农历月份。")
        }
        var result: [LunarMonth] = []
        for pair in values {
            let currentMonth = year == today.year && pair[0] == today.month
            result.append(LunarMonth(number: pair[0], days: currentMonth ? today.day : pair[1]))
            if currentMonth { break }
        }
        return result
    }

    func selecting(year: Int, month: Int, through today: Self) throws -> Self {
        let months = try Self.lunarMonths(year, through: today)
        // A leap month may disappear in the new year. Prefer its ordinary
        // counterpart. Only clamp to today's month if it is still in the future.
        let selected = months.first { $0.number == month }
            ?? months.first { $0.number == abs(month) } ?? months.last!
        return Self(year: year, month: selected.number, day: min(day, selected.days))
    }
}

struct GuiguiBirthDatePicker: View {
    @Binding var form: GuiguiProfile
    @State private var issue: String?

    private var date: BirthPickerDate { BirthPickerDate(form) }
    private var today: BirthPickerDate {
        BirthPickerDate(Date(), in: form.birth_timezone.flatMap(TimeZone.init(identifier:)) ?? .current)
    }

    private func choose(_ value: BirthPickerDate) {
        issue = nil
        form = value.applying(to: form, calendar: form.calendar, confirmed: true)
    }

    private func switchCalendar(_ kind: String) {
        guard kind != form.calendar else { return }
        do {
            form = try date.converted(to: kind).applying(to: form, calendar: kind, confirmed: form.date_known)
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    var body: some View {
        Picker("历法", selection: Binding(get: { form.calendar }, set: switchCalendar)) {
            Text("公历").tag("solar")
            Text("农历").tag("lunar")
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("profile.calendar")

        if form.calendar == "solar" {
            let earliest = BirthPickerDate(year: 1901, month: 1, day: 1).civilDate
            DatePicker("公历出生日期", selection: Binding(
                get: { date.civilDate },
                set: { choose(BirthPickerDate($0)) }
            ), in: earliest...today.civilDate, displayedComponents: .date)
            .labelsHidden()
            .datePickerStyle(.wheel)
            .frame(height: 168).clipped()
            .environment(\.locale, Locale(identifier: "zh_CN"))
            .environment(\.calendar, BirthPickerDate.civil)
            .environment(\.timeZone, BirthPickerDate.civil.timeZone)
            .accessibilityIdentifier("profile.solarDate")
        } else if let end = try? today.converted(to: "lunar"),
                  let months = try? BirthPickerDate.lunarMonths(form.year, through: end) {
            lunarWheels(end: end, months: months)
        } else {
            Text("无法载入农历月份，请稍后再试。").foregroundStyle(.red)
        }

        if let issue { Text(issue).font(.footnote).foregroundStyle(.red) }
        if form.date_known == false {
            let kind = form.calendar == "solar" ? "公历" : "农历"
            Button("确认使用\(kind) \(String(form.year)) 年 \(form.leap_month ? "闰" : "")\(form.month) 月 \(form.day) 日") {
                form.date_known = true
            }.accessibilityIdentifier("profile.confirmDate")
        } else {
            Button("暂不填写出生日期") { form.date_known = false }
                .font(.footnote).foregroundStyle(.secondary)
                .accessibilityIdentifier("profile.clearDate")
        }
    }

    private func lunarWheels(end: BirthPickerDate, months: [BirthPickerDate.LunarMonth]) -> some View {
        let days = months.first { $0.number == date.month }?.days ?? 0
        func update(year: Int, month: Int) {
            do { try choose(date.selecting(year: year, month: month, through: end)) }
            catch { issue = error.localizedDescription }
        }
        return HStack(spacing: 0) {
            Picker("农历年", selection: Binding(get: { form.year }, set: { update(year: $0, month: date.month) })) {
                ForEach(1901...end.year, id: \.self) { Text("\(String($0)) 年") }
            }.accessibilityIdentifier("profile.lunarYear")
            Picker("农历月", selection: Binding(get: { date.month }, set: { update(year: form.year, month: $0) })) {
                ForEach(months, id: \.number) { Text($0.title).tag($0.number) }
            }.accessibilityIdentifier("profile.lunarMonth")
            Picker("农历日", selection: Binding(get: { form.day }, set: {
                choose(BirthPickerDate(year: form.year, month: date.month, day: $0))
            })) {
                ForEach(1..<(days + 1), id: \.self) { Text("\($0) 日") }
            }.accessibilityIdentifier("profile.lunarDay")
        }
        .pickerStyle(.wheel).labelsHidden().frame(height: 168).clipped()
    }
}

struct GuiguiBirthGenderPicker: View {
    @Binding var form: GuiguiProfile

    var body: some View {
        Picker("性别", selection: $form.gender) {
            Text("未填").tag("")
            Text("男").tag("male")
            Text("女").tag("female")
        }
        .pickerStyle(.wheel).labelsHidden().frame(height: 116).clipped()
        .accessibilityIdentifier("profile.gender")
    }
}
