import SwiftUI
import UIKit

struct GuiguiBirthWindow: View {
    let onBack: (() -> Void)?
    let onChat: () -> Void
    let onEdit: () -> Void
    let onAsk: ((String) -> Void)?

    @EnvironmentObject private var store: GuiguiStore
    @EnvironmentObject private var character: GuiguiCharacterController
    @State private var page: Page
    @State private var showsDayMaster: Bool
    @AccessibilityFocusState private var dayMasterFocused: Bool

    private enum Page: String, CaseIterable {
        case info = "基本信息"
        case pillars = "基本排盘"

        var identifier: String { self == .info ? "birth.info" : "birth.pillars" }
    }

    init(onBack: (() -> Void)? = nil, onChat: @escaping () -> Void, onEdit: @escaping () -> Void,
         opensDayMaster: Bool = false, onAsk: ((String) -> Void)? = nil) {
        self.onBack = onBack
        self.onChat = onChat
        self.onEdit = onEdit
        self.onAsk = onAsk
        _page = State(initialValue: opensDayMaster ? .pillars : .info)
        _showsDayMaster = State(initialValue: opensDayMaster)
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                navigation
                tabs
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            if !store.profileLoaded {
                                if let issue = store.profileLoadIssue {
                                    messageState(issue, action: "重新载入") {
                                        Task { await store.loadBirthDetails() }
                                    }
                                } else {
                                    Text("正在读取生辰资料…").font(GuiguiType.text(.body)).foregroundStyle(GuiguiStyle.secondary)
                                }
                            } else if store.canDisplayChart, let profile = store.profile {
                                if let details = store.birthDetails {
                                    profileHeader(profile, details.overview)
                                    if page == .info {
                                        overview(details, profile: profile)
                                    } else {
                                        if showsDayMaster, let day = details.pillars[2] {
                                            dayMasterReading(day, month: details.pillars[1])
                                                .id("birth.dayMaster.reading")
                                                .onAppear {
                                                    Task { @MainActor in
                                                        await Task.yield()
                                                        proxy.scrollTo("birth.dayMaster.reading", anchor: .top)
                                                        dayMasterFocused = true
                                                    }
                                                }
                                        }
                                        BirthPillarTable(pillars: details.pillars,
                                                         availableWidth: max(0, min(geometry.size.width, 640) - 36),
                                                         onDayMaster: {
                                            if showsDayMaster {
                                                proxy.scrollTo("birth.dayMaster.reading", anchor: .top)
                                                dayMasterFocused = true
                                            } else { showsDayMaster = true }
                                        })
                                        characterLink
                                    }
                                } else if let issue = store.birthDetailsIssue {
                                    messageState(issue, action: "重新排盘") { Task { await store.loadBirthDetails() } }
                                } else {
                                    Text("正在整理命盘…").font(GuiguiType.text(.body)).foregroundStyle(GuiguiStyle.secondary)
                                }
                            } else {
                                messageState(store.needsBirthInfo, action: "填写生辰资料", perform: onEdit)
                                characterLink
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18)
                        .frame(maxWidth: 640)
                        .padding(.top, 25)
                        .padding(.bottom, 30)
                        .frame(maxWidth: .infinity)
                    }
                    .id(page)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .background(GuiguiStyle.stage.ignoresSafeArea())
        .foregroundStyle(GuiguiStyle.ivory)
        .task(id: store.profile) {
            await store.loadBirthDetails()
        }
    }

    private func dayMasterReading(_ day: GuiguiBirthPillar, month: GuiguiBirthPillar?) -> some View {
        let dayName = day.stem + day.stemElement
        let polarity = ["甲", "丙", "戊", "庚", "壬"].contains(day.stem) ? "阳" : "阴"
        let explanation = "日主是你出生日的天干。你的日干是\(day.stem)，属\(polarity)\(day.stemElement)。排盘以它为参照，判断其他干支对应哪些十神。"
        let question = "我的日主是\(dayName)，请结合我的月柱，讲讲这张命盘可以怎样从日主开始读。"
        return VStack(alignment: .leading, spacing: 10) {
            Text("日主 · " + dayName).font(GuiguiType.text(.title3, emphasis: true))
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($dayMasterFocused)
                .accessibilityIdentifier("birth.dayMaster.title")
            Text(explanation)
            if let month, !month.mainStar.isEmpty {
                Text("月干\(month.stem)\(month.stemElement)对\(dayName)的十神是\(month.mainStar)。可以在下表月柱的「主星」一行找到。")
                    .foregroundStyle(GuiguiStyle.secondary)
            }
            if !store.canReadBirth {
                Button("补全经度后问\(store.spiritName)", action: onEdit).font(GuiguiType.text(.body)).frame(minHeight: 44)
            } else if let onAsk {
                Button {
                    onAsk(question)
                } label: {
                    Label {
                        Text("问\(store.spiritName)").font(GuiguiType.text(.headline, emphasis: true))
                    } icon: {
                        Image(systemName: "bubble.left").font(.headline)
                    }
                    .frame(minHeight: 44)
                }
                .disabled(store.sending || store.loadingMessages)
                .accessibilityIdentifier("birth.dayMaster.ask")
            }
        }
        .font(GuiguiType.text(.body))
        .fixedSize(horizontal: false, vertical: true)
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GuiguiStyle.ivory.opacity(0.065), in: RoundedRectangle(cornerRadius: 13))
    }

    private var navigation: some View {
        HStack {
            Button("返回", action: onBack ?? onChat)
                .font(GuiguiType.text(.body))
                .foregroundStyle(GuiguiStyle.secondary)
                .accessibilityLabel(onBack == nil ? "返回聊天" : "返回首页")
            Spacer()
            Text("我的命盘").font(GuiguiType.text(.headline, emphasis: true)).accessibilityAddTraits(.isHeader)
            Spacer()
            Button("编辑", action: onEdit)
                .font(GuiguiType.text(.body))
                .accessibilityLabel("编辑生辰资料")
                .accessibilityIdentifier("birth.edit")
                .disabled(!store.profileLoaded)
        }
        .buttonStyle(.plain)
        .frame(minHeight: 44)
        .padding(.horizontal, 22)
    }

    private var tabs: some View {
        HStack(spacing: 26) {
            ForEach(Page.allCases, id: \.self) { item in
                let selected = page == item
                Button { page = item } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(item.rawValue)
                            .font(GuiguiType.text(.subheadline, emphasis: selected))
                            .foregroundStyle(selected ? GuiguiStyle.ivory : GuiguiStyle.secondary)
                        Rectangle().fill(selected ? GuiguiStyle.ivory : .clear).frame(height: 2)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.top, 12)
                    .frame(minHeight: 44, alignment: .bottom)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier(item.identifier)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .background(alignment: .bottom) { Rectangle().fill(BirthPalette.divider).frame(height: 1) }
    }

    private func profileHeader(_ profile: GuiguiProfile, _ info: GuiguiBirthOverview) -> some View {
        let gender = ["male": "男", "female": "女"][profile.gender] ?? "性别未填"
        let zodiac = info.zodiac.isEmpty ? "" : "生肖" + info.zodiac
        return VStack(alignment: .leading, spacing: 7) {
            Text(store.session?.username ?? "我的命盘")
                .font(GuiguiType.text(.largeTitle, emphasis: true))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text([zodiac, gender, info.age, info.nominalAge].filter { !$0.isEmpty }.joined(separator: "  ·  "))
                .font(GuiguiType.text(.subheadline))
                .foregroundStyle(GuiguiStyle.secondary)
            if page == .pillars {
                VStack(alignment: .leading, spacing: 3) {
                    Text("公历  " + info.solar)
                    BirthPalette.notation("农历  " + [info.lunar, info.designation].filter { !$0.isEmpty }.joined(separator: "  "))
                }
                .font(GuiguiType.text(.footnote))
                .foregroundStyle(GuiguiStyle.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            if !profile.hour_known {
                Text("出生时辰未填，三柱按当日白天列示。若生于交节前后或晚子时，排盘可能有变。")
                    .font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
                    .accessibilityIdentifier("birth.unknownHour")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func overview(_ details: GuiguiBirthDetails, profile: GuiguiProfile) -> some View {
        let info = details.overview
        BirthLedger(title: "出生资料", entries: [
            .init("公历", info.solar),
            .init("农历", [info.lunar, info.designation].filter { !$0.isEmpty }.joined(separator: "  "), colorNotation: true),
            .init("真太阳时", details.trueSolar),
            .init("出生地区", profile.birthplace),
            .init("出生时区", profile.birth_timezone ?? "Asia/Shanghai")
        ], note: "四柱按出生地钟表时间排，真太阳时按经度和均时差换算。")
        BirthLedger(title: "节气与星宿", entries: [
            .init("人元司令分野", info.commander, colorNotation: true),
            .init("出生节气", info.termInterval),
            .init("前一节", details.previousTerm),
            .init("后一节", details.nextTerm),
            .init("星座", info.constellation),
            .init("星宿", info.mansion)
        ])
        BirthLedger(title: "胎元与宫位", entries: [
            .init("胎元", info.fetalOrigin, colorNotation: true),
            .init("空亡", info.voidBranches, colorNotation: true),
            .init("命宫", info.lifePalace, colorNotation: true),
            .init("胎息", info.fetalBreath, colorNotation: true),
            .init("身宫", info.bodyPalace, colorNotation: true),
            .init("命卦", info.lifeGua)
        ])
        VStack(alignment: .leading, spacing: 8) {
            characterLink
            BirthLedger(entries: [
                .init("日主属性", details.dayMaster, colorNotation: true),
                .init("阴阳参考", details.yinYang),
                .init("旺衰参考", details.strength, colorNotation: true),
                .init("格局参考", details.pattern, colorNotation: true)
            ])
        }
    }

    private var characterLink: some View {
        HStack(spacing: 13) {
            Button {
                if character.hapticsEnabled { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                character.performTouch()
                onChat()
            } label: {
                ZStack {
                    Color.clear
                    GuiguiCharacterView(controller: character)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .frame(width: 78, height: 78)
                .contentShape(.interaction, Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(store.spiritName)，返回聊天")
            .accessibilityHint("轻点与\(store.spiritName)互动后回到聊天")
            .accessibilityIdentifier("birth.chat")
            Button("回到聊天", action: onChat)
                .buttonStyle(.plain)
                .font(GuiguiType.text(.headline, emphasis: true))
                .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func messageState(_ description: String, action: String, perform: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(description).font(GuiguiType.text(.body)).foregroundStyle(GuiguiStyle.secondary)
            Button(action, action: perform).font(GuiguiType.text(.headline, emphasis: true)).buttonStyle(.plain).frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Embedded below the sky. The store discards results from previous profiles and sessions.
struct ShapeNatalChartPanel: View {
    let summary: Bool
    @EnvironmentObject private var store: GuiguiStore
    @State private var width: CGFloat = 0
    @State private var retry = 0
    @State private var attemptedProfile = false

    private struct Request: Equatable {
        let user: String?
        let profile: GuiguiProfile?
        let retry: Int
    }

    var body: some View {
        VStack(alignment: .leading, spacing: summary ? 4 : 9) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("本命排盘").font(GuiguiType.font(18, emphasis: true)).tracking(1)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("shape.natal.chart.title")
                if let solar = store.birthDetails?.overview.solar, !solar.isEmpty, store.canDisplayChart {
                    Spacer(minLength: 0)
                    Text("公历  " + solar)
                        .font(GuiguiType.font(13).monospacedDigit()).foregroundStyle(ShapeInk.secondary)
                }
            }
            if !store.profileLoaded {
                if attemptedProfile, let issue = store.profileLoadIssue { failure(issue) }
                else { ProgressView("正在读取生辰资料").font(GuiguiType.text(.footnote)) }
            } else if store.canDisplayChart, let profile = store.profile {
                if let details = store.birthDetails {
                    if !profile.hour_known {
                        Text("出生时辰未填，时柱待定。").font(GuiguiType.text(.footnote)).foregroundStyle(ShapeInk.secondary)
                    }
                    BirthPillarTable(pillars: details.pillars, availableWidth: width, compact: true, summary: summary)
                        .accessibilityIdentifier("shape.natal.chart.table")
                } else if let issue = store.birthDetailsIssue {
                    failure(issue)
                } else {
                    ProgressView("正在整理命盘").font(GuiguiType.text(.footnote))
                }
            } else {
                Text("填写生辰资料后可查看本命排盘。")
                    .font(GuiguiType.text(.footnote)).foregroundStyle(ShapeInk.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
        .task(id: Request(user: store.session?.username, profile: store.profile, retry: retry)) {
            if store.birthDetails != nil { return }
            attemptedProfile = false
            await store.loadBirthDetails()
            if !Task.isCancelled { attemptedProfile = true }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shape.natal.chart")
    }

    private func failure(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(message).font(GuiguiType.text(.footnote)).foregroundStyle(ShapeInk.secondary)
            Button("重新载入排盘") { retry += 1 }
                .font(GuiguiType.text(.subheadline)).frame(minHeight: 44)
                .accessibilityIdentifier("shape.chart.retry")
        }
    }
}

enum BirthPalette {
    static let divider = GuiguiStyle.adaptive(Color(white: 0.83), Color(white: 0.19))
    private static let elements: [String: Color] = [
        "木": GuiguiStyle.adaptive(Color(red: 0.15, green: 0.39, blue: 0.27), Color(red: 0.48, green: 0.80, blue: 0.62)),
        "火": GuiguiStyle.adaptive(Color(red: 0.62, green: 0.22, blue: 0.18), Color(red: 0.97, green: 0.55, blue: 0.49)),
        "土": GuiguiStyle.adaptive(Color(red: 0.48, green: 0.30, blue: 0.20), Color(red: 0.80, green: 0.62, blue: 0.46)),
        "金": GuiguiStyle.adaptive(Color(red: 0.48, green: 0.36, blue: 0.09), Color(red: 0.94, green: 0.82, blue: 0.48)),
        "水": GuiguiStyle.adaptive(Color(red: 0.16, green: 0.34, blue: 0.53), Color(red: 0.53, green: 0.71, blue: 0.99))
    ]

    static func element(_ element: String) -> Color {
        elements[element] ?? GuiguiStyle.ivory
    }

    static let glyphElements: [Character: String] = {
        var map = [Character: String]()
        for (glyphs, name) in [("甲乙寅卯木", "木"), ("丙丁巳午火", "火"), ("戊己辰戌丑未土", "土"),
                              ("庚辛申酉金", "金"), ("壬癸亥子水", "水")] {
            for glyph in glyphs { map[glyph] = name }
        }
        return map
    }()

    static let branches = Set("子丑寅卯辰巳午未申酉戌亥")
    static let stems = Set("甲乙丙丁戊己庚辛壬癸")

    static func notation(_ value: String) -> Text {
        var text = AttributedString(value)
        let glyphs = Array(value)
        let indices = Array(text.characters.indices)
        for (offset, glyph) in glyphs.enumerated() {
            guard let element = glyphElements[glyph] else { continue }
            if branches.contains(glyph) {
                let before = offset > 0 ? glyphs[offset - 1] : " "
                let after = offset + 1 < glyphs.count ? glyphs[offset + 1] : " "
                // Distinguish a branch from ordinary prose such as “时辰未填” or “时干未详”.
                if (glyph == "辰" && before == "时") || (glyph == "未" && "填知详定".contains(after)) { continue }
                guard stems.contains(before) || branches.contains(before) || branches.contains(after)
                        || "年月日时".contains(after) || glyphs.count == 1 else { continue }
            }
            let index = indices[offset]
            text[index..<text.characters.index(after: index)].foregroundColor = Self.element(element)
        }
        return Text(text)
    }
}

private struct BirthEntry: Identifiable {
    let label: String
    let value: String
    let colorNotation: Bool
    var id: String { label }

    init(_ label: String, _ value: String, colorNotation: Bool = false) {
        self.label = label
        self.value = value.isEmpty ? "待定" : value
        self.colorNotation = colorNotation
    }
}

private struct BirthLedger: View {
    var title: String?
    let entries: [BirthEntry]
    var note: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var labelWidth: CGFloat = 98

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title)
                    .font(GuiguiType.text(.title3, emphasis: true))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 11)
            }
            ForEach(entries) { entry in
                Rectangle().fill(BirthPalette.divider).frame(height: 0.6)
                    .accessibilityHidden(true)
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                layout {
                    Text(entry.label).font(GuiguiType.text(.subheadline)).foregroundStyle(GuiguiStyle.secondary)
                        .frame(width: typeSize.isAccessibilitySize ? nil : labelWidth, alignment: .leading)
                    let value = entry.colorNotation ? BirthPalette.notation(entry.value) : Text(verbatim: entry.value)
                    value.font(GuiguiType.text(.body)).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 10)
                .accessibilityElement(children: .combine)
            }
            if let note {
                Text(note).font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary).padding(.top, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct BirthPillarTable: View {
    let pillars: [GuiguiBirthPillar?]
    let availableWidth: CGFloat
    var compact = false
    var summary = false
    var onDayMaster: (() -> Void)? = nil
    @ScaledMetric(relativeTo: .footnote) private var labelWidth: CGFloat = 42
    @ScaledMetric(relativeTo: .footnote) private var minimumColumn: CGFloat = 55
    private let headings = ["年柱", "月柱", "日柱", "时柱"]
    private var labelColor: Color { compact ? ShapeInk.secondary : GuiguiStyle.secondary }
    private var labelFont: Font { compact ? GuiguiType.font(13) : GuiguiType.text(.footnote) }

    var body: some View {
        let column = max(minimumColumn, (availableWidth - labelWidth) / 4)
        let rows: [Row] = summary ? [.main, .stem, .branch] : (compact ? Row.allCases.filter { row in pillars.contains { row.hasValue($0) } } : Row.allCases)
        ScrollView(.horizontal) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Text("四柱").font(labelFont)
                        .foregroundStyle(labelColor)
                        .frame(width: labelWidth, alignment: .leading)
                    ForEach(headings, id: \.self) { heading in
                        Text(heading)
                            .font(compact ? GuiguiType.font(15, emphasis: true) : GuiguiType.text(.subheadline, emphasis: true))
                            .frame(width: column)
                    }
                }
                .padding(.vertical, summary ? 4 : 9)
                .accessibilityAddTraits(.isHeader)
                ForEach(rows, id: \.self) { row in
                    Rectangle().fill(compact ? ShapeInk.line : BirthPalette.divider).frame(height: 0.6).accessibilityHidden(true)
                    HStack(alignment: summary ? .center : .top, spacing: 0) {
                        Text(row.rawValue)
                            .font(labelFont)
                            .foregroundStyle(labelColor)
                            .frame(width: labelWidth, alignment: .leading)
                        ForEach(headings.indices, id: \.self) { index in
                            let pillar = index < pillars.count ? pillars[index] : nil
                            Group {
                                if row == .stem, index == 2, pillar != nil, let onDayMaster {
                                    Button(action: onDayMaster) {
                                        cell(row, pillar)
                                            .overlay(alignment: .topTrailing) {
                                                Image(systemName: "info.circle").font(.caption2)
                                                    .offset(x: 13).accessibilityHidden(true)
                                            }
                                            .frame(maxWidth: .infinity, minHeight: 44)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityHint("查看日主释义")
                                    .accessibilityIdentifier("birth.dayMaster")
                                } else { cell(row, pillar) }
                            }
                                .padding(.horizontal, 2)
                                .frame(width: column)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel(Text(headings[index] + row.rawValue))
                                .accessibilityValue(Text(row.spoken(pillar)))
                        }
                    }
                    .padding(.vertical, summary ? 3 : compact ? 5 : (row == .stem || row == .branch ? 10 : 11))
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier(row == .spirits ? "birth.spirits" : "birth.row." + row.rawValue)
                }
            }
            .font(GuiguiType.text(.subheadline))
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private enum Row: String, CaseIterable {
        case main = "主星", stem = "天干", branch = "地支", hidden = "藏干", stars = "副星",
             stage = "星运", selfStage = "自坐", void = "空亡", sound = "纳音", spirits = "神煞"

        func hasValue(_ pillar: GuiguiBirthPillar?) -> Bool {
            guard let pillar else { return false }
            if self == .spirits { return !pillar.spirits.isEmpty }
            if self == .stars { return pillar.hiddenStems.contains { !$0.star.isEmpty } }
            let value = spoken(pillar)
            return !value.isEmpty && value != "待定"
        }

        func spoken(_ pillar: GuiguiBirthPillar?) -> String {
            guard let p = pillar else { return "待定" }
            switch self {
            case .main: return p.mainStar
            case .stem: return p.stem + p.stemElement
            case .branch: return p.branch + p.branchElement
            case .hidden: return p.hiddenStems.map { $0.stem + $0.element }.joined(separator: "、")
            case .stars: return p.hiddenStems.map(\.star).joined(separator: "、")
            case .stage: return p.stage
            case .selfStage: return p.selfStage
            case .void: return p.voidBranches
            case .sound: return p.naYin
            case .spirits: return p.spirits.isEmpty ? "无" : p.spirits.joined(separator: "、")
            }
        }
    }

    @ViewBuilder
    private func cell(_ row: Row, _ pillar: GuiguiBirthPillar?) -> some View {
        if let p = pillar {
            switch row {
            case .main where compact:
                Text(p.mainStar).font(GuiguiType.font(15))
            case .stem, .branch:
                let glyph = row == .stem ? p.stem : p.branch
                let element = row == .stem ? p.stemElement : p.branchElement
                VStack(spacing: 0) {
                    Text(glyph).font(compact ? GuiguiType.font(summary ? 22 : 25, emphasis: true)
                                                 : GuiguiType.text(.title, emphasis: true))
                    if !summary { Text(element).font(compact ? GuiguiType.font(11) : GuiguiType.text(.caption2)) }
                }
                .foregroundStyle(compact ? ShapeInk.paper : BirthPalette.element(element))
            case .hidden, .stars:
                VStack(spacing: 3) {
                    ForEach(Array(p.hiddenStems.enumerated()), id: \.offset) { _, item in
                        if row == .hidden {
                            Text(item.stem + item.element).foregroundStyle(compact ? ShapeInk.paper : BirthPalette.element(item.element))
                        } else {
                            Text(item.star)
                        }
                    }
                }
                .font(compact ? GuiguiType.font(15) : GuiguiType.text(.subheadline))
            case .spirits:
                VStack(spacing: 3) {
                    if p.spirits.isEmpty { Text("无") }
                    ForEach(p.spirits, id: \.self) { Text($0) }
                }
            case .void, .sound: compact ? Text(row.spoken(p)) : BirthPalette.notation(row.spoken(p))
            default: Text(row.spoken(p))
            }
        } else {
            Text("—").foregroundStyle(labelColor)
        }
    }
}
