import ActivityKit
import Foundation
import SwiftUI

@MainActor
final class GuiguiIslandController: ObservableObject {
    typealias Companion = Activity<GuiguiActivityAttributes>
    @Published private(set) var status: String?
    var onPushToken: ((String, String) -> Void)? {
        didSet { if let activity, let token = activity.pushToken { publish(token, for: activity.id) } }
    }
    var onEnd: ((String) -> Void)?
    private static var retiring: Set<String> = []
    private var activity: Companion?
    private var tokenTask: Task<Void, Never>?
    private var lifecycleTask: Task<Void, Never>?
    private var updateTask: Task<Void, Never>?
    private var latest: GuiguiActivityAttributes.ContentState?
    private var suppressed = false

    static func refreshTypography() {
        Task {
            for item in Companion.activities where !retiring.contains(item.id) {
                guard item.activityState == .active || item.activityState == .stale else { continue }
                // A tap or push may have changed the content since the controller last wrote it.
                await item.update(item.content)
            }
        }
    }

    func refresh(enabled: Bool, phase: GuiguiIslandPhase, favorable: String?, validUntil: Date? = nil,
                 spiritIndex: Int) {
        guard enabled else { stop(); return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            stop()
            status = "系统已关闭实时活动。可在 iPhone 设置中开启。"
            return
        }
        guard !suppressed else { return }
        if let current = activity, current.activityState == .ended || current.activityState == .dismissed {
            clearObservers()
            activity = nil
        }
        let existing = activity ?? Companion.activities.first(where: { !Self.retiring.contains($0.id) && ($0.activityState == .active || $0.activityState == .stale) })
        let stillValid = validUntil.map { $0 > Date() } ?? true
        let text = stillValid ? favorable?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        let limited = text.flatMap { $0.isEmpty ? nil : String($0.prefix(64)) }
        let state = GuiguiActivityAttributes.ContentState(
            phase: phase, favorable: limited,
            validUntilEpoch: validUntil?.timeIntervalSince1970, wave: 0)
        let content = ActivityContent(state: state, staleDate: validUntil)
        let attributes = GuiguiActivityAttributes(spiritIndex: spiritIndex)
        // Only a matching portrait may receive this profile's reading.
        if let existing, existing.attributes.portraitIndex == attributes.portraitIndex {
            if activity?.id != existing.id { observe(existing) }
            let current = latest ?? existing.content.state
            if current == state && existing.content.state == state { return }
            update(content, for: existing)
            return
        }
        do {
            let fresh: Companion
            do {
                fresh = try Companion.request(attributes: attributes, content: content, pushType: .token)
            } catch {
                // Do not silently downgrade a push-enabled activity to local updates.
                guard existing?.pushToken == nil else { throw error }
                fresh = try Companion.request(attributes: attributes, content: content, pushType: nil)
            }
            observe(fresh)
            latest = state
        } catch {
            if existing != nil {
                stop()
                status = "小精灵切换失败，实时活动已暂停。下次刷新时重试。"
            } else {
                status = "实时活动暂未开启：\(error.localizedDescription)"
            }
        }
    }

    func showCompanionPose() {
        guard let activity, activity.activityState == .active || activity.activityState == .stale else { return }
        var state = latest ?? activity.content.state
        state.toggleWave()
        let until = state.validUntilEpoch.map(Date.init(timeIntervalSince1970:))
        update(ActivityContent(state: state, staleDate: until), for: activity)
    }

    private func update(_ content: ActivityContent<GuiguiActivityAttributes.ContentState>, for item: Companion) {
        latest = content.state
        let previous = updateTask
        updateTask = Task { [weak self] in
            await previous?.value
            guard !Task.isCancelled, self?.activity?.id == item.id, self?.latest == content.state else { return }
            await item.update(content)
        }
    }

    private func observe(_ item: Companion) {
        clearObservers()
        activity = item
        status = nil
        let id = item.id
        if let token = item.pushToken { publish(token, for: id) }
        tokenTask = Task { [weak self] in
            for await token in item.pushTokenUpdates {
                guard !Task.isCancelled, self?.activity?.id == id else { break }
                self?.publish(token, for: id)
            }
        }
        lifecycleTask = Task { [weak self] in
            for await state in item.activityStateUpdates {
                guard !Task.isCancelled, let self, self.activity?.id == id else { break }
                if state == .dismissed || state == .ended {
                    self.suppressed = state == .dismissed
                    self.onEnd?(id)
                    self.tokenTask?.cancel()
                    self.activity = nil
                    self.latest = nil
                    break
                }
            }
        }
        // Clean up orphaned sessions restored after a crash or reinstall.
        for other in Companion.activities where other.id != id && !Self.retiring.contains(other.id) {
            Self.retiring.insert(other.id)
            onEnd?(other.id)
            Task {
                await other.end(nil, dismissalPolicy: .immediate)
                Self.retiring.remove(other.id)
            }
        }
    }

    private func publish(_ token: Data, for id: String) {
        onPushToken?(id, token.map { String(format: "%02x", $0) }.joined())
    }

    private func clearObservers() {
        tokenTask?.cancel()
        lifecycleTask?.cancel()
        updateTask?.cancel()
        latest = nil
    }

    func stop() {
        clearObservers()
        // ActivityKit may keep sessions alive across app relaunch. Clear their visible content on logout too.
        var sessions = Companion.activities
        if let activity, !sessions.contains(where: { $0.id == activity.id }) { sessions.append(activity) }
        self.activity = nil
        suppressed = false
        status = nil
        let cleared = GuiguiActivityAttributes.ContentState(phase: .idle, favorable: nil, validUntilEpoch: nil, wave: 0)
        for item in sessions where !Self.retiring.contains(item.id) {
            Self.retiring.insert(item.id)
            onEnd?(item.id)
            Task {
                await item.end(ActivityContent(state: cleared, staleDate: nil), dismissalPolicy: .immediate)
                Self.retiring.remove(item.id)
            }
        }
    }
}
