import Foundation

/// Only counts explicit, allowlisted actions. A pending batch belongs to one signed-in session.
@MainActor final class GuiguiUsage {
    static let shared = GuiguiUsage()
    static let labels = [
        "home.open":"进入首页", "settings.open":"打开设置", "history.open":"打开历史对话",
        "birth.open":"打开命盘", "birth.edit":"保存生辰资料", "shape.open":"打开命的形状",
        "shape.natal":"选择本命", "shape.dayun":"选择大运", "shape.year":"选择流年",
        "shape.month":"选择流月", "shape.day":"选择流日", "shape.hour":"选择流时",
        "shape.element":"打开五行分轨", "shape.core":"打开合核", "shape.ask":"从星图问癸癸",
        "chat.send":"提交提问", "character.tap":"点按癸癸",
        "character.expand":"展开大屏互动", "character.collapse":"收回到对话"
    ]
    private var token: String?
    private var counts = [String:Int]()
    private var waiting: (id: UUID, counts: [String:Int])?
    private var worker: Task<Void, Never>?
    private var generation = UUID()

    func setConsent(_ enabled: Bool, token sessionToken: String?) {
        let next = enabled ? sessionToken : nil
        guard token != next else { return }
        generation = UUID()
        worker?.cancel()
        worker = nil
        waiting = nil
        counts.removeAll()
        token = next
    }

    func record(_ name: String) {
        guard token != nil, Self.labels[name] != nil else { return }
        counts[name] = min((counts[name] ?? 0) + 1, 500)
        schedule()
    }

    private func schedule() {
        guard worker == nil, token != nil, waiting != nil || !counts.isEmpty else { return }
        let current = generation
        worker = Task {
            var delay = 1
            while !Task.isCancelled, generation == current, let token {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard generation == current, !Task.isCancelled else { return }
                if waiting == nil {
                    if counts.isEmpty { break }
                    waiting = (UUID(), counts)
                    counts.removeAll()
                }
                guard let packet = waiting else { break }
                let info = Bundle.main.infoDictionary
                let body: [String: Any] = [
                    "batch_id":packet.id.uuidString.lowercased(),
                    "version":info?["CFBundleShortVersionString"] as? String ?? "1.0",
                    "build":info?["CFBundleVersion"] as? String ?? "unknown",
                    "events":packet.counts.map { ["code":$0.key, "count":$0.value] as [String: Any] }
                ]
                do {
                    _ = try await GuiguiAPI.request(GuiguiAPI.OK.self, "POST", ["analytics","events"], token: token, body: body)
                    guard generation == current else { return }
                    waiting = nil
                    delay = 1
                    if counts.isEmpty { break }
                } catch {
                    guard generation == current, !Task.isCancelled else { return }
                    if case let GuiguiFailure.http(status, _, _) = error, [400,401,403,422].contains(status) {
                        waiting = nil
                        if status == 401 || status == 403 { setConsent(false, token: nil); return }
                        if counts.isEmpty { break }
                    }
                    delay = min(delay * 2, 60)
                }
            }
            if generation == current { worker = nil }
        }
    }
}
