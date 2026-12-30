import SwiftUI

private struct LoginRecord: Decodable, Identifiable {
    let id, account_id, account, at: String
    let phone, ip: String?
}

private struct TurnRecord: Decodable, Identifiable {
    struct Message: Decodable {
        let at, content: String
        let image_ids: [String]?
        let answer_mode, detail: String?
    }
    struct Attempt: Decodable {
        struct Usage: Decodable {
            struct Call: Decodable {
                let model, purpose: String
                let total_tokens: Int?
                let issue: String?
                let format_retry: Bool?

                var issueLabel: String? {
                    switch issue {
                    case "invalid_format": return "输出格式错误"
                    case "invalid_tool_call": return "工具参数异常"
                    case "truncated": return "输出被截断"
                    case "refusal": return "模型拒答或内容拦截"
                    default: return nil
                    }
                }
            }
            let calls: [Call]?
        }
        let started_at, status: String
        let response_ms: Int?
        let error_code, request_ip, login_ip, login_at: String?
        let usage: Usage?
        var label: String {
            ["completed": "已回答", "running": "回答中", "failed": "失败", "interrupted": "已中断",
             "cancelled": "已取消"][status] ?? status
        }
    }
    let id, account_id, account, conversation_id, conversation_title: String
    let phone: String?
    let user: Message
    let assistant: Message?
    let attempts: [Attempt]
    var status: String {
        guard let assistant else { return attempts.last?.label ?? "暂无回答" }
        return ["renli": "人理", "tianji": "天机"][assistant.answer_mode ?? ""] ?? "已回答"
    }
}

struct AdminRecordsLinks: View {
    var body: some View {
        NavigationLink {
            RecordBrowser(endpoint: "turns", title: "全部对话", prompt: "账号、手机号或对话内容") { (turn: TurnRecord) in
                NavigationLink {
                    TurnDetails(turn: turn)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(turn.account).font(.headline)
                        Text(adminDate(turn.user.at)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        if !turn.user.content.isEmpty {
                            Text(turn.user.content).font(.body).lineLimit(3)
                        }
                        if let answer = turn.assistant {
                            Text(answer.content).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        }
                        HStack(spacing: 12) {
                            Text(turn.status)
                                .foregroundStyle(turn.assistant == nil ? GuiguiStyle.errorText : GuiguiStyle.secondary)
                            if let ids = turn.user.image_ids, !ids.isEmpty {
                                Label("\(ids.count) 张", systemImage: "photo.on.rectangle")
                            }
                        }.font(.footnote.weight(.medium))
                    }.padding(.vertical, 4)
                }.accessibilityIdentifier("admin.turn." + turn.id)
            }
        } label: {
            Label("全部对话", systemImage: "bubble.left.and.bubble.right").font(.body)
        }.accessibilityIdentifier("admin.turns")
        NavigationLink {
            RecordBrowser(endpoint: "logins", title: "全部登录", prompt: "账号、手机号或 IP") { (login: LoginRecord) in
                NavigationLink {
                    AdminUserView(userID: login.account_id, name: login.account)
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(login.account).font(.headline)
                        if let phone = login.phone { Text(phone).font(.subheadline.monospacedDigit()) }
                        Text(adminDate(login.at)).font(.subheadline.monospacedDigit())
                        Text(login.ip ?? "来源未记录").font(.footnote.monospaced()).foregroundStyle(.secondary)
                    }.fixedSize(horizontal: false, vertical: true).padding(.vertical, 3)
                }.accessibilityIdentifier("admin.login." + login.id)
            }
        } label: {
            Label("全部登录", systemImage: "person.badge.clock").font(.body)
        }.accessibilityIdentifier("admin.logins")
    }
}

private struct RecordBrowser<Row: Decodable & Identifiable, Content: View>: View {
    let endpoint, title, prompt: String
    @ViewBuilder let row: (Row) -> Content
    @EnvironmentObject private var store: GuiguiStore
    @StateObject private var page = AdminRows<Row>()
    @State private var search = ""
    @State private var images = false

    var body: some View {
        List {
            if endpoint == "turns" {
                Toggle("只看有图对话", isOn: $images).font(.body).accessibilityIdentifier("admin.images")
            }
            Section {
                ForEach(page.rows, content: row)
                if !page.loading && page.rows.isEmpty && page.issue == nil {
                    Text("没有符合条件的记录").foregroundStyle(.secondary)
                }
                ListFooter(page: page) { Task { await load(more: page.cursor != nil) } }
            } header: {
                if let total = page.total {
                    Text("共 \(total) 条 · 已显示 \(page.rows.count) 条").font(.footnote.monospacedDigit())
                }
            }
        }
        .guiguiInlineTitle(title)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(prompt).font(.body))
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .scrollDismissesKeyboard(.immediately)
        .task(id: [search, String(images), store.session?.token ?? ""]) { await load(debounce: !search.isEmpty) }
        .refreshable { await load() }
    }

    private func load(more: Bool = false, debounce: Bool = false) async {
        guard let session = store.session, session.role == "admin" else { return }
        var query = [URLQueryItem(name: "full", value: "1")]
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !term.isEmpty { query.append(URLQueryItem(name: "q", value: term)) }
        if images { query.append(URLQueryItem(name: "images", value: "1")) }
        await page.load(["admin", endpoint], token: session.token, query: query, more: more, debounce: debounce)
    }
}

private struct TurnDetails: View {
    let turn: TurnRecord

    var body: some View {
        List {
            Section {
                NavigationLink {
                    AdminUserView(userID: turn.account_id, name: turn.account)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(turn.account).font(.headline)
                        if let phone = turn.phone { Text(phone).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
                    }
                }
                NavigationLink {
                    AdminMessages(path: ["manage", "users", turn.account_id, "conversations", turn.conversation_id, "messages"])
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("查看完整会话").font(.body)
                        if !turn.conversation_title.isEmpty {
                            Text(turn.conversation_title).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }.accessibilityIdentifier("admin.thread")
            }
            Section {
                AdminMessageBody(content: turn.user.content, detail: nil, images: turn.user.image_ids ?? [])
            } header: {
                Text("用户提问 · " + adminDate(turn.user.at)).font(.footnote)
            }
            if let answer = turn.assistant {
                Section {
                    AdminMessageBody(content: answer.content, detail: answer.detail, images: [])
                } header: {
                    Text(turn.status + " · " + adminDate(answer.at)).font(.footnote)
                }
            } else {
                Text(turn.status).foregroundStyle(.secondary)
            }
            if !turn.attempts.isEmpty {
                Section {
                    ForEach(turn.attempts.indices, id: \.self) { index in
                        AttemptInfo(attempt: turn.attempts[index])
                    }
                } header: {
                    Text("请求记录").font(.footnote)
                }
            }
        }.guiguiInlineTitle("问答详情")
        .toolbarBackground(Color(uiColor: .systemGroupedBackground), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
    }
}

private struct AttemptInfo: View {
    let attempt: TurnRecord.Attempt
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(attempt.label).font(.headline)
            Text(adminDate(attempt.started_at)).foregroundStyle(.secondary)
            if let ms = attempt.response_ms { Text("耗时 \(ms) 毫秒") }
            if let error = attempt.error_code { Text(error).foregroundStyle(GuiguiStyle.errorText) }
            if let calls = attempt.usage?.calls {
                ForEach(calls.indices, id: \.self) { index in
                    let call = calls[index]
                    let purpose = ["routing": "意图识别", "answer": "回答", "summary": "摘要"][call.purpose] ?? call.purpose
                    VStack(alignment: .leading, spacing: 3) {
                        Text("第\(index + 1)次 · " + purpose + (call.format_retry == true ? " · 自动重试" : ""))
                            .fontWeight(.medium)
                        if let issue = call.issueLabel {
                            Text(issue).foregroundStyle(GuiguiStyle.errorText)
                        }
                        Text(call.model + (call.total_tokens.map { " · \($0) tokens" } ?? ""))
                            .foregroundStyle(.secondary)
                    }.font(.footnote.monospacedDigit()).padding(.top, 3)
                }
            }
            if let ip = attempt.request_ip { address("请求 IP", ip) }
            if let at = attempt.login_at { Text("登录时间  " + adminDate(at)).font(.footnote.monospacedDigit()) }
            if let ip = attempt.login_ip { address("登录 IP", ip) }
        }.font(.subheadline.monospacedDigit()).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true).padding(.vertical, 4)
    }

    private func address(_ label: String, _ ip: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).foregroundStyle(.secondary)
            Text(verbatim: ip)
        }.font(.footnote.monospacedDigit())
    }
}

// Both account history and global search use the original text and the admin-only image route.
struct AdminMessageBody: View {
    let content: String
    let detail: String?
    let images: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !images.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 102, maximum: 128), spacing: 8)],
                          alignment: .leading, spacing: 8) {
                    ForEach(images.indices, id: \.self) { index in
                        AdminPicture(id: images[index], index: index).id(images[index])
                    }
                }.buttonStyle(.plain)
            }
            if !content.isEmpty { Text(verbatim: content) }
            if let detail, !detail.isEmpty, detail != content {
                Text("详细解读").font(.headline).padding(.top, 4)
                Text(verbatim: detail)
            }
        }.font(.body).lineSpacing(5).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true).padding(.vertical, 4)
    }
}

private struct AdminPicture: View {
    @EnvironmentObject private var store: GuiguiStore
    let id: String
    let index: Int
    @State private var data: Data?
    @State private var failed = false

    var body: some View {
        Group {
            if let data {
                ChatPhoto(data: data, size: CGSize(width: 102, height: 110), label: "查看大图，第 \(index + 1) 张")
            } else if failed {
                Button("重新加载") { failed = false }.font(.footnote).foregroundStyle(.tint)
            } else {
                ProgressView()
            }
        }
        .frame(width: 102, height: 110)
        .accessibilityIdentifier("admin.photo.\(index)")
        .task(id: failed) {
            guard !failed, data == nil, let session = store.session, session.role == "admin" else { return }
            do {
                let bytes = try await GuiguiAPI.image(id: id, token: session.token, asAdmin: true)
                guard !Task.isCancelled, store.session?.token == session.token else { return }
                if UIImage(data: bytes) != nil { data = bytes } else { failed = true }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}
