import Foundation

/// The installed app already shows the current result. Supply only future
/// observation windows to the private service, bounded by the login and OS deadlines.
@MainActor
enum IslandSync {
    private struct Pending {
        let generation: UUID
        let task: Task<Void, Never>
    }
    private static var pending: [String: Pending] = [:]

    // Serialize registration, token rotation, profile edits and opt-out for the
    // same activity. A slow earlier POST must never overwrite a later opt-out.
    private static func enqueue(_ id: String, action: @escaping @MainActor () async -> Void) {
        let previous = pending[id]?.task
        let generation = UUID()
        let task = Task {
            await previous?.value
            guard pending[id]?.generation == generation else { return }
            await action()
            if pending[id]?.generation == generation { pending.removeValue(forKey: id) }
        }
        pending[id] = Pending(generation: generation, task: task)
    }

    private static var pushEnvironment: String {
        #if targetEnvironment(simulator)
        return "sandbox"
        #else
        // Release builds can also be signed for development. Read the signed
        // profile to choose the APNs environment; App Store installs omit it.
        guard let path = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: path),
              let head = data.range(of: Data("<plist".utf8)),
              let tail = data.range(of: Data("</plist>".utf8), in: head.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data[head.lowerBound..<tail.upperBound],
                                                                       options: [], format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any] else { return "production" }
        return entitlements["aps-environment"] as? String == "development" ? "sandbox" : "production"
        #endif
    }

    static func bind(controller: GuiguiIslandController, session: GuiguiSession, profile: GuiguiProfile?) {
        controller.onPushToken = { activityID, pushToken in
            enqueue(activityID) {
                guard let expiry = session.deadline, expiry > Date() else { return }
                let windows = await Task.detached(priority: .utility) {
                    futureWindows(profile: profile, expiration: expiry)
                }.value
                var body: [String: Any] = ["activity_id": activityID, "token":pushToken, "environment":pushEnvironment]
                body["windows"] = windows
                _ = try? await GuiguiAPI.request(GuiguiAPI.OK.self, "POST", ["island"], token:session.token, body:body)
            }
        }
        controller.onEnd = { activityID in
            enqueue(activityID) {
                _ = try? await GuiguiAPI.request(GuiguiAPI.OK.self, "POST", ["island"], token:session.token,
                                                  body:["activity_id":activityID, "end":true])
            }
        }
    }

    nonisolated private static func futureWindows(profile: GuiguiProfile?, expiration: Date) -> [[String: Any]] {
        guard let profile, profile.hour_known, let hour = profile.hour else { return [] }
        let start = Date()
        let limit = min(expiration, start.addingTimeInterval(8 * 3600))
        var cursor = start
        var windows: [[String: Any]] = []
        while cursor < limit, windows.count < 12 {
            guard let chart = try? CalendarEngine.calculate(calendar:profile.calendar,year:profile.year,month:profile.month,
                day:profile.day,leapMonth:profile.leap_month,hour:hour,minute:profile.minute,
                birthZone:profile.birth_timezone ?? "Asia/Shanghai",gender:profile.gender,now:cursor),
                chart.validUntil > cursor else { break }
            let end = min(limit, chart.validUntil)
            if cursor != start, let input = chart.analysisInput {
                windows.append(["at": Int(cursor.timeIntervalSince1970), "until": Int(end.timeIntervalSince1970), "analysis_input": input])
            }
            cursor = chart.validUntil.addingTimeInterval(1)
        }
        return windows
    }
}
