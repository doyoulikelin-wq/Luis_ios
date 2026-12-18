import Foundation
import JavaScriptCore
import WidgetKit

extension RippleSchedule {
    /// All odd hours in the observer's civil clock, including 23:00 (new day).
    static func boundaries(from start: Date, until end: Date, in zone: TimeZone) -> [Date] {
        var dates: [Date] = []
        var moment = start
        while moment < end {
            dates.append(moment)
            let offset = Double(zone.secondsFromGMT(for: moment))
            let local = moment.timeIntervalSince1970 + offset
            let next = (floor((local - 3600) / 7200) + 1) * 7200 + 3600
            moment = min(Date(timeIntervalSince1970: next - offset),
                         zone.nextDaylightSavingTimeTransition(after: moment) ?? .distantFuture)
        }
        return dates
    }

    static func build(input: BirthInput, start: Date, until end: Date, zone: TimeZone) throws -> Self {
        struct Payload: Decodable {
            struct Hour: Decodable { let path: Int; let rank: Double; let settle: Bool }
            let paths: [[UInt8]]
            let slots: [Hour]
        }
        let dates = boundaries(from: start, until: end, in: zone)
        guard !dates.isEmpty, let js = JSContext() else { throw CocoaError(.coderInvalidValue) }
        let offset: @convention(block) (Double) -> Int = { ms in
            zone.secondsFromGMT(for: Date(timeIntervalSince1970: ms / 1000)) * 1000
        }
        js.setObject(offset, forKeyedSubscript: "widgetOffset" as NSString)
        js.evaluateScript("globalThis.GuiguiOrbitClock = {offsetAt: widgetOffset}")
        for name in ["lunar-1.7.7", "taoniq-engine", "core-ripple"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "js") else {
                throw CocoaError(.fileNoSuchFile)
            }
            js.evaluateScript(try String(contentsOf: url, encoding: .utf8))
            if js.exception != nil { throw CocoaError(.coderInvalidValue) }
        }
        let arguments = try JSONSerialization.jsonObject(with: JSONEncoder().encode(input))
        let times = dates.map { Int64($0.timeIntervalSince1970 * 1000) }
        let call = js.evaluateScript("(input,times)=>JSON.stringify(CoreRipple.widgetSchedule(input,times))")
        guard let json = call?.call(withArguments: [arguments, times])?.toString(), js.exception == nil else {
            throw CocoaError(.coderInvalidValue)
        }
        let payload = try JSONDecoder().decode(Payload.self, from: Data(json.utf8))
        let slots = zip(dates, payload.slots).map { date, hour in
            Slot(date: date, path: hour.path, rank: hour.rank, settle: hour.settle)
        }
        return Self(zone: zone.identifier, expires: end, paths: payload.paths.map { Data($0) }, slots: slots)
    }
}

@MainActor
final class RippleScheduleSync {
    private var work: Task<Void, Never>?
    private var lastProfile: GuiguiProfile?
    private var zone: TimeZone?
    private var coveredUntil = Date.distantPast

    func clear() {
        work?.cancel()
        lastProfile = nil
        coveredUntil = .distantPast
        RippleSchedule.clear()
        WidgetCenter.shared.reloadTimelines(ofKind: RippleSchedule.kind)
    }

    func update(profile: GuiguiProfile?, deadline: Date?) {
        let now = Date(), current = TimeZone.current
        guard let profile, profile.isComplete, let deadline, deadline > now else { clear(); return }
        let end = min(deadline, now.addingTimeInterval(3 * 86400))
        if profile == lastProfile, zone == current, coveredUntil <= end,
           coveredUntil >= min(deadline, now.addingTimeInterval(2 * 86400)) { return }
        work?.cancel()
        if let lastProfile, lastProfile != profile || zone != current { clear() }
        lastProfile = profile
        zone = current
        coveredUntil = end
        work = Task {
            do {
                let next = try await Task.detached(priority: .utility) {
                    let input = try CalendarEngine.orbitInput(profile, observationZone: current, now: now)
                    return try RippleSchedule.build(input: input, start: now, until: end, zone: current)
                }.value
                guard !Task.isCancelled else { return }
                try next.save()
                WidgetCenter.shared.reloadTimelines(ofKind: RippleSchedule.kind)
            } catch {
                if !Task.isCancelled { clear() }
            }
        }
    }
}
