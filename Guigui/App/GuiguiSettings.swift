import SwiftUI
import UIKit
import WidgetKit

extension View {
    func guiguiListBackground() -> some View {
        self.scrollContentBackground(.hidden)
            .background(GuiguiStyle.stage.ignoresSafeArea())
            .toolbarBackground(GuiguiStyle.stage, for: .navigationBar)
            .guiguiNavigationFonts()
    }
}

struct GuiguiHistory: View {
    let needsConfirmation: () -> Bool
    let onNew: () -> Void
    @EnvironmentObject var store: GuiguiStore
    @Environment(\.dismiss) private var dismiss
    @State private var loading = true

    var body: some View {
        NavigationStack {
            List {
                GuiguiChatDestinationButton(needsConfirmation: needsConfirmation, action: onNew) {
                    Label {
                        Text("新对话").font(GuiguiType.text(.body))
                    } icon: { Image(systemName: "square.and.pencil").font(.body) }
                }
                .accessibilityIdentifier("history.new")
                if loading { ProgressView().frame(maxWidth: .infinity) }
                else if store.history.isEmpty { Text("暂无对话").font(GuiguiType.text(.body)).foregroundStyle(GuiguiStyle.secondary) }
                ForEach(store.history) { conversation in
                    GuiguiChatDestinationButton(conversationID: conversation.id, needsConfirmation: needsConfirmation) {
                        Task {
                            await store.open(conversation)
                            if store.thread?.id == conversation.id { dismiss() }
                        }
                    } label: {
                        HStack {
                            Text(conversation.title.isEmpty ? "对话" : conversation.title)
                                .font(GuiguiType.text(.body)).lineLimit(2)
                            Spacer()
                            if store.thread?.id == conversation.id { Image(systemName: "checkmark").font(.caption) }
                        }
                    }.disabled(store.sending || store.loadingMessages).accessibilityIdentifier("history.open." + conversation.id)
                }
            }
            .guiguiListBackground()
            .navigationTitle("对话记录")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "chevron.backward") }
                        .accessibilityLabel("返回人理首页").accessibilityIdentifier("history.home")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.font(GuiguiType.text(.body, emphasis: true))
                }
            }
            .task { await store.loadHistory(); loading = false }
            .refreshable { await store.loadHistory() }
        }
    }
}

struct GuiguiSettings: View {
    @ObservedObject var island: GuiguiIslandController
    var enterManagement: (() -> Void)? = nil
    var replayGuide: (() -> Void)? = nil
    var openMemory: (() -> Void)? = nil
    var needsChatConfirmation: () -> Bool = { false }
    @EnvironmentObject var character: GuiguiCharacterController
    @EnvironmentObject var store: GuiguiStore
    @Environment(\.dismiss) private var dismiss
    @State private var loggingOut = false
    @State private var currentCity: GuiguiCurrentCity?
    @State private var showingWidgetGuide = false
    @State private var showingImpressions = false
    @State private var changingConsent = false
    @State private var issue: String?
    var body: some View {
        NavigationStack {
            List {
                if store.session?.role == "admin", let enterManagement {
                    Section {
                        Button(action: enterManagement) {
                            Label {
                                Text("进入管理模式").font(GuiguiType.text(.body))
                            } icon: { Image(systemName: "person.2").font(.body) }
                        }.accessibilityIdentifier("settings.admin")
                    }
                }
                if enterManagement != nil {
                    GuiguiCharacterView(controller: character)
                        .frame(width: 96, height: 103).frame(maxWidth: .infinity)
                        .listRowBackground(GuiguiStyle.stage)
                    Section {
                        NavigationLink("生辰资料") { GuiguiProfileEditor(initial: store.profile) }
                            .font(GuiguiType.text(.body))
                            .disabled(!store.profileLoaded).accessibilityIdentifier("settings.profile")
                        if let issue = store.profileLoadIssue {
                            Text(issue).font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
                            Button("重新读取生辰资料") { Task { await store.loadProfile() } }
                                .font(GuiguiType.text(.body))
                        } else if store.profileLoaded && !store.canReadBirth {
                            Text(store.needsBirthInfo).font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
                        }
                        if let username = store.session?.username {
                            NavigationLink {
                                GuiguiCurrentCityPicker(current: currentCity) { city in
                                    GuiguiCurrentCity.save(city, for: username)
                                    currentCity = city
                                }
                            } label: {
                                LabeledContent("当前城市") {
                                    Text(currentCity?.displayName ?? "未设置")
                                        .foregroundStyle(GuiguiStyle.secondary)
                                }
                                .font(GuiguiType.text(.body))
                            }
                            .accessibilityIdentifier("settings.currentCity")
                        }
                        NavigationLink("此刻喜用") { GuiguiFavorable() }
                            .font(GuiguiType.text(.body))
                            .disabled(!store.canReadBirth).accessibilityIdentifier("settings.favorable")
                        if let replayGuide {
                            Button("回看使用指引", action: replayGuide).font(GuiguiType.text(.body))
                                .accessibilityIdentifier("settings.guide")
                        }
                        NavigationLink {
                            GuiguiActionPackView()
                        } label: {
                            LabeledContent("经典动作包", value: "预览与管理")
                        }
                        .font(GuiguiType.text(.body))
                        .accessibilityIdentifier("settings.actions")
                        Button("桌面小组件") { showingWidgetGuide = true }
                            .font(GuiguiType.text(.body))
                            .accessibilityIdentifier("settings.widgetGuide")
                        Button("\(store.spiritName)眼中的我") {
                            store.impressions.prepare()
                            showingImpressions = true
                        }
                        .font(GuiguiType.text(.body))
                        .accessibilityIdentifier("settings.impressions")
                        NavigationLink("全部记忆") {
                            GuiguiArchive(needsConfirmation: needsChatConfirmation) {
                                openMemory?()
                                dismiss()
                            }
                        }.font(GuiguiType.text(.body)).accessibilityIdentifier("settings.memory")
                        Toggle("点按触感", isOn: Binding(get: { store.hapticsEnabled }, set: { store.chooseHaptics($0) }))
                            .font(GuiguiType.text(.body))
                            .tint(GuiguiStyle.switchOn).accessibilityIdentifier("settings.haptics")
                        Toggle("灵动岛与锁屏显示喜用", isOn: Binding(get: { store.canReadBirth && store.islandEnabled }, set: { store.chooseIsland($0) }))
                            .font(GuiguiType.text(.body))
                            .disabled(!store.canReadBirth).tint(GuiguiStyle.switchOn).accessibilityIdentifier("settings.island")
                        if store.canReadBirth, store.islandEnabled, let status = island.status {
                            Text(status).font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
                        }
                    }
                }
                Section {
                    LabeledContent("账号", value: store.session?.username ?? "").font(GuiguiType.text(.body))
                        .accessibilityElement(children: .combine).accessibilityLabel("账号")
                        .accessibilityValue(store.session?.username ?? "").accessibilityIdentifier("settings.account")
                    if let phone = store.session?.phone {
                        LabeledContent("手机号", value: phone).font(GuiguiType.text(.body).monospacedDigit())
                    }
                    NavigationLink("修改密码") { GuiguiPassword() }.font(GuiguiType.text(.body))
                    Button("退出登录", role: .destructive) {
                        loggingOut = true
                        Task {
                            defer { loggingOut = false }
                            do { try await store.logout() } catch { issue = error.localizedDescription }
                        }
                    }.font(GuiguiType.text(.body)).disabled(loggingOut).accessibilityIdentifier("settings.logout")
                }
                Section {
                    if store.consentLoaded {
                        Toggle("分享互动统计", isOn: Binding(get: { store.usageConsent }, set: { enabled in
                            guard !changingConsent else { return }
                            changingConsent = true; issue = nil
                            Task {
                                defer { changingConsent = false }
                                do { try await store.setUsageConsent(enabled) }
                                catch { issue = error.localizedDescription }
                            }
                        })).font(GuiguiType.text(.body)).disabled(changingConsent).tint(GuiguiStyle.switchOn)
                            .accessibilityIdentifier("settings.analytics")
                    } else {
                        Button("读取互动统计设置") { Task { await store.refreshUsageConsent() } }
                            .font(GuiguiType.text(.body))
                    }
                }
                if store.session?.role == "user" {
                    Section {
                        NavigationLink("注销账号") { GuiguiDeleteAccount() }
                            .font(GuiguiType.text(.body)).accessibilityIdentifier("settings.delete")
                    }
                }
                if let issue { Text(issue).foregroundStyle(GuiguiStyle.errorText).font(GuiguiType.text(.footnote)) }
            }
            .guiguiListBackground()
            .navigationTitle("设置")
            .sheet(isPresented: $showingImpressions) { GuiguiImpressionSheet() }
            .sheet(isPresented: $showingWidgetGuide) {
                GuiguiWidgetGuide { showingWidgetGuide = false }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "chevron.backward") }
                        .accessibilityLabel("返回人理首页").accessibilityIdentifier("settings.home")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.font(GuiguiType.text(.body, emphasis: true))
                }
            }
            .task {
                if let username = store.session?.username {
                    currentCity = GuiguiCurrentCity.saved(for: username)
                }
                await store.refreshUsageConsent()
                if !store.profileLoaded { await store.loadProfile() }
            }
        }
    }
}

private struct GuiguiCurrentCityPicker: View {
    @EnvironmentObject private var store: GuiguiStore
    let current: GuiguiCurrentCity?
    let save: (GuiguiCurrentCity?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var results: [GuiguiCurrentCity]?
    @State private var selection: GuiguiCurrentCity?

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var cityNotice: String {
        "此设置仅保存在本机的当前账号下，出生地不变。提问时，城市会随消息上传，供\(store.spiritName)按当地时辰排算。清除设置不会删除聊天记录，回答中提到的城市仍会保留。"
    }

    var body: some View {
        List {
            if query.isEmpty {
                Section {
                    if let current {
                        LabeledContent("已选城市") {
                            Text(current.displayName).foregroundStyle(GuiguiStyle.secondary)
                        }.font(GuiguiType.text(.body))
                        Button("清除当前城市", role: .destructive) {
                            save(nil)
                            dismiss()
                        }.font(GuiguiType.text(.body)).accessibilityIdentifier("currentCity.clear")
                    } else {
                        Text("尚未设置当前城市").font(GuiguiType.text(.body)).foregroundStyle(GuiguiStyle.secondary)
                    }
                } footer: {
                    Text(cityNotice)
                        .font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
                }
            }
            Section {
                if let results {
                    if results.isEmpty {
                        Text("没找到城市，请换个地名试试。海外城市可搜索英文名，如 London。")
                            .font(GuiguiType.text(.body)).foregroundStyle(GuiguiStyle.secondary)
                    }
                    ForEach(results) { city in
                        Button { selection = city } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(city.city).font(GuiguiType.text(.body))
                                    Text(city.region).font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
                                }
                                Spacer()
                                if city == current { Image(systemName: "checkmark").font(.body) }
                            }
                        }
                        .accessibilityAddTraits(city == current ? .isSelected : [])
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            } header: {
                Text(query.isEmpty ? "国内城市 · 海外城市请搜索英文名" : "搜索结果")
                    .font(GuiguiType.text(.footnote, emphasis: true)).foregroundStyle(GuiguiStyle.secondary)
            }
        }
        .guiguiListBackground()
        .guiguiInlineTitle("当前城市")
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: Text("搜索城市、省份或国家").font(GuiguiType.text(.body)).foregroundColor(GuiguiStyle.secondary))
        .autocorrectionDisabled()
        .task(id: query) {
            results = nil
            let cities = await GuiguiCurrentCity.search(query)
            if !Task.isCancelled { results = cities }
        }
        .alert(item: $selection) { city in
            Alert(title: Text("将\(city.city)设为当前城市？"),
                  message: Text("\(city.region)\n\(cityNotice)"),
                  primaryButton: .default(Text("保存")) { save(city); dismiss() },
                  secondaryButton: .cancel(Text("取消")))
        }
    }
}

struct GuiguiWidgetGuide: View {
    let onDone: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var installed = false
    @State private var phase = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 12) {
                        sample
                        Text("示例 · 轻点星砂，转动生辰核")
                            .font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
                    }
                    VStack(alignment: .leading, spacing: 18) {
                        Text(installed ? "已添加「生辰核」" : "将生辰核放到主屏幕")
                            .font(GuiguiType.text(.title3, emphasis: true)).accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("widgetGuide.status")
                        if !installed {
                            step("一", "回到 iPhone 主屏幕，长按空白处，直到图标开始晃动。")
                            step("二", "轻点左上角「编辑」再选「添加小组件」，或直接点「＋」。")
                            step("三", "搜索「癸癸」，选择「生辰核」，点「添加小组件」，放好后点「完成」。")
                        }
                        Divider()
                        Text("生辰核随时辰显示「宜动」或「宜静」。在桌面轻点星砂可换个角度，轻点下方的字可回到癸癸看连续动画。")
                            .font(GuiguiType.text(.body))
                        Text("如果显示「打开癸癸」，请打开 App，确认已登录并在设置里补齐生辰资料。")
                            .font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineSpacing(4)
                }
                .padding(24)
            }
            .background(GuiguiStyle.stage.ignoresSafeArea())
            .guiguiInlineTitle("桌面小组件")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成", action: onDone).font(GuiguiType.text(.body, emphasis: true))
                        .accessibilityIdentifier("widgetGuide.done")
                }
            }
            .onChange(of: scenePhase, initial: true) { _, state in
                guard state == .active else { return }
                WidgetCenter.shared.getCurrentConfigurations { result in
                    guard case let .success(widgets) = result else { return }
                    let added = widgets.contains { $0.kind == RippleSchedule.kind }
                    Task { @MainActor in installed = added }
                }
            }
        }
        .foregroundStyle(GuiguiStyle.ivory)
        .tint(GuiguiStyle.ivory)
    }

    private var sample: some View {
        Button {
            phase = (phase + 1) % 12
        } label: {
            VStack(spacing: 0) {
                Image(uiImage: RippleDust.render(points: RippleDust.sample, rank: 0.24, phase: phase))
                    .resizable().scaledToFit().frame(height: 120)
                    .rotationEffect(.degrees(reduceMotion ? 0 : Double(phase % 4) * 9 - 13.5))
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.7), value: phase)
                Text("宜动").font(GuiguiType.fixed(28, emphasis: true))
                    .frame(height: 42)
            }
            .frame(width: 172, height: 172)
            .background(Color.black, in: RoundedRectangle(cornerRadius: 36, style: .continuous))
            .foregroundStyle(GuiguiStyle.nightIvory)
            .overlay(RoundedRectangle(cornerRadius: 36, style: .continuous).stroke(GuiguiStyle.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("转动生辰核示例")
        .accessibilityValue("视角 \(phase + 1)")
        .accessibilityIdentifier("widgetGuide.sample")
    }

    private func step(_ number: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(number).font(GuiguiType.font(22))
                .foregroundStyle(GuiguiStyle.secondary).accessibilityHidden(true)
            Text(text).font(GuiguiType.text(.body))
        }
    }
}

private struct GuiguiDeleteAccount: View {
    @EnvironmentObject var store: GuiguiStore
    @State private var password = ""
    @State private var confirming = false
    @State private var deleting = false
    @State private var issue: String?
    @FocusState private var focused: Bool

    var body: some View {
        Form {
            Section {
                Text("将永久删除当前账号的手机号、排盘资料、问答历史和互动统计，并退出所有设备。")
                    .font(GuiguiType.text(.body))
                LabeledContent("当前账号", value: store.session?.username ?? "").font(GuiguiType.text(.body))
                SecureField(guiguiPrompt: "输入当前密码", text: $password)
                    .font(GuiguiType.text(.body))
                    .textContentType(.password).focused($focused).onSubmit { focused = false }
                    .accessibilityIdentifier("delete.password")
            }
            if let issue { Text(issue).font(GuiguiType.text(.body)).foregroundStyle(GuiguiStyle.errorText) }
            Button("注销我的账号", role: .destructive) {
                focused = false; confirming = true
            }.font(GuiguiType.text(.body)).disabled(password.isEmpty || deleting).accessibilityIdentifier("delete.submit")
            if deleting { ProgressView() }
        }
        .guiguiListBackground().guiguiInlineTitle("注销账号")
        .alert("永久注销这个账号？", isPresented: $confirming) {
            Button("取消", role: .cancel) {}
            Button("确认永久注销", role: .destructive) {
                deleting = true; issue = nil
                Task {
                    defer { deleting = false }
                    do {
                        guard let username = store.session?.username else { return }
                        try await store.deleteAccount(password: password)
                        GuiguiCurrentCity.save(nil, for: username)
                    } catch { issue = error.localizedDescription }
                }
            }.accessibilityIdentifier("delete.confirm")
        } message: { Text("注销后无法找回这个账号的问答和命盘。") }
    }
}

extension Notification.Name {
    static let guiguiDidSeeCurrentFavorable = Notification.Name("guigui.didSeeCurrentFavorable")
}

struct GuiguiFavorable: View {
    @EnvironmentObject var store: GuiguiStore
    static func compact(_ value: GuiguiReading) -> String {
        if value.status == "no_additional_need" { return "无需新增辅助" }
        if value.status != "determined" { return "未定" }
        let choices = value.alternatives.map { $0.elements.joined(separator: "、") }.filter { !$0.isEmpty }
        return choices.isEmpty ? "未定" : choices.joined(separator: " 或 ")
    }
    var body: some View {
        GeometryReader { viewport in
            readings(in: viewport.frame(in: .global))
        }
        .guiguiInlineTitle("此刻喜用")
        .refreshable { await store.refreshAnalysis() }
    }

    private func readings(in viewport: CGRect) -> some View {
        List {
            if let chart = store.chart {
                Section {
                    Text([chart.year, chart.month, chart.day, chart.hour ?? "时柱未知"].joined(separator: "　"))
                        .font(GuiguiType.text(.body))
                    if let note = chart.note, !note.isEmpty { Text(note).font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary) }
                } header: {
                    Text("出生四柱").font(GuiguiType.text(.footnote, emphasis: true)).foregroundStyle(GuiguiStyle.secondary)
                }
            }
            Section {
                if !store.profileLoaded || store.analysisBusy { ProgressView() }
                else if !store.canReadBirth {
                    Text(store.needsBirthInfo).font(GuiguiType.text(.body))
                } else if let issue = store.analysisError {
                    Text(issue).font(GuiguiType.text(.body))
                    Button("重试") { Task { await store.refreshAnalysis() } }
                        .font(GuiguiType.text(.body))
                } else if let now = store.analysis?.current {
                    GuiguiReadingDetails(reading: now, scope: "current", viewport: viewport) {
                        if let username = store.session?.username {
                            NotificationCenter.default.post(name: .guiguiDidSeeCurrentFavorable, object: username)
                        }
                    }
                } else {
                    Text(store.analysis?.message ?? "当前资料不足，尚无法确定此刻喜用。")
                        .font(GuiguiType.text(.body))
                }
            } header: {
                Text("此刻喜用").font(GuiguiType.text(.footnote, emphasis: true)).foregroundStyle(GuiguiStyle.secondary)
            }
            if let natal = store.analysis?.natal {
                Section {
                    GuiguiReadingDetails(reading: natal, scope: "natal")
                } header: {
                    Text("本命喜用").font(GuiguiType.text(.footnote, emphasis: true)).foregroundStyle(GuiguiStyle.secondary)
                }
            }
        }
        .guiguiListBackground()
    }
}

private struct GuiguiReadingDetails: View {
    let reading: GuiguiReading
    let scope: String
    var viewport: CGRect = .zero
    var onValueSeen: (() -> Void)? = nil

    @ViewBuilder private func visibleValue(_ value: String, prominent: Bool) -> some View {
        let label = Text(value).font(GuiguiType.text(prominent ? .title3 : .body, emphasis: prominent))
        if let onValueSeen, !value.isEmpty, value != "未定" {
            label.background {
                GeometryReader { line in
                    let overlap = line.frame(in: .global).intersection(viewport)
                    let visible = !overlap.isNull && overlap.width > 0 && overlap.height >= min(line.size.height, 12)
                    Color.clear.onChange(of: visible, initial: true) { _, visible in
                        if visible { onValueSeen() }
                    }
                }
            }
        } else { label }
    }

    var body: some View {
        if reading.status == "determined", !reading.alternatives.isEmpty {
            ForEach(Array(reading.alternatives.enumerated()), id: \.offset) { index, option in
                VStack(alignment: .leading, spacing: 6) {
                    if reading.alternatives.count > 1 {
                        Text("可选方案 \(index + 1)").font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
                    }
                    visibleValue(option.elements.joined(separator: "、"), prominent: true)
                    if !option.primary.isEmpty { Text("主用　" + option.primary.joined(separator: "、")).font(GuiguiType.text(.footnote)) }
                    if !option.secondary.isEmpty { Text("辅助　" + option.secondary.joined(separator: "、")).font(GuiguiType.text(.footnote)) }
                }
            }
        } else { visibleValue(GuiguiFavorable.compact(reading), prominent: false) }
        if !reading.explanation.isEmpty { Text(reading.explanation).font(GuiguiType.text(.callout)) }
        if let at = reading.at, let date = ISO8601DateFormatter().date(from: at) {
            Text(date.formatted(date: .abbreviated, time: .shortened)).font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
        }
        if !reading.citations.isEmpty { GuiguiCitations(citations: reading.citations) }
        if let directions = reading.directions, !directions.isEmpty {
            DisclosureGroup {
                Text("每组五行一起试算，按配伍条件和增益排序。")
                    .font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
                ForEach(Array(directions.enumerated()), id: \.offset) { _, row in
                    let title = row.pure ? row.displayName : row.displayName + "（未满足配伍条件）"
                    rankRow(rank: row.rank, title: title, score: row.V)
                }
            } label: {
                Text("五行方向榜").font(GuiguiType.text(.body, emphasis: true))
            }
            .accessibilityIdentifier("favorable." + scope + ".directions")
        }
        if let actions = reading.actions, !actions.isEmpty {
            DisclosureGroup {
                Text("每次加入一项干支，比较它带来的增益。")
                    .font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
                if let base = reading.baseline {
                    Text("本盘取法　以" + base.primary_god + "为尊，以" + base.secondary_god + "为佐。")
                        .font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
                }
                ForEach(Array(actions.enumerated()), id: \.offset) { _, row in
                    rankRow(rank: row.rank, title: row.name, score: row.delta_J)
                }
            } label: {
                Text("单动作榜").font(GuiguiType.text(.body, emphasis: true))
            }
            .accessibilityIdentifier("favorable." + scope + ".actions")
        }
    }

    private func rankRow(rank: Int, title: String, score: String) -> some View {
        let value = Double(score).flatMap { $0.isFinite ? $0 : nil }
        return HStack(alignment: .firstTextBaseline) {
            Text("第\(rank)名").font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
            Text(title).font(GuiguiType.text(.body))
            Spacer(minLength: 8)
            if let value {
                Text(value.formatted(.number.precision(.significantDigits(1...5))) + " 分")
                    .tracking(1.2)
                    .font(GuiguiType.text(.subheadline, emphasis: true).monospacedDigit()).foregroundStyle(GuiguiStyle.secondary)
                    .accessibilityLabel(score + " 分")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct GuiguiPassword: View {
    @EnvironmentObject var store: GuiguiStore
    @State private var old = ""
    @State private var new = ""
    @State private var confirmation = ""
    @State private var issue: String?
    @State private var busy = false
    var body: some View {
        Form {
            SecureField(guiguiPrompt: "原密码", text: $old)
                .font(GuiguiType.text(.body)).textContentType(.password)
            SecureField(guiguiPrompt: "新密码", text: $new)
                .font(GuiguiType.text(.body)).textContentType(.newPassword)
            SecureField(guiguiPrompt: "确认新密码", text: $confirmation)
                .font(GuiguiType.text(.body)).textContentType(.newPassword)
            if let issue { Text(issue).font(GuiguiType.text(.body)).foregroundStyle(GuiguiStyle.errorText) }
            Button("保存并重新登录") {
                guard !busy else { return }
                if new != confirmation { issue = "两次输入的新密码不同。"; return }
                busy = true; issue = nil
                Task {
                    defer { busy = false }
                    do { try await store.changePassword(old: old, new: new) } catch { issue = error.localizedDescription }
                }
            }.font(GuiguiType.text(.body, emphasis: true))
                .disabled(busy || old.isEmpty || new.isEmpty || confirmation.isEmpty)
        }.guiguiListBackground()
        .guiguiInlineTitle("修改密码")
    }
}

struct GuiguiBirthFields: View {
    @Binding var form: GuiguiProfile
    @Binding var locating: Bool
    var timeOnly = false
    var confirmDefaultTime = false

    private func chooseTime(hour: Int? = nil, minute: Int? = nil) {
        form.hour = hour ?? form.hour ?? 12
        form.minute = minute ?? form.minute ?? 0
    }

    var body: some View {
        if !timeOnly {
            Section {
                GuiguiBirthDatePicker(form: $form)
            } header: {
                Text("出生日期").font(GuiguiType.text(.footnote, emphasis: true)).foregroundStyle(GuiguiStyle.secondary)
            }
        }
        Section {
            Toggle("知道出生时辰", isOn: $form.hour_known)
                .font(GuiguiType.text(.body))
                .tint(GuiguiStyle.switchOn).accessibilityIdentifier("profile.hourKnown")
                .onChange(of: form.hour_known) { _, known in
                    if known && !confirmDefaultTime { chooseTime() }
                }
            if form.hour_known {
                HStack {
                    Picker("时", selection: Binding(get: { form.hour ?? 12 }, set: { chooseTime(hour: $0) })) {
                        ForEach(0..<24, id: \.self) {
                            Text(String(format: "%02d 时", $0))
                                .font(GuiguiType.text(.title3).monospacedDigit()).tag($0)
                        }
                    }.accessibilityIdentifier("profile.hour")
                    Picker("分", selection: Binding(get: { form.minute ?? 0 }, set: { chooseTime(minute: $0) })) {
                        ForEach(0..<60, id: \.self) {
                            Text(String(format: "%02d 分", $0))
                                .font(GuiguiType.text(.title3).monospacedDigit()).tag($0)
                        }
                    }.accessibilityIdentifier("profile.minute")
                }.guiguiBirthWheels(height: 106)
                if confirmDefaultTime && form.hour == nil && form.minute == nil {
                    Button("确认使用 12 时 00 分") { chooseTime() }
                        .font(GuiguiType.text(.body)).accessibilityIdentifier("pair.editor.confirmTime")
                }
            }
        } header: {
            Text("出生时间").font(GuiguiType.text(.footnote, emphasis: true)).foregroundStyle(GuiguiStyle.secondary)
        }
        if !timeOnly {
            Section {
                GuiguiBirthGenderPicker(form: $form)
            } header: {
                Text("性别").font(GuiguiType.text(.footnote, emphasis: true)).foregroundStyle(GuiguiStyle.secondary)
            }
            GuiguiBirthplaceEditor(form: $form, queryInFlight: $locating)
        }
    }
}

struct GuiguiProfileEditor: View {
    @EnvironmentObject var store: GuiguiStore
    @Environment(\.dismiss) private var dismiss
    @State private var form: GuiguiProfile
    @State private var busy = false
    @State private var issue: String?
    @State private var confirmPartial = false
    @State private var locating = false

    private let onSaved: (() -> Void)?

    init(initial: GuiguiProfile?, onSaved: (() -> Void)? = nil) {
        self.onSaved = onSaved
        _form = State(initialValue: initial ?? GuiguiProfile(birth_timezone: nil, date_known: false))
    }

    private func save() {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                try BirthPickerDate.validateForSave(form)
                try await store.saveProfile(form)
                GuiguiUsage.shared.record("birth.edit")
                onSaved?()
                dismiss()
            } catch is CancellationError { }
            catch { issue = error.localizedDescription }
        }
    }

    var body: some View {
        Form {
            GuiguiBirthFields(form: $form, locating: $locating)
            if !form.isComplete {
                Section {
                    Text(form.incompleteNotice)
                        .font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary).accessibilityIdentifier("profile.missing")
                }
            }
        }
        .guiguiListBackground()
        .disabled(busy)
        .interactiveDismissDisabled(busy)
        .guiguiInlineTitle("生辰资料")
        .toolbar {
            if onSaved != nil {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .font(GuiguiType.text(.body)).disabled(busy).accessibilityIdentifier("pair.editor.cancel")
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    if form.isComplete { save() } else { confirmPartial = true }
                } label: {
                    if busy { ProgressView() } else { Text("保存").font(GuiguiType.text(.body, emphasis: true)) }
                }.disabled(busy || locating).accessibilityIdentifier("profile.save")
            }
        }
        .alert("先保存已有资料？", isPresented: $confirmPartial) {
            Button("继续填写", role: .cancel) {}
            Button("先保存") { save() }.accessibilityIdentifier("profile.savePartial")
        } message: {
            Text(form.incompleteNotice)
        }
        .alert("未能保存生辰资料", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(issue ?? "") }
    }
}

extension GuiguiMemoryItem {
    func archivePreview(conversationTitle: String) -> (summary: String, tianjiID: String?) {
        let summary = renliSummary
        // Search may return a full reply or a summary drawn from its detail.
        // A hidden explanation links to the filtered conversation, not the detail.
        if conversationTitle == "双人合盘", role == "assistant",
           GuiguiPairQuestion.containsBreakdown(content) ||
           (summary != content && GuiguiPairQuestion.containsBreakdown(summary)) {
            return ("查看合盘对话", nil)
        }
        return (summary, answerMode == .tianji ? id : nil)
    }
}

private struct GuiguiArchive: View {
    @EnvironmentObject var store: GuiguiStore
    let needsConfirmation: () -> Bool
    let openChat: () -> Void
    @State private var search = ""
    @State private var hits: [GuiguiMemoryItem] = []
    @State private var loading = true
    @State private var deleting: GuiguiConversation?
    @State private var issue: String?

    var body: some View {
        List {
            if let issue { Text(issue).font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.errorText) }
            if loading { ProgressView().frame(maxWidth: .infinity) }
            else if search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if store.history.isEmpty { Text("暂无记忆").font(GuiguiType.text(.body)).foregroundStyle(GuiguiStyle.secondary) }
                ForEach(store.history) { conversation in
                    GuiguiChatDestinationButton(conversationID: conversation.id, needsConfirmation: needsConfirmation) {
                        open(conversation)
                    } label: {
                        Text(conversation.title).font(GuiguiType.text(.body)).lineLimit(2)
                    }
                    .disabled(store.sending || store.loadingMessages)
                    .swipeActions(allowsFullSwipe: false) {
                        Button("删除", role: .destructive) { deleting = conversation }
                            .font(GuiguiType.text(.body))
                    }
                    .contextMenu {
                        Button("删除这段对话和记忆", role: .destructive) { deleting = conversation }
                            .font(GuiguiType.text(.body))
                    }
                }
            } else {
                if hits.isEmpty { Text("未找到匹配的记忆").font(GuiguiType.text(.body)).foregroundStyle(GuiguiStyle.secondary) }
                ForEach(hits) { hit in
                    if let conversation = store.history.first(where: { $0.id == hit.conversation_id }) {
                        let preview = hit.archivePreview(conversationTitle: conversation.title)
                        let professional = preview.tianjiID != nil
                        let canOpen = store.chat.canOpenMemory(hit)
                        GuiguiChatDestinationButton(conversationID: conversation.id, needsConfirmation: needsConfirmation) {
                            open(conversation, tianji: preview.tianjiID)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(verbatim: preview.summary)
                                    .font(GuiguiType.text(.body))
                                    .lineLimit(professional ? nil : 3)
                                    .foregroundStyle(.primary)
                                if professional {
                                    Label {
                                        Text("详细推演").font(GuiguiType.text(.subheadline, emphasis: true))
                                    } icon: {
                                        Image(systemName: "sparkle").font(.subheadline.weight(.medium))
                                    }
                                }
                                Text((hit.role == "user" ? "我" : "精灵回复") + " · " + conversation.title)
                                    .font(GuiguiType.text(.footnote))
                                    .foregroundStyle(canOpen ? GuiguiStyle.secondary : Color.secondary).lineLimit(1)
                            }
                        }
                        .disabled(!canOpen)
                        .accessibilityIdentifier("memory.hit." + hit.id)
                    }
                }
            }
        }
        .guiguiListBackground()
        .guiguiInlineTitle("全部记忆")
        .searchable(text: $search, prompt: Text("搜索所有对话内容")
            .font(GuiguiType.text(.body)).foregroundColor(GuiguiStyle.secondary))
        .task(id: search) {
            let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
            loading = true; issue = nil
            if q.isEmpty {
                await store.loadHistory()
                guard !Task.isCancelled else { return }
                hits = []; loading = false; return
            }
            do {
                try await Task.sleep(for: .milliseconds(240))
                if store.history.isEmpty { await store.loadHistory() }
                let found = try await store.searchMemory(q)
                try Task.checkCancellation()
                hits = found; loading = false
            } catch is CancellationError { }
            catch { if !Task.isCancelled { issue = error.localizedDescription; loading = false } }
        }
        .confirmationDialog("永久删除这段对话和记忆？",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible, presenting: deleting) { conversation in
                Button("删除这段对话和记忆", role: .destructive) {
                    Task {
                        do { try await store.deleteMemory(conversation); hits.removeAll { $0.conversation_id == conversation.id } }
                        catch { issue = error.localizedDescription }
                    }
                }
                Button("取消", role: .cancel) { }
        } message: { conversation in
            Text("“" + conversation.title + "”里的消息会从本账号的对话记录和记忆中移除，无法恢复。")
        }
    }

    private func open(_ conversation: GuiguiConversation, tianji: String? = nil) {
        Task {
            await store.chat.open(conversation, store: store, targetAnswer: tianji)
            guard store.thread?.id == conversation.id else { return }
            if let tianji, !store.chat.openTianji(tianji) {
                issue = "未找到这条天机回答，请刷新后再试。"
                return
            }
            openChat()
        }
    }
}

private struct GuiguiActionPackView: View {
    @ObservedObject private var pack = GuiguiActionPack.shared
    @EnvironmentObject private var character: GuiguiCharacterController
    @State private var confirmRemoval = false

    private func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    var body: some View {
        List {
            GuiguiLegacyCharacterView(controller: character)
                .frame(width: 132, height: 142).frame(maxWidth: .infinity)
                .listRowBackground(GuiguiStyle.stage)
            Section {
                LabeledContent("当前可用") {
                    Text("\(pack.availableIDs.count) 个动作").foregroundStyle(GuiguiStyle.secondary)
                }
                .font(GuiguiType.text(.body).monospacedDigit())
                .accessibilityIdentifier("actions.count")
            } footer: {
                Text("轻点上方角色，预览下一个动作。动作包只在此页使用，不影响小精灵。")
                    .font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
            }
            Section {
                if pack.isDownloading || (pack.downloaded > 0 && !pack.isInstalled) {
                    VStack(alignment: .leading, spacing: 9) {
                        ProgressView(value: Double(pack.downloaded), total: Double(pack.totalSize))
                        Text("\(size(pack.downloaded)) / \(size(pack.totalSize))")
                            .font(GuiguiType.text(.footnote).monospacedDigit()).foregroundStyle(GuiguiStyle.secondary)
                    }
                }
                if pack.isDownloading {
                    Button("暂停下载") { pack.pause() }.font(GuiguiType.text(.body))
                        .accessibilityIdentifier("actions.pause")
                } else if !pack.isInstalled {
                    Button {
                        pack.start()
                    } label: {
                        Label {
                            Text(pack.downloaded == 0 ? "下载完整动作包" : "继续下载")
                                .font(GuiguiType.text(.body))
                        } icon: { Image(systemName: "arrow.down.circle").font(.body) }
                    }.accessibilityIdentifier("actions.download")
                } else {
                    Label {
                        Text("完整动作包已下载").font(GuiguiType.text(.body))
                    } icon: { Image(systemName: "checkmark.circle").font(.body) }
                    .accessibilityIdentifier("actions.installed")
                }
                if let issue = pack.issue { Text(issue).font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary) }
                if !pack.isDownloading && pack.downloaded > 0 {
                    Button(pack.isInstalled ? "移除完整动作包" : "清除已下载内容", role: .destructive) {
                        confirmRemoval = true
                    }.font(GuiguiType.text(.body)).accessibilityIdentifier("actions.remove")
                }
            } header: {
                Text("完整动作包 · \(pack.totalCount) 个动作")
                    .font(GuiguiType.text(.footnote, emphasis: true)).foregroundStyle(GuiguiStyle.secondary)
            } footer: {
                Text(pack.isInstalled ? "占用 \(size(pack.downloaded))。移除后保留 10 个内置动作。"
                     : "还需下载 \(size(pack.totalSize - pack.downloaded))，建议连接无线局域网。下载完成后可离线使用。")
                    .font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
            }
        }
        .guiguiListBackground()
        .guiguiInlineTitle("经典动作包")
        .confirmationDialog("移除下载的动作？", isPresented: $confirmRemoval, titleVisibility: .visible) {
            Button("移除下载内容", role: .destructive) { pack.remove() }
            Button("取消", role: .cancel) {}
        } message: { Text("仍可使用 10 个内置动作，之后可以重新下载。") }
    }
}
