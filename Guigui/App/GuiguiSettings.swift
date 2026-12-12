import SwiftUI
import CoreLocation
import UIKit

private extension View {
    func guiguiListBackground() -> some View {
        self.scrollContentBackground(.hidden)
            .background(GuiguiStyle.stage.ignoresSafeArea())
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(GuiguiStyle.stage, for: .navigationBar)
    }
}

struct GuiguiHistory: View {
    @EnvironmentObject var store: GuiguiStore
    @Environment(\.dismiss) private var dismiss
    @State private var loading = true

    var body: some View {
        NavigationStack {
            List {
                Button {
                    store.startNew(); dismiss()
                } label: { Label("新对话", systemImage: "square.and.pencil") }.disabled(store.sending).accessibilityIdentifier("history.new")
                if loading { ProgressView().frame(maxWidth: .infinity) }
                else if store.history.isEmpty { Text("暂无对话").foregroundStyle(.secondary) }
                ForEach(store.history) { conversation in
                    Button {
                        Task {
                            await store.open(conversation)
                            if store.thread?.id == conversation.id { dismiss() }
                        }
                    } label: {
                        HStack {
                            Text(conversation.title.isEmpty ? "对话" : conversation.title).lineLimit(2)
                            Spacer()
                            if store.thread?.id == conversation.id { Image(systemName: "checkmark").font(.caption) }
                        }
                    }.disabled(store.sending || store.loadingMessages).accessibilityIdentifier("history.open." + conversation.id)
                }
            }
            .guiguiListBackground()
            .navigationTitle("对话记录")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .task { await store.loadHistory(); loading = false }
            .refreshable { await store.loadHistory() }
        }
    }
}

struct GuiguiSettings: View {
    @ObservedObject var island: GuiguiIslandController
    var enterManagement: (() -> Void)? = nil
    @EnvironmentObject var character: GuiguiCharacterController
    @EnvironmentObject var store: GuiguiStore
    @Environment(\.dismiss) private var dismiss
    @State private var loggingOut = false
    @State private var changingConsent = false
    @State private var issue: String?
    var body: some View {
        NavigationStack {
            List {
                if store.session?.role == "admin", let enterManagement {
                    Section {
                        Button(action: enterManagement) {
                            Label("进入管理模式", systemImage: "person.2")
                        }.accessibilityIdentifier("settings.admin")
                    }
                }
                if enterManagement != nil {
                    GuiguiCharacterView(controller: character)
                        .frame(width: 96, height: 103).frame(maxWidth: .infinity)
                        .listRowBackground(GuiguiStyle.stage)
                    Section {
                        NavigationLink("生辰资料") { GuiguiProfileEditor(initial: store.profile) }
                            .disabled(!store.profileLoaded).accessibilityIdentifier("settings.profile")
                        NavigationLink("此刻喜用") { GuiguiFavorable() }
                            .accessibilityIdentifier("settings.favorable")
                        NavigationLink("全部记忆") { GuiguiArchive { dismiss() } }.accessibilityIdentifier("settings.memory")
                        Toggle("点按触感", isOn: Binding(get: { store.hapticsEnabled }, set: { store.chooseHaptics($0) }))
                            .tint(GuiguiStyle.switchOn).accessibilityIdentifier("settings.haptics")
                        Toggle("灵动岛与锁屏显示喜用", isOn: Binding(get: { store.islandEnabled }, set: { store.chooseIsland($0) }))
                            .tint(GuiguiStyle.switchOn).accessibilityIdentifier("settings.island")
                        if store.islandEnabled, let status = island.status {
                            Text(status).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    LabeledContent("账号", value: store.session?.username ?? "")
                        .accessibilityElement(children: .combine).accessibilityLabel("账号")
                        .accessibilityValue(store.session?.username ?? "").accessibilityIdentifier("settings.account")
                    if let phone = store.session?.phone { LabeledContent("手机号", value: phone) }
                    NavigationLink("修改密码") { GuiguiPassword() }
                    Button("退出登录", role: .destructive) {
                        loggingOut = true
                        Task {
                            defer { loggingOut = false }
                            do { try await store.logout() } catch { issue = error.localizedDescription }
                        }
                    }.disabled(loggingOut).accessibilityIdentifier("settings.logout")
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
                        })).disabled(changingConsent).tint(GuiguiStyle.switchOn)
                            .accessibilityIdentifier("settings.analytics")
                    } else {
                        Button("读取互动统计设置") { Task { await store.refreshUsageConsent() } }
                    }
                }
                if store.session?.role == "user" {
                    Section { NavigationLink("注销账号") { GuiguiDeleteAccount() }.accessibilityIdentifier("settings.delete") }
                }
                if let issue { Text(issue).foregroundStyle(.red).font(.footnote) }
            }
            .guiguiListBackground()
            .navigationTitle("设置")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .task {
                await store.refreshUsageConsent()
                if !store.profileLoaded { await store.loadProfile() }
            }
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
                LabeledContent("当前账号", value: store.session?.username ?? "")
                SecureField("输入当前密码", text: $password)
                    .textContentType(.password).focused($focused).onSubmit { focused = false }
                    .accessibilityIdentifier("delete.password")
            }
            if let issue { Text(issue).foregroundStyle(.red) }
            Button("注销我的账号", role: .destructive) {
                focused = false; confirming = true
            }.disabled(password.isEmpty || deleting).accessibilityIdentifier("delete.submit")
            if deleting { ProgressView() }
        }
        .guiguiListBackground().navigationTitle("注销账号").navigationBarTitleDisplayMode(.inline)
        .alert("永久注销这个账号？", isPresented: $confirming) {
            Button("取消", role: .cancel) {}
            Button("确认永久注销", role: .destructive) {
                deleting = true; issue = nil
                Task {
                    defer { deleting = false }
                    do { try await store.deleteAccount(password: password) }
                    catch { issue = error.localizedDescription }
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
        .navigationTitle("此刻喜用").navigationBarTitleDisplayMode(.inline)
        .refreshable { await store.refreshAnalysis() }
    }

    private func readings(in viewport: CGRect) -> some View {
        List {
            if let chart = store.chart {
                Section("出生四柱") {
                    Text([chart.year, chart.month, chart.day, chart.hour ?? "时柱未知"].joined(separator: "　"))
                    if let note = chart.note, !note.isEmpty { Text(note).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            Section("此刻喜用") {
                if !store.profileLoaded || store.analysisBusy { ProgressView() }
                else if store.profile == nil {
                    NavigationLink("填写生辰资料") { GuiguiProfileEditor(initial: nil) }
                } else if store.profile?.hour_known == false {
                    Text("出生时辰未知，现有资料无法确定完整四柱的喜用。")
                } else if let issue = store.analysisError {
                    Text(issue)
                    Button("重试") { Task { await store.refreshAnalysis() } }
                } else if let now = store.analysis?.current {
                    GuiguiReadingDetails(reading: now, scope: "current", viewport: viewport) {
                        if let username = store.session?.username {
                            NotificationCenter.default.post(name: .guiguiDidSeeCurrentFavorable, object: username)
                        }
                    }
                } else {
                    Text(store.analysis?.message ?? "当前资料不足，尚无法确定此刻喜用。")
                }
            }
            if let natal = store.analysis?.natal {
                Section("本命喜用") {
                    GuiguiReadingDetails(reading: natal, scope: "natal")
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
        let label = Text(value).font(prominent ? .title3 : .body)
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
                        Text("可选方案 \(index + 1)").font(.footnote).foregroundStyle(.secondary)
                    }
                    visibleValue(option.elements.joined(separator: "、"), prominent: true)
                    if !option.primary.isEmpty { Text("主用　" + option.primary.joined(separator: "、")).font(.footnote) }
                    if !option.secondary.isEmpty { Text("辅助　" + option.secondary.joined(separator: "、")).font(.footnote) }
                }
            }
        } else { visibleValue(GuiguiFavorable.compact(reading), prominent: false) }
        if !reading.explanation.isEmpty { Text(reading.explanation).font(.callout) }
        if let at = reading.at, let date = ISO8601DateFormatter().date(from: at) {
            Text(date.formatted(date: .abbreviated, time: .shortened)).font(.footnote).foregroundStyle(.secondary)
        }
        if !reading.citations.isEmpty { GuiguiCitations(citations: reading.citations) }
        if let directions = reading.directions, !directions.isEmpty {
            DisclosureGroup("五行方向榜") {
                Text("每组五行一起试算，按配伍条件和增益排序。")
                    .font(.footnote).foregroundStyle(.secondary)
                ForEach(Array(directions.enumerated()), id: \.offset) { _, row in
                    let title = row.pure ? row.displayName : row.displayName + "（未满足配伍条件）"
                    rankRow(rank: row.rank, title: title, score: row.V)
                }
            }
            .accessibilityIdentifier("favorable." + scope + ".directions")
        }
        if let actions = reading.actions, !actions.isEmpty {
            DisclosureGroup("单动作榜") {
                Text("每次加入一项干支，比较它带来的增益。")
                    .font(.footnote).foregroundStyle(.secondary)
                if let base = reading.baseline {
                    Text("本盘取法　以" + base.primary_god + "为尊，以" + base.secondary_god + "为佐。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(Array(actions.enumerated()), id: \.offset) { _, row in
                    rankRow(rank: row.rank, title: row.name, score: row.delta_J)
                }
            }
            .accessibilityIdentifier("favorable." + scope + ".actions")
        }
    }

    private func rankRow(rank: Int, title: String, score: String) -> some View {
        let value = Double(score).flatMap { $0.isFinite ? $0 : nil }
        return HStack(alignment: .firstTextBaseline) {
            Text("第\(rank)名").font(.footnote).foregroundStyle(.secondary)
            Text(title)
            Spacer(minLength: 8)
            if let value {
                Text(value.formatted(.number.precision(.significantDigits(1...5))) + " 分")
                    .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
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
            SecureField("原密码", text: $old).textContentType(.password)
            SecureField("新密码", text: $new).textContentType(.newPassword)
            SecureField("确认新密码", text: $confirmation).textContentType(.newPassword)
            if let issue { Text(issue).foregroundStyle(.red) }
            Button("保存并重新登录") {
                guard !busy else { return }
                if new != confirmation { issue = "两次输入的新密码不同。"; return }
                busy = true; issue = nil
                Task {
                    defer { busy = false }
                    do { try await store.changePassword(old: old, new: new) } catch { issue = error.localizedDescription }
                }
            }.disabled(busy || old.isEmpty || new.isEmpty || confirmation.isEmpty)
        }.guiguiListBackground()
        .navigationTitle("修改密码").navigationBarTitleDisplayMode(.inline)
    }
}

struct GuiguiProfileEditor: View {
    @EnvironmentObject var store: GuiguiStore
    @Environment(\.dismiss) private var dismiss
    private enum Field: Hashable { case date, city, zone, longitude, general }
    @State private var form: GuiguiProfile
    @State private var selectZone = false
    @State private var selectCity = false
    @State private var issue: String?
    @State private var issueField: Field?
    @FocusState private var inputFocus: Field?
    @AccessibilityFocusState private var errorFocus: Field?
    @State private var busy = false
    @State private var longitudeText: String
    @State private var findingLongitude = false
    @State private var longitudeIssue: String?
    @State private var dateConfirmed: Bool
    private let newProfile: Bool

    init(initial: GuiguiProfile?) {
        newProfile = initial == nil
        _dateConfirmed = State(initialValue: initial != nil)
        _form = State(initialValue: initial ?? GuiguiProfile())
        _longitudeText = State(initialValue: initial?.birth_longitude.map { String($0) } ?? "")
    }

    private func clearIssue(_ field: Field) {
        if issueField == field { issue = nil; issueField = nil }
    }

    private func confirmDate() {
        dateConfirmed = true
        clearIssue(.date)
    }

    private func datePart(_ key: WritableKeyPath<GuiguiProfile, Int>) -> Binding<Int> {
        Binding(get: { form[keyPath: key] }, set: { form[keyPath: key] = $0; confirmDate() })
    }

    @ViewBuilder private func feedback(_ field: Field) -> some View {
        if issueField == field, let issue {
            Label(issue, systemImage: "exclamationmark.circle")
                .foregroundStyle(.red).font(.footnote)
                .accessibilityElement(children: .combine)
                .accessibilityFocused($errorFocus, equals: field)
                .accessibilityIdentifier("profile.error." + String(describing: field))
                .id(field)
        }
    }

    private func report(_ field: Field, _ text: String, _ proxy: ScrollViewProxy) {
        issueField = field
        issue = text
        inputFocus = field == .city || field == .longitude ? field : nil
        Task { @MainActor in
            await Task.yield()
            guard issueField == field, issue == text else { return }
            proxy.scrollTo(field, anchor: .center)
            errorFocus = field
            UIAccessibility.post(notification: .announcement, argument: text)
        }
    }

    private func save(_ proxy: ScrollViewProxy) {
        guard !busy else { return }
        guard dateConfirmed else { report(.date, "请选择出生日期，或确认使用当前日期。", proxy); return }
        guard !form.birthplace.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            report(.city, "请填写出生城市。", proxy); return
        }
        guard let zone = form.birth_timezone, TimeZone(identifier: zone) != nil else {
            report(.zone, "请选择出生地对应的时区。", proxy); return
        }
        let entry = longitudeText.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "，", with: ".")
            .replacingOccurrences(of: ",", with: ".")
        var draft = form
        if !entry.isEmpty {
            guard let value = Double(entry), value.isFinite, (-180...180).contains(value) else {
                report(.longitude, "经度须在 −180° 到 180° 之间，西经填负数。", proxy); return
            }
            draft.birth_longitude = value
        } else { draft.birth_longitude = nil }
        if draft.hour_known { draft.hour = draft.hour ?? 12; draft.minute = draft.minute ?? 0 }
        issue = nil; issueField = nil; inputFocus = nil; busy = true
        Task { @MainActor in
            defer { busy = false }
            do { try await store.saveProfile(draft); GuiguiUsage.shared.record("birth.edit"); dismiss() }
            catch is CancellationError { }
            catch let error as BirthCalendarError { report(.date, error.localizedDescription, proxy) }
            catch { report(.general, error.localizedDescription, proxy) }
        }
    }

    @MainActor private func findLongitude() async {
        let place = form.birthplace.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !place.isEmpty, !findingLongitude else { return }
        longitudeIssue = nil
        findingLongitude = true
        defer { findingLongitude = false }
        do {
            let matches = try await CLGeocoder().geocodeAddressString(place)
            guard form.birthplace.trimmingCharacters(in: .whitespacesAndNewlines) == place else { return }
            let candidates = matches.filter { result in
                result.location != nil && (form.birth_timezone == nil || result.timeZone == nil ||
                    result.timeZone?.identifier == form.birth_timezone)
            }
            guard candidates.count == 1, let match = candidates.first, let point = match.location else {
                longitudeIssue = "请补充省市区，或直接填写出生地经度。"
                return
            }
            longitudeText = String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), point.coordinate.longitude)
            if form.birth_timezone == nil { form.birth_timezone = match.timeZone?.identifier }
        } catch {
            if form.birthplace.trimmingCharacters(in: .whitespacesAndNewlines) == place {
                longitudeIssue = "暂未查到地点，可以直接填写经度。"
            }
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            profileForm
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button { save(proxy) } label: {
                            if busy { ProgressView() } else { Text("保存") }
                        }.disabled(busy).accessibilityIdentifier("profile.save")
                    }
                }
        }
        .navigationTitle("生辰资料").navigationBarTitleDisplayMode(.inline)
    }

    private var profileForm: some View {
        Form {
            if issueField == .general { Section { feedback(.general) } }
            Section("出生日期") {
                Picker("历法", selection: $form.calendar) {
                    Text("公历").tag("solar"); Text("农历").tag("lunar")
                }.pickerStyle(.segmented).accessibilityIdentifier("profile.calendar")
                HStack(spacing: 4) {
                    Picker("年", selection: datePart(\.year)) {
                        ForEach((1901...Calendar.current.component(.year, from: Date())).reversed(), id: \.self) { Text("\(String($0)) 年").tag($0) }
                    }
                    Picker("月", selection: datePart(\.month)) {
                        ForEach(1...12, id: \.self) { Text("\($0) 月").tag($0) }
                    }
                    Picker("日", selection: datePart(\.day)) {
                        ForEach(1...(form.calendar == "lunar" ? 30 : 31), id: \.self) { Text("\($0) 日").tag($0) }
                    }
                }.pickerStyle(.menu).labelsHidden()
                if form.calendar == "lunar" { Toggle("闰月", isOn: $form.leap_month).tint(GuiguiStyle.switchOn) }
                if newProfile && !dateConfirmed {
                    let kind = form.calendar == "solar" ? "公历" : (form.leap_month ? "农历闰月" : "农历")
                    Button("确认使用\(kind) \(String(form.year)) 年 \(form.month) 月 \(form.day) 日", action: confirmDate)
                        .accessibilityIdentifier("profile.confirmDate")
                }
                feedback(.date)
            }
            Section("出生时间") {
                Toggle("知道出生时辰", isOn: $form.hour_known).tint(GuiguiStyle.switchOn).accessibilityIdentifier("profile.hourKnown")
                if form.hour_known {
                    HStack {
                        Picker("时", selection: Binding(get: { form.hour ?? 12 }, set: { form.hour = $0 })) {
                            ForEach(0..<24, id: \.self) { Text(String(format: "%02d 时", $0)).tag($0) }
                        }
                        Picker("分", selection: Binding(get: { form.minute ?? 0 }, set: { form.minute = $0 })) {
                            ForEach(0..<60, id: \.self) { Text(String(format: "%02d 分", $0)).tag($0) }
                        }
                    }.pickerStyle(.menu).labelsHidden()
                } else {
                    Text("分析会注明时柱未知。").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section("出生地") {
                TextField("出生城市", text: $form.birthplace).accessibilityIdentifier("profile.city")
                    .focused($inputFocus, equals: .city)
                    .onChange(of: form.birthplace) { _, city in
                        if !city.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { clearIssue(.city) }
                        longitudeText = ""; longitudeIssue = nil
                        if let known = GuiguiBirthplace.city(city) { form.birth_timezone = known.zone }
                        else if GuiguiBirthplace.offlineLongitude(city, zone: "Asia/Shanghai") != nil { form.birth_timezone = "Asia/Shanghai" }
                        else if !city.isEmpty { form.birth_timezone = nil }
                    }
                feedback(.city)
                Button("选择常用城市") { selectCity = true }.accessibilityIdentifier("profile.cities")
                    .sheet(isPresented: $selectCity) {
                        NavigationStack {
                            List(GuiguiBirthplace.cities, id: \.name) { city, zone, _ in
                                Button(city) { form.birthplace = city; form.birth_timezone = zone; selectCity = false }
                            }
                            .guiguiListBackground()
                            .navigationTitle("出生城市").navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) { Button("取消") { selectCity = false } }
                            }
                        }
                    }
                Button { selectZone = true } label: {
                    LabeledContent("出生时区", value: form.birth_timezone ?? "请选择")
                }.sheet(isPresented: $selectZone) {
                    GuiguiZonePicker { selected in form.birth_timezone = selected; clearIssue(.zone); selectZone = false }
                }
                feedback(.zone)
                let automatic = GuiguiBirthplace.referenceLongitude(form.birthplace, zone: form.birth_timezone ?? "")
                HStack {
                    Text("出生地经度")
                    TextField(automatic.map { String(format: "%.2f°（城市中心）", $0) } ?? "可选，东正西负", text: $longitudeText)
                        .multilineTextAlignment(.trailing).keyboardType(.numbersAndPunctuation)
                        .accessibilityIdentifier("profile.longitude")
                        .focused($inputFocus, equals: .longitude)
                        .onChange(of: longitudeText) { _, _ in clearIssue(.longitude) }
                }
                feedback(.longitude)
                if automatic == nil {
                    Button(findingLongitude ? "正在查找…" : "按地名查经度") { Task { await findLongitude() } }
                        .disabled(findingLongitude || form.birthplace.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let longitudeIssue { Text(longitudeIssue).font(.footnote).foregroundStyle(GuiguiStyle.secondary) }
            }
            Section("排运性别") {
                Picker("排运性别", selection: $form.gender) {
                    Text("未填").tag(""); Text("男").tag("male"); Text("女").tag("female")
                }.pickerStyle(.segmented).accessibilityIdentifier("profile.gender")
            }
        }
        .guiguiListBackground()
        .onChange(of: form.calendar) { _, kind in
            if newProfile { dateConfirmed = false }
            clearIssue(.date)
            if kind == "solar" { form.leap_month = false }
            else { form.day = min(30, form.day) }
        }
    }
}

private struct GuiguiZonePicker: View {
    let select: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    private var zones: [String] {
        TimeZone.knownTimeZoneIdentifiers.filter {
            search.isEmpty || $0.localizedCaseInsensitiveContains(search)
                || (TimeZone(identifier: $0)?.localizedName(for: .generic, locale: .current)?.localizedCaseInsensitiveContains(search) ?? false)
        }
    }
    var body: some View {
        NavigationStack {
            List(zones, id: \.self) { zone in
                Button { select(zone) } label: {
                    VStack(alignment: .leading) {
                        Text(TimeZone(identifier: zone)?.localizedName(for: .generic, locale: .current) ?? zone)
                        Text(zone).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .searchable(text: $search, prompt: "搜索城市或时区")
            .guiguiListBackground()
            .navigationTitle("出生时区").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
}

private struct GuiguiArchive: View {
    @EnvironmentObject var store: GuiguiStore
    let openChat: () -> Void
    @State private var search = ""
    @State private var hits: [GuiguiMemoryItem] = []
    @State private var loading = true
    @State private var deleting: GuiguiConversation?
    @State private var issue: String?

    var body: some View {
        List {
            if let issue { Text(issue).font(.footnote).foregroundStyle(.red) }
            if loading { ProgressView().frame(maxWidth: .infinity) }
            else if search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if store.history.isEmpty { Text("暂无记忆").foregroundStyle(.secondary) }
                ForEach(store.history) { conversation in
                    Button { open(conversation) } label: {
                        Text(conversation.title).lineLimit(2)
                    }
                    .swipeActions(allowsFullSwipe: false) {
                        Button("删除", role: .destructive) { deleting = conversation }
                    }
                    .contextMenu { Button("删除这段对话和记忆", role: .destructive) { deleting = conversation } }
                }
            } else {
                if hits.isEmpty { Text("未找到匹配的记忆").foregroundStyle(.secondary) }
                ForEach(hits) { hit in
                    if let conversation = store.history.first(where: { $0.id == hit.conversation_id }) {
                        Button { open(conversation) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(hit.content).lineLimit(3).foregroundStyle(GuiguiStyle.ivory)
                                Text((hit.role == "user" ? "我" : "癸癸") + " · " + conversation.title)
                                    .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }.accessibilityIdentifier("memory.hit." + hit.id)
                    }
                }
            }
        }
        .guiguiListBackground()
        .navigationTitle("全部记忆").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "搜索所有对话内容")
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

    private func open(_ conversation: GuiguiConversation) {
        Task {
            await store.open(conversation)
            if store.thread?.id == conversation.id { openChat() }
        }
    }
}
