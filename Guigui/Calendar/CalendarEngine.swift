import Foundation
import JavaScriptCore

struct GuiguiChart {
    let year: String
    let month: String
    let day: String
    let hour: String?
    let note: String?
    let analysisInput: [String: Any]?
    let validUntil: Date
    let observationZone: String
}

struct BirthCalendarError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum CalendarEngine {
    private static let termZone = TimeZone(secondsFromGMT: 8 * 3600)!
    private static func gregorian(_ zone: TimeZone) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        return cal
    }
    private static func parts(_ date: Date, in zone: TimeZone) -> [Int] {
        let d = gregorian(zone).dateComponents([.year,.month,.day,.hour,.minute,.second], from: date)
        return [d.year!,d.month!,d.day!,d.hour!,d.minute!,d.second!]
    }

    private static func context() throws -> JSContext {
        // JSContext is thread-affine. Reuse each worker's loaded ephemeris.
        let key = "com.guigui.birth-calendar.context.v1"
        if let ctx = Thread.current.threadDictionary[key] as? JSContext { return ctx }
        guard let ctx = JSContext() else { throw BirthCalendarError("历法组件无法启动。") }
        for name in ["lunar-1.7.7","guigui-calendar"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "js") else {
                throw BirthCalendarError("未找到历法资源。")
            }
            ctx.evaluateScript(try String(contentsOf: url, encoding: .utf8), withSourceURL: url)
            if ctx.exception != nil { throw BirthCalendarError("历法资源加载失败。") }
        }
        Thread.current.threadDictionary[key] = ctx
        return ctx
    }

    /// Use a single month pillar throughout the reading, even on a solar-term transition.
    /// The local 23:00 that opened this day determines both pillars.
    static func dailyFortune(at date: Date, zone: TimeZone, natalDay: String?) throws
        -> (reading: GuiguiDailyFortune, until: Date) {
        let cal = gregorian(zone)
        let cutover = DateComponents(hour: 23, minute: 0, second: 0)
        guard let until = cal.nextDate(after: date, matching: cutover, matchingPolicy: .nextTime),
              let start = cal.nextDate(after: until, matching: cutover, matchingPolicy: .nextTime, direction: .backward)
        else { throw BirthCalendarError("无法确认子时换日时间。") }
        let ctx = try context()
        ctx.exception = nil
        let result = ctx.objectForKeyedSubscript("Guiguical")?.invokeMethod(
            "natal", withArguments: [parts(start, in: zone), parts(start, in: termZone)])
        guard ctx.exception == nil, let pillars = result?.toDictionary(),
              let day = pillars["day"] as? String, let month = pillars["month"] as? String
        else { throw BirthCalendarError("无法读取当日干支。") }
        return (.make(day: day, month: month, natalDay: natalDay, zone: zone), until)
    }

    private static func birthMoment(calendar: String, year: Int, month: Int, day: Int, leapMonth: Bool,
                                    hour: Int?, minute: Int?, birthZone: String, now: Date) throws
        -> (JSContext, JSValue, TimeZone, [Int], Date) {
        guard ["solar","lunar"].contains(calendar), (1901...2100).contains(year), (1...12).contains(month),
              (1...31).contains(day), (0...23).contains(hour ?? 0), (0...59).contains(minute ?? 0),
              let zone = TimeZone(identifier: birthZone)
        else { throw BirthCalendarError("请核对历法、出生日期、时分和出生地时区。") }
        let ctx = try context()
        ctx.exception = nil
        guard let bridge = ctx.objectForKeyedSubscript("Guiguical") else { throw BirthCalendarError("排盘组件不可用。") }
        var ymd = [year, month, day]
        if calendar == "lunar" {
            let converted = bridge.invokeMethod("convert", withArguments: [year,month,day,leapMonth])
            guard ctx.exception == nil, let values = converted?.toArray() as? [Int], values.count == 3 else {
                ctx.exception = nil
                throw BirthCalendarError("此农历日期不存在，请检查闰月和日期。")
            }
            ymd = values
        }
        let cal = gregorian(zone)
        let birthParts = ymd + [hour ?? 12, hour == nil ? 0 : (minute ?? 0), 0]
        let comp = DateComponents(year: ymd[0], month: ymd[1], day: ymd[2], hour: birthParts[3], minute: birthParts[4], second: 0)
        guard let date = cal.date(from: comp), parts(date, in: zone) == birthParts else {
            throw BirthCalendarError("此日期或当地钟表时间不存在，请核对后重试。")
        }
        guard hour == nil ? cal.startOfDay(for: date) <= now : date <= now else {
            throw BirthCalendarError("出生时间不能晚于当前时间。")
        }
        return (ctx, bridge, zone, birthParts, date)
    }

    static func orbitInput(_ profile: GuiguiProfile, observationZone: TimeZone = .current,
                           now: Date = Date()) throws -> BirthInput {
        guard profile.hour_known, let hour = profile.hour, let minute = profile.minute else {
            throw BirthCalendarError("填写出生时辰后即可查看生辰核与流盘。")
        }
        guard ["male", "female"].contains(profile.gender) else {
            throw BirthCalendarError("请选择排运性别，以确定流盘的大运方向。")
        }
        guard let birthZone = profile.birth_timezone else { throw BirthCalendarError("请填写出生地时区。") }
        let (ctx, bridge, _, civil, instant) = try birthMoment(calendar: profile.calendar, year: profile.year,
            month: profile.month, day: profile.day, leapMonth: profile.leap_month, hour: hour,
            minute: minute, birthZone: birthZone, now: now)
        let china = parts(instant, in: termZone)
        guard let values = bridge.invokeMethod("natal", withArguments: [civil, china])?.toDictionary() as? [String: String],
              ctx.exception == nil else { throw BirthCalendarError("暂时无法生成出生四柱。") }
        let pillars = ["year", "month", "day", "hour"].compactMap { values[$0] }
        guard pillars.count == 4 else { throw BirthCalendarError("生辰核需要完整的出生四柱。") }
        let birth = String(format: "%04d-%02d-%02dT%02d:%02d:%02d", china[0], china[1], china[2], china[3], china[4], china[5])
        return BirthInput(birth: birth, gender: profile.gender, pillars: pillars, observationZone: observationZone.identifier)
    }

    static func birthDetails(_ profile: GuiguiProfile, now: Date = Date()) throws -> GuiguiBirthDetails {
        let (context, calendarBridge, zone, civil, date) = try birthMoment(calendar: profile.calendar,
            year: profile.year, month: profile.month, day: profile.day, leapMonth: profile.leap_month,
            hour: profile.hour_known ? profile.hour : nil, minute: profile.hour_known ? profile.minute : nil,
            birthZone: profile.birth_timezone ?? "Asia/Shanghai", now: now)
        func bridge(_ key: String, resource: String) throws -> JSValue {
            if let value = context.objectForKeyedSubscript(key), !value.isUndefined { return value }
            guard let url = Bundle.main.url(forResource: resource, withExtension: "js") else {
                throw BirthCalendarError("找不到基本排盘资源。")
            }
            context.evaluateScript(try String(contentsOf: url, encoding: .utf8), withSourceURL: url)
            guard context.exception == nil, let value = context.objectForKeyedSubscript(key), !value.isUndefined else {
                throw BirthCalendarError("基本排盘资源无法载入。")
            }
            return value
        }
        let birthChina = parts(date, in: termZone)
        var inputs = calendarBridge.invokeMethod("natal", withArguments: [civil, birthChina])?.toDictionary() ?? [:]
        if !profile.hour_known { inputs.removeValue(forKey: "hour") }
        let interval = gregorian(zone).dateInterval(of: .day, for: date)!
        let bounds = [interval.start.timeIntervalSince1970 * 1000, interval.end.timeIntervalSince1970 * 1000]
        let overviewArgs: [Any] = [civil, birthChina, parts(now, in: zone), profile.gender, profile.hour_known, bounds]
        let rawOverview = try bridge("GuiguiBirthOverview", resource: "guigui-birth-overview")
            .invokeMethod("calculate", withArguments: overviewArgs)?.toDictionary()
        let rawPillars = try bridge("GuiguiPillarTable", resource: "guigui-pillar-table")
            .invokeMethod("calculate", withArguments: [inputs, profile.gender])?.toArray()
        guard context.exception == nil, let rawOverview, let rawPillars, rawPillars.count == 4 else {
            throw BirthCalendarError("暂时无法计算基本命盘，请核对出生资料。")
        }
        let decoder = JSONDecoder()
        let overview = try decoder.decode(GuiguiBirthOverview.self, from: JSONSerialization.data(withJSONObject: rawOverview))
        let pillars = try decoder.decode([GuiguiBirthPillar?].self, from: JSONSerialization.data(withJSONObject: rawPillars))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = gregorian(zone)
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        func term(_ event: GuiguiBirthOverview.Term) -> String {
            event.name + "  " + formatter.string(from: Date(timeIntervalSince1970: event.epochMs / 1000))
        }
        let previous = term(overview.previousTerm), next = term(overview.nextTerm)
        let longitude = profile.birth_longitude ?? GuiguiBirthplace.referenceLongitude(profile.birthplace, zone: zone.identifier)
        let solar: String
        if !profile.hour_known { solar = "出生时辰未填" }
        else if let longitude, longitude.isFinite, (-180...180).contains(longitude) {
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyy-MM-dd HH:mm"
            let apparent = GuiguiBirthplace.apparentSolarTime(date, longitude: longitude)
            solar = "约 " + formatter.string(from: apparent) + (profile.birth_longitude == nil ? "（城市中心）" : "")
        } else {
            solar = "待补出生地经度"
        }
        return GuiguiBirthDetails(overview: overview, pillars: pillars, previousTerm: previous,
                                  nextTerm: next, trueSolar: solar)
    }

    static func calculate(calendar: String, year: Int, month: Int, day: Int, leapMonth: Bool,
                          hour: Int?, minute: Int?, birthZone: String, gender: String,
                          now: Date = Date(), observationZone: String = TimeZone.current.identifier) throws -> GuiguiChart {
        guard let obsZone = TimeZone(identifier: observationZone) else { throw BirthCalendarError("请核对观察地时区。") }
        let (ctx, bridge, _, birthParts, date) = try birthMoment(calendar: calendar, year: year, month: month,
            day: day, leapMonth: leapMonth, hour: hour, minute: minute, birthZone: birthZone, now: now)
        let arguments: [Any] = [birthParts, parts(date, in: termZone), parts(now, in: obsZone),
                                parts(now, in: termZone), hour == nil ? "" : gender, now.timeIntervalSince1970 * 1000]
        let result = bridge.invokeMethod("calculate", withArguments: arguments)
        guard ctx.exception == nil, let values = result?.toDictionary(),
              let natal = values["natal"] as? [String:String], let flow = values["flow"] as? [String:String],
              let y = natal["year"], let m = natal["month"], let d = natal["day"] else {
            ctx.exception = nil
            throw BirthCalendarError("暂时无法为这个日期排盘。")
        }
        // A change of local double hour, solar term, luck period or DST offset can
        // invalidate "此刻". Expire conservatively at DST transitions as well.
        let obsCal = gregorian(obsZone)
        let nextHours = stride(from: 1, through: 23, by: 2).compactMap { h in
            obsCal.nextDate(after: now, matching: DateComponents(hour: h, minute: 0, second: 0),
                            matchingPolicy: .nextTime, repeatedTimePolicy: .first)
        }
        var deadlines = nextHours
        if let dst = obsZone.nextDaylightSavingTimeTransition(after: now) { deadlines.append(dst) }
        for key in ["nextTerm","nextLuck"] {
            if let ms = values[key] as? Double, ms/1000 > now.timeIntervalSince1970 {
                deadlines.append(Date(timeIntervalSince1970: ms/1000))
            }
        }
        let until = deadlines.min() ?? now.addingTimeInterval(60)
        var analysis: [String:Any]?
        var note: String?
        if hour == nil {
            note = "出生时辰未知。三柱按当地日期白天列示，若在晚子时或交节前后，日柱或年月柱也可能变化；本次无法确定完整命盘及此刻喜用。"
        } else {
            var samples: [[String:Any]] = []
            if ["male", "female"].contains(gender) {
                var observed: [String: Any] = flow
                if let luck = values["luck"] as? String {
                    observed["luck"] = luck
                } else {
                    observed["luck"] = NSNull()
                    note = "当前尚未起运，此刻喜用按流年、流月、流日和流时推算。"
                }
                samples.append(["at": ISO8601DateFormatter().string(from: now), "pillars": observed])
            } else {
                note = "缺少排运设定，仅分析本命。"
            }
            analysis = ["schema":"core-yongshen-input-0.1", "input_origin":"external_pillars",
                        "pillars":natal, "samples":samples]
        }
        return GuiguiChart(year:y, month:m, day:d, hour:hour == nil ? nil : natal["hour"], note:note,
                           analysisInput:analysis, validUntil:until, observationZone:obsZone.identifier)
    }
}
