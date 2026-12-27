import SwiftUI

enum GuiguiGuideStep: Int, CaseIterable {
    case profile, birth, shape, history, chat, sky, rhythm

    var title: String {
        switch self {
        case .profile: "生辰资料"
        case .birth: "命盘"
        case .shape: "命的形状"
        case .history: "对话记录"
        case .chat: "和癸癸聊聊"
        case .sky: "星砂随时而变"
        case .rhythm: "宜动，还是宜静？"
        }
    }

    func explanation(complete: Bool) -> String {
        switch self {
        case .profile:
            complete ? "你的生辰资料已齐全。以后可以在设置里修改资料、查看此刻喜用，或回看这份指引。"
                : "在设置里填写出生日期、时分、性别和出生地。选好地区会匹配时区和经度，不确定的可以先留空。"
        case .birth:
            complete ? "这里能查看生辰、四柱和藏干。点日主，可以从自己的命盘开始问。"
                : "补齐生辰资料后，这里可以查看四柱和藏干。资料不全时，仍然可以和癸癸聊天。"
        case .shape:
            "资料齐全后，在图内滑动可以转动生辰核，在图外上滑可以收起它。选好流盘，点「问癸癸」就能带图提问。"
        case .history:
            "点这里查看对话记录，选一段接着聊。"
        case .sky:
            "轻点日期下方的干支，切换流年、流月、流日或流时。拖动星砂，可以从不同角度看你的生辰核。"
        case .rhythm:
            complete ? "「清」的成数越高，流日与流时在你命盘上的作用越协调。点「问癸癸」，就能带着此刻的读数去问原因，问题可以改。"
                : "补齐生辰资料后，这里会显示「宜动」或「宜静」和清的成数。点「问癸癸」，她会结合你的命盘解释。"
        case .chat:
            "首页向右滑看生辰核，向左滑去合盘。在「人理」先看简答，想看详情就点「详细推演」进入天机。点对话记录右侧的圆星切换模式，点左上角「＋」开新对话。"
        }
    }
}

struct GuideAnchors: PreferenceKey {
    static let defaultValue: [GuiguiGuideStep: Anchor<CGRect>] = [:]
    static func reduce(value: inout [GuiguiGuideStep: Anchor<CGRect>], nextValue: () -> [GuiguiGuideStep: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    func guideTarget(_ step: GuiguiGuideStep) -> some View {
        anchorPreference(key: GuideAnchors.self, value: .bounds) { [step: $0] }
    }
}

struct GuiguiGuide: View {
    @EnvironmentObject var store: GuiguiStore
    let step: GuiguiGuideStep
    let steps: [GuiguiGuideStep]
    let anchor: Anchor<CGRect>
    let showProfile: () -> Void
    let select: (GuiguiGuideStep?) -> Void
    let showWidget: () -> Void
    private var index: Int { steps.firstIndex(of: step) ?? 0 }

    var body: some View {
        GeometryReader { proxy in
            let rect = proxy[anchor].insetBy(dx: -3, dy: -2)
            let above = rect.midY > proxy.size.height / 2
            ZStack {
                // Cut out the underlying control itself so its content stays at full contrast.
                ZStack {
                    Color.black.opacity(0.5).ignoresSafeArea()
                    Rectangle().frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY).blendMode(.destinationOut)
                }.compositingGroup().accessibilityHidden(true)
                Rectangle().strokeBorder(GuiguiStyle.ivory, lineWidth: 1.5)
                    .frame(width: rect.width, height: rect.height)
                    .contentShape(Rectangle())
                    .onTapGesture { if step == .profile { showProfile() } else { advance() } }
                    .position(x: rect.midX, y: rect.midY).accessibilityHidden(true)
                let width = min(proxy.size.width - 32, 330)
                let centerX = min(max(rect.midX, width / 2 + 16), proxy.size.width - width / 2 - 16)
                VStack(spacing: 0) {
                    if above { Spacer(minLength: 0) }
                    ViewThatFits(in: .vertical) {
                        card.fixedSize(horizontal: false, vertical: true)
                        ScrollView { card }
                    }.frame(width: width)
                    if !above { Spacer(minLength: 0) }
                }
                .padding(.top, above ? 12 : rect.maxY + 14)
                .padding(.bottom, above ? proxy.size.height - rect.minY + 14 : 12)
                .offset(x: centerX - proxy.size.width / 2)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .accessibilityAddTraits(.isModal)
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(step.title).font(GuiguiType.text(.headline, emphasis: true))
                Text("\(index + 1) / \(steps.count + 1)")
                    .font(GuiguiType.text(.caption).monospacedDigit()).foregroundStyle(GuiguiStyle.secondary)
                Spacer()
                Button("关闭") { select(nil) }.font(GuiguiType.text(.subheadline))
                    .frame(minHeight: 36).foregroundStyle(GuiguiStyle.secondary)
                    .accessibilityHint("本次登录不再展示指引").accessibilityIdentifier("guide.close")
            }
            Text(step.explanation(complete: store.canReadBirth))
                .font(GuiguiType.text(.subheadline)).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                if index > 0 {
                    Button("上一步") { select(steps[index - 1]) }
                        .font(GuiguiType.text(.subheadline, emphasis: true))
                        .frame(minHeight: 44).accessibilityIdentifier("guide.back")
                }
                Spacer()
                if step == .profile {
                    Button("下一步", action: advance).font(GuiguiType.text(.subheadline, emphasis: true))
                        .frame(minHeight: 44).accessibilityIdentifier("guide.next")
                    primary(store.canReadBirth ? "核对资料" : "填写资料", id: "guide.fill", action: showProfile)
                } else {
                    primary(step == .chat ? "小组件指引" : "下一步", id: "guide.next", action: advance)
                }
            }
        }
        .foregroundStyle(GuiguiStyle.ivory)
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(GuiguiStyle.adaptive(.white, Color(white: 0.10)), in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(GuiguiStyle.adaptive(.black, .white).opacity(0.23)) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("guide." + String(step.rawValue))
    }

    private func primary(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(GuiguiType.text(.subheadline, emphasis: true))
                .padding(.horizontal, 18).frame(minHeight: 44)
                .background(GuiguiStyle.ivory, in: Capsule()).foregroundStyle(GuiguiStyle.stage)
        }.buttonStyle(.plain).accessibilityIdentifier(id)
    }

    private func advance() {
        if index + 1 == steps.count { showWidget() }
        else { select(steps[index + 1]) }
    }
}
