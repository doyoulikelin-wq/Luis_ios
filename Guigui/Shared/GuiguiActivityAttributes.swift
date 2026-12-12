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

        func visibleFavorable(at now: Date, stale: Bool) -> String? {
            guard !stale, validUntilEpoch.map({ now.timeIntervalSince1970 < $0 }) ?? true else { return nil }
            return favorable
        }
    }
    let nickname: String
}

struct GuiguiPetIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "摸摸癸癸"
    static let openAppWhenRun = false
    @Parameter(title: "实时活动") var activityID: String

    init() {}
    init(activityID: String) { self.activityID = activityID }

    func perform() async throws -> some IntentResult {
        guard let activity = Activity<GuiguiActivityAttributes>.activities.first(where: { $0.id == activityID }) else {
            return .result()
        }
        var state = activity.content.state
        // A touch can change pose, but cannot extend the chart's validity or un-stale it.
        state.wave = state.wave == 1 ? 0 : 1
        let current = activity.content
        await activity.update(ActivityContent(state: state, staleDate: current.staleDate, relevanceScore: current.relevanceScore))
        return .result()
    }
}
