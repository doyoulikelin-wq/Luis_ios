import SwiftUI

private struct AdminUser: Decodable, Identifiable {
    let id, username, role, status: String
    let phone, created_at, last_login_at: String?
    let question_count, interaction_count: Int
    var stateLabel: String {
        ["active": "使用中", "disabled": "已停用", "pending": "已停用"][status] ?? status
    }
}

private struct AdminPage<Row: Decodable>: Decodable {
    let items: [Row]
    let next_cursor: String?
}
private struct EventTotal: Decodable {
    let code: String
    let count: Int
}
private struct DailyTotal: Decodable {
    let day: String
    let count: Int
}
private struct UserDetails: Decodable {
    let user: AdminUser
    let profile: GuiguiProfile?
    let password_state: String
    let password_changed_at: String?
    let analytics_enabled: Bool
    let conversation_count, answer_count, login_count, active_days: Int
    let events: [EventTotal]
    let days: [DailyTotal]
    let last_client_version: String?
    let failed_attempt_count, average_response_ms: Int?
}
private struct AdminThread: Decodable, Identifiable {
    let id, title, updated_at: String
    let message_count: Int
}
private struct AdminLogin: Decodable, Identifiable {
    let id, at: String
    let ip: String?
}
private struct RecoveryRequest: Decodable, Identifiable {
    let id, username, phone, message, status, created_at: String
    let account_id, resolved_at: String?
}
private struct RecoveryCount: Decodable { let pending_count: Int }
private func adminDate(_ value: String?) -> String {
    guard let value else { return "暂无记录" }
    let iso = ISO8601DateFormatter()
    var date = iso.date(from: value)
    if date == nil {
        iso.formatOptions.insert(.withFractionalSeconds)
        date = iso.date(from: value)
    }
    return date?.formatted(.dateTime.year().month().day().hour().minute().locale(Locale(identifier: "zh_CN"))) ?? value
}

// All three lists use opaque server cursors. A stale search or an old account cannot append to a newer list.
@MainActor private final class AdminRows<Row: Decodable & Identifiable>: ObservableObject {
    @Published var rows: [Row] = []
    @Published var cursor: String?
    @Published var loading = false
    @Published var issue: String?
    private var revision = UUID()
    func load(_ path: [String], token: String, query: [URLQueryItem] = [], more: Bool = false,
              debounce: Bool = false) async {
        if more {
            guard !loading, cursor != nil else { return }
        } else {
            revision = UUID()
            rows.removeAll()
            cursor = nil
        }
        let current = revision
        var items = query + [URLQueryItem(name: "limit", value: "30")]
        if more, let cursor { items.append(URLQueryItem(name: "cursor", value: cursor)) }
        loading = true
        issue = nil
        defer { if revision == current { loading = false } }
        do {
            if debounce { try await Task.sleep(for: .milliseconds(250)) }
            let page = try await GuiguiAPI.request(AdminPage<Row>.self, "GET", path, token: token, queryItems: items)
            try Task.checkCancellation()
            guard revision == current else { return }
            let seen = Set(rows.map(\.id))
            rows += page.items.filter { !seen.contains($0.id) }
            cursor = page.next_cursor
        } catch {
            if !Task.isCancelled, current == revision { issue = error.localizedDescription }
        }
    }
}

@MainActor private func adminField(_ title: String, value: String) -> some View {
    LabeledContent(title) { Text(value).foregroundStyle(GuiguiStyle.secondary) }
}

@MainActor private struct ListFooter<Row: Decodable & Identifiable>: View {
    @ObservedObject var page: AdminRows<Row>
    let action: () -> Void
    var body: some View {
        if page.loading { ProgressView().frame(maxWidth: .infinity) }
        else if let issue = page.issue {
            Text(issue).font(GuiguiType.text(.body)).foregroundStyle(GuiguiStyle.secondary)
            Button("重试", action: action).font(GuiguiType.text(.body))
        } else if page.cursor != nil { Button("加载更多", action: action).font(GuiguiType.text(.body)) }
    }
}

struct GuiguiAdminView: View {
    @EnvironmentObject private var store: GuiguiStore
    @StateObject private var page = AdminRows<AdminUser>()
    @State private var search = ""
    @State private var status = ""
    @State private var pending = 0
    var body: some View {
        List {
            if store.session?.role == "admin" {
                Section {
                    NavigationLink {
                        RecoveryInbox(onCount: { pending = $0 })
                    } label: {
                        Label {
                            Text("找回密码留言").font(GuiguiType.text(.body))
                        } icon: { Image(systemName: "tray").font(.body) }
                    }.badge(pending).accessibilityIdentifier("admin.inbox")
                }
                Picker("账号状态", selection: $status) {
                    Text("全部").font(GuiguiType.text(.footnote, emphasis: status.isEmpty)).tag("")
                    Text("使用中").font(GuiguiType.text(.footnote, emphasis: status == "active")).tag("active")
                    Text("已停用").font(GuiguiType.text(.footnote, emphasis: status == "disabled")).tag("disabled")
                }.pickerStyle(.segmented).listRowBackground(Color.clear)
                ForEach(page.rows) { user in
                    NavigationLink {
                        AdminUserView(userID: user.id, name: user.username)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(user.username).font(GuiguiType.text(.headline, emphasis: true))
                                Spacer()
                                Text(user.stateLabel).font(GuiguiType.text(.caption)).foregroundStyle(GuiguiStyle.secondary)
                            }
                            Text(user.phone ?? "未绑定手机号")
                                .font(GuiguiType.text(.subheadline).monospacedDigit()).foregroundStyle(GuiguiStyle.secondary)
                            Text("提问 \(user.question_count) 次  ·  功能点击 \(user.interaction_count) 次")
                                .font(GuiguiType.text(.caption).monospacedDigit()).foregroundStyle(GuiguiStyle.secondary)
                        }.padding(.vertical, 3)
                    }.accessibilityIdentifier("admin.user." + user.username)
                }
                if !page.loading && page.issue == nil && page.rows.isEmpty {
                    Text("没有符合条件的用户").font(GuiguiType.text(.body)).foregroundStyle(GuiguiStyle.secondary)
                }
                ListFooter(page: page) { Task { await load(more: !page.rows.isEmpty) } }
            }
        }
        .navigationTitle("用户管理")
        .searchable(text: $search, prompt: Text("搜索用户名或手机号")
            .font(GuiguiType.text(.body)).foregroundColor(GuiguiStyle.secondary))
        .task(id: [search, status, store.session?.token ?? ""]) { await load(debounce: !search.isEmpty) }
        .task(id: store.session?.token) { await updateBadge() }
        .refreshable { await load(); await updateBadge() }
    }
    private func updateBadge() async {
        guard let s = store.session, s.role == "admin" else { return }
        if let result = try? await GuiguiAPI.request(RecoveryCount.self, "GET", ["manage","recovery-requests"], token: s.token,
                                                     queryItems: [URLQueryItem(name:"limit", value:"1")]),
           !Task.isCancelled, store.session?.token == s.token { pending = result.pending_count }
    }
    private func load(more: Bool = false, debounce: Bool = false) async {
        guard let session = store.session, session.role == "admin" else { return }
        let query = [URLQueryItem(name: "q", value: search.trimmingCharacters(in: .whitespacesAndNewlines)),
                     URLQueryItem(name: "status", value: status)].filter { $0.value?.isEmpty == false }
        await page.load(["manage","users"], token: session.token, query: query, more: more, debounce: debounce)
    }
}

private struct AdminUserView: View {
    @EnvironmentObject private var store: GuiguiStore
    let userID, name: String
    @State private var detail: UserDetails?
    @State private var issue: String?
    @State private var birth = false
    @State private var activity = false
    @State private var account = false
    @State private var passwordUpdated = false
    private var path: [String] { ["manage", "users", userID] }
    var body: some View {
        List {
            if let d = detail {
                Section {
                    adminField("手机号", value: d.user.phone ?? "未绑定")
                        .font(GuiguiType.text(.body).monospacedDigit())
                    adminField("账号状态", value: d.user.stateLabel).font(GuiguiType.text(.body))
                    adminField("最近登录", value: adminDate(d.user.last_login_at))
                        .font(GuiguiType.text(.body).monospacedDigit())
                    adminField("提问 / 回答", value: "\(d.user.question_count) / \(d.answer_count)")
                        .font(GuiguiType.text(.body).monospacedDigit())
                }
                Section {
                    DisclosureGroup(isExpanded: $account) {
                        adminField("角色", value: d.user.role == "admin" ? "管理员" : "用户")
                            .font(GuiguiType.text(.body))
                        adminField("账号 ID", value: d.user.id).font(GuiguiType.text(.caption)).textSelection(.enabled)
                        adminField("注册时间", value: adminDate(d.user.created_at))
                            .font(GuiguiType.text(.body).monospacedDigit())
                        adminField("密码状态", value: ["set":"已设置","disabled":"账号已停用"][d.password_state] ?? d.password_state)
                            .font(GuiguiType.text(.body))
                        adminField("密码更新时间", value: adminDate(d.password_changed_at))
                            .font(GuiguiType.text(.body).monospacedDigit())
                        if d.user.role == "user", d.user.status == "active" {
                            NavigationLink("设置新密码") {
                                AdminSetPassword(username: d.user.username, path: path + ["password-reset"]) {
                                    passwordUpdated = true
                                    Task { await reload() }
                                }
                            }.font(GuiguiType.text(.body)).accessibilityIdentifier("admin.user.reset")
                            if passwordUpdated { Text("新密码已生效").font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary) }
                        }
                    } label: {
                        Text("账号与安全").font(GuiguiType.text(.body, emphasis: true))
                    }
                    DisclosureGroup(isExpanded: $birth) {
                        if let p = d.profile {
                            let cal = p.calendar == "lunar" ? (p.leap_month ? "农历闰月" : "农历") : "公历"
                            adminField("出生日期", value: p.date_known == false ? "未填" : "\(cal) \(p.year) 年 \(p.month) 月 \(p.day) 日")
                                .font(GuiguiType.text(.body).monospacedDigit())
                            adminField("出生时间", value: p.hour_known ? String(format:"%02d:%02d", p.hour ?? 0, p.minute ?? 0) : "时辰未知")
                                .font(GuiguiType.text(.body).monospacedDigit())
                            adminField("出生地", value: p.birthplace.isEmpty ? "未填" : p.birthplace)
                                .font(GuiguiType.text(.body))
                            if let tz = p.birth_timezone, !tz.isEmpty {
                                adminField("出生时区", value: tz).font(GuiguiType.text(.body))
                            }
                            if let lon = p.birth_longitude {
                                adminField("出生地经度", value: String(format:"%.3f°", lon))
                                    .font(GuiguiType.text(.body).monospacedDigit())
                            }
                            adminField("性别", value: ["male":"男","female":"女"][p.gender] ?? p.gender)
                                .font(GuiguiType.text(.body))
                            ForEach(Array(zip(["year","month","day","hour"], ["年柱","月柱","日柱","时柱"])), id: \.0) { key, label in
                                adminField(label, value: p.isComplete ? (p.pillars?[key] ?? "未保存") : "资料未全")
                                    .font(GuiguiType.text(.body))
                            }
                        } else { Text("尚未填写生辰资料").font(GuiguiType.text(.body)).foregroundStyle(GuiguiStyle.secondary) }
                    } label: {
                        Text("生辰与四柱").font(GuiguiType.text(.body, emphasis: true))
                    }.accessibilityIdentifier("admin.birth")
                    NavigationLink("问答记录（\(d.conversation_count) 个会话）") {
                        AdminConversations(path: path + ["conversations"])
                    }.font(GuiguiType.text(.body)).accessibilityIdentifier("admin.conversations")
                    DisclosureGroup(isExpanded: $activity) {
                        adminField("使用统计", value: d.analytics_enabled ? "已开启" : "已关闭")
                            .font(GuiguiType.text(.body))
                        adminField("活跃天数", value: String(d.active_days))
                            .font(GuiguiType.text(.body).monospacedDigit())
                        adminField("登录次数", value: String(d.login_count))
                            .font(GuiguiType.text(.body).monospacedDigit())
                        adminField("最近上报版本", value: d.last_client_version ?? "暂无记录")
                            .font(GuiguiType.text(.body))
                        if let count = d.failed_attempt_count {
                            adminField("回答失败次数", value: String(count))
                                .font(GuiguiType.text(.body).monospacedDigit())
                        }
                        if let ms = d.average_response_ms {
                            adminField("平均回答耗时", value: String(format: "%.1f 秒", Double(ms)/1000))
                                .font(GuiguiType.text(.body).monospacedDigit())
                        }
                        if !d.events.isEmpty { Text("各功能累计点击").font(GuiguiType.text(.caption)).foregroundStyle(GuiguiStyle.secondary) }
                        ForEach(d.events, id: \.code) { e in
                            adminField(GuiguiUsage.labels[e.code] ?? e.code, value: "\(e.count) 次")
                                .font(GuiguiType.text(.body).monospacedDigit())
                        }
                        if !d.days.isEmpty { Text("近 30 天点击 · 北京时间").font(GuiguiType.text(.caption)).foregroundStyle(GuiguiStyle.secondary) }
                        ForEach(d.days, id: \.day) { day in
                            adminField(day.day, value: "\(day.count) 次")
                                .font(GuiguiType.text(.body).monospacedDigit())
                        }
                    } label: {
                        Text("互动与使用").font(GuiguiType.text(.body, emphasis: true))
                    }.accessibilityIdentifier("admin.activity")
                    NavigationLink("登录记录") { AdminLogins(path: path + ["logins"]) }
                        .font(GuiguiType.text(.body))
                }
            } else if issue == nil { ProgressView() }
            if let issue {
                Text(issue).font(GuiguiType.text(.body)).foregroundStyle(GuiguiStyle.secondary)
                Button("重试") { Task { await reload() } }.font(GuiguiType.text(.body))
            }
        }.guiguiInlineTitle(name)
        .task(id: userID) { await reload() }.refreshable { await reload() }

    }
    private func reload() async {
        guard let s = store.session, s.role == "admin" else { return }
        issue = nil
        do {
            let updated = try await GuiguiAPI.request(UserDetails.self, "GET", path, token: s.token)
            if !Task.isCancelled, s.token == store.session?.token { detail = updated }
        } catch { if !Task.isCancelled { issue = error.localizedDescription } }
    }

}

private struct AdminConversations: View {
    @EnvironmentObject private var store: GuiguiStore
    let path: [String]
    @StateObject private var page = AdminRows<AdminThread>()
    var body: some View {
        List {
            ForEach(page.rows) { row in
                NavigationLink {
                    AdminMessages(path: path + [row.id,"messages"])
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.title.isEmpty ? "未命名会话" : row.title).font(GuiguiType.text(.body)).lineLimit(2)
                        Text("\(row.message_count) 条消息 · " + adminDate(row.updated_at)).font(GuiguiType.text(.caption)).foregroundStyle(GuiguiStyle.secondary)
                    }
                }
            }
            if !page.loading && page.rows.isEmpty && page.issue == nil { Text("暂无会话").font(GuiguiType.text(.body)) }
            ListFooter(page: page) { Task { await load(more: !page.rows.isEmpty) } }
        }.navigationTitle("问答记录").task { await load() }
    }
    private func load(more: Bool = false) async {
        guard let s = store.session, s.role == "admin" else { return }
        await page.load(path, token: s.token, more: more)
    }
}
private struct AdminMessages: View {
    @EnvironmentObject private var store: GuiguiStore
    let path: [String]
    @StateObject private var page = AdminRows<GuiguiMessage>()
    var body: some View {
        List {
            ForEach(page.rows) { row in
                VStack(alignment: .leading, spacing: 7) {
                    Text((row.role == "user" ? "用户提问" : "癸癸答复") + "  ·  " + adminDate(row.created_at))
                        .font(GuiguiType.text(.caption, emphasis: true)).foregroundStyle(GuiguiStyle.secondary)
                    Text(row.content).font(GuiguiType.text(.body)).textSelection(.enabled)
                    if let shape = row.shape_context { Text(shape.label).font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary) }
                    if !row.citations.isEmpty { GuiguiCitations(citations: row.citations) }
                }.padding(.vertical, 4)
            }
            if !page.loading && page.rows.isEmpty && page.issue == nil { Text("暂无消息").font(GuiguiType.text(.body)) }
            ListFooter(page: page) { Task { await load(more: !page.rows.isEmpty) } }
        }.navigationTitle("对话详情").task { await load() }
    }
    private func load(more: Bool = false) async {
        guard let s = store.session, s.role == "admin" else { return }
        await page.load(path, token: s.token, more: more)
    }
}
private struct AdminLogins: View {
    @EnvironmentObject private var store: GuiguiStore
    let path: [String]
    @StateObject private var page = AdminRows<AdminLogin>()
    var body: some View {
        List {
            ForEach(page.rows) { row in
                adminField(adminDate(row.at), value: row.ip ?? "来源未记录")
                    .font(GuiguiType.text(.body).monospacedDigit())
            }
            if !page.loading && page.rows.isEmpty && page.issue == nil {
                Text("暂无登录记录").font(GuiguiType.text(.body))
            }
            ListFooter(page: page) { Task { await load(more: !page.rows.isEmpty) } }
        }.navigationTitle("登录记录").task { await load() }
    }
    private func load(more: Bool = false) async {
        guard let s = store.session, s.role == "admin" else { return }
        await page.load(path, token: s.token, more: more)
    }
}

private struct RecoveryInbox: View {
    @EnvironmentObject private var store: GuiguiStore
    @StateObject private var page = AdminRows<RecoveryRequest>()
    @State private var status = "pending"
    @State private var receipt: String?
    let onCount: (Int) -> Void
    private let path = ["manage","recovery-requests"]
    var body: some View {
        List {
            Picker("处理状态", selection: $status) {
                Text("待处理").font(GuiguiType.text(.footnote, emphasis: status == "pending")).tag("pending")
                Text("已处理").font(GuiguiType.text(.footnote, emphasis: status == "resolved")).tag("resolved")
            }.pickerStyle(.segmented).listRowBackground(Color.clear).accessibilityIdentifier("admin.request.filter")
            if let receipt {
                Text(receipt).font(GuiguiType.text(.subheadline)).accessibilityIdentifier("admin.request.done")
            }
            ForEach(page.rows) { item in
                NavigationLink {
                    RecoveryItemView(item: item) { result in
                        receipt = result
                        Task { await load() }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(item.username).font(GuiguiType.text(.headline, emphasis: true))
                            Spacer()
                            Text(adminDate(item.created_at)).font(GuiguiType.text(.caption)).foregroundStyle(GuiguiStyle.secondary)
                        }
                        Text(item.phone + (item.account_id == nil ? " · 账号待核对" : "")).font(GuiguiType.text(.subheadline)).foregroundStyle(GuiguiStyle.secondary)
                        Text(item.message).font(GuiguiType.text(.body)).lineLimit(2)
                    }.padding(.vertical, 3)
                }.accessibilityIdentifier("admin.request." + item.username)
            }
            if !page.loading && page.issue == nil && page.rows.isEmpty {
                Text(status == "pending" ? "暂无待处理留言" : "暂无已处理留言")
                    .font(GuiguiType.text(.body)).foregroundStyle(GuiguiStyle.secondary)
            }
            ListFooter(page: page) { Task { await load(more: !page.rows.isEmpty) } }
        }
        .guiguiInlineTitle("找回密码留言")
        .task(id: status) { await load() }
        .refreshable { await load() }
    }
    private func load(more: Bool = false) async {
        guard let s = store.session, s.role == "admin" else { return }
        let query = [URLQueryItem(name: "status", value: status)]
        await page.load(path, token: s.token, query: query, more: more)
        guard !Task.isCancelled, !more else { return }
        if let count = try? await GuiguiAPI.request(RecoveryCount.self, "GET", path, token: s.token,
                                                    queryItems: [URLQueryItem(name: "limit", value: "1")]),
           !Task.isCancelled, store.session?.token == s.token { onCount(count.pending_count) }
    }
}

private struct RecoveryItemView: View {
    @EnvironmentObject private var store: GuiguiStore
    @Environment(\.dismiss) private var dismiss
    let item: RecoveryRequest
    let completion: (String) -> Void
    @State private var busy = false
    @State private var issue: String?
    private var path: [String] { ["manage","recovery-requests",item.id] }
    var body: some View {
        List {
            Section {
                Text(item.message).font(GuiguiType.text(.body))
                    .textSelection(.enabled).accessibilityIdentifier("admin.request.message")
                adminField("收到时间", value: adminDate(item.created_at))
                    .font(GuiguiType.text(.body).monospacedDigit())
                adminField("手机号", value: item.phone)
                    .font(GuiguiType.text(.body).monospacedDigit()).textSelection(.enabled)
                if let id = item.account_id {
                    NavigationLink(item.username) { AdminUserView(userID: id, name: item.username) }
                        .font(GuiguiType.text(.body))
                } else {
                    adminField("填写的用户名", value: item.username).font(GuiguiType.text(.body))
                    Text("手机号和用户名未匹配。请联系留言者核对账号。").font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
                }
            } header: {
                Text("用户留言").font(GuiguiType.text(.footnote, emphasis: true))
            }
            if item.status == "pending" {
                if item.account_id != nil {
                    AdminPasswordSection(username: item.username, path: path + ["resolve"], busy: $busy) {
                        dismiss()
                        completion("已为 " + item.username + " 设置新密码")
                    }
                }
                Section {
                    Button("关闭留言，保留原密码") { Task { await close() } }
                        .font(GuiguiType.text(.body)).disabled(busy)
                }
            } else {
                Section {
                    adminField("处理结果", value: item.status == "dismissed" ? "已关闭，保留原密码" : "已重置密码")
                        .font(GuiguiType.text(.body))
                    adminField("处理时间", value: adminDate(item.resolved_at))
                        .font(GuiguiType.text(.body).monospacedDigit())
                }
            }
            if let issue { Text(issue).font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.errorText) }
        }.guiguiInlineTitle("留言详情")
    }
    private func close() async {
        guard !busy, let s = store.session, s.role == "admin" else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await GuiguiAPI.request(GuiguiAPI.OK.self, "POST", path + ["dismiss"], token: s.token, body: [:])
            guard s.token == store.session?.token else { return }
            dismiss()
            completion("已关闭 " + item.username + " 的留言")
        } catch { issue = error.localizedDescription }
    }
}
private struct AdminSetPassword: View {
    @Environment(\.dismiss) private var dismiss
    let username: String
    let path: [String]
    let completion: () -> Void
    @State private var busy = false
    var body: some View {
        Form {
            adminField("用户名", value: username).font(GuiguiType.text(.body))
            AdminPasswordSection(username: username, path: path, busy: $busy) {
                dismiss()
                completion()
            }
        }.guiguiInlineTitle("设置新密码")
    }
}
private struct AdminPasswordSection: View {
    @EnvironmentObject private var store: GuiguiStore
    let username: String
    let path: [String]
    @Binding var busy: Bool
    let completion: () -> Void
    @State private var password = ""
    @FocusState private var editing: Bool
    @State private var issue: String?
    var body: some View {
        Section {
            SecureField(guiguiPrompt: "新密码（至少 8 位）", text: $password)
                .font(GuiguiType.text(.body))
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($editing).submitLabel(.done).onSubmit { editing = false }
                .accessibilityIdentifier("admin.reset.password")
            Button("确认重置密码") { Task { await submit() } }
                .font(GuiguiType.text(.body, emphasis: true))
                .disabled(busy || !(8...128).contains(password.count))
                .accessibilityIdentifier("admin.reset.submit")
            if let issue { Text(issue).font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.errorText) }
        } header: {
            Text("为 " + username + " 设置新密码").font(GuiguiType.text(.footnote, emphasis: true))
        } footer: {
            Text("核对用户身份后，请把新密码单独告知本人。原密码和已登录会话将在重置后失效。")
                .font(GuiguiType.text(.footnote))
        }
    }
    private func submit() async {
        guard !busy, let s = store.session, s.role == "admin" else { return }
        busy = true
        editing = false
        issue = nil
        defer { busy = false }
        do {
            _ = try await GuiguiAPI.request(GuiguiAPI.OK.self,"POST",path,token:s.token,body:["new_password":password])
            guard s.token == store.session?.token else { return }
            password = ""
            completion()
        } catch { issue = error.localizedDescription }
    }
}
