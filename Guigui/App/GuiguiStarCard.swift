import SwiftUI

enum StarReading { case answer, sources }

struct StarPanel: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    var large = false
    var answer = false

    var body: some View {
        let ink = InkChatPalette(star: true, dark: scheme == .dark)
        let solid = opaque || contrast == .increased
        let outline = RoundedRectangle(cornerRadius: large ? 18 : 14, style: .continuous)
        if answer {
            // Leave the hill visible at the edges, with a quiet wash behind the type.
            outline.fill(ink.paper.opacity(solid ? 1 : 0.76))
                .mask(LinearGradient(colors: solid ? [.white, .white] :
                    [.white.opacity(0.45), .white, .white, .white, .white.opacity(0.55)],
                    startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .leading) {
                    LinearGradient(colors: [ink.tint, ink.rule, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(width: 1).padding(.top, 23).padding(.bottom, 12)
                        .offset(x: 6.5)
                }
        } else {
            outline.fill(ink.paper.opacity(solid ? 1 : 0.94))
                .overlay { outline.strokeBorder(ink.rule, lineWidth: 0.75) }
        }
    }
}

private struct StarPill: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let ink = InkChatPalette(star: true, dark: scheme == .dark)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        content
            .foregroundStyle(ink.title)
            .padding(.vertical, 6).padding(.horizontal, 10)
            .frame(minWidth: 40, minHeight: 36)
            .background(ink.paper, in: shape)
            .overlay { shape.strokeBorder(contrast == .increased ? ink.tint : ink.rule, lineWidth: 0.85) }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }
}

extension View {
    func starPill() -> some View { modifier(StarPill()) }
}

struct StarFollowups: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    let turn: GuiguiStarTurn
    let onAsk: (String) -> Void
    var inDetail = false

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
        let layout = inDetail && typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        layout {
            ForEach(options.indices, id: \.self) { i in
                let text = options[i]
                if text != question {
                    Button { onAsk(text) } label: {
                        HStack(spacing: 4) {
                            Text(GuiguiTopicClassifier.styled(text, scheme: scheme))
                                .font(GuiguiType.font(14)).lineLimit(inDetail ? nil : 2).minimumScaleFactor(0.9)
                                .fixedSize(horizontal: false, vertical: inDetail)
                            Image(systemName: "chevron.right").font(.system(size: 10)).accessibilityHidden(true)
                        }
                        .starPill()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(text)
                    .accessibilityIdentifier("chat.star.followup.\(i)")
                }
            }
        }
    }
}

private struct StarHeader: View {
    @Environment(\.colorScheme) private var scheme
    let turn: GuiguiStarTurn
    var expanded = false
    let zoom: () -> Void

    var body: some View {
        let ink = InkChatPalette(star: true, dark: scheme == .dark)
        HStack(spacing: 10) {
            Image(systemName: "sparkle")
                .font(.system(size: 14))
                .frame(width: 14, height: 14)
                .background(ink.paper, in: Circle())
                .overlay { Circle().stroke(ink.tint, lineWidth: 0.8) }
                .accessibilityHidden(true)
            Text(turn.topic)
                .font(GuiguiKai.font(21, emphasis: true)).tracking(1.6)
                .layoutPriority(1)
                .accessibilityIdentifier("chat.star.topic")
            ViewThatFits(in: .horizontal) {
                Text(turn.dateLabel).fixedSize()
                Text(String(turn.dateLabel.suffix(5)))
            }
            .font(GuiguiType.text(.caption).monospacedDigit())
            .foregroundStyle(ink.secondary)
            Spacer(minLength: 0)
            Button(action: zoom) {
                Image(systemName: expanded ? "xmark" : "arrow.down.left.and.arrow.up.right")
                    .font(.system(size: expanded ? 19 : 16, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(ink.paper.opacity(expanded ? 0.85 : 0), in: Circle())
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(expanded ? "缩小，返回星轨" : "放大阅读")
            .accessibilityIdentifier(expanded ? "chat.zoom.shrink" : "chat.zoom.expand")
        }
        .foregroundStyle(ink.title)
        .padding(.leading, expanded ? 14 : 0).padding(.trailing, 4)
        .frame(height: 46)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .lineLimit(1).minimumScaleFactor(0.8)
    }
}

struct StarHistoryCard: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    let turn: GuiguiStarTurn

    var body: some View {
        let ink = InkChatPalette(star: true, dark: scheme == .dark)
        HStack(spacing: 8) {
            Image(systemName: "sparkle").font(.system(size: 11))
                .foregroundStyle(ink.tint).frame(width: 12)
            Text(turn.topic).font(GuiguiType.font(14, emphasis: true)).tracking(0.8).layoutPriority(1)
            Text(String(turn.dateLabel.suffix(5))).font(GuiguiType.fixed(11).monospacedDigit())
        }
        .foregroundStyle(ink.ink)
        .lineLimit(1).minimumScaleFactor(0.8)
        .background {
            // Soften only the mountain under the letters, never the whole sky.
            let solid = opaque || contrast == .increased
            RoundedRectangle(cornerRadius: 7)
                .fill(ink.paper.opacity(solid ? 1 : 0.86))
                .padding(.horizontal, -6).padding(.vertical, -4)
                .blur(radius: solid ? 0 : 3)
                .allowsHitTesting(false)
        }
    }
}

struct GuiguiStarCard: View {
    @EnvironmentObject private var store: GuiguiStore
    @Environment(\.colorScheme) private var scheme
    let turn: GuiguiStarTurn
    @ObservedObject var stream: GuiguiStreamingText
    let pending: Bool
    let height: CGFloat
    let compact: Bool
    let roleSize: CGFloat
    let open: (StarReading) -> Void
    let navigation: StarHistoryButtons?
    let swipeHint: Bool
    @ScaledMetric(relativeTo: .body) private var actionIconSize: CGFloat = 14
    let measured: (CGFloat) -> Void
    private struct SummaryHeight: Equatable {
        let shown, full: CGFloat
    }
    @State private var truncated = false

    var body: some View {
        let body = turn.answer?.content ?? (pending ? stream.text.trimmingCharacters(in: .whitespacesAndNewlines) : "")
        let hasDetail = turn.answer?.detail?.isEmpty == false
        let sources = turn.answer?.citations.isEmpty == false
        let long = body.prefix(201).count > 200 || truncated
        let ink = InkChatPalette(star: true, dark: scheme == .dark)
        let readingHeight = height - roleSize - 46
        VStack(alignment: .leading, spacing: 0) {
            StarHeader(turn: turn, zoom: { open(.answer) })
            if readingHeight > 22 {
                preview(body, readingHeight: readingHeight, ink: ink)
                    .frame(height: readingHeight)
                    .clipped()
            }
            if roleSize > 0 {
                footer(more: hasDetail || long, sources: sources, ink: ink)
                    .frame(height: roleSize, alignment: .bottom)
                    .padding(.leading, roleSize + 8).padding(.trailing, compact ? 4 : 12)
                    .layoutPriority(2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(StarPanel(answer: true))
        .overlay(alignment: .bottomLeading) {
            LinearGradient(colors: [.clear, ink.rule, .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: roleSize + 12, height: 1).allowsHitTesting(false)
        }
        .clipped()
    }

    private func preview(_ body: String, readingHeight: CGFloat, ink: InkChatPalette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            let progress = pending && store.sending ? store.thinkingProgress : nil
            if let progress {
                if readingHeight < (body.isEmpty ? 86 : 112) {
                    Text(progress.stage).font(GuiguiType.text(.footnote, emphasis: true)).foregroundStyle(.secondary)
                        .padding(.horizontal, 15).accessibilityIdentifier("chat.thinking.phase")
                } else {
                    GuiguiThinkingCaption(progress: progress, startedAt: store.chat.startedAt)
                        .frame(maxWidth: .infinity, maxHeight: body.isEmpty ? .infinity : nil)
                }
            }
            // The retry bar owns the failure reason, including a stop before the first word.
            if !body.isEmpty || !pending || (store.sending && progress == nil) {
                let preview = body.isEmpty ? (pending ? "正在接收回答…" : "这条提问还没有回答。") : body
                summary(preview, lines: 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background {
                        // Measure the summary independently of any expanded reading.
                        // Use exactly the same width, font and line spacing as the visible copy.
                        if !body.isEmpty && body.prefix(201).count <= 200 {
                            GeometryReader { shown in
                                summary(preview, lines: nil)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityHidden(true)
                                    .allowsHitTesting(false)
                                    .hidden()
                                    .onGeometryChange(for: SummaryHeight.self) { full in
                                        SummaryHeight(shown: shown.size.height, full: full.size.height)
                                    } action: { heights in
                                        truncated = heights.full > heights.shown + 0.5
                                        if !pending { measured(ceil(heights.full)) }
                                    }
                                    // The final reply can be the same height as the last streamed fragment.
                                    .id(turn.answer?.id)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .foregroundStyle(ink.ink)
                    .contentShape(Rectangle())
                    .accessibilityRepresentation {
                        Text(verbatim: preview)
                            .accessibilityIdentifier(pending ? "chat.partial" : "chat.answer." + (turn.answer?.id ?? turn.id))
                    }
                    .padding(.leading, compact ? 17 : 25).padding(.trailing, compact ? 8 : 16)
                    .padding(.vertical, compact ? 1 : 4)
            }
        }
    }

    private func footer(more: Bool, sources: Bool, ink: InkChatPalette) -> some View {
        HStack(spacing: 4) {
            ViewThatFits(in: .horizontal) {
                actions(more: more, sources: sources, iconsOnly: false).fixedSize()
                actions(more: more, sources: sources, iconsOnly: true)
            }
            Spacer(minLength: 0)
            if let navigation { navigation.fixedSize() }
            else if swipeHint {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 13)).accessibilityHidden(true)
            }
        }
        .foregroundStyle(ink.title)
        .overlay(alignment: .top) { Rectangle().fill(ink.rule).frame(height: 0.75) }
    }

    private func actions(more: Bool, sources: Bool, iconsOnly: Bool) -> some View {
        HStack(spacing: iconsOnly ? 0 : 12) {
            if more {
                let title = turn.answer?.detail?.isEmpty == false ? "详细推演" : "展开全文"
                Button { open(.answer) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: iconsOnly ? "doc.text.magnifyingglass" : "chevron.right")
                            .font(.system(size: actionIconSize))
                        if !iconsOnly { Text(title).font(GuiguiType.font(14)) }
                    }
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(title)
                .accessibilityIdentifier("chat.detail")
            }
            if sources {
                Button { open(.sources) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "book").font(.system(size: actionIconSize))
                        if !iconsOnly { Text("出处").font(GuiguiType.font(14)) }
                    }
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("出处")
                .accessibilityIdentifier("chat.citations")
            }
        }
        .buttonStyle(.plain)
    }

    private func summary(_ text: String, lines: Int?) -> some View {
        let sample = text.prefix(200)
        let split = sample.firstIndex(where: { "。！？\n".contains($0) }).map { sample.index(after: $0) } ?? sample.endIndex
        let size: CGFloat = compact ? 16 : 17
        var passage = GuiguiTopicClassifier.styled(String(sample[..<split]), scheme: scheme)
        passage.font = GuiguiKai.font(size, emphasis: true)
        passage.append(GuiguiTopicClassifier.styled(String(sample[split...]), scheme: scheme))
        // One line limit keeps a long first sentence continuous with its explanation.
        return Text(passage)
            .font(GuiguiType.font(size))
            .lineSpacing(compact ? 2 : 5)
            .lineLimit(lines)
    }
}

struct GuiguiStarDetail: View {
    @EnvironmentObject private var store: GuiguiStore
    @Environment(\.colorScheme) private var scheme
    private var ink: InkChatPalette { InkChatPalette(star: true, dark: scheme == .dark) }
    let turn: GuiguiStarTurn
    @ObservedObject var stream: GuiguiStreamingText
    let pending: Bool
    let target: StarReading
    let reading: GuiguiStarPosition
    let openedTurnID: String
    @ScaledMetric(relativeTo: .body) private var headingIconSize: CGFloat = 18
    @State private var offset: CGFloat = 0
    @State private var scrolled = false
    @State private var pageHeight: CGFloat = 0
    let canAsk: Bool
    let onShape: (GuiguiShapeContext) -> Void
    let onAsk: (String) -> Void
    let shrink: () -> Void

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
        VStack(spacing: 0) {
            StarHeader(turn: turn, expanded: true, zoom: shrink)
                .zIndex(1)
            GeometryReader { viewport in
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            if let user = turn.question {
                                question(user, height: viewport.size.height)
                            }
                            if let message = turn.answer {
                                GuiguiAnswerText(text: message.content, streaming: false, star: true)
                                    .accessibilityIdentifier("chat.answer." + message.id)
                                if let detail = Self.detailText(message.detail, after: message.content) {
                                    VStack(alignment: .leading, spacing: 9) {
                                        Label {
                                            Text("详细推演").font(GuiguiKai.font(17, emphasis: true))
                                        } icon: {
                                            Image(systemName: "sparkle").font(.system(size: headingIconSize, weight: .medium))
                                        }
                                        .foregroundStyle(ink.title)
                                        detail.accessibilityIdentifier("chat.detail.text")
                                    }
                                }
                                if !message.citations.isEmpty {
                                    sources(message.citations).id(StarReading.sources)
                                }
                                if canAsk { StarFollowups(turn: turn, onAsk: onAsk, inDetail: true) }
                            } else if pending {
                                if store.sending, let progress = store.thinkingProgress {
                                    GuiguiThinkingCaption(progress: progress, startedAt: store.chat.startedAt)
                                        .frame(maxWidth: .infinity)
                                }
                                let partial = stream.text.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !partial.isEmpty {
                                    GuiguiAnswerText(text: partial, streaming: store.sending, star: true)
                                        .accessibilityIdentifier("chat.partial")
                                }
                            } else {
                                Text("这条提问还没有回答。").font(GuiguiType.text(.body)).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.bottom, 18)
                        .id(StarReading.answer)
                        .onGeometryChange(for: CGRect.self) { page in
                            page.frame(in: .named("transcript"))
                        } action: { frame in
                            pageHeight = frame.height
                            offset = max(0, -frame.minY)
                            scrolled = frame.minY < -2
                        }
                    }
                    .coordinateSpace(name: "transcript")
                    .overlay(alignment: .top) {
                        if scrolled {
                            LinearGradient(colors: [ink.paper, .clear],
                                           startPoint: .top, endPoint: .bottom)
                                .frame(height: 13)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .accessibilityIdentifier("chat.star.reading")
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: viewport.size.height) { old, new in
                        // Keep the cited passage visible when the keyboard takes the bottom of the page.
                        if target == .sources && new < old && offset + old >= pageHeight - 2 {
                            // On a short screen the section heading alone can push the quote below the fold.
                            reader.scrollTo("chat.star.citation.0", anchor: .top)
                        }
                    }
                    .task(id: pageHeight > 0) {
                        guard pageHeight > 0 else { return }
                        await Task.yield()
                        guard !Task.isCancelled, reading.openedTurnID == openedTurnID else { return }
                        if let saved = reading.readingOffset {
                            // The answer may have grown in the other view. Map the original
                            // distance from the top onto the new scrollable height only once.
                            let distance = max(1, pageHeight - viewport.size.height)
                            reader.scrollTo(StarReading.answer, anchor: UnitPoint(x: 0.5, y: min(1, saved / distance)))
                        } else if target == .sources {
                            reader.scrollTo(StarReading.sources, anchor: .top)
                        }
                    }
                    .onDisappear {
                        reading.saveOffset(offset, for: openedTurnID)
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .foregroundStyle(ink.ink)
        .tint(ink.title)
        .background(StarPanel(large: true))
        .accessibilityElement(children: .contain)
    }

    private func question(_ user: GuiguiMessage, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ChatMessagePhotos(message: user, token: store.session?.token, viewportHeight: height)
            Text(verbatim: "问：" + user.content)
                .font(GuiguiType.font(16)).lineSpacing(4).textSelection(.enabled).foregroundStyle(ink.question)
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
        .starInset(ink)
    }

    private func sources(_ citations: [GuiguiCitation]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label {
                Text(citations.allSatisfy(\.isRule) ? "参考依据" : "典籍出处")
                    .font(GuiguiKai.font(17, emphasis: true))
            } icon: {
                Image(systemName: "book").font(.system(size: headingIconSize, weight: .medium))
            }
            .foregroundStyle(ink.title)
            ForEach(Array(citations.enumerated()), id: \.offset) { index, citation in
                VStack(alignment: .leading, spacing: 7) {
                    Text(verbatim: citation.title + " · " + citation.chapter)
                        .font(GuiguiKai.font(16, emphasis: true))
                    if !citation.isRule, let quote = citation.quote, !quote.isEmpty {
                        Text(verbatim: "「\(quote)」").font(GuiguiType.font(16)).lineSpacing(4)
                            .contextMenu { Button("复制原文") { UIPasteboard.general.string = quote } }
                    }
                }
                .textSelection(.enabled).starInset(ink)
                .id("chat.star.citation.\(index)")
            }
        }
    }
}

private extension View {
    func starInset(_ ink: InkChatPalette) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(11).background(ink.slip)
            .overlay(alignment: .leading) { Rectangle().fill(ink.rule).frame(width: 1.4) }
            .clipShape(RoundedRectangle(cornerRadius: 9))
    }
}
