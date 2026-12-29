import SwiftUI

struct GuiguiTranscript: View {
    let onShape: (GuiguiShapeContext) -> Void
    let onImpressions: () -> Void
    var covered = false
    @EnvironmentObject var store: GuiguiStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var followsBottom: Bool
    @Binding var nearBottom: Bool

    private static let historyPageSize = 40
    @State private var firstVisibleIndex: Int?
    @State private var scrollRequest: UInt = 0
    @State private var resumeAfterReading = false

    var body: some View {
        ScrollViewReader { proxy in transcript(proxy) }
    }

    private func transcript(_ proxy: ScrollViewProxy) -> some View {
        let recentStart = max(0, store.messages.count - Self.historyPageSize)
        let start = min(firstVisibleIndex ?? recentStart, store.messages.count)
        let visible = store.messages[start...]
        let pending = pendingQuestionID
        let styles = TianjiReplyStyle.index(store.messages, visibleFrom: start,
                                            pending: store.chat.pendingMode == .tianji ? pending : nil)
        let endsInCard = visible.last.flatMap { styles[$0.id] } != nil
        let latest = pending == nil ? visible.last(where: { $0.role == "assistant" })?.id : nil
        // The latest everyday reply keeps its companion when a reading arrives.
        // The pending ordinary row and Home's progress row own the player themselves.
        let ordinary = visible.last { $0.role == "assistant" && $0.answerMode != .tianji }
        let pendingOrdinary = pending != nil && store.chat.pendingMode == .renli
        let avatarReply = !pendingOrdinary && (covered || store.chat.renliProgress == nil) ? ordinary?.id : nil
        // Pin the sole companion to the first visible reading. Moving it to a new
        // question would remove a 56 pt row above the original return anchor.
        let avatarQuestion = ordinary == nil && !styles.isEmpty && !pendingOrdinary
            ? visible.first(where: { $0.role == "user" })?.id : nil
        return GeometryReader { viewport in
            let compact = viewport.size.width < 370 || typeSize.isAccessibilitySize
            let inset: CGFloat = compact ? 12 : 19
            let width = max(1, viewport.size.width - 2 * inset)
            let limit = width * (compact ? 0.92 : 0.85)
            ScrollView {
                // A completed answer can span many screens. Its real height must survive
                // the handoff from the streaming row and the next keyboard transition.
                VStack(alignment: .leading, spacing: 0) {
                    if start > 0 {
                        Button("查看更早的消息") {
                            firstVisibleIndex = max(0, start - Self.historyPageSize)
                        }
                        .font(GuiguiType.text(.footnote)).foregroundStyle(ChatInk.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityIdentifier("chat.earlier")
                    }
                    ForEach(visible) { message in
                        if message.role == "user" {
                            questionRow(message, limit: limit, width: width, height: viewport.size.height,
                                        avatar: message.id == avatarQuestion)
                                .padding(.top, message.id == visible.first?.id ? 0 : 21)
                        } else if message.role == "assistant" {
                            reply(message, style: styles[message.id], latest: latest == message.id,
                                  avatar: avatarReply == message.id, limit: limit, proxy: proxy)
                                .padding(.top, 13)
                        }
                    }
                    if let pending, let mode = store.chat.pendingMode {
                        GuiguiPendingAnswer(stream: store.streaming, mode: mode, questionID: pending, style: styles[pending],
                                            limit: limit, covered: covered)
                    }
                    // A follow-up can insert the 44 pt return control below this viewport.
                    // Reserve its height in the end anchor, never between turns.
                    Color.clear.frame(height: 1)
                        .padding(.top, endsInCard ? 44 : 0)
                        .id("bottom")
                }
                .accessibilityHidden(covered)
                .padding(.horizontal, inset)
                .padding(.top, 16)
                .padding(.bottom, endsInCard ? 0 : 16)
                .background {
                    if #available(iOS 18.0, *) {
                        StopTranscriptGlide(requested: followsBottom && !nearBottom).allowsHitTesting(false)
                    } else {
                        GeometryReader { content in
                            Color.clear.preference(key: GuiguiNearBottom.self,
                                value: content.frame(in: .named("transcript")).maxY <= viewport.size.height + 36)
                        }
                    }
                }
            }
            .coordinateSpace(name: "transcript")
            .scrollDismissesKeyboard(.interactively)
            .modifier(GuiguiFollowScroll(proxy: proxy, follows: $followsBottom, nearBottom: $nearBottom,
                                         request: scrollRequest, stream: store.streaming,
                                         endsInReply: !store.sending && store.messages.last?.role == "assistant"))
            .accessibilityHidden(covered)
            .onChange(of: followsBottom) { _, follows in
                if follows && !nearBottom { requestScrollIfFollowing() }
                if !covered && !follows { store.chat.keepReading() }
            }
            .onChange(of: store.chat.displayMode) { _, mode in
                if mode == .tianji {
                    // Release the bottom edge before the keyboard or another turn changes the viewport.
                    resumeAfterReading = followsBottom
                    followsBottom = false
                } else if store.chat.tianjiCardID == nil || (resumeAfterReading && nearBottom) {
                    // An ordinary answer exits the reader at the new reply, not at the source card.
                    followLatest()
                }
            }
            .onChange(of: store.sending) { _, sending in
                if sending {
                    // The original card can be pages older than the new question.
                    // Leave both the loaded window and scroll offset alone while reading.
                    if store.chat.displayMode == .tianji {
                        resumeAfterReading = false
                        followsBottom = false
                        return
                    }
                    if store.messages.count - start > Self.historyPageSize * 2 {
                        firstVisibleIndex = recentStart
                    }
                    followLatest()
                } else {
                    requestScrollIfFollowing()
                }
            }
            .onChange(of: store.thread?.id, initial: true) { _, _ in
                firstVisibleIndex = recentStart
                followLatest()
            }
            .onChange(of: store.chat.pendingMode) { _, _ in requestScrollIfFollowing() }
            .onChange(of: store.impressions.preview?.inviteID) { _, id in
                if let id, store.messages.last?.id == id { requestScrollIfFollowing() }
            }
            .onChange(of: store.messages.last?.id) { _, _ in
                requestScrollIfFollowing()
            }
        }
        .foregroundStyle(ChatInk.ivory)
    }

    private var pendingQuestionID: String? {
        // Completion replaces the local question with a pair before sending clears.
        guard let question = store.messages.last, question.role == "user" else { return nil }
        if store.sending { return question.id }
        // A stopped turn with no visible fragment leaves the previous reply as the last one.
        guard store.failedDraft != nil, let mode = store.chat.pendingMode else { return nil }
        return store.streaming.renliText(for: mode) == nil ? nil : question.id
    }

    @ViewBuilder
    private func questionRow(_ message: GuiguiMessage, limit: CGFloat, width: CGFloat,
                             height: CGFloat, avatar: Bool) -> some View {
        if avatar {
            // The card stays full width. Never take space from a wide photo or reference.
            let beside = width - limit >= 50 && message.shape_context == nil
            let layout = beside ? AnyLayout(HStackLayout(alignment: .bottom, spacing: 2))
                                : AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            layout {
                if beside { RenliAvatarSlot(covered: covered) }
                question(message, limit: limit, height: height)
                if !beside { RenliAvatarSlot(covered: covered) }
            }
        } else {
            question(message, limit: limit, height: height)
        }
    }

    private func question(_ message: GuiguiMessage, limit: CGFloat, height: CGFloat) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            ChatMessagePhotos(message: message, token: store.session?.token, viewportHeight: height)
            if !message.content.isEmpty {
                Text(verbatim: message.content)
                    .font(GuiguiType.text(.body)).lineSpacing(4).textSelection(.enabled)
                    .modifier(RenliBubble(outgoing: true))
                    .frame(maxWidth: limit, alignment: .trailing)
            }
            if let ref = message.shape_context, !ref.isRipple || ref.mode == "explicit" {
                let tag = store.accepts(ref) ? ref.label : ref.label + " · 资料已更改"
                if ref.isRipple {
                    Text(tag).font(GuiguiType.text(.footnote)).foregroundStyle(ChatInk.secondary)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(ChatInk.field, in: RoundedRectangle(cornerRadius: 13))
                        .accessibilityIdentifier("chat.ripple.reading")
                } else {
                    Button { onShape(ref) } label: {
                        Label {
                            Text(tag).font(GuiguiType.text(.footnote))
                        } icon: {
                            Image(systemName: "sparkles").font(.footnote)
                        }
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .background(ChatInk.field, in: RoundedRectangle(cornerRadius: 13))
                    }
                    .disabled(!store.accepts(ref))
                    .accessibilityIdentifier("chat.shape.open." + message.id)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func reply(_ message: GuiguiMessage, style: TianjiReplyStyle?, latest: Bool,
                       avatar: Bool, limit: CGFloat, proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if let style {
                GuiguiTianjiReply(id: message.id, summary: message.renliSummary, style: style,
                                   streaming: false, showsShimmer: latest && !covered)
            } else {
                RenliReply(text: message.renliSummary, id: message.id, streaming: false,
                           avatar: avatar, covered: covered, limit: limit)
                GuiguiCitations(citations: message.citations, detail: message.detail) {
                    followsBottom = false
                    proxy.scrollTo(message.id, anchor: .top)
                }
                if message.id == store.impressions.preview?.inviteID {
                    Button(action: onImpressions) {
                        HStack(spacing: 10) {
                            Image(systemName: "sparkles").font(.body)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(store.spiritName)眼中的我").font(GuiguiType.text(.subheadline, emphasis: true))
                                Text("有个猜想，想让你看看").font(GuiguiType.text(.footnote)).foregroundStyle(ChatInk.secondary)
                            }
                            Image(systemName: "chevron.right").font(.caption)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(ChatInk.field, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .accessibilityIdentifier("impression.entry")
                    .padding(.top, 4)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func followLatest() {
        followsBottom = true
        requestScrollIfFollowing()
    }

    private func requestScrollIfFollowing() {
        if followsBottom { scrollRequest &+= 1 }
    }
}

// Keep these hairlines in the lower padding, even on a one-character reply.
private struct RenliWaterlines: Shape {
    func path(in rect: CGRect) -> Path {
        var lines = Path()
        lines.move(to: CGPoint(x: 1, y: 17))
        lines.addCurve(to: CGPoint(x: 69, y: 11), control1: CGPoint(x: 32, y: 18), control2: CGPoint(x: 45, y: 9))
        lines.addCurve(to: CGPoint(x: 118, y: 7), control1: CGPoint(x: 93, y: 13), control2: CGPoint(x: 100, y: 20))
        lines.move(to: CGPoint(x: 21, y: 20))
        lines.addCurve(to: CGPoint(x: 71, y: 14), control1: CGPoint(x: 43, y: 17), control2: CGPoint(x: 53, y: 12))
        lines.addCurve(to: CGPoint(x: 116, y: 11), control1: CGPoint(x: 89, y: 16), control2: CGPoint(x: 101, y: 21))
        lines.move(to: CGPoint(x: 25, y: 21))
        lines.addCurve(to: CGPoint(x: 106, y: 6), control1: CGPoint(x: 66, y: 20), control2: CGPoint(x: 67, y: 7))
        return lines.applying(CGAffineTransform(scaleX: rect.width / 118, y: rect.height / 22))
    }
}

private struct RenliBubble: ViewModifier {
    let outgoing: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let night = scheme == .dark
        let palette = InkChatPalette(star: false, dark: night)
        let paper = [palette.paper, palette.wash]
        let ink = [Color(white: night ? 0.863 : 0.255), Color(white: night ? 0.788 : 0.161)]
        let shape = UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: outgoing ? 20 : 5,
                                           bottomTrailingRadius: outgoing ? 5 : 20, topTrailingRadius: 20,
                                           style: .continuous)
        let edge = Color(white: night ? 0.96 : 0.12).opacity(contrast == .increased ? 0.55 : (night ? 0.23 : 0.17))
        content
            .foregroundStyle(outgoing ? Color(white: night ? 0.094 : 0.98) : palette.ink)
            .padding(.horizontal, 17).padding(.vertical, 11)
            .frame(minHeight: 48)
            .background {
                shape.fill(LinearGradient(colors: outgoing ? ink : paper,
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                    .opacity(outgoing || opaque || contrast == .increased ? 1 : 0.95)
                    .overlay(alignment: .bottomTrailing) {
                        if outgoing && contrast != .increased {
                            RenliWaterlines()
                                .stroke(Color(white: night ? 0.14 : 1).opacity(0.14),
                                        style: StrokeStyle(lineWidth: 0.7, lineCap: .round))
                                .frame(maxWidth: 92).frame(height: 14)
                                .padding(.leading, 14).padding(.trailing, 1).padding(.bottom, 0.5)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .overlay { shape.strokeBorder(edge, lineWidth: 0.8) }
                    .shadow(color: .black.opacity(night ? 0.13 : 0.05), radius: 5, y: 3)
            }
    }
}

private struct RenliAvatar: View {
    @EnvironmentObject private var store: GuiguiStore
    @EnvironmentObject private var character: GuiguiCharacterController

    var body: some View {
        // Reserve a stable hit target even when a wide prop needs a smaller canvas.
        let height = min(52, 60 * 384 / character.centeredWidth)
        Button { character.tapCharacter() } label: {
            Color.clear.frame(width: 48, height: 52)
                .overlay(alignment: .bottom) {
                    GuiguiCharacterView(controller: character, decorative: true)
                        .frame(width: 48, height: height)
                        .offset(y: height * 9 / 384)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(store.spiritName)
        .accessibilityHint("轻点和\(store.spiritName)互动，下拉展开后可拖动切换视角")
        .accessibilityIdentifier("chat.latest.character")
        .renliCompanionDrag()
    }
}

private struct RenliAvatarSlot: View {
    let covered: Bool
    @Environment(\.isEnabled) private var enabled
    @EnvironmentObject private var store: GuiguiStore

    var body: some View {
        // Home shows the separate thinking player only on the uncovered timeline.
        // Keep this surface attached across both legs of the reveal animation.
        let thinking = !covered && store.chat.renliProgress != nil
        let interactive = enabled && !covered && !thinking
        RenliAvatar()
            .layoutPriority(1)
            .opacity(thinking ? 0 : 1)
            .disabled(!interactive)
            .allowsHitTesting(interactive)
            .accessibilityHidden(!interactive)
    }
}

private struct RenliReply: View {
    let text: String
    let id: String
    let streaming: Bool
    let avatar: Bool
    let covered: Bool
    let limit: CGFloat

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if avatar { RenliAvatarSlot(covered: covered) }
            GuiguiAnswerText(text: text, streaming: streaming)
                .accessibilityIdentifier(streaming ? "chat.partial" : "chat.answer." + id)
                .modifier(RenliBubble(outgoing: false))
                .frame(maxWidth: limit, alignment: .leading)
        }
    }
}

// The history list can also put this label inside its own button.
struct GuiguiTianjiEntry: View {
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "sparkle").font(.body).accessibilityHidden(true)
            Text("详细推演").font(GuiguiType.text(.subheadline, emphasis: true))
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
    }
}

private struct GuiguiFollowScroll: ViewModifier {
    let proxy: ScrollViewProxy
    @Binding var follows: Bool
    @Binding var nearBottom: Bool
    let request: UInt
    let stream: GuiguiStreamingText
    let endsInReply: Bool
    @Environment(\.guiguiFontRevision) private var fontRevision
    @State private var legacyRevision: UInt = 0
    @State private var userScrolling = false

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.modifier(GuiguiEdgeScroll(follows: $follows, nearBottom: $nearBottom, request: request, stream: stream))
        } else {
            content
                .onPreferenceChange(GuiguiNearBottom.self) { near in
                    nearBottom = near
                    if userScrolling { follows = near }
                }
                .simultaneousGesture(DragGesture(minimumDistance: 4).onChanged { value in
                    userScrolling = true
                    if value.translation.height > 3 { follows = false }
                }.onEnded { _ in
                    userScrolling = false
                    follows = nearBottom
                })
                .onReceive(stream.$text.dropFirst()) { _ in
                    if follows && !userScrolling { legacyRevision &+= 1 }
                }
                .onChange(of: fontRevision) { _, _ in
                    // A finished reply can reflow without another stream update on iOS 17.
                    if endsInReply && follows && !userScrolling { legacyRevision &+= 1 }
                }
                .onChange(of: request) { _, _ in legacyRevision &+= 1 }
                .task(id: legacyRevision) {
                    // On iOS 17 the proxy may only resolve an ID after the view update finishes.
                    await Task.yield()
                    guard !Task.isCancelled, follows, !userScrolling else { return }
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
        }
    }
}

// ScrollPosition cannot interrupt an inertial swipe. Stop just the enclosing list
// when the reader explicitly requests the bottom, then use the normal bottom anchor.
@available(iOS 18.0, *)
private struct StopTranscriptGlide: UIViewRepresentable {
    let requested: Bool

    func makeUIView(context: Context) -> UIView { UIView() }

    func updateUIView(_ view: UIView, context: Context) {
        guard requested else { return }
        var ancestor = view.superview
        while let parent = ancestor {
            if let scroll = parent as? UIScrollView {
                if scroll.isDecelerating { scroll.stopScrollingAndZooming() }
                return
            }
            ancestor = parent.superview
        }
    }
}

@available(iOS 18.0, *)
private struct GuiguiEdgeScroll: ViewModifier {
    @Binding var follows: Bool
    @Binding var nearBottom: Bool
    let request: UInt
    let stream: GuiguiStreamingText
    @State private var revision: UInt = 0
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var userScrolling = false

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .defaultScrollAnchor(follows ? .bottom : nil, for: .sizeChanges)
            .onScrollPhaseChange { _, phase, context in
                let manual = phase == .interacting || phase == .decelerating
                if userScrolling && phase == .idle {
                    follows = context.geometry.contentSize.height - context.geometry.visibleRect.maxY <= 36
                    if follows { position.scrollTo(edge: .bottom) }
                }
                userScrolling = manual
            }
            // Geometry can report transient sizes while the keyboard and thinking stage move.
            // Only an intentional drag changes the user's choice to follow the conversation.
            .onScrollGeometryChange(for: Bool.self) {
                $0.contentSize.height - $0.visibleRect.maxY <= 36
            } action: { _, near in
                nearBottom = near
                if userScrolling { follows = near }
            }
            .onChange(of: follows) { _, resume in
                // An interrupted swipe may not deliver an idle phase.
                if resume && !nearBottom { userScrolling = false }
                if !resume && !userScrolling && position.edge == .bottom { position = ScrollPosition() }
            }
            .onReceive(stream.$text.dropFirst()) { _ in
                if follows && !userScrolling { revision &+= 1 }
            }
            .onChange(of: request) { _, _ in revision &+= 1 }
            .task(id: revision) {
                // Let the committed answer replace its streaming row before following the end.
                // Geometry only reports reading intent and never schedules a scroll.
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled, follows, !userScrolling else { return }
                position.scrollTo(edge: .bottom)
            }
    }
}

private struct GuiguiNearBottom: PreferenceKey {
    static let defaultValue = true
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value && nextValue() }
}

private extension GuiguiStreamingText {
    // Keep unclassified text and professional detail out of selection, copy and VoiceOver.
    func renliText(for mode: GuiguiAnswerMode) -> String? {
        let visible = mode == .tianji ? renliSummary : text
        return visible.contains(where: { !$0.isWhitespace }) ? visible : nil
    }
}

private struct GuiguiPendingAnswer: View {
    @EnvironmentObject private var store: GuiguiStore
    @ObservedObject var stream: GuiguiStreamingText
    let mode: GuiguiAnswerMode
    let questionID: String
    let style: TianjiReplyStyle?
    let limit: CGFloat
    let covered: Bool

    var body: some View {
        if let text = stream.renliText(for: mode) {
            Group {
                if mode == .tianji, let style {
                    GuiguiTianjiReply(id: questionID, summary: text, style: style,
                                       streaming: true, showsShimmer: !covered)
                } else {
                    RenliReply(text: text, id: questionID, streaming: true, avatar: store.chat.renliProgress == nil,
                               covered: covered, limit: limit)
                }
            }
            .padding(.top, 13)
        }
    }
}

/// Keep finished paragraphs in independent text layouts while the last one grows.
/// A single selectable text view for a multi-screen answer reshapes the whole answer on every delta.
struct GuiguiAnswerText: View {
    let text: String
    let streaming: Bool
    var star = false
    var originalText: String?
    var textForCopy: String { originalText ?? text }
    @ScaledMetric(relativeTo: .body) private var paragraphGap: CGFloat = 24

    private var blocks: [String] {
        if text.utf8.count < 1200 { return [text] }
        var result: [String] = []
        var current: String?
        for paragraph in text.components(separatedBy: "\n\n") {
            if let previous = current, previous.utf8.count >= 900 {
                result.append(previous)
                current = paragraph
            } else if current != nil {
                current?.append("\n\n" + paragraph)
            } else {
                current = paragraph
            }
        }
        if let current { result.append(current) }
        return result
    }

    var body: some View {
        let parts = blocks
        let paragraphs = VStack(alignment: .leading, spacing: paragraphGap) {
            ForEach(parts.indices, id: \.self) { i in
                if star {
                    StarParagraph(text: parts[i], answer: textForCopy)
                } else {
                    Text(verbatim: parts[i]).font(GuiguiType.text(.body))
                        .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        let passage = Group {
            if streaming || star { paragraphs } else { paragraphs.textSelection(.enabled) }
        }
        .accessibilityRepresentation { Text(verbatim: text) }
        if star {
            passage.accessibilityAction(named: "复制全文") { UIPasteboard.general.string = textForCopy }
        } else {
            passage.contextMenu { Button("复制全文") { UIPasteboard.general.string = text } }
        }
    }
}

// Native selection keeps the text in its scroll viewport. A context-menu
// snapshot of an entire answer would lift many screens over the title bar.
private struct StarParagraph: UIViewRepresentable {
    let text: String
    let answer: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @Environment(\.guiguiFontRevision) private var fontRevision

    // Highlight only short opening sentences. Do not rewrite or split
    // the text used for native selection, VoiceOver and full-answer copy.
    private static let lead = try! NSRegularExpression(pattern: #"(?m)^[^。！？!?；\r\n]{2,23}[。！？!?；]"#)

    final class Selectable: UITextView, UITextViewDelegate {
        var answer = ""
        var renderedSize: DynamicTypeSize?
        var renderedScheme: ColorScheme?
        var renderedFontRevision: Int?

        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange,
                      suggestedActions: [UIMenuElement]) -> UIMenu? {
            let copy = UIAction(title: "复制全文") { [weak self] _ in
                guard let self else { return }
                UIPasteboard.general.string = self.answer
                self.selectedTextRange = nil
            }
            return UIMenu(children: [copy] + suggestedActions)
        }
    }

    func makeUIView(context: Context) -> Selectable {
        let view = Selectable()
        view.delegate = view
        view.isEditable = false
        view.isScrollEnabled = false
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: Selectable, context: Context) {
        view.answer = answer
        let sameText = view.text == text
        let fontChanged = view.renderedFontRevision != fontRevision || view.renderedSize != typeSize
        guard !sameText || fontChanged || view.renderedScheme != scheme else { return }
        let selection = sameText ? view.selectedRange : nil
        view.renderedFontRevision = fontRevision
        view.renderedSize = typeSize
        view.renderedScheme = scheme
        let palette = InkChatPalette(star: true, dark: scheme == .dark)
        view.tintColor = UIColor(palette.tint)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 6
        style.lineBreakStrategy = .pushOut
        func answerFont(emphasis: Bool) -> UIFont {
            let face = emphasis ? "PingFangSC-Semibold" : "PingFangSC-Regular"
            let base = UIFont(name: face, size: 18) ?? .systemFont(ofSize: 18, weight: emphasis ? .semibold : .regular)
            return UIFontMetrics(forTextStyle: .body).scaledFont(for: base)
        }
        let content = NSMutableAttributedString(string: text, attributes: [
            .font: answerFont(emphasis: false),
            .foregroundColor: UIColor(palette.ink),
            .paragraphStyle: style
        ])
        let emphasis = answerFont(emphasis: true)
        let cyan = UIColor(red: 0.64, green: 0.92, blue: 1, alpha: 1)
        for match in Self.lead.matches(in: text, range: NSRange(location: 0, length: content.length)) {
            content.addAttributes([.font: emphasis, .foregroundColor: cyan], range: match.range)
        }
        let styled = GuiguiTopicClassifier.styled(text, scheme: scheme)
        for run in styled.runs {
            if let color = run[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] {
                content.addAttribute(.foregroundColor, value: UIColor(color), range: NSRange(run.range, in: styled))
            }
        }
        view.attributedText = content
        if let selection, selection.length > 0 { view.selectedRange = selection }
        if fontChanged { view.invalidateIntrinsicContentSize() }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Selectable, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        return uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
    }
}

struct GuiguiCitations: View {
    let citations: [GuiguiCitation]
    var detail: String? = nil
    var onReadDetail: () -> Void = {}
    @State private var expanded = false
    @State private var readingDetail = false

    var body: some View {
        if !citations.isEmpty || hasDetail {
            VStack(alignment: .leading, spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { controls }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 4) { controls }
                }
                if expanded {
                    ForEach(Array(citations.enumerated()), id: \.offset) { _, entry in
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(entry.title) · \(entry.chapter)")
                                .font(GuiguiType.text(.footnote, emphasis: true))
                                .foregroundStyle(ChatInk.secondary)
                            if !entry.isRule, let quote = entry.quote, !quote.isEmpty {
                                Text("原文「\(quote)」")
                                    .font(GuiguiType.text(.footnote))
                                    .foregroundStyle(ChatInk.ivory)
                                    .contextMenu {
                                        Button("复制原文") { UIPasteboard.general.string = quote }
                                    }
                            }
                        }
                        .textSelection(.enabled)
                    }
                }
                if readingDetail, let detail {
                    let panel = RoundedRectangle(cornerRadius: 14, style: .continuous)
                    GuiguiAnswerText(text: detail, streaming: false)
                        .accessibilityIdentifier("chat.detail.text")
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(ChatInk.field, in: panel)
                        .overlay { panel.strokeBorder(ChatInk.line, lineWidth: 1).allowsHitTesting(false) }
                        .padding(.top, expanded ? 6 : 0)
                }
            }
            .onChange(of: readingDetail) { _, isOpen in
                if isOpen { onReadDetail() }
            }
        }
    }

    private var hasDetail: Bool { detail?.isEmpty == false }

    @ViewBuilder private var controls: some View {
        if !citations.isEmpty {
            control("出处", icon: "book", isOpen: $expanded.animation(.easeOut(duration: 0.16)))
                .accessibilityIdentifier("chat.citations")
        }
        if hasDetail {
            control("详细分析", icon: "text.alignleft", isOpen: $readingDetail)
                .accessibilityIdentifier("chat.detail")
        }
    }

    private func control(_ title: String, icon: String, isOpen: Binding<Bool>) -> some View {
        Button { isOpen.wrappedValue.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.footnote)
                Text(title).font(GuiguiType.text(.footnote))
                Image(systemName: isOpen.wrappedValue ? "chevron.up" : "chevron.down").font(.caption2)
            }.padding(.horizontal, 11).padding(.vertical, 6)
            .background(ChatInk.field, in: Capsule())
            .overlay { Capsule().strokeBorder(ChatInk.line, lineWidth: 0.65) }
            .frame(minHeight: hasDetail ? 44 : nil)
            .contentShape(Rectangle())
        }
        .foregroundStyle(ChatInk.ivory).buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityValue(isOpen.wrappedValue ? "已展开" : "已收起")
    }
}
