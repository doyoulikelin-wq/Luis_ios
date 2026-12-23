import SwiftUI

struct GuiguiStarToggle: View {
    @EnvironmentObject private var store: GuiguiStore
    let active: Bool
    private var silver: Color { active ? Color(red: 0.88, green: 0.92, blue: 1) : Color(red: 0.16, green: 0.27, blue: 0.45) }

    var body: some View {
        Button { store.chat.show(active ? .renli : .tianji) } label: {
            Image(systemName: "sparkle")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(active ? GuiguiStyle.stage : silver)
                .frame(width: 27, height: 27)
                .background(silver.opacity(active ? 1 : 0.06), in: Circle())
                .overlay { Circle().strokeBorder(silver.opacity(0.86), lineWidth: 1) }
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(active ? "切到人理" : "切到天机")
        .accessibilityValue(active ? "当前是天机" : "当前是人理")
        .accessibilityHint(active ? "和癸癸聊日常和心事" : "在星空里问命理、看风水")
        .accessibilityIdentifier("chat.star.toggle")
    }
}

extension GuiguiStarTurn {
    var topic: String {
        if answer?.answerMode == .renli { return "日常闲叙" }
        return GuiguiTopicClassifier.title(for: question?.content ?? "", continuing: previousQuestion)
    }
    var imageCount: Int { question?.imageCount ?? 0 }
    var visibleReference: GuiguiShapeContext? {
        guard let reference, !reference.isRipple || reference.mode == "explicit" else { return nil }
        return reference
    }
}

// The two reading surfaces share a conversation, but each keeps its own place.
@Observable final class GuiguiStarPosition {
    var past: String?
    var pageCount = 20
    var expanded: StarReading?
    @ObservationIgnored var readingOffset: CGFloat?

    func followLatest() {
        past = nil
        expanded = nil
        readingOffset = nil
    }

    @discardableResult
    func locate(_ messageID: String, in messages: [GuiguiMessage]) -> Bool {
        let turns = GuiguiStarTurn.pair(messages, pendingReference: nil, startedAt: nil)
        guard let index = turns.firstIndex(where: {
            $0.answer?.id == messageID || $0.question?.id == messageID || $0.answer?.clientID == messageID
        }) else { return false }
        followLatest()
        // The regular orbit clamps selection to its loaded window. Reveal the
        // requested page before setting past, also for an unpaired old answer.
        let distance = turns.count - index
        pageCount = max(pageCount, ((distance + 19) / 20) * 20)
        if distance > 1 { past = turns[index].id }
        return true
    }
}

// Keep the stream in the live card. Scrubbing does not re-pair an entire conversation.
struct GuiguiStarTrackStage: View {
    @EnvironmentObject private var store: GuiguiStore
    let reading: GuiguiStarPosition
    @FocusState.Binding var focused: Bool
    @Binding var prompts: GuiguiQuickPrompts?
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 49
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let canSuggest: Bool
    let onChart: () -> Void
    let onShape: (GuiguiShapeContext) -> Void

    var body: some View {
        let pending = store.sending || store.failedDraft != nil
        let turns = GuiguiStarTurn.pair(store.messages, pendingReference: store.chat.pendingReference,
                                        startedAt: pending ? store.chat.startedAt : nil)
        let canAsk = canSuggest && !store.sending && store.failedDraft == nil && !store.loadingMessages
        if turns.isEmpty {
            GeometryReader { proxy in
                let h = proxy.size.height
                ZStack {
                    GuiguiStarSky(position: 0, keyboard: focused).opacity(0.42)
                    if focused {
                        Color.clear.contentShape(Rectangle()).onTapGesture { focused = false }
                            .accessibilityHidden(true)
                    }
                    if store.loadingMessages {
                        ProgressView()
                    } else {
                        VStack(spacing: 0) {
                            let size = min(136, h * 0.30)
                            GuiguiStarCompanion(topic: "", thinking: false, keyboard: focused,
                                                 moving: false, step: 0, landing: 0)
                                .frame(width: size, height: size)
                            if canAsk && !focused && h > 240 {
                                GuiguiQuickEntries(prompts: $prompts, star: true,
                                                   rowHeight: min(64, max(44, rowHeight)), onChart: onChart)
                                    .padding(.horizontal, 19).padding(.vertical, 5)
                                    .background(StarPanel().opacity(reduceTransparency ? 1 : 0.81))
                                    .padding(.horizontal, 23).padding(.top, 8)
                                    .accessibilityElement(children: .contain)
                            } else if !focused && !store.draft.isEmpty && h > 125 && store.chat.displayMode == .tianji {
                                Text("天机 · 命理与风水").font(.custom("GuiguiInkSong-Regular", size: 17))
                                    .tracking(3).foregroundStyle(.white.opacity(0.75)).padding(.top, 10)
                            }
                        }
                        .padding(.bottom, focused ? 0 : h * 0.045)
                    }
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        } else {
            StarOrbit(turns: turns, reading: reading, focused: $focused, canAsk: canAsk, onShape: onShape)
        }
    }
}

private struct StarLayout {
    let width, height, top, cardWidth, cardHeight, questionHeight, roleSize: CGFloat
    let tight, inlineHistory: Bool

    init(_ size: CGSize, keyboard: Bool, inHistory: Bool, textHeight: CGFloat?) {
        width = size.width
        height = size.height
        tight = keyboard || height < 435
        cardWidth = max(1, width - 46)
        // In a short viewport the history buttons share the card footer.
        inlineHistory = inHistory && tight && height >= 164
        let room = max(0, height - ((!tight || (inHistory && !inlineHistory)) ? 48 : 0))
        let start = min(tight ? 68 : 148, height * (tight ? 0.20 : 0.26), max(0, room - 164))
        let lower = room - start
        let reserve = max(0, min(lower - 118, tight ? 98 : 153, lower * (tight ? 0.27 : 0.37)))
        let capacity = max(0, min(245, lower - reserve))
        // Center completed short answers around the same point as the full card.
        // Leave room for the 46 pt header, 48 pt controls and body insets.
        if let textHeight, !tight {
            cardHeight = min(capacity, max(164, textHeight + 126))
        } else {
            cardHeight = capacity
        }
        top = start + (capacity - cardHeight) / 2
        roleSize = min(tight ? 60 : 96, top)
        questionHeight = min(tight ? 100 : 138, max(0, room - top - cardHeight - (tight ? 2 : 15)))
    }

    func y(_ depth: CGFloat) -> CGFloat {
        if depth < 0 { return top - depth * (height - top) }
        if tight { return max(2, top - depth * min(20, top * 0.30)) }
        return top - (top - 8) * (1 - pow(0.60, depth))
    }

    func opacity(_ depth: CGFloat) -> Double {
        let fade = tight ? 0.70 : 0.58
        if depth < -0.28 { return max(0, 1 + (depth + 0.28) / 0.72) }
        if depth <= 0.36 { return 1 }
        if depth < 1 { return 1 - (1 - fade) * (depth - 0.36) / 0.64 }
        return pow(fade, depth)
    }
}

private struct StarOrbit: View {
    @EnvironmentObject private var store: GuiguiStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let turns: [GuiguiStarTurn]
    let reading: GuiguiStarPosition
    @FocusState.Binding var focused: Bool
    let canAsk: Bool
    let onShape: (GuiguiShapeContext) -> Void

    @State private var answerHeights: [String: CGFloat] = [:]
    @State private var landing = 0
    @GestureState private var drag: CGFloat = 0
    @GestureState private var scrub: CGFloat?

    private var last: Int { turns.count - 1 }
    private var first: Int { max(0, turns.count - reading.pageCount) }
    private var index: Int {
        guard let id = reading.past, let i = turns.firstIndex(where: { $0.id == id }) else { return last }
        return max(first, i)
    }
    private var position: CGFloat {
        guard !reduceMotion else { return CGFloat(index) }
        return min(CGFloat(last), max(CGFloat(first), scrub ?? CGFloat(index) + drag))
    }

    var body: some View {
        GeometryReader { proxy in
            let measured = turns[index].answer.flatMap { answerHeights[$0.id] }
            let layout = StarLayout(proxy.size, keyboard: focused, inHistory: index < last, textHeight: measured)
            ZStack {
                // Keep both cards above the opaque sky during the cross-fade.
                GuiguiStarSky(position: position, keyboard: focused)
                    .zIndex(-1)
                if let expanded = reading.expanded {
                    GuiguiStarDetail(turn: turns[index], stream: store.streaming,
                                      pending: isPending(index), target: expanded, reading: reading,
                                      canAsk: canAsk && (index == last || historicalReference != nil),
                                      onShape: onShape, onAsk: ask, shrink: { setReading(nil) })
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .zIndex(1)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.91).combined(with: .opacity))
                } else {
                    // Only the fixed-height previews are bounded. Expanded answers use full Dynamic Type.
                    orbit(layout)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .contentShape(Rectangle())
                        // A drag starting on a question or zoom control must not also open it.
                        .highPriorityGesture(turnGesture())
                        .accessibilityScrollAction { edge in
                            if edge == .top { select(index - 1) }
                            if edge == .bottom { select(index + 1) }
                        }
                    if last > first {
                        timeline(layout)
                    }
                }
            }
            .frame(width: layout.width, height: layout.height)
            .clipped()
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: focused)
        }
        .onChange(of: store.sending) { _, busy in
            if busy {
                setReading(nil)
                select(last)
            } else if store.failedDraft == nil && turns[index].answer != nil && index == last && reading.expanded == nil {
                landing &+= 1
            }
        }
    }

    private func isPending(_ i: Int) -> Bool {
        i == last && turns[i].answer == nil && (store.sending || store.failedDraft != nil)
    }

    private func setReading(_ target: StarReading?) {
        if target != nil { store.chat.keepReading() }
        focused = false
        reading.readingOffset = nil
        withAnimation(.easeInOut(duration: reduceMotion ? 0.14 : 0.23)) { reading.expanded = target }
    }

    // A question such as “这个时辰” otherwise refers to the last answer on the server.
    private var historicalReference: GuiguiShapeContext? {
        guard index < last, let ref = turns[index].visibleReference, ref.mode == "explicit",
              store.accepts(ref) else { return nil }
        return ref
    }

    private func ask(_ question: String) {
        let reference = historicalReference
        guard canAsk, index == last || reference != nil else { return }
        setReading(nil)
        Task { await store.send(question: question, reference: reference) }
    }

    private func select(_ requested: Int) {
        let target = min(last, max(first, requested))
        if target < last { store.chat.keepReading() }
        if target != index && store.hapticsEnabled {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.88)) {
            reading.past = target == last ? nil : turns[target].id
        }
    }

    private func turnGesture() -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                if index > first && value.translation.height > abs(value.translation.width) {
                    store.chat.keepReading()
                }
            }
            .updating($drag) { value, offset, transaction in
                let dy = value.translation.height
                guard reading.expanded == nil, abs(dy) > abs(value.translation.width) else { return }
                transaction.animation = nil
                offset = max(-1, min(1, -dy / 205))
            }
            .onEnded { value in
                let dy = value.translation.height
                guard reading.expanded == nil, abs(dy) > abs(value.translation.width),
                      abs(dy) > 30 || abs(value.predictedEndTranslation.height) > 110 else { return }
                select(index + (dy > 0 ? -1 : 1))
            }
    }

    private func timeline(_ layout: StarLayout) -> some View {
        let span = min(CGFloat(last - first) * 18, max(44, layout.height * 0.58))
        func point(_ y: CGFloat) -> CGFloat {
            CGFloat(first) + min(1, max(0, (y - 12) / span)) * CGFloat(last - first)
        }
        return Canvas { context, size in
            for i in first...last {
                let active = i == Int(position.rounded())
                let y = 12 + span * CGFloat(i - first) / CGFloat(last - first)
                let r: CGFloat = active ? 4 : min(2.3, span / CGFloat(last - first) * 0.28)
                let dot = CGRect(x: size.width / 2 - r, y: y - r, width: 2 * r, height: 2 * r)
                context.fill(Path(ellipseIn: dot), with: .color(.white.opacity(active ? 0.96 : 0.33)))
            }
        }
        .frame(width: 24, height: span + 24)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in store.chat.keepReading() }
            .updating($scrub) { value, choice, _ in choice = point(value.location.y) }
            .onEnded { value in select(Int(point(value.location.y).rounded())) })
        .accessibilityElement()
        .accessibilityLabel("对话时间轴")
        .accessibilityValue("\(index + 1) / \(turns.count)")
        .accessibilityIdentifier("chat.timeline")
        .accessibilityAdjustableAction { direction in
            select(index + (direction == .increment ? 1 : -1))
        }
        .position(x: layout.width - 12, y: layout.height / 2)
    }

    private func orbit(_ layout: StarLayout) -> some View {
        let focus = Int(position.rounded())
        let reduced = reduceMotion
        let range = max(first, focus - 4)...min(last, focus + 1)
        let moving = drag != 0 || scrub != nil
        return ZStack(alignment: .top) {
            Color.clear.contentShape(Rectangle()).onTapGesture { focused = false }
                .allowsHitTesting(focused).accessibilityHidden(true)
            ForEach(range, id: \.self) { i in
                let depth = position - CGFloat(i)
                let active = i == focus
                let scale = depth >= 0 ? pow(layout.tight ? 0.90 : 0.78, depth) : 1 - 0.10 * depth
                if depth <= 3.6 && depth > -1 {
                    Group {
                        if active {
                            GuiguiStarCard(turn: turns[i], stream: store.streaming,
                                           pending: isPending(i), height: layout.cardHeight,
                                           compact: layout.tight, open: setReading,
                                           navigation: layout.inlineHistory ? historyButtons(compact: true) : nil,
                                           swipeHint: last > first && !layout.tight) { height in
                                guard let id = turns[i].answer?.id, answerHeights[id] != height else { return }
                                withAnimation(reduced || moving ? nil : .easeOut(duration: 0.18)) {
                                    answerHeights[id] = height
                                }
                            }
                        } else {
                            StarHistoryCard(turn: turns[i], compact: layout.tight, depth: depth)
                                .accessibilityRepresentation { EmptyView() }
                        }
                    }
                        .frame(width: layout.cardWidth, height: layout.cardHeight)
                        .scaleEffect(scale, anchor: .top)
                        .opacity(layout.opacity(depth))
                        .offset(y: layout.y(depth))
                        .allowsHitTesting(active && !moving)
                        .accessibilityHidden(!active)
                }
                if active && layout.questionHeight >= 28, let message = turns[i].question {
                    let ref = turns[i].visibleReference
                    let photos = turns[i].imageCount
                    let photoLabel = photos > 0 ? "\(photos) 张图片" : nil
                    Button {
                        if let ref, !ref.isRipple, store.accepts(ref) { onShape(ref) }
                        else { setReading(.answer) }
                    } label: {
                        GuiguiStarInscription(text: message.content, imageCount: turns[i].imageCount,
                                               reference: ref?.label, compact: layout.tight)
                            .frame(width: layout.width * 0.85, height: layout.questionHeight)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel([message.content, photoLabel, ref?.label].compactMap { $0 }.joined(separator: "，"))
                    .accessibilityIdentifier(ref.map { $0.isRipple ? "chat.ripple.reading" : "chat.shape.open." + message.id }
                                             ?? "chat.star.question")
                    .scaleEffect(max(0.72, 1 - depth * 0.17))
                    .opacity(max(0, 1 - abs(depth) * 1.6))
                    .offset(y: layout.top + layout.cardHeight + (layout.tight ? 2 : 15) - depth * 92)
                    .allowsHitTesting(active && !moving)
                    .accessibilityHidden(!active)
                }
            }
            if layout.top >= 32 {
                GuiguiStarCompanion(topic: turns[focus].topic, thinking: focus == last && store.thinkingProgress != nil,
                                    keyboard: layout.tight, moving: moving, step: focus, landing: landing)
                    .frame(width: layout.roleSize, height: layout.roleSize)
                    .offset(x: layout.tight ? layout.cardWidth / 2 - layout.roleSize / 2 - 40 : 0,
                            y: layout.top - layout.roleSize)
                    .accessibilityIdentifier("guigui.character")
            }
            if layout.height > 110 && !moving && !layout.inlineHistory {
                bottomControls(layout)
            }
        }
        .frame(width: layout.width, height: layout.height)
        .keyframeAnimator(initialValue: CGFloat.zero, trigger: landing) { content, dy in
            content.offset(y: reduced ? 0 : dy)
        } keyframes: { _ in
            CubicKeyframe(3, duration: 0.09)
            SpringKeyframe(0, duration: 0.36, spring: .bouncy)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.90), value: index)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.26), value: store.thinkingProgress != nil)
    }

    private func loadEarlier() {
        let target = first - 1
        reading.pageCount += 20
        select(target)
    }

    private func historyButtons(compact: Bool) -> StarHistoryButtons {
        StarHistoryButtons(compact: compact,
                           earlier: first > 0 && index == first ? loadEarlier : nil,
                           latest: { select(last) })
    }

    @ViewBuilder private func bottomControls(_ layout: StarLayout) -> some View {
        if index < last {
            historyButtons(compact: false)
                .frame(maxHeight: .infinity, alignment: .bottom)
        } else if !layout.tight && canAsk && turns[index].answer != nil {
            StarFollowups(turn: turns[index], onAsk: ask)
                .padding(.horizontal, 14)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }
}

struct StarHistoryButtons: View {
    let compact: Bool
    let earlier: (() -> Void)?
    let latest: () -> Void

    var body: some View {
        HStack(spacing: compact ? 2 : 10) {
            if let earlier {
                Button(action: earlier) {
                    if compact { Image(systemName: "arrow.up.to.line").starPill().frame(minWidth: 44) }
                    else { Text("更早的问答").starPill() }
                }
                .accessibilityLabel("更早的问答")
                .accessibilityIdentifier("chat.earlier")
            }
            Button(action: latest) {
                if compact && earlier != nil {
                    Image(systemName: "arrow.down.to.line").starPill().frame(minWidth: 44)
                } else {
                    Label("回到此刻", systemImage: "arrow.down").starPill()
                }
            }
            .accessibilityLabel("回到此刻")
            .accessibilityIdentifier("chat.latest")
        }
    }
}
