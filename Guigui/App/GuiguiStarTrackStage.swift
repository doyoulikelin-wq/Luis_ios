import SwiftUI

struct GuiguiStarToggle: View {
    @EnvironmentObject private var store: GuiguiStore
    let active: Bool

    var body: some View {
        Button { store.chat.show(active ? .renli : .tianji) } label: {
            Image(systemName: "sparkle")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(active ? ChatInk.surface : ChatInk.ivory)
                .frame(width: 27, height: 27)
                .background(ChatInk.ivory.opacity(active ? 1 : 0.06), in: Circle())
                .overlay { Circle().strokeBorder(ChatInk.ivory.opacity(0.86), lineWidth: 1) }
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
    fileprivate var trackSelection: (id: String, index: Int)?
    // Capture the turn when opening the page. A streamed question can receive a
    // different server ID on completion without becoming a different reading.
    fileprivate(set) var openedTurnID: String? {
        didSet { readingOffset = nil }
    }
    @ObservationIgnored var readingOffset: CGFloat?

    func saveOffset(_ offset: CGFloat, for turnID: String) {
        guard expanded != nil, openedTurnID == turnID else { return }
        readingOffset = offset
    }

    func followLatest() {
        trackSelection = nil
        past = nil
        expanded = nil
        openedTurnID = nil
    }

    @discardableResult
    func locate(_ messageID: String, in messages: [GuiguiMessage]) -> Bool {
        let turns = GuiguiStarTurn.pair(messages, pendingReference: nil, startedAt: nil)
        guard let index = turns.firstIndex(where: {
            $0.answer?.id == messageID || $0.question?.id == messageID || $0.answer?.clientID == messageID
        }) else { return false }
        followLatest()
        openedTurnID = turns[index].id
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
    @Environment(\.colorScheme) private var scheme
    let reading: GuiguiStarPosition
    @FocusState.Binding var focused: Bool
    @Binding var prompts: GuiguiQuickPrompts?
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 49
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
                            let normalSize = max(0, min(120, h * 0.26))
                            let size = focused ? min(h, max(64, normalSize)) : normalSize
                            if !focused || size >= 44 {
                                GuiguiStarCompanion(topic: "", thinking: false, keyboard: focused,
                                                     moving: false, step: 0, landing: 0)
                                    .frame(width: size, height: size)
                            }
                            if canAsk && !focused && h > 240 {
                                GuiguiQuickEntries(prompts: $prompts, star: true,
                                                   rowHeight: min(64, max(44, rowHeight)), onChart: onChart)
                                    .padding(.horizontal, 19).padding(.vertical, 5)
                                    .background(StarPanel())
                                    .padding(.horizontal, 23).padding(.top, 8)
                                    .accessibilityElement(children: .contain)
                            } else if !focused && !store.draft.isEmpty && h > 125 && store.chat.displayMode == .tianji {
                                Text("天机 · 命理与风水").font(GuiguiType.font(17, emphasis: true))
                                    .tracking(3).foregroundStyle(InkChatPalette(star: true, dark: scheme == .dark).title)
                                    .padding(.top, 10)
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
    let waypoints: [CGPoint]

    init(_ size: CGSize, keyboard: Bool, inHistory: Bool, textHeight: CGFloat?,
         controlsHeight: CGFloat, historyCount: Int, drag: CGFloat) {
        width = size.width
        height = size.height
        tight = keyboard || height < 420
        cardWidth = max(1, width - 48)
        // On a short keyboard viewport the return arrows share the answer footer.
        inlineHistory = inHistory && tight && height >= 118
        let room = max(0, height - (inlineHistory ? 0 : controlsHeight))
        let gap: CGFloat = tight ? 5 : 16
        let questionRoom = min(tight ? 100 : 158, room * (tight ? 0.26 : 0.29),
                               max(0, room - (tight ? 116 : 212) - gap))
        questionHeight = questionRoom >= 32 ? questionRoom : 0
        let available = room - (questionHeight > 0 ? questionHeight + gap : 0)
        let start = min(tight ? 52 : 116, height * (tight ? 0.14 : 0.18),
                        max(0, available - (tight ? 146 : 198)))
        let capacity = max(0, min(320, available - start))
        let side: CGFloat = capacity < 180 ? 44 : (tight || width < 355 ? 48 : 64)
        roleSize = capacity >= 116 ? side : 0
        if let textHeight {
            // Only the header, rendered lines, insets and companion row need paper.
            cardHeight = min(capacity, 46 + roleSize + max(24, textHeight + (tight ? 8 : 14)))
        } else {
            cardHeight = capacity
        }
        top = start + min(14, (capacity - cardHeight) * 0.16)
        // History labels, the active folio and the sky use the exact same local points.
        let titleY = top + 23
        var points: [CGPoint] = []
        // Keep the 44 pt tap targets distinct even while the keyboard is moving.
        if historyCount >= 1 && top >= 43 {
            // The track follows a pull. The current heading and the character's
            // footing stay on the same sheet until the user commits a turn.
            let centre = titleY * (top >= 88 ? 0.53 : 0.34)
            let previousY = min(titleY - 44, max(top >= 88 ? 66 : 22, centre - drag * 16))
            if historyCount >= 2 && top >= 88 {
                points.append(CGPoint(x: width * 0.16, y: min(26, previousY - 44)))
            }
            points.append(CGPoint(x: width * 0.55, y: previousY))
        }
        points.append(CGPoint(x: 31, y: titleY))
        waypoints = points
    }
}

private struct StarOrbit: View {
    @EnvironmentObject private var store: GuiguiStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let turns: [GuiguiStarTurn]
    let reading: GuiguiStarPosition
    @FocusState.Binding var focused: Bool
    let canAsk: Bool
    let onShape: (GuiguiShapeContext) -> Void

    @Environment(\.guiguiFontRevision) private var fontRevision
    @State private var answerHeights: [String: CGFloat] = [:]
    @State private var landing = 0
    @State private var controlsHeight: CGFloat = 44
    @GestureState private var drag: CGFloat?
    @GestureState private var trackingTimeline = false
    @State private var scrub: CGFloat?

    private var last: Int { turns.count - 1 }
    private var first: Int { max(0, turns.count - reading.pageCount) }
    private var index: Int {
        guard let id = reading.past, let i = turns.firstIndex(where: { $0.id == id }) else { return last }
        return max(first, i)
    }
    // Either half can change independently when history is reloaded or a new turn arrives.
    private var userSelected: Bool {
        guard let selected = reading.trackSelection, selected.index == index else { return false }
        return selected.id == turns[selected.index].id
    }
    // Only the timeline previews another page. Rounding an ordinary pull at
    // half a step used to swap the text and measured height before release.
    private var visibleIndex: Int {
        guard let scrub else { return index }
        return min(last, max(first, Int(scrub.rounded())))
    }
    private var position: CGFloat {
        guard !reduceMotion else { return CGFloat(visibleIndex) }
        return min(CGFloat(last), max(CGFloat(first), scrub ?? CGFloat(index) + (drag ?? 0)))
    }

    var body: some View {
        GeometryReader { proxy in
            let focus = visibleIndex
            let measured = turns[focus].answer.flatMap { answerHeights[$0.id] }
            let layout = StarLayout(proxy.size, keyboard: focused, inHistory: focus < last,
                                    textHeight: measured, controlsHeight: controlsHeight,
                                    historyCount: focus - first,
                                    drag: reduceMotion ? 0 : drag ?? 0)
            ZStack {
                if let expanded = reading.expanded, let openedTurnID = reading.openedTurnID {
                    GuiguiStarDetail(turn: turns[index], stream: store.streaming,
                                      pending: isPending(index), target: expanded, reading: reading,
                                      openedTurnID: openedTurnID,
                                      canAsk: canAsk && (index == last || historicalReference != nil),
                                      onShape: onShape, onAsk: ask, shrink: { setReading(nil) })
                        .id(openedTurnID)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .zIndex(1)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.91).combined(with: .opacity))
                } else {
                    GuiguiStarSky(position: position, keyboard: focused, waypoints: layout.waypoints)
                        .allowsHitTesting(false)
                    // Only the fixed-height previews are bounded. Expanded answers use full Dynamic Type.
                    orbit(layout, focus: focus)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .contentShape(Rectangle())
                        // A drag starting on a question or zoom control must not also open it.
                        .highPriorityGesture(turnGesture())
                        .accessibilityScrollAction { edge in
                            if edge == .top { select(index - 1, viaTrack: true) }
                            if edge == .bottom { select(index + 1, viaTrack: true) }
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
        .onChange(of: fontRevision) { _, _ in
            // The on-screen preview remeasures live. Do not reuse off-screen heights after a font switch.
            let visible = reading.expanded == nil ? turns[visibleIndex].answer?.id : nil
            answerHeights = answerHeights.filter { $0.key == visible }
        }
        .onChange(of: userSelected) { _, valid in
            if !valid { reading.trackSelection = nil }
        }
        .onChange(of: trackingTimeline) { _, active in
            // A system cancellation has no onEnded. Discard only that preview.
            if !active && scrub != nil { scrub = nil }
        }
        .onChange(of: store.sending) { _, busy in
            if busy {
                // A retry reuses the pending question ID. A new question, even
                // with identical text, gets a fresh ID and returns to the orbit.
                if reading.expanded == .answer, reading.past == nil,
                   isPending(last), reading.openedTurnID == turns[last].id { return }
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
        reading.openedTurnID = target == nil ? nil : turns[index].id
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

    private func select(_ requested: Int, viaTrack: Bool = false) {
        let target = min(last, max(first, requested))
        let changed = target != index
        if target < last { store.chat.keepReading() }
        if changed && store.hapticsEnabled {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.88)) {
            reading.trackSelection = viaTrack && changed ? (turns[target].id, target) : nil
            reading.past = target == last ? nil : turns[target].id
            // Commit and remove the preview in the same update. GestureState
            // can reset before the new reading.past has been presented.
            scrub = nil
        }
    }

    private func turnGesture() -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                // A cancelled pull must not reuse the preceding choice.
                if reading.trackSelection != nil { reading.trackSelection = nil }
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
                let projected = value.predictedEndTranslation.height
                guard reading.expanded == nil, abs(dy) > abs(value.translation.width),
                      abs(dy) > 30 || (abs(dy) > 10 && dy * projected > 0 && abs(projected) > 110) else { return }
                select(index + (dy > 0 ? -1 : 1), viaTrack: true)
            }
    }

    private func timeline(_ layout: StarLayout) -> some View {
        let ink = InkChatPalette(star: true, dark: scheme == .dark)
        let focus = visibleIndex
        let span = min(CGFloat(last - first) * 18, max(44, layout.height * 0.58))
        func point(_ y: CGFloat) -> CGFloat {
            CGFloat(first) + min(1, max(0, (y - 12) / span)) * CGFloat(last - first)
        }
        return Canvas { context, size in
            for i in first...last {
                let active = i == focus
                let y = 12 + span * CGFloat(i - first) / CGFloat(last - first)
                let r: CGFloat = active ? 4 : min(2.3, span / CGFloat(last - first) * 0.28)
                let dot = CGRect(x: size.width / 2 - r, y: y - r, width: 2 * r, height: 2 * r)
                if active {
                    context.stroke(Path(ellipseIn: dot.insetBy(dx: -3, dy: -3)),
                                   with: .color(ink.tint), lineWidth: 0.8)
                }
                context.fill(Path(ellipseIn: dot), with: .color(active ? ink.title : ink.ink.opacity(0.58)))
            }
        }
        .frame(width: 24, height: span + 24)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .updating($trackingTimeline) { _, active, _ in active = true }
            .onChanged { value in
                if reading.trackSelection != nil { reading.trackSelection = nil }
                store.chat.keepReading()
                scrub = point(value.location.y)
            }
            .onEnded { value in select(Int(point(value.location.y).rounded()), viaTrack: true) })
        .accessibilityElement()
        .accessibilityLabel("对话时间轴")
        .accessibilityValue("\(index + 1) / \(turns.count)")
        .accessibilityIdentifier("chat.timeline")
        .accessibilityAdjustableAction { direction in
            select(index + (direction == .increment ? 1 : -1), viaTrack: true)
        }
        .position(x: layout.width - 12, y: layout.height / 2)
    }

    private func orbit(_ layout: StarLayout, focus: Int) -> some View {
        let moving = drag != nil || scrub != nil
        let turn = turns[focus]
        return ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle()).onTapGesture { focused = false }
                .allowsHitTesting(focused).accessibilityHidden(true)
            ForEach(0..<(layout.waypoints.count - 1), id: \.self) { slot in
                let point = layout.waypoints[slot]
                let i = focus - (layout.waypoints.count - 1 - slot)
                Button { select(i, viaTrack: true) } label: {
                    StarHistoryCard(turn: turns[i])
                        .frame(maxWidth: max(0, layout.width - point.x - 24), minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("回看\(turns[i].topic)，\(turns[i].dateLabel)")
                .offset(x: point.x - 6, y: point.y - 22)
                .allowsHitTesting(!moving)
            }

            GuiguiStarCard(turn: turn, stream: store.streaming, pending: isPending(focus),
                           height: layout.cardHeight, compact: layout.tight, roleSize: layout.roleSize,
                           open: setReading, navigation: layout.inlineHistory ? historyButtons(compact: true) : nil,
                           swipeHint: last > first && !layout.tight) { height in
                guard let id = turn.answer?.id, answerHeights[id] != height else { return }
                withAnimation(reduceMotion || moving ? nil : .easeOut(duration: 0.18)) {
                    answerHeights[id] = height
                }
            }
            .id(turn.id)
            .transition(.identity)
            .frame(width: layout.cardWidth, height: layout.cardHeight)
            .offset(x: (layout.width - layout.cardWidth) / 2, y: layout.top)
            .allowsHitTesting(!moving)

            // One continuous playback instance. A scrub can change the preview
            // many times, but the companion only settles on release.
            if layout.roleSize > 0 {
                GuiguiStarCompanion(topic: turn.topic, thinking: focus == last && store.thinkingProgress != nil,
                                    keyboard: focused, moving: moving, step: focus, landing: landing,
                                    trackPosition: position, userSelected: !moving && userSelected)
                    .frame(width: layout.roleSize, height: layout.roleSize)
                    .contentShape([.interaction, .accessibility], Circle())
                    .offset(x: (layout.width - layout.cardWidth) / 2 + 4,
                            y: layout.top + layout.cardHeight - layout.roleSize)
            }

            VStack(spacing: 0) {
                if layout.questionHeight > 0, let message = turn.question {
                    question(message, turn: turn, layout: layout)
                }
                if !layout.inlineHistory {
                    bottomControls(layout, focus: focus)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { controlsHeight = $0 }
                }
            }
            .frame(width: layout.width, height: layout.height, alignment: .bottom)
            .allowsHitTesting(!moving)
        }
        .frame(width: layout.width, height: layout.height)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.90), value: index)
    }

    private func question(_ message: GuiguiMessage, turn: GuiguiStarTurn, layout: StarLayout) -> some View {
        let ref = turn.visibleReference
        let photoLabel = turn.imageCount > 0 ? "\(turn.imageCount) 张图片" : nil
        return Button {
            if let ref, !ref.isRipple, store.accepts(ref) { onShape(ref) }
            else { setReading(.answer) }
        } label: {
            GuiguiStarInscription(text: message.content, imageCount: turn.imageCount,
                                  reference: ref?.label, compact: layout.tight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([message.content, photoLabel, ref?.label].compactMap { $0 }.joined(separator: "，"))
        .accessibilityIdentifier(ref.map { $0.isRipple ? "chat.ripple.reading" : "chat.shape.open." + message.id }
                                 ?? "chat.star.question")
        // Reserve the envelope outside the button. Only the paper is a tap target.
        .frame(height: layout.questionHeight, alignment: .bottom)
        .padding(.leading, layout.width < 355 ? 34 : 51).padding(.trailing, 24)
    }

    private func loadEarlier() {
        let target = first - 1
        reading.pageCount += 20
        select(target)
    }

    private func historyButtons(compact: Bool) -> StarHistoryButtons {
        StarHistoryButtons(compact: compact,
                           earlier: first > 0 && visibleIndex == first ? loadEarlier : nil,
                           latest: { select(last) })
    }

    private func bottomControls(_ layout: StarLayout, focus: Int) -> some View {
        VStack(spacing: 0) {
            if focus < last {
                historyButtons(compact: false)
            } else if !focused && layout.height >= 320 && canAsk && turns[focus].answer != nil {
                StarFollowups(turn: turns[focus], onAsk: ask)
                    .padding(.horizontal, 14)
            }
        }
        .padding(.top, layout.tight ? 2 : 8)
        .padding(.bottom, 4)
    }
}

struct StarHistoryButtons: View {
    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 14
    let compact: Bool
    let earlier: (() -> Void)?
    let latest: () -> Void

    var body: some View {
        HStack(spacing: compact ? 2 : 10) {
            if let earlier {
                Button(action: earlier) {
                    if compact {
                        Image(systemName: "arrow.up.to.line").font(.system(size: iconSize)).starPill().frame(minWidth: 44)
                    } else {
                        Text("更早的问答").font(GuiguiType.font(14)).starPill()
                    }
                }
                .accessibilityLabel("更早的问答")
                .accessibilityIdentifier("chat.earlier")
            }
            Button(action: latest) {
                if compact {
                    Image(systemName: "arrow.down.to.line").font(.system(size: iconSize)).starPill().frame(minWidth: 44)
                } else {
                    Label { Text("回到此刻").font(GuiguiType.font(14)) } icon: {
                        Image(systemName: "arrow.down").font(.system(size: iconSize))
                    }
                    .starPill()
                }
            }
            .accessibilityLabel("回到此刻")
            .accessibilityIdentifier("chat.latest")
        }
    }
}
