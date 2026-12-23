import SwiftUI

struct GuiguiTranscript: View {
    let onShape: (GuiguiShapeContext) -> Void
    let onImpressions: () -> Void
    var covered = false
    @EnvironmentObject var store: GuiguiStore
    @Binding var followsBottom: Bool
    @Binding var nearBottom: Bool

    private static let historyPageSize = 40
    @State private var firstVisibleIndex: Int?
    @State private var scrollRequest: UInt = 0

    var body: some View {
        ScrollViewReader { proxy in transcript(proxy) }
    }

    private func transcript(_ proxy: ScrollViewProxy) -> some View {
        let recentStart = max(0, store.messages.count - Self.historyPageSize)
        let start = min(firstVisibleIndex ?? recentStart, store.messages.count)
        return GeometryReader { viewport in
            ScrollView {
                // A completed answer can span many screens. Its real height must survive
                // the handoff from the streaming row and the next keyboard transition.
                VStack(alignment: .leading, spacing: 19) {
                    if start > 0 {
                        Button("查看更早的消息") {
                            firstVisibleIndex = max(0, start - Self.historyPageSize)
                        }
                        .font(.footnote).foregroundStyle(ChatInk.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityIdentifier("chat.earlier")
                    }
                    ForEach(store.messages[start...]) { message in
                        if message.role == "user" {
                            HStack {
                                Spacer(minLength: 29)
                                VStack(alignment: .trailing, spacing: 4) {
                                    ChatMessagePhotos(message: message, token: store.session?.token, viewportHeight: viewport.size.height)
                                    if !message.content.isEmpty {
                                        Text(verbatim: message.content).textSelection(.enabled).padding(.vertical, 10).padding(.horizontal, 14)
                                            .background(ChatInk.bubble, in: RoundedRectangle(cornerRadius: 17))
                                    }
                                    if let ref = message.shape_context, !ref.isRipple || ref.mode == "explicit" {
                                        let tag = store.accepts(ref) ? ref.label : ref.label + " · 资料已更改"
                                        if ref.isRipple {
                                            Text(tag).font(.footnote).foregroundStyle(ChatInk.secondary)
                                                .accessibilityIdentifier("chat.ripple.reading")
                                        } else {
                                            Button { onShape(ref) } label: {
                                                Label(tag, systemImage: "sparkles").font(.footnote).frame(minHeight: 38)
                                            }
                                            .disabled(!store.accepts(ref))
                                            .accessibilityIdentifier("chat.shape.open." + message.id)
                                        }
                                    }
                                }
                            }
                        } else if message.role == "assistant", message.answerMode == .tianji {
                            tianjiEntry(message.id, pending: false)
                        } else if message.role == "assistant" {
                            VStack(alignment: .leading, spacing: 7) {
                                GuiguiAnswerText(text: message.content, streaming: false)
                                    .accessibilityIdentifier("chat.answer." + message.id)
                                GuiguiCitations(citations: message.citations, detail: message.detail) {
                                    // Keep the conclusion and the beginning of a long analysis in view.
                                    followsBottom = false
                                    proxy.scrollTo(message.id, anchor: .top)
                                }
                                if message.id == store.impressions.preview?.inviteID {
                                    Button(action: onImpressions) {
                                        HStack(spacing: 10) {
                                            Image(systemName: "sparkles")
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text("癸癸眼中的我").font(.subheadline.weight(.medium))
                                                Text("有个猜想，想让你看看").font(.footnote).foregroundStyle(ChatInk.secondary)
                                            }
                                            Image(systemName: "chevron.right").font(.caption)
                                        }
                                        .padding(.horizontal, 14).padding(.vertical, 10)
                                        .background(ChatInk.field, in: RoundedRectangle(cornerRadius: 16))
                                    }
                                    .accessibilityIdentifier("impression.entry")
                                    .padding(.top, 4)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    if store.sending || store.failedDraft != nil {
                        // Never construct selectable / accessible text for an unclassified stream.
                        if store.chat.pendingMode == .tianji, let id = store.messages.last?.id {
                            tianjiEntry(id, pending: true)
                        } else if store.chat.pendingMode == .renli {
                            GuiguiPendingAnswer(stream: store.streaming)
                        }
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .accessibilityHidden(covered)
                .padding(18)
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
                                         request: scrollRequest, stream: store.streaming))
            .accessibilityHidden(covered)
            .onChange(of: followsBottom) { _, follows in
                if follows && !nearBottom { requestScrollIfFollowing() }
                if !covered && !follows { store.chat.keepReading() }
            }
            .onChange(of: store.sending) { _, sending in
                if sending {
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
        .foregroundStyle(ChatInk.ivory).background(ChatInk.surface)
    }

    private func tianjiEntry(_ id: String, pending: Bool) -> some View {
        Button { store.chat.openTianji(id) } label: {
            GuiguiTianjiEntry()
                .padding(.horizontal, 14)
                .background(ChatInk.field, in: RoundedRectangle(cornerRadius: 15))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("天机回答，查看")
        .accessibilityIdentifier(pending ? "chat.tianji.pending" : "chat.tianji." + id)
    }

    private func followLatest() {
        followsBottom = true
        requestScrollIfFollowing()
    }

    private func requestScrollIfFollowing() {
        if followsBottom { scrollRequest &+= 1 }
    }
}

// The whole row, including the trailing action, is one accessible button.
// The label never receives the answer body, detail, sources or a stream fragment.
struct GuiguiTianjiEntry: View {
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "sparkle").accessibilityHidden(true)
            Text("天机回答").font(.subheadline.weight(.medium))
            Spacer(minLength: 8)
            Text("查看").font(.subheadline)
            Image(systemName: "chevron.right").font(.caption).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 50)
        .contentShape(Rectangle())
    }
}

private struct GuiguiFollowScroll: ViewModifier {
    let proxy: ScrollViewProxy
    @Binding var follows: Bool
    @Binding var nearBottom: Bool
    let request: UInt
    let stream: GuiguiStreamingText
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

private struct GuiguiPendingAnswer: View {
    @ObservedObject var stream: GuiguiStreamingText
    var body: some View {
        if stream.text.contains(where: { !$0.isWhitespace }) {
            GuiguiAnswerText(text: stream.text, streaming: true)
                .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("chat.partial")
        }
    }
}

/// Keep finished paragraphs in independent text layouts while the last one grows.
/// A single selectable text view for a multi-screen answer reshapes the whole answer on every delta.
struct GuiguiAnswerText: View {
    let text: String
    let streaming: Bool
    var star = false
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
                    StarParagraph(text: parts[i], answer: text)
                } else {
                    Text(verbatim: parts[i]).lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        let passage = Group {
            if streaming || star { paragraphs } else { paragraphs.textSelection(.enabled) }
        }
        .accessibilityRepresentation { Text(verbatim: text) }
        if star {
            passage.accessibilityAction(named: "复制全文") { UIPasteboard.general.string = text }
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

    final class Selectable: UITextView, UITextViewDelegate {
        var answer = ""
        var renderedSize: DynamicTypeSize?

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
        view.tintColor = .lightGray
        return view
    }

    func updateUIView(_ view: Selectable, context: Context) {
        view.answer = answer
        guard view.text != text || view.renderedSize != typeSize else { return }
        view.renderedSize = typeSize
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 6
        let content = NSMutableAttributedString(string: text, attributes: [
            .font: UIFont.preferredFont(forTextStyle: .body, compatibleWith: view.traitCollection),
            .foregroundColor: UIColor.label,
            .paragraphStyle: style
        ])
        let styled = GuiguiTopicClassifier.styled(text)
        for run in styled.runs {
            if let color = run.foregroundColor {
                content.addAttribute(.foregroundColor, value: UIColor(color), range: NSRange(run.range, in: styled))
            }
        }
        view.attributedText = content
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
                                .foregroundStyle(ChatInk.secondary)
                            if !entry.isRule, let quote = entry.quote, !quote.isEmpty {
                                Text("原文「\(quote)」")
                                    .foregroundStyle(ChatInk.ivory)
                                    .contextMenu {
                                        Button("复制原文") { UIPasteboard.general.string = quote }
                                    }
                            }
                        }
                        .font(.footnote).textSelection(.enabled)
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
                Image(systemName: icon)
                Text(title)
                Image(systemName: isOpen.wrappedValue ? "chevron.up" : "chevron.down").font(.caption2)
            }.padding(.horizontal, 11).padding(.vertical, 6)
            .background(ChatInk.field, in: Capsule())
            .overlay { Capsule().strokeBorder(ChatInk.line, lineWidth: 0.65) }
            .frame(minHeight: hasDetail ? 44 : nil)
            .contentShape(Rectangle())
        }
        .font(.footnote).foregroundStyle(ChatInk.ivory).buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityValue(isOpen.wrappedValue ? "已展开" : "已收起")
    }
}
