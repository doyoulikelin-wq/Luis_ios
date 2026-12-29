import SwiftUI

enum GuiguiGuideStep: Int {
    case spirit, birth, shape, history, chat, sky, rhythm, pair

    func title(name: String) -> String {
        switch self {
        case .spirit: "你好，我是\(name)"
        case .birth: "读自己的命盘"
        case .shape: "命的形状"
        case .history: "接着上次聊"
        case .chat: "和\(name)聊聊"
        case .sky, .rhythm: "右滑看生辰核"
        case .pair: "左滑去合盘"
        }
    }

    func explanation(name: String, needsBirthday: Bool, complete: Bool) -> String {
        switch self {
        case .spirit:
            let origin = needsBirthday ? "填好出生日期，就能找到你的专属精灵。"
                                       : "首页点「为什么你叫\(name)」，就能读到我名字的来历。"
            return origin + "轻点我，我会跳起来。回到首页，按住我拖一拖，我会跟着看。"
        case .birth:
            return complete ? "点「命盘」看四柱和藏干。点日主，再把想问的事带回对话。"
                : "在设置里补齐生辰资料，就能在这里看四柱和藏干。时辰不确定就留空，聊天照常。"
        case .shape:
            return "资料齐全后，拖动星图换个角度。选好流盘，点「问\(name)」把星图带回对话，问题可以改了再发。"
        case .history:
            return "点这里找回以前的对话。首页左上角的「＋」能新建对话，右上角的设置能改生辰资料、回看指引。"
        case .chat:
            return "可以打字、说话，也可以带图问。点「天机」的山水画展开回答，接着追问。点左上角的下箭头，回到同一段对话。"
        case .sky, .rhythm:
            let start = complete ? "从首页空白处右滑到这里。" : "在设置里补齐生辰资料，再从首页空白处右滑。"
            return start + "拖动星砂，点日期下的干支切换流年、月、日、时。想知道为何宜动或宜静，点「问\(name)」。"
        case .pair:
            return "从首页空白处左滑。上、下盘各选一人，合盘页右上角的「＋」能添人。点「开始合盘」，看两只精灵相遇，再陪在结果两侧。"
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
    @EnvironmentObject private var store: GuiguiStore
    @EnvironmentObject private var character: GuiguiCharacterController
    let step: GuiguiGuideStep
    let steps: [GuiguiGuideStep]
    let anchor: Anchor<CGRect>?
    let showProfile: () -> Void
    let showGallery: () -> Void
    let showWidget: () -> Void
    let select: (GuiguiGuideStep) -> Void
    let finish: (Bool) -> Void

    private var index: Int { steps.firstIndex(of: step) ?? 0 }
    private var last: Bool { index == steps.count - 1 }

    var body: some View {
        GeometryReader { proxy in
            let screen = CGRect(origin: .zero, size: proxy.size)
            let rect = anchor.map { proxy[$0].insetBy(dx: -3, dy: -2).intersection(screen) } ?? .null
            let above = rect.midY > screen.midY
            let space = above ? rect.minY : screen.height - rect.maxY
            // A page or sheet can remove its target. Never make navigation depend
            // on the next preference update, or squeeze the card into a sliver.
            let highlight = !rect.isEmpty && space >= 224
            let width = max(1, min(screen.width - 24, 352))
            let height = max(1, (highlight ? space : screen.height) - 24)
            let x = highlight ? min(max(rect.midX, width / 2 + 12), screen.width - width / 2 - 12) : screen.midX
            let y = highlight ? (above ? space / 2 : screen.height - space / 2) : screen.midY
            ZStack {
                ZStack {
                    Color.black.opacity(0.48).ignoresSafeArea()
                    if highlight {
                        focus(rect).blendMode(.destinationOut)
                    }
                }
                .compositingGroup()
                .accessibilityHidden(true)
                if highlight {
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(.white.opacity(0.78), lineWidth: 1)
                        .frame(width: rect.width, height: rect.height)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if step == .spirit { character.tapCharacter() }
                            else if !last { advance() }
                        }
                        .position(x: rect.midX, y: rect.midY)
                        .accessibilityHidden(true)
                }
                card
                    .frame(width: width, height: height, alignment: highlight ? (above ? .bottom : .top) : .center)
                    .position(x: x, y: y)
            }
            .frame(width: screen.width, height: screen.height)
            .accessibilityAddTraits(.isModal)
        }
    }

    private func focus(_ rect: CGRect) -> some View {
        RoundedRectangle(cornerRadius: 16)
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
    }

    private var explanation: some View {
        Text(step.explanation(name: store.spiritName, needsBirthday: store.needsSpiritBirth, complete: store.canReadBirth))
            .font(GuiguiType.text(.body))
            .lineSpacing(4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(step.title(name: store.spiritName))
                    .font(GuiguiType.text(.headline, emphasis: true))
                    .accessibilityAddTraits(.isHeader)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Text("\(index + 1)/\(steps.count)")
                    .font(GuiguiType.text(.caption).monospacedDigit())
                    .foregroundStyle(GuiguiStyle.secondary).fixedSize()
                Spacer(minLength: 0)
                Button("跳过") { finish(false) }
                    .frame(minWidth: 44, minHeight: 44)
                    .foregroundStyle(GuiguiStyle.secondary)
                    .accessibilityHint("以后可在设置里回看")
                    .accessibilityIdentifier("guide.close")
            }
            // Only the explanation scrolls. Keep skip, back and next in reach.
            ViewThatFits(in: .vertical) {
                explanation
                ScrollView { explanation }.scrollBounceBehavior(.basedOnSize)
            }
            HStack(spacing: 8) {
                if index > 0 {
                    Button("上一步") { select(steps[index - 1]) }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("guide.back")
                }
                if step == .spirit {
                    Button(store.canReadBirth ? "核对资料" : "填生辰", action: showProfile)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("guide.fill")
                    Button("名字由来", action: showGallery)
                        .frame(minHeight: 44)
                        .accessibilityHint("打开小精灵图鉴")
                        .accessibilityIdentifier("guide.gallery")
                }
                if last {
                    Button("小组件", action: showWidget)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("guide.widget")
                }
                Spacer(minLength: 0)
                Button(action: advance) {
                    Text(last ? "完成" : "下一步")
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .background(GuiguiStyle.ivory, in: Capsule())
                        .foregroundStyle(GuiguiStyle.stage)
                }
                .accessibilityIdentifier("guide.next")
            }
            .lineLimit(1).minimumScaleFactor(0.82)
        }
        .font(GuiguiType.text(.subheadline, emphasis: true))
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .foregroundStyle(GuiguiStyle.ivory)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(GuiguiStyle.surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(GuiguiStyle.line.opacity(0.6)) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("guide." + String(step.rawValue))
    }

    private func advance() {
        if last { finish(true) }
        else { select(steps[index + 1]) }
    }
}
