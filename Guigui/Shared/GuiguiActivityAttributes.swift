import ActivityKit
import AppIntents
import Foundation

enum GuiguiIslandPhase: String, Codable, Hashable {
    case idle, thinking, answering
}

struct GuiguiActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var phase: GuiguiIslandPhase
        var favorable: String?
        // Unix time for interoperability with an ActivityKit APNs content-state payload.
        var validUntilEpoch: Double?
        var wave: Int

        mutating func toggleWave() {
            wave = wave == 1 ? 0 : 1
        }

        func visibleFavorable(at now: Date, stale: Bool) -> String? {
            guard !stale, validUntilEpoch.map({ now.timeIntervalSince1970 < $0 }) ?? true else { return nil }
            return favorable
        }
    }

    // Older activities carry only nickname. APNs replaces ContentState, so the
    // portrait belongs to the activity itself, never to a push or touch update.
    let nickname: String
    let spiritIndex: Int?

    private static let names = ["蓁蓁", "依依", "夭夭", "烛红", "安如", "知春", "如霜", "小星", "潮生", "癸癸"]

    private static func index(_ value: Int?) -> Int {
        guard let value, names.indices.contains(value) else { return 9 }
        return value
    }

    var portraitIndex: Int { Self.index(spiritIndex) }

    init(spiritIndex: Int) {
        let index = Self.index(spiritIndex)
        self.spiritIndex = index
        nickname = Self.names[index]
    }
}

struct GuiguiPetIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "摸摸小精灵"
    static let openAppWhenRun = false
    @Parameter(title: "实时活动") var activityID: String

    init() {}
    init(activityID: String) { self.activityID = activityID }

    func perform() async throws -> some IntentResult {
        guard let activity = Activity<GuiguiActivityAttributes>.activities.first(where: { $0.id == activityID }) else {
            return .result()
        }
        // A touch can change pose, but cannot extend the chart's validity or un-stale it.
        let current = activity.content
        var state = current.state
        state.toggleWave()
        await activity.update(ActivityContent(state: state, staleDate: current.staleDate, relevanceScore: current.relevanceScore))
        return .result()
    }
}
