import SwiftUI

private struct ModelSnapshot: Decodable {
    struct Route: Decodable, Identifiable {
        let id, provider, name, source, suffix, status: String
        let error, failed_at, retry_at, success_at: String?
        let models: [String]

        var state: (String, String, Color) {
            switch status {
            case "active": ("使用中", "checkmark.circle.fill", GuiguiStyle.adaptive(Color(red: 0.03, green: 0.37, blue: 0.35), .mint))
            case "standby": ("备用", "clock", GuiguiStyle.secondary)
            case "failed": ("故障", "exclamationmark.triangle.fill", GuiguiStyle.errorText)
            default: ("已停用", "pause.circle", GuiguiStyle.secondary)
            }
        }
    }

    struct Event: Decodable, Identifiable {
        let id, key_id, name, at, kind, message: String
    }

    let active, standby, failed: Int
    let updated_at: String
    let keys: [Route]
    let events: [Event]
}

private func localTime(_ value: String) -> String {
    guard let date = try? Date(value, strategy: .iso8601) else { return value }
    return date.formatted(.dateTime.month().day().hour().minute().second().locale(Locale(identifier: "zh_CN")))
}

// Scoped to the signed-in session. The dashboard and drill-down share one foreground poll.
@MainActor private final class ModelMonitor: ObservableObject {
    @Published var snapshot: ModelSnapshot?
    @Published var issue: String?
    @Published var notice: String?

    func watch(_ store: GuiguiStore) async {
        guard let session = store.session, session.role == "admin" else {
            snapshot = nil
            issue = nil
            notice = nil
            return
        }
        while !Task.isCancelled {
            do {
                let next = try await GuiguiAPI.request(ModelSnapshot.self, "GET", ["admin", "models"], token: session.token)
                guard !Task.isCancelled, store.session?.role == "admin", store.session?.token == session.token else { return }
                let failed = next.keys.filter { $0.status == "failed" }
                let previous = snapshot?.keys.filter { $0.status == "failed" }.map(\.id) ?? []
                let newFailures = failed.filter { !previous.contains($0.id) }
                if !newFailures.isEmpty {
                    notice = newFailures.map { $0.name + " · " + ($0.error ?? "调用失败") }.joined(separator: "\n")
                } else if let snapshot {
                    // A spare can recover between polls. Surface the incident once, too.
                    let known = Set(snapshot.events.map(\.id))
                    if let event = next.events.first(where: { $0.kind == "failure" && !known.contains($0.id) }) {
                        notice = event.name + " · " + event.message
                    }
                }
                snapshot = next
                issue = nil
            } catch {
                guard !Task.isCancelled, let reason = store.scoped(error, token: session.token) else { return }
                if issue == nil { notice = "无法更新线路状态。\n" + reason }
                issue = reason
                if case GuiguiFailure.http(403, _, _) = error {
                    snapshot = nil
                    return
                }
            }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
        }
    }
}

struct AdminModelWatch: ViewModifier {
    @EnvironmentObject private var store: GuiguiStore
    @Environment(\.scenePhase) private var scene
    @StateObject private var monitor = ModelMonitor()
    @Binding var managing: Bool

    func body(content: Content) -> some View {
        let admin = store.session?.role == "admin"
        content
            .environmentObject(monitor)
            .task(id: admin && scene == .active) {
                if scene == .active { await monitor.watch(store) }
            }
            .alert("模型线路提醒", isPresented: Binding(
                get: { admin && scene == .active && monitor.notice != nil },
                set: { if !$0 { monitor.notice = nil } }
            )) {
                if !managing { Button("打开管理台") { managing = true } }
                Button("知道了", role: .cancel) {}
            } message: {
                Text(monitor.notice ?? "")
            }
    }
}

struct AdminModelStatusSection: View {
    @EnvironmentObject private var monitor: ModelMonitor

    var body: some View {
        Section {
            NavigationLink {
                ModelDetail()
            } label: {
                VStack(alignment: .leading, spacing: 12) {
                    Label("模型线路", systemImage: "waveform.path.ecg").font(.headline)
                    if let data = monitor.snapshot {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 12) { metrics(data) }
                            VStack(alignment: .leading, spacing: 8) { metrics(data) }
                        }
                        if monitor.issue == nil, let key = data.keys.first(where: { $0.status == "active" }) {
                            Text("当前使用 " + key.name).font(.subheadline).foregroundStyle(GuiguiStyle.secondary)
                        }
                        ForEach(data.keys.filter { $0.status == "failed" }) { key in
                            Text(key.name + " · " + (key.error ?? "调用失败"))
                                .font(.subheadline).foregroundStyle(GuiguiStyle.errorText)
                        }
                    } else if monitor.issue == nil {
                        ProgressView("正在连接…")
                    }
                    if let issue = monitor.issue { OfflineWarning(reason: issue) }
                }
                .fixedSize(horizontal: false, vertical: true).padding(.vertical, 5)
            }
            .accessibilityIdentifier("admin.models")
        }
    }

    @ViewBuilder private func metrics(_ data: ModelSnapshot) -> some View {
        metric(data.active, "使用中", .primary)
        metric(data.standby, "备用", GuiguiStyle.secondary)
        metric(data.failed, "故障", data.failed > 0 ? GuiguiStyle.errorText : GuiguiStyle.secondary)
    }

    private func metric(_ count: Int, _ title: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(String(count)).font(.title2.bold().monospacedDigit())
            Text(title).font(.subheadline)
        }
        .fixedSize().frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(color).accessibilityElement(children: .combine)
    }
}

private struct OfflineWarning: View {
    let reason: String

    var body: some View {
        Label("监控已断开，数据可能过期。\n" + reason, systemImage: "wifi.exclamationmark")
            .font(.subheadline).foregroundStyle(GuiguiStyle.errorText)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ModelDetail: View {
    @EnvironmentObject private var monitor: ModelMonitor
    @State private var selected: ModelSnapshot.Route?

    var body: some View {
        List {
            if let issue = monitor.issue { OfflineWarning(reason: issue) }
            if let data = monitor.snapshot {
                Section {
                    ForEach(data.keys) { key in
                        RouteRow(key: key) { selected = key }
                    }
                    if data.keys.isEmpty { Text("尚未配置密钥") }
                } header: {
                    Text("最近更新 " + localTime(data.updated_at)).textCase(nil)
                        .font(.footnote.monospacedDigit()).foregroundStyle(GuiguiStyle.secondary)
                } footer: {
                    Text("按实际请求更新状态，备用线路未必已调用。依次尝试 GPT，均不可用时由 DeepSeek 回答文字问题。")
                        .font(.footnote).foregroundStyle(GuiguiStyle.secondary)
                }
                Section {
                    ForEach(data.events) { event in
                        let failed = event.kind == "failure"
                        VStack(alignment: .leading, spacing: 6) {
                            Label(event.name + (failed ? " · 故障" : " · 恢复"),
                                  systemImage: failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .font(.headline).foregroundStyle(failed ? GuiguiStyle.errorText : .primary)
                            Text(event.message).font(.body)
                            Text(localTime(event.at)).font(.caption).foregroundStyle(GuiguiStyle.secondary)
                        }
                        .fixedSize(horizontal: false, vertical: true).padding(.vertical, 4)
                    }
                    if data.events.isEmpty { Text("暂无故障或恢复记录").font(.subheadline).foregroundStyle(GuiguiStyle.secondary) }
                } header: {
                    Text("近期事件").font(.subheadline.bold()).foregroundStyle(.primary)
                }
            } else if monitor.issue == nil {
                ProgressView("正在连接…")
            }
        }
        .guiguiInlineTitle("模型线路")
        .sheet(item: $selected) { key in
            RevealKey(route: key)
        }
        .onChange(of: monitor.snapshot == nil) { _, empty in
            if empty { selected = nil }
        }
    }
}

private struct RouteRow: View {
    let key: ModelSnapshot.Route
    let show: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack { title; Spacer(minLength: 12); state }
                VStack(alignment: .leading, spacing: 6) { title; state }
            }
            Text(key.provider == "openai" ? "api.openai.com" : "api.deepseek.com")
                .font(.subheadline).foregroundStyle(GuiguiStyle.secondary)
            Text(key.source + (key.suffix.isEmpty ? "" : "   •••• " + key.suffix))
                .font(.footnote.monospaced()).foregroundStyle(GuiguiStyle.secondary)
            if !key.models.isEmpty {
                Text(key.models.joined(separator: "  ·  ")).font(.subheadline)
            }
            if let issue = key.error { Text(issue).foregroundStyle(GuiguiStyle.errorText).font(.body) }
            Group {
                if let at = key.success_at { Text("最近成功 " + localTime(at)) }
                if let at = key.failed_at { Text("最近失败 " + localTime(at)) }
                if let at = key.retry_at { Text("可重试时间 " + localTime(at)) }
            }
            .font(.footnote.monospacedDigit()).foregroundStyle(GuiguiStyle.secondary)
            if key.status != "disabled", !key.suffix.isEmpty {
                Button(action: show) {
                    Label("查看密钥", systemImage: "lock").font(.subheadline)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("admin.models.reveal." + key.id)
            }
        }
        .fixedSize(horizontal: false, vertical: true).padding(.vertical, 5)
    }

    private var title: some View { Text(key.name).font(.headline) }
    private var state: some View {
        Label(key.state.0, systemImage: key.state.1).font(.subheadline.weight(.medium)).foregroundStyle(key.state.2)
    }
}

private struct RevealKey: View {
    private struct Secret: Decodable { let key: String }

    let route: ModelSnapshot.Route
    @EnvironmentObject private var store: GuiguiStore
    @Environment(\.scenePhase) private var scene
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var secret: String?
    @State private var issue: String?
    @State private var verifying = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(route.name).font(.headline)
                    Text(route.source).font(.footnote.monospaced()).foregroundStyle(GuiguiStyle.secondary)
                }
                if let secret, scene == .active {
                    Section {
                        Text(verbatim: secret)
                            .font(.body.monospaced()).lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                            .privacySensitive()
                            .accessibilityIdentifier("admin.models.secret")
                        Button("立即收起", action: close).font(.body).accessibilityIdentifier("admin.models.hide")
                    } footer: {
                        Text("30 秒后自动收起。切换到其他应用时，密钥会立即隐藏。")
                            .font(.footnote).foregroundStyle(GuiguiStyle.secondary)
                    }
                } else {
                    Section {
                        SecureField("管理员登录密码", text: $password)
                            .textContentType(.password).font(.body)
                            .accessibilityIdentifier("admin.models.password")
                            .disabled(verifying)
                        if let issue {
                            Text(issue).font(.subheadline).foregroundStyle(GuiguiStyle.errorText)
                        }
                        Button(verifying ? "验证中…" : "验证并查看") { verifying = true }
                            .font(.body.weight(.medium))
                            .disabled(password.isEmpty || verifying)
                            .accessibilityIdentifier("admin.models.verify")
                    } footer: {
                        Text("仅限管理员本人查看。请确认周围环境安全。")
                            .font(.footnote).foregroundStyle(GuiguiStyle.secondary)
                    }
                }
            }
            .guiguiInlineTitle("查看密钥")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭", action: close).font(.body) } }
        }
        .task(id: verifying) {
            guard verifying, let session = store.session, session.role == "admin" else { return }
            issue = nil
            defer { password = ""; verifying = false }
            do {
                let answer = try await GuiguiAPI.request(Secret.self, "POST", ["admin", "models", "reveal"],
                                                        token: session.token, body: ["id": route.id, "password": password])
                guard !Task.isCancelled, verifying, scene == .active,
                      store.session?.token == session.token, store.session?.role == "admin" else { return }
                secret = answer.key
            } catch {
                guard !Task.isCancelled else { return }
                issue = store.scoped(error, token: session.token)
            }
        }
        .task(id: secret != nil) {
            guard secret != nil else { return }
            do { try await Task.sleep(for: .seconds(30)); close() } catch {}
        }
        .onChange(of: scene) { _, phase in if phase != .active { close() } }
        .onDisappear { clear() }
    }

    private func close() {
        clear()
        dismiss()
    }

    private func clear() {
        secret = nil
        password = ""
        verifying = false
    }
}
