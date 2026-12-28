import SwiftUI

enum StarReading { case answer, sources }

private struct StarFollowups: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    let turn: GuiguiStarTurn
    let onAsk: (String) -> Void

    private func suggestions(for question: String) -> [String] {
        let topic = turn.topic
        if topic == "日常闲叙" { return [] }
        if topic == "双人合盘" {
            let request = turn.previousQuestion ?? question
            let basics = ["合盘要哪些资料？", "合盘需要时辰吗？"]
            let missing = ["没给", "缺少", "不清楚", "不明", "不知道", "不准"].contains(where: request.contains)
            let options = missing || basics.contains(request) ? basics : ["合盘先看什么？", "合盘怎么看差异？"]
            return options.map { $0 == question ? "合盘有哪些局限？" : $0 }
        }
        if topic.contains("财") { return ["下个月财运如何？", "谈钱时要留意什么？"] }
        if topic.contains("情缘") { return ["近期桃花如何？", "相处要留意什么？"] }
        if topic.contains("事业") { return ["最近适合换工作吗？", "如何把握机会？"] }
        if topic == "本命初览" { return ["日主有什么特点？", "喜用神怎么取？"] }
        if topic.contains("风水") {
            let text = turn.question?.content ?? ""
            let request = text.split(whereSeparator: { "，,。；;！？!?".contains($0) }).last ?? ""
            let excluded = ["不问", "不看", "不谈", "不是", "不考虑", "别问", "别看"].contains(where: request.contains)
            if !excluded && ["办公室", "工位", "办公桌", "书桌"].contains(where: request.contains) {
                return ["书桌怎么摆？", "怎样改善采光？"]
            }
            return ["风水上有什么依据？", "怎么调整？"]
        }
        if topic.contains("心境") { return ["今晚如何静心？", "哪些事可以先缓缓？"] }
        if topic == "时辰解读" || turn.reference?.isRipple == true {
            return ["这个时辰宜做什么？", "为什么会这样？"]
        }
        return ["能举个例子吗？", "能说得再具体些吗？"]
    }

    var body: some View {
        let question = turn.question?.content.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let options = suggestions(for: question)
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        layout {
            ForEach(options.indices, id: \.self) { i in
                let text = options[i]
                if text != question {
                    Button { onAsk(text) } label: {
                        HStack(spacing: 4) {
                            Text(GuiguiTopicClassifier.styled(text, scheme: scheme))
                                .font(GuiguiType.font(14))
                                .fixedSize(horizontal: false, vertical: true)
                            Image(systemName: "chevron.right").font(.system(size: 10)).accessibilityHidden(true)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .frame(minWidth: 44, minHeight: 44)
                        .background(Color(red: 0.02, green: 0.10, blue: 0.19).opacity(0.86),
                                    in: RoundedRectangle(cornerRadius: 16))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(text)
                    .accessibilityIdentifier("chat.star.followup.\(i)")
                }
            }
        }
    }
}

struct GuiguiStarDetail: View {
    @EnvironmentObject private var store: GuiguiStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    let turn: GuiguiStarTurn
    @ObservedObject var stream: GuiguiStreamingText
    let reading: GuiguiStarPosition
    let focused: Bool
    let canAsk: Bool
    let onShape: (GuiguiShapeContext) -> Void
    let onAsk: (String) -> Void

    private let gold = Color(red: 1, green: 0.88, blue: 0.63)
    private let moreHeight: CGFloat = 44
    @ScaledMetric(relativeTo: .body) private var headingIconSize: CGFloat = 18
    @State private var offset: CGFloat = 0
    @State private var atEnd = false
    @State private var pageHeight: CGFloat = 0
    @State private var restingHeight: CGFloat = 0

    // Old services sometimes returned a link instead of a brief. Omit only
    // a whole navigation notice when the actual answer is already on screen.
    static func visibleBrief(_ content: String, detail: String?) -> String? {
        guard let detail, detail.contains(where: { !$0.isWhitespace }) else { return content }
        switch content {
        case "这段判断的条件不能省，请点「详细推演」看原文。",
             "这段判断的条件不能省，请点『详细推演』看原文。",
             "建议和适用条件请一起看，完整内容在「详细分析」里。",
             "完整判断和适用条件请一起看，内容在「详细分析」里。":
            return nil
        default:
            return content
        }
    }

    static func detailText(_ detail: String?, after brief: String) -> GuiguiAnswerText? {
        guard let detail else { return nil }
        var visible = detail
        // The server can reuse the opening paragraph as the brief. Keep any
        // same-line qualification and all later occurrences intact.
        var end = detail.range(of: brief, options: [.anchored, .literal])?.upperBound
        if end == nil, !brief.isEmpty {
            let first = detail.prefix { !$0.isNewline }
            // Only the separator between two Han characters can differ. Compare all other bytes literally.
            func key(_ text: String) -> String.UTF8View {
                text.replacingOccurrences(of: #"(?<=\p{Unified_Ideograph})；(?=\p{Unified_Ideograph})"#,
                                          with: "。", options: .regularExpression).utf8
            }
            if first.utf8.count == brief.utf8.count, key(String(first)).elementsEqual(key(brief)) {
                end = first.endIndex
            }
        }
        if let end {
            let rest = detail[end...]
            if rest.isEmpty || rest.first?.isNewline == true {
                visible = String(rest.drop(while: \.isNewline))
            }
        }
        guard visible.contains(where: { !$0.isWhitespace }) else { return nil }
        return GuiguiAnswerText(text: visible, streaming: false, star: true, originalText: detail)
    }

    var body: some View {
        GeometryReader { area in
            // Focus arrives before the keyboard resizes the viewport. Never expand
            // the article into the landscape for that intervening frame.
            let h = area.size.height
            // The capsule and composer already contribute 3 + 7 pt of visible space.
            let landscape: CGFloat = 2
            let preferred = max(272, max(h, restingHeight) - moreHeight - landscape)
            let height = typeSize.isAccessibilitySize ? h : min(h, preferred)
            let full = h - height < moreHeight
            ScrollViewReader { reader in
                VStack(spacing: 0) {
                    ScrollView {
                        article(reader, height: height)
                            .padding(.horizontal, max(16, area.size.width * 0.06))
                            .padding(.top, 18)
                            .padding(.bottom, 26)
                            .id(StarReading.answer)
                            .onGeometryChange(for: CGRect.self) { page in
                                page.frame(in: .named("transcript"))
                            } action: { frame in
                                pageHeight = frame.height
                                offset = max(0, -frame.minY)
                                atEnd = frame.maxY <= height + 2
                            }
                    }
                    // HistoryPhoto uses this same viewport to load a visible attachment.
                    .coordinateSpace(name: "transcript")
                    .scrollDismissesKeyboard(.interactively)
                    .accessibilityIdentifier("chat.star.reading")
                    .frame(height: height)
                    .mask {
                        let fade = min(0.12, 9 / max(height, 1))
                        LinearGradient(stops: [.init(color: .clear, location: 0),
                                               .init(color: .white, location: fade),
                                               .init(color: .white, location: 1 - fade * 2),
                                               .init(color: .clear, location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                    .background { wash(height: height, full: full) }
                    .onChange(of: area.size, initial: true) { old, new in
                        if old.width != new.width || new.height > restingHeight { restingHeight = new.height }
                    }
                    .onChange(of: height) { old, new in
                        // A complete answer that fit on one screen was already at its end.
                        if new < old, pageHeight > new, offset + old >= pageHeight - 2,
                           offset > 0 || turn.answer != nil {
                            reader.scrollTo(StarReading.answer, anchor: .bottom)
                        }
                        atEnd = offset + new >= pageHeight - 2
                    }
                    .task(id: pageHeight > 0) {
                        guard pageHeight > 0, reading.openedTurnID == turn.id else { return }
                        if let saved = reading.readingOffset {
                            scroll(reader, to: saved, height: height)
                        } else if reading.expanded == .sources {
                            reader.scrollTo(StarReading.sources, anchor: .top)
                        }
                    }
                    .onDisappear { reading.saveOffset(offset, for: turn.id) }
                    if !focused && !full && pageHeight > height + 2 {
                        more(reader, height: height)
                    }
                }
            }
        }
        .foregroundStyle(Color(red: 0.94, green: 0.97, blue: 1))
        .tint(gold)
    }

    private func wash(height: CGFloat, full: Bool) -> some View {
        let ink = Color(red: 0.005, green: 0.05, blue: 0.11)
        let solid = opaque || contrast == .increased
        let depth = full ? height : min(height, pageHeight > 0 ? pageHeight : height)
        let fade = min(104, max(54, depth * 0.28))
        return VStack(spacing: 0) {
            LinearGradient(colors: solid ? [ink, ink] : [ink.opacity(0.22), ink.opacity(0.78),
                                                         ink.opacity(0.86), ink.opacity(0.88)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: depth)
            LinearGradient(colors: [ink.opacity(solid ? 1 : 0.88), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: fade)
        }
        // Continue under the composer so no hard edge appears above the keyboard.
        .frame(height: depth + fade)
        .frame(height: height, alignment: .top)
        .allowsHitTesting(false)
    }

    private func scroll(_ reader: ScrollViewProxy, to y: CGFloat, height: CGFloat) {
        let progress = min(1, y / max(1, pageHeight - height))
        reader.scrollTo(StarReading.answer, anchor: UnitPoint(x: 0.5, y: progress))
    }

    private func more(_ reader: ScrollViewProxy, height: CGFloat) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
                scroll(reader, to: atEnd ? 0 : offset + height * 0.75, height: height)
            }
        } label: {
            HStack(spacing: 6) {
                Text(atEnd ? "回到开头" : "继续阅读").font(GuiguiType.font(16))
                Image(systemName: atEnd ? "arrow.up" : "arrow.down").font(.system(size: 13))
            }
            .padding(.horizontal, 15)
            .frame(minHeight: 38)
            .background(Color(red: 0, green: 0.075, blue: 0.16).opacity(0.9), in: Capsule())
            .frame(minHeight: moreHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("chat.star.more")
    }

    private func article(_ reader: ScrollViewProxy, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let user = turn.question { question(user, height: height) }
            HStack(spacing: 8) {
                Text(turn.topic)
                    .font(GuiguiKai.font(23, emphasis: true)).tracking(1)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("chat.star.topic")
                Spacer(minLength: 0)
                if turn.answer?.citations.isEmpty == false {
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.28)) {
                            reader.scrollTo(StarReading.sources, anchor: .top)
                        }
                    } label: {
                        Image(systemName: "book").font(.system(size: headingIconSize))
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("出处")
                    .accessibilityIdentifier("chat.citations")
                }
            }
            .foregroundStyle(gold)
            if let message = turn.answer {
                let detail = Self.detailText(message.detail, after: message.content)
                if let brief = Self.visibleBrief(message.content, detail: detail?.text) {
                    GuiguiAnswerText(text: brief, streaming: false, star: true)
                        .accessibilityIdentifier("chat.answer." + message.id)
                }
                if let detail {
                    detail.accessibilityIdentifier("chat.detail.text")
                }
                if !message.citations.isEmpty {
                    sources(message.citations).padding(.top, 9).id(StarReading.sources)
                }
                if canAsk { StarFollowups(turn: turn, onAsk: onAsk) }
            } else {
                if store.sending, let progress = store.thinkingProgress {
                    GuiguiThinkingCaption(progress: progress, startedAt: store.chat.startedAt)
                }
                let partial = stream.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !partial.isEmpty {
                    GuiguiAnswerText(text: partial, streaming: store.sending, star: true)
                        .accessibilityIdentifier("chat.partial")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func question(_ user: GuiguiMessage, height: CGFloat) -> some View {
        VStack(alignment: .trailing, spacing: 5) {
            ChatMessagePhotos(message: user, token: store.session?.token, viewportHeight: height)
            if !user.content.isEmpty {
                Text(verbatim: user.content)
                    .font(GuiguiType.font(16)).lineSpacing(3).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("chat.star.question")
            }
            if let ref = turn.visibleReference {
                let valid = store.accepts(ref)
                let label = ref.label + (valid ? "" : " · 资料已更改")
                if ref.isRipple {
                    Text(label).font(GuiguiType.text(.footnote)).accessibilityIdentifier("chat.ripple.reading")
                } else {
                    Button { onShape(ref) } label: {
                        Label {
                            Text(label).font(GuiguiType.text(.footnote))
                        } icon: {
                            Image(systemName: "sparkles").font(.footnote)
                        }
                        .frame(minHeight: 44)
                    }.disabled(!valid).accessibilityIdentifier("chat.shape.open." + user.id)
                }
            }
        }
        .padding(.horizontal, user.imageCount == 3 ? 10 : 14).padding(.vertical, 10)
        .background(Color(red: 0.04, green: 0.125, blue: 0.21).opacity(0.86),
                    in: UnevenRoundedRectangle(topLeadingRadius: 15, bottomLeadingRadius: 15,
                                               bottomTrailingRadius: 4, topTrailingRadius: 15))
        .padding(.leading, user.imageCount == 3 ? 0 : 12)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func sources(_ citations: [GuiguiCitation]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label {
                Text(citations.allSatisfy(\.isRule) ? "参考依据" : "典籍出处")
                    .font(GuiguiKai.font(17, emphasis: true))
            } icon: {
                Image(systemName: "book").font(.system(size: headingIconSize, weight: .medium))
            }
            .foregroundStyle(gold)
            ForEach(Array(citations.enumerated()), id: \.offset) { index, citation in
                VStack(alignment: .leading, spacing: 7) {
                    Text(verbatim: citation.title + " · " + citation.chapter)
                        .font(GuiguiKai.font(16, emphasis: true))
                    if !citation.isRule, let quote = citation.quote, !quote.isEmpty {
                        Text(verbatim: "「\(quote)」").font(GuiguiType.font(16)).lineSpacing(4)
                            .contextMenu { Button("复制原文") { UIPasteboard.general.string = quote } }
                    }
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("chat.star.citation.\(index)")
                .id("chat.star.citation.\(index)")
            }
        }
    }
}
