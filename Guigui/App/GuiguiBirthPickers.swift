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

    func label(calendar: String) -> String {
        let kind = calendar == "solar" ? "公历" : "农历"
        return "\(kind) \(year) 年 \(month < 0 ? "闰" : "")\(abs(month)) 月 \(day) 日"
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

    // A new birthplace can put the recorded birthday beyond the local day.
    // Moving the wheels or accepting their preview is the only way to replace it.
    struct Selection {
        enum Rows {
            case solar(SolarWheels)
            case lunar([LunarMonth])
        }

        let rows: Rows
        let limit: BirthPickerDate
        let displayed: BirthPickerDate
        let needsConfirmation: Bool

        init(_ form: GuiguiProfile, now: Date = Date()) throws {
            let original = BirthPickerDate(form)
            let today = BirthPickerDate(now, in: form.birth_timezone.flatMap(TimeZone.init(identifier:)) ?? .current)
            if form.calendar == "solar" {
                limit = today
                let wheels = SolarWheels(original, through: today)
                displayed = wheels.selection
                rows = .solar(wheels)
            } else {
                limit = try today.converted(to: "lunar")
                let solar = try original.converted(to: "solar")
                displayed = solar.civilDate > today.civilDate ? limit : original
                rows = .lunar(try BirthPickerDate.lunarMonths(displayed.year, through: limit))
            }
            needsConfirmation = original != displayed
        }

        func checkedDate() throws -> BirthPickerDate {
            guard !needsConfirmation else {
                throw BirthCalendarError("原出生日期超出出生地可选范围。请核对出生地，或在出生日期栏确认新的日期。")
            }
            return displayed
        }

        func switching(_ form: GuiguiProfile, to kind: String) throws -> GuiguiProfile {
            try checkedDate().converted(to: kind).applying(to: form, calendar: kind, confirmed: form.date_known)
        }

        func applyingSolar(to form: GuiguiProfile, year: Int? = nil, month: Int? = nil, day: Int? = nil) -> GuiguiProfile {
            let target = BirthPickerDate(year: year ?? displayed.year, month: month ?? displayed.month, day: day ?? displayed.day)
            let selected = SolarWheels(target, through: limit).selection
            return selected.applying(to: form, calendar: "solar", confirmed: true)
        }
    }

    static func validateForSave(_ form: GuiguiProfile, now: Date = Date()) throws {
        guard form.date_known != false else { return }
        _ = try Selection(form, now: now).checkedDate()
    }

    struct SolarWheels {
        let years: ClosedRange<Int>
        let months: ClosedRange<Int>
        let days: ClosedRange<Int>
        let selection: BirthPickerDate

        init(_ date: BirthPickerDate, through today: BirthPickerDate) {
            let earliest = BirthPickerDate(year: 1901, month: 1, day: 1)
            years = earliest.year...today.year
            // The birthplace can change which month (even which year) is current.
            let value: BirthPickerDate
            if date.year < earliest.year { value = earliest }
            else if (date.year, date.month) > (today.year, today.month) { value = today }
            else { value = date }
            months = 1...(value.year == today.year ? today.month : 12)
            // Count from day one so a switch from the 31st cannot roll into the next month.
            let first = BirthPickerDate(year: value.year, month: value.month, day: 1).civilDate
            let length = BirthPickerDate.civil.range(of: .day, in: .month, for: first)!.count
            days = 1...(value.year == today.year && value.month == today.month ? today.day : length)
            selection = BirthPickerDate(year: value.year, month: value.month, day: min(value.day, days.upperBound))
        }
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

extension View {
    func guiguiBirthWheels(height: CGFloat) -> some View {
        // The native selection band stays 32 pt tall. Leave room for four-digit
        // years and leap months in the three narrow columns on a small phone.
        pickerStyle(.wheel).labelsHidden()
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(height: height).clipped()
    }
}

struct GuiguiBirthDatePicker: View {
    @Binding var form: GuiguiProfile
    @State private var issue: String?

    private func choose(_ value: BirthPickerDate) {
        issue = nil
        form = value.applying(to: form, calendar: form.calendar, confirmed: true)
    }

    private func switchCalendar(_ kind: String) {
        guard kind != form.calendar else { return }
        do {
            form = try BirthPickerDate.Selection(form).switching(form, to: kind)
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    var body: some View {
        let selection = try? BirthPickerDate.Selection(form)
        Picker("历法", selection: Binding(get: { form.calendar }, set: switchCalendar)) {
            Text("公历").font(GuiguiType.text(.footnote, emphasis: form.calendar == "solar")).tag("solar")
            Text("农历").font(GuiguiType.text(.footnote, emphasis: form.calendar == "lunar")).tag("lunar")
        }
        .pickerStyle(.segmented)
        .disabled(selection?.needsConfirmation == true)
        .accessibilityIdentifier("profile.calendar")

        if let selection {
            let date = selection.displayed
            switch selection.rows {
            case .solar(let wheels):
                solarWheels(wheels, selection: selection)
            case .lunar(let months):
                lunarWheels(date: date, end: selection.limit, months: months)
            }
            if selection.needsConfirmation {
                Text(form.date_known == false
                     ? "已选择暂不填写。若要填写，请核对出生地或重新选择日期。"
                     : "原日期（\(BirthPickerDate(form).label(calendar: form.calendar))）超出出生地可选范围，尚未更改。请先核对出生地或确认日期，再保存或切换历法。")
                    .font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
            }
            if form.date_known == false || selection.needsConfirmation {
                Button("确认使用\(date.label(calendar: form.calendar))") {
                    choose(date)
                }
                .font(GuiguiType.text(.body))
                .accessibilityIdentifier("profile.confirmDate")
            }
        } else {
            Text("无法载入农历月份，请稍后再试。").font(GuiguiType.text(.body)).foregroundStyle(GuiguiStyle.errorText)
        }

        if let issue { Text(issue).font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.errorText) }
        if form.date_known != false {
            Button("暂不填写出生日期") { form.date_known = false }
                .font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
                .accessibilityIdentifier("profile.clearDate")
        }
    }

    private func solarWheels(_ wheels: BirthPickerDate.SolarWheels, selection: BirthPickerDate.Selection) -> some View {
        func update(year: Int? = nil, month: Int? = nil, day: Int? = nil) {
            issue = nil
            form = selection.applyingSolar(to: form, year: year, month: month, day: day)
        }
        return HStack(spacing: 0) {
            Picker("公历年", selection: Binding(get: { wheels.selection.year }, set: { update(year: $0) })) {
                ForEach(wheels.years, id: \.self) {
                    Text("\(String($0)) 年").font(GuiguiType.text(.title3).monospacedDigit()).tag($0)
                }
            }.accessibilityIdentifier("profile.solarYear")
            Picker("公历月", selection: Binding(get: { wheels.selection.month }, set: { update(month: $0) })) {
                ForEach(wheels.months, id: \.self) {
                    Text("\($0) 月").font(GuiguiType.text(.title3).monospacedDigit()).tag($0)
                }
            }.accessibilityIdentifier("profile.solarMonth")
            Picker("公历日", selection: Binding(get: { wheels.selection.day }, set: { update(day: $0) })) {
                ForEach(wheels.days, id: \.self) {
                    Text("\($0) 日").font(GuiguiType.text(.title3).monospacedDigit()).tag($0)
                }
            }.accessibilityIdentifier("profile.solarDay")
        }
        .guiguiBirthWheels(height: 168)
        .environment(\.locale, Locale(identifier: "zh_CN"))
        .environment(\.calendar, BirthPickerDate.civil)
        .environment(\.timeZone, BirthPickerDate.civil.timeZone)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("公历出生日期")
        .accessibilityIdentifier("profile.solarDate")
    }

    private func lunarWheels(date: BirthPickerDate, end: BirthPickerDate, months: [BirthPickerDate.LunarMonth]) -> some View {
        let days = months.first { $0.number == date.month }?.days ?? 0
        func update(year: Int, month: Int) {
            do { try choose(date.selecting(year: year, month: month, through: end)) }
            catch { issue = error.localizedDescription }
        }
        return HStack(spacing: 0) {
            Picker("农历年", selection: Binding(get: { date.year }, set: { update(year: $0, month: date.month) })) {
                ForEach(1901...end.year, id: \.self) {
                    Text("\(String($0)) 年").font(GuiguiType.text(.title3).monospacedDigit())
                }
            }.accessibilityIdentifier("profile.lunarYear")
            Picker("农历月", selection: Binding(get: { date.month }, set: { update(year: date.year, month: $0) })) {
                ForEach(months, id: \.number) { Text($0.title).font(GuiguiType.text(.title3)).tag($0.number) }
            }.accessibilityIdentifier("profile.lunarMonth")
            Picker("农历日", selection: Binding(get: { date.day }, set: {
                choose(BirthPickerDate(year: date.year, month: date.month, day: $0))
            })) {
                ForEach(1..<(days + 1), id: \.self) {
                    Text("\($0) 日").font(GuiguiType.text(.title3).monospacedDigit())
                }
            }.accessibilityIdentifier("profile.lunarDay")
        }
        .guiguiBirthWheels(height: 168)
    }
}

struct GuiguiBirthGenderPicker: View {
    @Binding var form: GuiguiProfile

    var body: some View {
        Picker("性别", selection: $form.gender) {
            Text("未填").font(GuiguiType.text(.title3)).tag("")
            Text("男").font(GuiguiType.text(.title3)).tag("male")
            Text("女").font(GuiguiType.text(.title3)).tag("female")
        }
        .guiguiBirthWheels(height: 116)
        .accessibilityIdentifier("profile.gender")
    }
}
