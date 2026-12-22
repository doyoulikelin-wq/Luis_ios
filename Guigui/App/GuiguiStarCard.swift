import SwiftUI

enum StarReading { case answer, sources }

struct StarPanel: View {
    var large = false

    var body: some View {
        let outline = RoundedRectangle(cornerRadius: large ? 25 : 19, style: .continuous)
        let silver = Color(red: 0.90, green: 0.93, blue: 0.98)
        // A solid body prevents the words on the next card showing through.
        outline.fill(LinearGradient(colors: [Color(red: 0.092, green: 0.14, blue: 0.238),
                                            Color(red: 0.06, green: 0.093, blue: 0.17)],
                                    startPoint: .top, endPoint: .bottom))
            .overlay { outline.strokeBorder(silver.opacity(0.18), lineWidth: 0.7) }
            .overlay {
                outline.strokeBorder(silver.opacity(0.68), lineWidth: 1.5)
                    .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 22).frame(maxHeight: .infinity, alignment: .top))
            }
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, silver.opacity(0.38), .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(height: 1).padding(.horizontal, 24)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension View {
    func starPill() -> some View {
        font(.system(size: 13))
            .foregroundStyle(Color.white.opacity(0.9))
            .padding(.vertical, 6).padding(.horizontal, 11)
            .background(Color(red: 0.075, green: 0.079, blue: 0.096), in: Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(0.23), lineWidth: 0.65) }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}

struct StarFollowups: View {
    let turn: GuiguiStarTurn
    let onAsk: (String) -> Void

    private var suggestions: [String] {
        let topic = turn.topic
        if topic == "日常闲叙" { return [] }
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
        let options = suggestions
        let question = turn.question?.content.trimmingCharacters(in: .whitespacesAndNewlines)
        HStack(spacing: 8) {
            ForEach(options.indices, id: \.self) { i in
                let text = options[i]
                if text != question {
                    Button { onAsk(text) } label: {
                        Text(GuiguiTopicClassifier.styled(text)).lineLimit(2).minimumScaleFactor(0.9).starPill()
                    }
                    .accessibilityIdentifier("chat.star.followup.\(i)")
                }
            }
        }
    }
}

private struct StarHeader: View {
    let turn: GuiguiStarTurn
    var expanded = false
    var compact = false
    var zoom: (() -> Void)?

    var body: some View {
        HStack(spacing: 9) {
            Text(turn.topic).font(.custom("GuiguiInkSong-Regular", fixedSize: compact ? 12 : 13)).tracking(2.4)
                .foregroundStyle(.white.opacity(0.95))
                .accessibilityIdentifier(zoom != nil ? "chat.star.topic" : "")
            if zoom == nil && !compact { Spacer(minLength: 0) }
            Text(turn.dateLabel).font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.white.opacity(zoom == nil ? 0.90 : 0.64))
            if zoom != nil || compact { Spacer(minLength: 0) }
            if let zoom {
                Button(action: zoom) {
                    Image(systemName: expanded ? "arrow.up.right.and.arrow.down.left" : "arrow.down.left.and.arrow.up.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.black).frame(width: 27, height: 27)
                        .background(GuiguiStyle.ivory, in: RoundedRectangle(cornerRadius: 7))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .accessibilityLabel(expanded ? "缩小，返回星轨" : "放大阅读")
                .accessibilityIdentifier(expanded ? "chat.zoom.shrink" : "chat.zoom.expand")
            }
        }
        .padding(.leading, 15).padding(.trailing, zoom == nil ? 15 : 6)
        .frame(height: zoom == nil ? (compact ? 17 : 22) : 46)
        .lineLimit(1).minimumScaleFactor(0.85)
    }
}

struct StarHistoryCard: View {
    let turn: GuiguiStarTurn
    let compact: Bool
    let depth: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            StarHeader(turn: turn, compact: compact)
            // At rest the character occupies the space between the two headers.
            // Reveal the preview only as its card is pulled into view.
            if !compact, depth < 1, let answer = turn.answer {
                let opacity = 0.26 * min(1, (1 - Double(depth)) * 2)
                Text(verbatim: String(answer.content.prefix(85)))
                    .font(.body).lineLimit(4).padding(.horizontal, 15).opacity(opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(StarPanel()).clipped()
    }
}

struct GuiguiStarCard: View {
    @EnvironmentObject private var store: GuiguiStore
    let turn: GuiguiStarTurn
    @ObservedObject var stream: GuiguiStreamingText
    let pending: Bool
    let height: CGFloat
    let compact: Bool
    let open: (StarReading) -> Void
    let navigation: StarHistoryButtons?
    let swipeHint: Bool
    let measured: (CGFloat) -> Void
    @ScaledMetric(relativeTo: .body) private var lineHeight: CGFloat = 24
    @ScaledMetric(relativeTo: .subheadline) private var compactLineHeight: CGFloat = 21
    private struct SummaryHeight: Equatable {
        let shown, full: CGFloat
    }
    @State private var truncated = false

    var body: some View {
        let body = turn.answer?.content ?? (pending ? stream.text.trimmingCharacters(in: .whitespacesAndNewlines) : "")
        let hasDetail = turn.answer?.detail?.isEmpty == false
        let sources = turn.answer?.citations.isEmpty == false
        let long = body.prefix(201).count > 200 || truncated
        let actions = height >= 118 && (navigation != nil || hasDetail || long || sources)
            && (!pending || store.thinkingProgress == nil)
        VStack(alignment: .leading, spacing: 0) {
            StarHeader(turn: turn, zoom: { open(.answer) })
            if height > 76 {
                let waiting = pending && store.thinkingProgress != nil
                if pending, let progress = store.thinkingProgress {
                    if !body.isEmpty && height < 152 {
                        Text(progress.stage).font(.footnote).foregroundStyle(.secondary)
                            .padding(.horizontal, 15).accessibilityIdentifier("chat.thinking.phase")
                    } else {
                        GuiguiThinkingCaption(progress: progress, startedAt: store.chat.startedAt)
                            .frame(maxWidth: .infinity, maxHeight: body.isEmpty ? .infinity : nil)
                    }
                }
                if !waiting || !body.isEmpty {
                    let preview = body.isEmpty ? (pending ? (store.turnIssue ?? "正在接收回答…") : "这条提问还没有回答。") : body
                    let available = height - 46 - (actions ? 48 : 0) - (height < 140 ? 2 : 8) - (waiting ? 64 : 0)
                    let lines = max(1, min(6, Int(available / (compact ? compactLineHeight : lineHeight))))
                    summary(preview, lines: lines)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background {
                            // Compare the rendered height with an unconstrained copy at the same
                            // width. This also catches a single long first sentence or larger type.
                            if !hasDetail && !body.isEmpty && body.prefix(201).count <= 200 {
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
                                            if !pending && !compact { measured(ceil(heights.full)) }
                                        }
                                        // The final reply can be the same height as the last streamed fragment.
                                        .id(compact ? nil : turn.answer?.id)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: pending ? .topLeading : .leading)
                        .foregroundStyle(.white.opacity(0.92))
                        .contentShape(Rectangle())
                        .accessibilityRepresentation {
                            Text(verbatim: preview)
                                .accessibilityIdentifier(pending ? "chat.partial" : "chat.answer." + (turn.answer?.id ?? turn.id))
                        }
                        .padding(.horizontal, 15).padding(.vertical, height < 140 ? 1 : 4)
                }
            }
            if actions {
                HStack(spacing: navigation == nil ? 8 : 4) {
                    if hasDetail || long {
                        Button { open(.answer) } label: {
                            Label(hasDetail ? "详细推演" : "展开全文", systemImage: "arrow.up.right").starPill()
                        }.accessibilityIdentifier("chat.detail")
                    }
                    if sources {
                        Button { open(.sources) } label: { Text("出处").starPill() }
                            .accessibilityIdentifier("chat.citations")
                    }
                    Spacer(minLength: 0)
                    if let navigation { navigation }
                    else if swipeHint {
                        ViewThatFits(in: .horizontal) {
                            Text("上下滑动切换").fixedSize()
                            Image(systemName: "arrow.up.arrow.down")
                        }
                        .font(.caption2).foregroundStyle(.white.opacity(0.65))
                        .accessibilityHidden(true)
                    }
                }
                .overlay(alignment: .top) { Divider().overlay(.white.opacity(0.09)) }
                .padding(.horizontal, navigation == nil ? 14 : 8).padding(.bottom, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(StarPanel())
        .clipped()
    }

    private func summary(_ text: String, lines: Int?) -> some View {
        let sample = text.prefix(200)
        let split = sample.firstIndex(where: { "。！？\n".contains($0) }).map { sample.index(after: $0) } ?? sample.endIndex
        let title = String(sample[..<split])
        let next = sample[split...].trimmingCharacters(in: .whitespacesAndNewlines)
        let emoji = title.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xfe0f }
        return VStack(alignment: .leading, spacing: compact ? 3 : 6) {
            Text(GuiguiTopicClassifier.styled(title.trimmingCharacters(in: .whitespacesAndNewlines)))
                .font(emoji ? .body : .custom("GuiguiInkSong-Regular", size: compact ? 16 : 18, relativeTo: .body))
                .lineLimit(lines.map { min(2, $0) }).layoutPriority(1)
            if lines != 1 && !next.isEmpty {
                Text(GuiguiTopicClassifier.styled(next))
                    .font(compact ? .subheadline : .body)
                    .lineSpacing(compact ? 3 : 5).lineLimit(lines.map { min(4, $0 - 1) })
            }
        }
    }
}

struct GuiguiStarDetail: View {
    @EnvironmentObject private var store: GuiguiStore
    let turn: GuiguiStarTurn
    @ObservedObject var stream: GuiguiStreamingText
    let pending: Bool
    let target: StarReading
    let reading: GuiguiStarPosition
    @State private var offset: CGFloat = 0
    @State private var scrolled = false
    @State private var pageHeight: CGFloat = 0
    let canAsk: Bool
    let onShape: (GuiguiShapeContext) -> Void
    let onAsk: (String) -> Void
    let shrink: () -> Void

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
                                if let detail = message.detail, !detail.isEmpty {
                                    VStack(alignment: .leading, spacing: 9) {
                                        Label("详细推演", systemImage: "sparkle")
                                            .font(.subheadline).foregroundStyle(.secondary)
                                        GuiguiAnswerText(text: detail, streaming: false, star: true)
                                            .accessibilityIdentifier("chat.detail.text").starInset()
                                    }
                                }
                                if !message.citations.isEmpty {
                                    sources(message.citations).id(StarReading.sources)
                                }
                                if canAsk { StarFollowups(turn: turn, onAsk: onAsk) }
                            } else if pending {
                                if let progress = store.thinkingProgress {
                                    GuiguiThinkingCaption(progress: progress, startedAt: store.chat.startedAt)
                                        .frame(maxWidth: .infinity)
                                }
                                if !stream.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    GuiguiAnswerText(text: stream.text.trimmingCharacters(in: .whitespacesAndNewlines),
                                                     streaming: true, star: true)
                                        .accessibilityIdentifier("chat.partial")
                                }
                                if let issue = store.turnIssue { Text(issue).foregroundStyle(.secondary) }
                            } else {
                                Text("这条提问还没有回答。").foregroundStyle(.secondary)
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
                            LinearGradient(colors: [Color(red: 0.059, green: 0.067, blue: 0.094), .clear],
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
                        if reading.expanded != nil { reading.readingOffset = offset }
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .background(StarPanel(large: true))
        .accessibilityElement(children: .contain)
    }

    private func question(_ user: GuiguiMessage, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ChatMessagePhotos(message: user, token: store.session?.token, viewportHeight: height)
            Text(verbatim: "问：" + user.content)
                .font(.subheadline).textSelection(.enabled).foregroundStyle(.white.opacity(0.78))
            if let ref = turn.visibleReference {
                let valid = store.accepts(ref)
                let label = ref.label + (valid ? "" : " · 资料已更改")
                if ref.isRipple {
                    Text(label).font(.footnote).accessibilityIdentifier("chat.ripple.reading")
                } else {
                    Button { onShape(ref) } label: {
                        Label(label, systemImage: "sparkles").font(.footnote).frame(minHeight: 44)
                    }.disabled(!valid).accessibilityIdentifier("chat.shape.open." + user.id)
                }
            }
        }
        .starInset()
    }

    private func sources(_ citations: [GuiguiCitation]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(citations.allSatisfy(\.isRule) ? "参考依据" : "典籍出处", systemImage: "book")
                .font(.subheadline).foregroundStyle(.secondary)
            ForEach(Array(citations.enumerated()), id: \.offset) { index, citation in
                VStack(alignment: .leading, spacing: 7) {
                    Text(verbatim: citation.title + " · " + citation.chapter)
                    if !citation.isRule, let quote = citation.quote, !quote.isEmpty {
                        Text(verbatim: "「\(quote)」").lineSpacing(4)
                            .contextMenu { Button("复制原文") { UIPasteboard.general.string = quote } }
                    }
                }
                .textSelection(.enabled).font(.subheadline).starInset()
                .id("chat.star.citation.\(index)")
            }
        }
    }
}

private extension View {
    func starInset() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(11).background(.white.opacity(0.038))
            .overlay(alignment: .leading) { Rectangle().fill(.white.opacity(0.34)).frame(width: 1.4) }
            .clipShape(RoundedRectangle(cornerRadius: 9))
    }
}
