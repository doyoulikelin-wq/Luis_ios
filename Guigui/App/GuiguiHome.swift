import CryptoKit
import SwiftUI

private enum GuiguiSheet: String, Identifiable {
    case settings, history, birth, createProfile, dayMaster, widgetGuide, impressions, spiritGallery
    var id: Self { self }
}

// Reopening the selected thread does not change store.selection.
private struct ResumeCurrentThreadKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

private extension EnvironmentValues {
    var resumeCurrentThread: (() -> Void)? {
        get { self[ResumeCurrentThreadKey.self] }
        set { self[ResumeCurrentThreadKey.self] = newValue }
    }
}

// Present from the visible button so each sheet keeps its place on cancellation.
struct GuiguiChatDestinationButton<Content: View>: View {
    @EnvironmentObject private var store: GuiguiStore
    @Environment(\.resumeCurrentThread) private var resumeCurrentThread
    var conversationID: String? = nil
    let needsConfirmation: () -> Bool
    let action: () -> Void
    @ViewBuilder let label: () -> Content
    @State private var confirming = false
    private var isNew: Bool { conversationID == nil }

    var body: some View {
        Button {
            if (isNew || conversationID != store.thread?.id) && needsConfirmation() {
                confirming = true
            } else {
                if !isNew && conversationID == store.thread?.id { resumeCurrentThread?() }
                action()
            }
        } label: { label() }
        .disabled(isNew && store.sending)
        .alert(isNew ? "新建对话？" : "切换对话？", isPresented: $confirming) {
            Button("取消", role: .cancel) {}
                .accessibilityIdentifier(isNew ? "chat.new.cancel" : "chat.switch.cancel")
            Button(isNew ? "新建对话" : "切换对话", role: .destructive, action: action)
                .accessibilityIdentifier(isNew ? "chat.new.confirm" : "chat.switch.confirm")
        } message: {
            Text("将清除未发送的内容、图片、引用和待重试的问题。已保存的对话仍在对话记录里。")
        }
    }
}

struct GuiguiHome: View {
    private static let toolbarHeight: CGFloat = 48
    private static let birthInvitation = "填写你的真实生辰，找到你的专属小精灵哦～"
    @EnvironmentObject var store: GuiguiStore
    @Environment(\.scenePhase) private var scene
    @Environment(\.guiguiPageScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject var character: GuiguiCharacterController
    @ObservedObject var island: GuiguiIslandController
    let enterManagement: () -> Void
    @State private var sheet: GuiguiSheet?
    @State private var showingShape = false
    @State private var openManagementAfterSettings = false
    @State private var guide: GuiguiGuideStep?
    @State private var replayAfterSettings = false
    @State private var editingBirth = false
    @State private var shapeRestoration: GuiguiShapeContext?
    @State private var focusAfterShape = false
    @State private var rippleSelection = 2
    @State private var page: GuiguiHomePage = .renli
    @State private var pairOpening: GuiguiPairMatch?
    @State private var pairBusy = false
    // Returning home hides this transcript without replacing the active conversation.
    @State private var showingLanding = false
    @State private var historyOrigin: UUID?
    @State private var explainingRipple = false
    @State private var closingTianji = false
    private var starChat: Bool { store.chat.displayMode == .tianji }
    private var spiritQuestion: String { "为什么你叫\(store.spiritName)" }
    private var spiritActive: Bool {
        page == .renli && !starChat && sheet == nil && !showingShape && !store.chat.pairPresented
    }
    private var starAppearance: Bool { starChat && !closingTianji }
    private var starPosition: GuiguiStarPosition { store.chat.starPosition }
    @State private var upgradeGuide = false
    @State private var offeredGuide = false
    @StateObject private var dictation = GuiguiDictation()
    @State private var photoTask: Task<Void, Never>?
    @State private var companionExpanded = false
    @State private var followsBottom = true
    @State private var nearBottom = true
    @State private var favorableSeen: String?
    @ScaledMetric(relativeTo: .body) private var homeFieldHeight: CGFloat = 88
    @ScaledMetric(relativeTo: .body) private var greetingLineHeight: CGFloat = 21
    @ScaledMetric(relativeTo: .subheadline) private var suggestionHeight: CGFloat = 44
    @State private var prompts: GuiguiQuickPrompts?
    @State private var askIsland = false
    @State private var boundToken: String?
    @State private var boundProfile: GuiguiProfile?
    @State private var boundCutover: Date?
    @FocusState private var focused: Bool

    private var favorable: String {
        if store.profile == nil { return store.profileLoaded ? "生辰未填" : "待更新" }
        if store.profile?.hour_known == false { return "时辰未填" }
        if store.analysisBusy { return "更新中" }
        guard let current = store.analysis?.current else { return "未定" }
        return GuiguiFavorable.compact(current)
    }

    private var canExpand: Bool {
        store.chatStarted && !showingLanding && !store.sending && store.chat.renliProgress == nil
    }

    private var hasUnsentContent: Bool {
        !store.draft.isEmpty || !store.draftImages.isEmpty || photoTask != nil ||
            dictation.isActive || store.shapeCandidate?.mode == "explicit" || store.failedDraft != nil
    }

    private func startNewConversation() {
        guard !store.sending else { return }
        focused = false
        dictation.discard()
        photoTask?.cancel()
        photoTask = nil
        companionExpanded = false
        shapeRestoration = nil
        focusAfterShape = false
        store.startNew()
        if sheet == .history { sheet = nil }
    }

    private var companion: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let chat = store.chatStarted && (!showingLanding || starChat)
            let clearDraft = store.chat.allowsQuickQuestions && photoTask == nil && !dictation.isActive
            let fieldHeight = !focused ? min(132, homeFieldHeight) : homeFieldHeight
            let inputHeight = min(size.height * 0.39, max(84, fieldHeight + (focused ? 26 : 0)))
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    chatToolbar(width: size.width)
                        .guiguiPageControls(active: readablePage == .renli)
                        .frame(height: Self.toolbarHeight, alignment: .top)
                        .zIndex(1)
                    ZStack {
                        if store.chatStarted {
                            renliMessages(width: size.width)
                                .guiguiSpiritActive(spiritActive && chat && !companionExpanded)
                                .opacity(chat ? 1 : 0)
                                .allowsHitTesting(chat)
                                .disabled(!chat)
                                .accessibilityElement(children: chat ? .contain : .ignore)
                                .accessibilityHidden(!chat)
                        }
                        if !chat {
                            landing(showSuggestions: clearDraft && !focused && dictation.status == nil && store.failedDraft == nil)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .opacity(companionExpanded ? 0 : 1)
                    .disabled(companionExpanded)
                    .accessibilityHidden(companionExpanded)
                    .allowsHitTesting(!companionExpanded)
                }
                .allowsHitTesting(!starChat)
                .accessibilityHidden(starChat)
                // The transcript stays in place. Only its skyline expands over the toolbar.
                .overlayPreferenceValue(TianjiAnswerAnchorKey.self) { anchors in
                    if starChat {
                        GeometryReader { viewport in
                            let card = store.chat.tianjiCardID.flatMap { anchors[$0] }.map { viewport[$0] }
                            TianjiReader(card: card, page: geometry.size, insets: geometry.safeAreaInsets,
                                         viewportHeight: viewport.size.height, focused: $focused,
                                         onCollapse: { closingTianji = true }) {
                                GuiguiStarTrackStage(reading: starPosition, focused: $focused, prompts: $prompts,
                                    canSuggest: clearDraft, onChart: openDayMaster, onShape: restoreShape)
                            }
                            .id(store.selection)
                        }
                        .guiguiPageSwipeExcluded()
                    }
                }
                // One editor owns the draft, photo picker, dictation and focus across the reveal.
                GuiguiChatComposer(expanded: !chat && !starChat, homeHeight: inputHeight,
                                   compactHeight: size.height < 424, focused: $focused, dictation: dictation, photoTask: $photoTask,
                                   starPosition: starAppearance ? starPosition : nil)
                    .environment(\.colorScheme, starAppearance ? .dark : scheme)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.20), value: starAppearance)
                    .guiguiPageSwipeExcluded()
                    .onChange(of: sheet) { _, value in if value != nil { dictation.stop() } }
                    .onChange(of: showingShape) { _, value in if value { dictation.stop() } }
                    .onChange(of: companionExpanded) { _, value in if value { dictation.stop() } }
                    .opacity(companionExpanded ? 0 : 1)
                    .disabled(companionExpanded)
                    .accessibilityHidden(companionExpanded)
                    .allowsHitTesting(!companionExpanded)
                    .layoutPriority(2)
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .overlay {
                if companionExpanded { expandedCompanion.padding(.top, Self.toolbarHeight) }
            }
            .background {
                InkChatBackdrop(star: false, landing: !chat)
                    .ignoresSafeArea()
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .foregroundStyle(ChatInk.ivory)
            .tint(ChatInk.ivory)
        }
    }

    private func renliMessages(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            GuiguiTranscript(onShape: restoreShape, onImpressions: openImpressions, covered: starChat || showingLanding,
                             followsBottom: $followsBottom, nearBottom: $nearBottom)
                .environment(\.renliExpand, canExpand ? { setCompanionExpanded(true) } : nil)
            if !showingLanding, let progress = store.chat.renliProgress {
                HStack(spacing: 8) {
                    GuiguiCharacterView(controller: character)
                        .frame(width: 60, height: 66)
                        .guiguiPageSwipeExcluded()
                        .accessibilityIdentifier("guigui.character")
                    GuiguiThinkingCaption(progress: progress, startedAt: store.chat.startedAt)
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.top, 5)
            }
            if !showingLanding {
                HStack(spacing: 8) {
                    if !followsBottom && !nearBottom {
                        Button { followsBottom = true } label: {
                            Label {
                                Text("回到最新回答").font(GuiguiType.text(.footnote, emphasis: true))
                            } icon: {
                                Image(systemName: "arrow.down.to.line").font(.footnote.weight(.medium))
                            }
                            .padding(.horizontal, 14).frame(minHeight: 44).contentShape(Capsule())
                        }
                        .chatToolbarGlass()
                        .accessibilityIdentifier("chat.latest")
                    }
                    if canExpand && width < 375 { expandButton.chatToolbarGlass() }
                }
            }
        }
    }

    private var pageLinks: some View {
        HStack(spacing: 4) {
            Button { visit(.pulse) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left").font(.system(size: 11))
                    Text("生辰核")
                }.frame(width: 82, height: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier("home.pulse")
            if store.chatStarted {
                Button { showingLanding = false } label: {
                    Text("接着聊").frame(width: 76, height: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("home.resume")
            } else {
                HStack(spacing: 5) {
                    Circle().frame(width: 4, height: 4).opacity(0.4)
                    Capsule().frame(width: 12, height: 4)
                    Circle().frame(width: 4, height: 4).opacity(0.4)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("人理首页，第二页，共三页")
                .accessibilityIdentifier("home.renli")
            }
            Button { visit(.pair) } label: {
                HStack(spacing: 5) {
                    Text("合盘")
                    Image(systemName: "chevron.right").font(.system(size: 11))
                }.frame(width: 82, height: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier("home.pair")
            .guideTarget(.pair)
        }
        .font(GuiguiType.fixed(15))
        .foregroundStyle(ChatInk.ivory.opacity(0.8))
        .buttonStyle(ChatToolPress())
    }

    private func birthInvitationButton(width: CGFloat) -> some View {
        Button {
            focused = false
            openDayMaster()
        } label: {
            GuiguiGreeting(greeting: Self.birthInvitation, width: width)
                // Keep the whole invitation in the existing two-line space.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.birthInvitation)
        .accessibilityHint("打开生辰资料")
        .accessibilityIdentifier("home.spirit.birth")
        .guiguiPageSwipeExcluded()
    }

    private func landing(showSuggestions: Bool) -> some View {
        let invite = store.needsSpiritBirth
        let welcome = showSuggestions && !store.chatStarted && store.impressions.preview?.hasEntry == true ? store.impressions.preview : nil
        let rowHeight: CGFloat = typeSize.isAccessibilitySize ? 44 : min(68, max(44, suggestionHeight))
        let controls = VStack(spacing: 0) {
            if let welcome { impressionWelcome(welcome) }
            if showSuggestions {
                GuiguiQuickEntries(prompts: $prompts, star: false, rowHeight: rowHeight,
                                   onChart: openDayMaster, spiritQuestion: spiritQuestion,
                                   onSpirit: { sheet = .spiritGallery })
                    .padding(.top, 5).padding(.horizontal, 20)
                    .disabled(store.sending || store.loadingMessages)
            }
        }
        return GeometryReader { page in
            // Measure above the composer, before the optional buttons take any space.
            let anchor = GuiguiLandingAnchor(viewport: page.size, rowHeight: rowHeight,
                                              lineHeight: greetingLineHeight, focused: focused, invite: invite)
            let fortune = store.dailyFortune.map { reading in
                GuiguiFortuneHeader(reading: reading, unit: anchor.unit)
                    .overlay { ChatInk.ivory.blendMode(.sourceAtop) }
                    .compositingGroup()
                    .frame(width: page.size.width, height: anchor.fortuneHeight - 16, alignment: .top)
                    .padding(.top, 16)
                    .allowsHitTesting(false)
                    .transition(reduceMotion ? .identity : .guiguiInkDispersion)
            }
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 0) {
                        if anchor.fortuneFirst {
                            Color.clear.frame(height: anchor.fortuneHeight).overlay { fortune }
                        }
                        Color.clear.frame(height: anchor.readingHeight)
                            .overlay(alignment: .bottom) {
                                if invite {
                                    birthInvitationButton(width: page.size.width)
                                        .padding(.horizontal, 16).padding(.bottom, 14)
                                } else if showSuggestions || (showingLanding && !focused) {
                                    GuiguiGreeting(greeting: welcome?.greeting, width: page.size.width)
                                        .padding(.horizontal, 16).padding(.bottom, 14)
                                }
                            }
                        Color.clear
                            .frame(width: anchor.figure.width, height: anchor.figure.height)
                            .guideTarget(.spirit)
                            .guiguiPageSwipeExcluded()
                            .anchorPreference(key: LandingSpiritBounds.self, value: .bounds) { $0 }
                        if !focused { pageLinks }
                        if !anchor.fortuneFirst && !focused { fortune }
                        if anchor.scrollControls || welcome != nil { controls }
                    }
                    .frame(width: page.size.width)
                }
                .scrollBounceBehavior(.basedOnSize)
                // Track the slot as the page scrolls, but keep the interactive surface
                // outside the scroll view's pan recognizer. Drags belong to their origin.
                .overlayPreferenceValue(LandingSpiritBounds.self) { bounds in
                    if let bounds {
                        GeometryReader { viewport in
                            let slot = viewport[bounds]
                            GuiguiCharacterView(controller: character)
                                .frame(width: slot.width, height: slot.height)
                                .accessibilityIdentifier("guigui.character")
                                .position(x: slot.midX, y: slot.midY)
                        }
                        .clipped()
                    }
                }
                if !anchor.scrollControls && welcome == nil { controls }
            }
        }
    }

    private var expandedCompanion: some View {
        GeometryReader { area in
            let size = area.size
            let scale = min(min(size.width - 32, 300) / 352, max(1, size.height - 52) / 384,
                            (size.width - 16) / character.centeredWidth)
            ZStack(alignment: .bottom) {
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 10).onEnded { drag in
                        if drag.translation.height < -40 && -drag.translation.height > abs(drag.translation.width) {
                            setCompanionExpanded(false)
                        }
                    })
                GuiguiCharacterView(controller: character)
                    .frame(width: 352, height: 384)
                    .guiguiPageSwipeExcluded()
                    .scaleEffect(max(0, scale))
                    .position(x: size.width / 2, y: (size.height - 44) / 2)
                    .accessibilityIdentifier("guigui.character")
                Button { setCompanionExpanded(false) } label: {
                    Label {
                        Text("返回对话").font(GuiguiType.text(.subheadline, emphasis: true))
                    } icon: {
                        Image(systemName: "chevron.up").font(.subheadline.weight(.medium))
                    }
                    .padding(.horizontal, 14).frame(minHeight: 44).contentShape(Capsule())
                }
                .chatToolbarGlass()
                .accessibilityIdentifier("home.companion.close")
                .accessibilityHint("也可以从精灵周围的空白处上滑")
            }
            .frame(width: size.width, height: size.height)
        }
    }

    private var expandButton: some View {
        Button { setCompanionExpanded(true) } label: {
            Image(systemName: "chevron.down").font(.system(size: 14, weight: .medium))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("展开\(store.spiritName)")
        .accessibilityHint("也可以从最近回答左侧的精灵下拉")
        .accessibilityIdentifier("home.companion.expand")
    }

    private func chatToolbar(width: CGFloat) -> some View {
        let edge: CGFloat = width >= 400 ? 9 : (width >= 385 ? 5 : 3)
        let gap: CGFloat = width >= 390 ? 5 : 2
        let shapeWidth: CGFloat = width >= 400 ? 68 : (width >= 385 ? 60 : (width >= 375 ? 55 : 48))
        let inline = width >= 375
        // Reserve the expansion target even when it is hidden. The leading buttons never shift.
        let actionWidth: CGFloat = (inline ? 5 : 4) * 44
        let spare = width - (edge + gap) * 2 - shapeWidth - actionWidth
        return HStack(spacing: 0) {
            GuiguiChatDestinationButton(needsConfirmation: { hasUnsentContent }, action: startNewConversation) {
                HStack(spacing: 3) {
                    Image(systemName: "plus").font(.system(size: 18, weight: .medium))
                    if spare >= 88 {
                        Text("新建对话").font(GuiguiType.fixed(14, emphasis: true))
                    }
                }
                .frame(width: spare >= 88 ? 88 : 44, height: 44)
                .contentShape(Capsule())
            }
            .chatToolbarGlass()
            .accessibilityLabel("新建对话")
            .accessibilityIdentifier("chat.new")
            .opacity(store.sending ? 0.45 : 1)
            .padding(.trailing, gap)
            HStack(spacing: 0) {
                let atLanding = !starChat && (!store.chatStarted || showingLanding) && !focused
                Button {
                    if atLanding { visit(.pulse) } else { openCompanion() }
                } label: {
                    Image(systemName: "chevron.backward").font(.system(size: 18))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(atLanding ? "生辰核" : "返回人理首页")
                .accessibilityIdentifier("ripple.back")
                Button {
                    GuiguiUsage.shared.record("history.open")
                    focused = false
                    historyOrigin = store.selection
                    sheet = .history
                } label: {
                    Image(systemName: "text.bubble").font(.system(size: 18))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("对话记录").accessibilityIdentifier("home.history").guideTarget(.history)
            }.chatToolbarGlass()
            Spacer(minLength: 0)
            if inline && canExpand && !companionExpanded {
                expandButton
                Spacer(minLength: 0)
            }
            HStack(spacing: 0) {
                Button { openShape() } label: {
                    Text("命的形状").font(GuiguiType.fixed(width < 390 ? 13 : 15, emphasis: true))
                        .padding(.leading, width >= 375 ? 4 : 2)
                        .frame(width: shapeWidth, height: 44).contentShape(Rectangle())
                }
                .minimumScaleFactor(0.85)
                .accessibilityIdentifier(page == .renli ? "home.shape" : "")
                .guideTarget(.shape)
                Button(action: openBirth) {
                    Text("命盘").font(GuiguiType.fixed(width < 390 ? 14 : 15, emphasis: true))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("基本信息与排盘").accessibilityIdentifier(page == .renli ? "home.birth" : "")
                .guideTarget(.birth)
                Button(action: openSettings) {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 18))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("设置").accessibilityIdentifier(page == .renli ? "home.settings" : "")
            }.chatToolbarGlass()
        }
        .buttonStyle(ChatToolPress())
        .foregroundStyle(ChatInk.ivory)
        .lineLimit(1)
        .padding(.horizontal, edge)
    }

    private var canPage: Bool {
        guard guide == nil, sheet == nil, !showingShape, !askIsland else { return false }
        switch page {
        case .pulse: return !explainingRipple
        case .renli: return !store.chat.pairPresented && !starChat && !focused && !companionExpanded && !dictation.isActive && photoTask == nil
        case .pair: return !pairBusy && pairOpening == nil
        }
    }

    private func visit(_ destination: GuiguiHomePage) {
        focused = false
        if dictation.isActive { dictation.stop() }
        companionExpanded = false
        explainingRipple = false
        page = destination
    }

    private func syncLibrary() {
        store.syncPairLibrary()
    }

    private func selectGuide(_ step: GuiguiGuideStep?) {
        page = step == .rhythm ? .pulse : .renli
        guide = step
    }

    private var guideSteps: [GuiguiGuideStep] {
        upgradeGuide ? [.spirit, .chat, .pair, .rhythm]
                     : [.spirit, .birth, .shape, .chat, .pair, .rhythm, .history]
    }

    private func guideKey(_ session: GuiguiSession) -> String {
        let identity = Data("\(session.username)\0\(session.phone ?? "")".utf8)
        return "guigui.spiritGuide.v2." + SHA256.hash(data: identity).map { String(format: "%02x", $0) }.joined()
    }

    private var readyForGuide: Bool {
        !offeredGuide && store.profileLoaded && store.profileLoadIssue == nil && scene == .active &&
            page == .renli && !store.chatStarted && !starChat && !store.chat.pairPresented &&
            sheet == nil && !showingShape && !focused && !hasUnsentContent && !askIsland
    }

    private func beginGuide(upgrade: Bool) {
        offeredGuide = true
        focused = false
        openCompanion()
        upgradeGuide = upgrade
        selectGuide(.spirit)
    }

    private func endGuide(completed: Bool) {
        selectGuide(nil)
        guard let session = store.session, session.isRegistered else { return }
        // Both choices apply locally now. A late response never closes a replay
        // or writes a marker for whoever has signed in since.
        UserDefaults.standard.set(true, forKey: guideKey(session))
        guard completed, store.guideCompleted != true else { return }
        Task {
            guard store.session?.token == session.token else { return }
            do {
                try await store.finishGuide()
            } catch {
                guard store.session?.token == session.token else { return }
                store.error = "这台设备已记住你的选择，指引进度暂未同步到账号。"
            }
        }
    }

    // Keep each page mounted but isolate its accessibility subtree, including during the guide.
    private var readablePage: GuiguiHomePage? { guide == nil ? page : nil }

    private var homeContent: some View {
        GuiguiInkPager(selection: $page, enabled: canPage) {
            GuiguiRipplePreview(profile: store.canReadBirth ? store.profile : nil,
                                active: page == .pulse && scene == .active && sheet == nil && !showingShape && !explainingRipple,
                                selection: $rippleSelection, explaining: $explainingRipple, onChat: openCompanion,
                                onAsk: returnToChat,
                                onBirth: openBirth, onShape: { openShape() }, onSettings: openSettings)
                .id(store.profileRevision)
                .allowsHitTesting(page == .pulse)
                .accessibilityElement(children: readablePage == .pulse ? .contain : .ignore)
                .accessibilityHidden(readablePage != .pulse)
        } renli: {
            companion
                .guiguiSpiritActive(spiritActive)
                .guiguiPairConversation(onOpen: { match in
                    pairOpening = match
                    visit(.pair)
                })
                .allowsHitTesting(page == .renli)
                .accessibilityElement(children: readablePage == .renli ? .contain : .ignore)
                .accessibilityHidden(readablePage != .renli)
        } pair: {
            GuiguiPairPage(library: store.pairLibrary, opening: $pairOpening, isBusy: $pairBusy,
                           onHome: openCompanion, active: readablePage == .pair)
                .allowsHitTesting(page == .pair)
                .accessibilityElement(children: readablePage == .pair ? .contain : .ignore)
                .accessibilityHidden(readablePage != .pair)
        }
    }

    private var presentedHome: some View {
        homeContent
        .environment(\.colorScheme, scheme)
        .preference(key: TianjiLightStatusBar.self, value: starAppearance && readablePage == .renli &&
                    sheet == nil && !showingShape && !store.chat.pairPresented)
        .allowsHitTesting(guide == nil)
        .overlayPreferenceValue(GuideAnchors.self) { targets in
            if sheet == nil, let guide {
                GuiguiGuide(step: guide, steps: guideSteps, anchor: targets[guide],
                            showProfile: { sheet = .createProfile },
                            showGallery: { sheet = .spiritGallery },
                            showWidget: { sheet = .widgetGuide },
                            select: { selectGuide($0) }, finish: endGuide)
                    .id(guide)
            }
        }
        .onChange(of: readyForGuide, initial: true) { _, ready in
            guard ready, let session = store.session, session.isRegistered,
                  !UserDefaults.standard.bool(forKey: guideKey(session)) else { return }
            let previous = UserDefaults.standard.bool(forKey: "guigui.waterGuide.v1." + session.username)
            beginGuide(upgrade: previous || store.guideCompleted == true)
        }
        .sheet(item: $sheet, onDismiss: {
            if let origin = historyOrigin {
                historyOrigin = nil
                if origin == store.selection { openCompanion() }
            }
            if replayAfterSettings {
                replayAfterSettings = false
                beginGuide(upgrade: false)
                return
            }
            if openManagementAfterSettings {
                openManagementAfterSettings = false
                enterManagement()
                return
            }
            if store.canReadBirth, favorableSeen == store.session?.username, let name = favorableSeen,
               UserDefaults.standard.object(forKey: "guigui.islandEnabled." + name) == nil { askIsland = true }
            favorableSeen = nil
        }) { which in
            switch which {
            case .widgetGuide:
                GuiguiWidgetGuide { sheet = nil }
            case .history:
                GuiguiHistory(needsConfirmation: { hasUnsentContent }, onNew: startNewConversation)
                    .environment(\.resumeCurrentThread, {
                        historyOrigin = nil
                        showingLanding = false
                    })
            case .impressions: GuiguiImpressionSheet()
            case .spiritGallery:
                NavigationStack {
                    GuiguiSpiritGallery(index: store.spiritIndex)
                        .guiguiInlineTitle("名字的由来")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("关闭") { sheet = nil }
                                    .font(GuiguiType.text(.body))
                                    .accessibilityIdentifier("home.spirit.close")
                            }
                        }
                }
                .presentationDetents([.large])
            case .settings:
                GuiguiSettings(island: island, enterManagement: {
                    guard store.session?.role == "admin" else { return }
                    openManagementAfterSettings = true
                    sheet = nil
                }, replayGuide: {
                    replayAfterSettings = true
                    sheet = nil
                }, openMemory: {
                    showingLanding = false
                    visit(.renli)
                }, needsChatConfirmation: { hasUnsentContent })
            case .createProfile:
                NavigationStack {
                    GuiguiProfileEditor(initial: store.profile)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("取消") { sheet = nil }.font(GuiguiType.text(.body))
                            }
                        }
                }
            case .birth, .dayMaster:
                NavigationStack {
                    GuiguiBirthWindow(onBack: { openCompanion(); sheet = nil },
                                      onChat: { returnToChat(); sheet = nil }, onEdit: { editingBirth = true },
                                      opensDayMaster: which == .dayMaster, onAsk: { question in
                        guard !store.sending, !store.loadingMessages else { return }
                        returnToChat()
                        sheet = nil
                        Task { await store.send(question: question) }
                    })
                        .navigationDestination(isPresented: $editingBirth) {
                            GuiguiProfileEditor(initial: store.profile)
                        }
                }.presentationDragIndicator(.hidden)
            }
        }
        .fullScreenCover(isPresented: $showingShape, onDismiss: {
            if focusAfterShape { focusAfterShape = false; focused = true }
        }) {
            NavigationStack {
                GuiguiShapeWindow(onChat: { openCompanion(); showingShape = false }, onEdit: { editingBirth = true },
                                  backLabel: "返回人理首页",
                                  restoring: shapeRestoration, onAsk: {
                    returnToChat()
                    companionExpanded = false
                    focusAfterShape = true
                    showingShape = false
                })
                    .navigationDestination(isPresented: $editingBirth) {
                        GuiguiProfileEditor(initial: store.profile)
                    }
            }
            .preferredColorScheme(.dark)
        }
    }

    private var previewTarget: String? {
        guard page == .renli, !starChat, guide == nil, sheet == nil, !store.sending, !store.loadingMessages,
              store.failedDraft == nil else { return nil }
        return store.messages.last?.id ?? "home"
    }

    private var conversation: some View {
        presentedHome
        .task(id: previewTarget) {
            if previewTarget != nil { await store.impressions.refresh() }
        }
        .onChange(of: focused) { _, editing in
            if editing { showingLanding = false }
        }
        // A search can open the last answer of a shorter thread in the same update.
        // Selection replaces the entire star position. Only invalidate a missing turn here.
        .onChange(of: store.messages.count) { _, count in
            if count == 0 || (starPosition.past.map { id in !store.messages.contains { $0.id == id } } ?? false) {
                starPosition.followLatest()
            }
        }
        .onChange(of: store.failedDraft != nil) { _, failed in
            // A stopped or interrupted turn is still readable. Editing removes that turn.
            guard !failed, !store.sending, starPosition.past == nil,
                  !store.draft.isEmpty || !store.draftImages.isEmpty else { return }
            starPosition.followLatest()
        }
        .onChange(of: store.selection) { _, _ in
            closingTianji = false
            showingLanding = false
            focused = false
            companionExpanded = false
            followsBottom = true
            nearBottom = true
        }
        .onChange(of: starChat) { _, active in
            closingTianji = false
            if active {
                focused = false
                showingLanding = false
            }
            companionExpanded = false
        }
        .onChange(of: store.thread?.id) { _, _ in companionExpanded = false }
        .onChange(of: store.sending) { _, busy in
            if busy {
                showingLanding = false
                companionExpanded = false
            }
            if !busy, store.failedDraft == nil, store.messages.last?.role == "assistant" { character.perform(.recording) }
        }
    }

    var body: some View {
        conversation
        .onChange(of: store.thinkingProgress != nil, initial: true) { _, waiting in
            character.setThinking(waiting)
            syncIsland()
        }
        .onChange(of: store.profile) { _, _ in
            syncLibrary()
            if !store.canReadBirth {
                if sheet == .dayMaster { sheet = nil }
                shapeRestoration = nil
                askIsland = false
            }
            syncIsland()
        }
        .onChange(of: store.session?.token) { _, _ in syncLibrary(); syncIsland() }
        .onChange(of: store.session?.expires_at) { _, _ in
            boundToken = nil
            syncIsland()
        }
        .onChange(of: store.chart?.validUntil) { _, _ in syncIsland() }
        .onChange(of: store.spiritIndex) { _, _ in syncIsland() }
        .onChange(of: favorable) { _, _ in syncIsland() }
        .onChange(of: store.islandEnabled) { _, _ in syncIsland() }
        .onChange(of: store.session?.username, initial: true) { _, name in
            syncLibrary()
            prompts = name.map { GuiguiQuickPrompts(username: $0) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            prompts?.refresh()
            if previewTarget != nil { Task { await store.impressions.refresh() } }
        }
        .onChange(of: scene) { _, phase in
            if phase == .active {
                prompts?.refresh()
                if previewTarget != nil { Task { await store.impressions.refresh() } }
                syncIsland()
            }
            else if phase == .background, store.canReadBirth, store.islandEnabled { island.showCompanionPose() }
        }
        .onAppear { syncIsland() }
        .onChange(of: store.usageConsent) { _, permitted in
            if permitted && sheet == nil && !showingShape { GuiguiUsage.shared.record("home.open") }
        }
        .onReceive(NotificationCenter.default.publisher(for: .guiguiDidSeeCurrentFavorable)) { note in
            if let name = note.object as? String, name == store.session?.username { favorableSeen = name }
        }
        .onDisappear { character.setThinking(false); island.stop() }
        .alert("在灵动岛显示\(store.spiritName)和此刻喜用？", isPresented: $askIsland) {
            Button("开启") { store.chooseIsland(true) }
            Button("暂不开启", role: .cancel) { store.chooseIsland(false) }
        } message: { Text("离开 App 后，可在灵动岛和锁屏上查看。") }
    }

    private func setCompanionExpanded(_ expanded: Bool) {
        guard expanded != companionExpanded, !expanded || canExpand else { return }
        GuiguiUsage.shared.record(expanded ? "character.expand" : "character.collapse")
        if expanded { focused = false }
        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.90)) {
            companionExpanded = expanded
        }
    }

    private func openCompanion() {
        returnToChat()
        showingLanding = store.chatStarted
    }

    private func returnToChat() {
        showingLanding = false
        pairOpening = nil
        pairBusy = false
        store.chat.show(.renli)
        visit(.renli)
    }

    private func restoreShape(_ saved: GuiguiShapeContext) {
        guard store.accepts(saved) else { return }
        openShape(restoring: saved)
    }

    private func openDayMaster() {
        editingBirth = false
        sheet = store.canReadBirth ? .dayMaster : .createProfile
    }

    private func openBirth() {
        focused = false
        editingBirth = false
        GuiguiUsage.shared.record("birth.open")
        openCompanion()
        sheet = .birth
    }

    private func openImpressions() {
        focused = false
        store.impressions.prepare()
        sheet = .impressions
    }

    private var welcomeVisible: Bool {
        guard scene == .active, previewTarget != nil, !showingShape, !companionExpanded,
              !askIsland, store.error == nil else { return false }
        // A system picker or the app-level ripple sheet can also cover this screen.
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?.keyWindow
        guard let root = window?.rootViewController else { return false }
        return root.presentedViewController == nil || root.presentedViewController?.isBeingDismissed == true
    }

    private func impressionWelcome(_ preview: GuiguiImpressions.Preview) -> some View {
        HStack(spacing: 10) {
            Button(action: openImpressions) {
                Label {
                    Text("\(store.spiritName)眼中的我").font(GuiguiType.text(.subheadline))
                } icon: {
                    Image(systemName: "sparkles").font(.subheadline)
                }
                .padding(.horizontal, 12).frame(height: 44).contentShape(Capsule())
            }
            .chatToolbarGlass()
            .accessibilityIdentifier("impression.entry")
            if let id = preview.resumeID {
                Button {
                    Task { await store.chat.resume(id, store: store) }
                } label: {
                    Text("接着聊上次的事").font(GuiguiType.text(.subheadline))
                        .frame(height: 44).contentShape(Rectangle())
                }
                .disabled(store.loadingMessages)
                .accessibilityIdentifier("impression.continue")
            }
        }
        .buttonStyle(ChatToolPress())
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .lineLimit(1).minimumScaleFactor(0.85)
        .foregroundStyle(ChatInk.ivory)
        .padding(.horizontal, 12)
        .onChange(of: store.profileLoaded && !store.needsSpiritBirth && welcomeVisible ? preview.welcome : nil, initial: true) { _, welcome in
            guard let welcome else { return }
            // A quick tap on “接着聊” removes this row. Let the receipt finish independently.
            Task { await store.impressions.markSeen(welcome) }
        }
    }

    private func openSettings() {
        GuiguiUsage.shared.record("settings.open")
        focused = false
        openCompanion()
        sheet = .settings
    }

    private func openShape(restoring saved: GuiguiShapeContext? = nil) {
        GuiguiUsage.shared.record("shape.open")
        focused = false
        editingBirth = false
        shapeRestoration = saved
        showingShape = true
    }

    private func syncIsland() {
        guard let session = store.session, store.canReadBirth else {
            boundToken = nil; boundProfile = nil; boundCutover = nil
            island.stop()
            return
        }
        if boundToken != session.token || boundProfile != store.profile || boundCutover != store.chart?.validUntil {
            IslandSync.bind(controller: island, session: session, profile: store.profile)
            boundToken = session.token; boundProfile = store.profile; boundCutover = store.chart?.validUntil
        }
        island.refresh(enabled: store.islandEnabled, phase: store.thinkingProgress != nil ? .thinking : .idle,
                       favorable: favorable, validUntil: [store.chart?.validUntil, session.deadline].compactMap { $0 }.min(),
                       spiritIndex: store.spiritIndex)
    }
}

private struct LandingSpiritBounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

// A single neutral pose for every greeting, including a draft with no greeting.
// Neither a late preview nor the current animation frame participates in this calculation.
struct GuiguiLandingAnchor {
    let unit: CGFloat
    let fortuneHeight: CGFloat
    let fortuneFirst: Bool
    let readingHeight: CGFloat
    let figure: CGRect
    let scrollControls: Bool

    init(viewport: CGSize, rowHeight: CGFloat, lineHeight: CGFloat, focused: Bool, invite: Bool = false) {
        let w = viewport.width
        unit = min(24, max(0, w - 34) / 17.2)
        fortuneHeight = unit * 3.6 + 24
        // Three shortcuts, two half-point rules, top padding and the optional return row.
        let controls = focused ? 0 : 3 * rowHeight + 6 + 44
        // If even one line and the character cannot fit, scroll the shortcuts too.
        let minimumFigure: CGFloat = 84
        let insets = 2 * GuiguiGreetingLayout.verticalInset + 14 + max(6, lineHeight / 4)
        scrollControls = !focused && viewport.height < controls + lineHeight + insets + minimumFigure + 8
        let room = max(0, viewport.height - (scrollControls ? 0 : controls))
        // Leave room for the entire 672 × 384 canvas, even on the first idle frame.
        let cap = min(252, max(0, w - 16) * 384 / 672)
        let rows: CGFloat = lineHeight > 40 ? 3 : 2
        let hideGreeting = focused && !invite
        let reading = hideGreeting ? 0 : ceil(lineHeight * rows) + (rows - 1) * GuiguiGreetingLayout.lineSpacing + insets
        fortuneFirst = room >= fortuneHeight + reading + (focused ? 155 : 108)
        let top = fortuneFirst ? fortuneHeight : 0
        let available = room - top
        let height = min(cap, hideGreeting ? available : max(minimumFigure, available - reading - 8))
        // The bubble scrolls first. Never put the tap centre behind the return row.
        let minimumBubble = 44 + 2 * GuiguiGreetingLayout.verticalInset + 14
        readingHeight = hideGreeting ? (available - height) / 2 : max(minimumBubble, lineHeight + insets, available - height - 8)
        let width = height * 352 / 384
        figure = CGRect(x: (w - width) / 2, y: top + readingHeight, width: width, height: height)
    }
}

private struct GuiguiGreeting: View {
    let greeting: String?
    let width: CGFloat
    @State private var firstHeight: CGFloat = 0
    @State private var pairHeight: CGFloat = 0

    private func paragraph(_ words: String) -> some View {
        Text(verbatim: words)
            .font(.body)
            .foregroundStyle(ChatInk.greetingInk)
            .lineSpacing(GuiguiGreetingLayout.lineSpacing)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, GuiguiGreetingLayout.inset)
            .padding(.trailing, words.last.map { "？！，。；：、".contains($0) } == true ? 12 : GuiguiGreetingLayout.inset)
    }

    private func balanced(_ words: String) -> some View {
        GuiguiGreetingLayout(width: width, hasBreak: words.contains(where: \.isNewline)) {
            paragraph(words).lineLimit(nil)
        }
    }

    var body: some View {
        let words = greeting ?? "今天过得怎么样？"
        let identifier = greeting == nil ? "home.greeting" : "impression.greeting"
        // Compare whole bubbles. Subtracting the insets from a snug 3× paper
        // can round a 61/3 pt line down and select the 44 pt scroll fallback.
        ViewThatFits(in: .vertical) {
            balanced(words).accessibilityIdentifier(identifier)
                .padding(.vertical, GuiguiGreetingLayout.verticalInset)
            // Only the hidden height probe has a line limit. Keep the paper's
            // insets outside the scroll view so the first and last lines stay clear.
            let probe = paragraph(words).hidden().accessibilityHidden(true)
            ViewThatFits(in: .vertical) {
                probe.lineLimit(4)
                probe.lineLimit(3)
                probe.lineLimit(2)
                probe.lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background {
                // Measure the distance between consecutive lines in the actual font.
                probe.lineLimit(1).onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { firstHeight = $0 }
                probe.lineLimit(2).onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { pairHeight = $0 }
            }
            .overlay {
                ScrollView {
                    // Give a closing question its own line in long prose. Preserve
                    // explicit line breaks and expose the unmodified text once.
                    VStack(alignment: .leading, spacing: GuiguiGreetingLayout.lineSpacing) {
                        if words.last == "？", !words.contains(where: \.isNewline),
                           let end = words.dropLast().lastIndex(where: { "。！？".contains($0) }) {
                            let start = words.index(after: end)
                            balanced(String(words[..<start]))
                            balanced(String(words[start...]))
                        } else {
                            balanced(words)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isStaticText)
                    .accessibilityLabel(Text(verbatim: words))
                    .accessibilityIdentifier(identifier)
                    .accessibilityHint("可上下滚动阅读完整问候")
                    .overlay {
                        GeometryReader { content in
                            if let viewport = content.bounds(of: .scrollView(axis: .vertical)),
                               let mark = GuiguiGreetingRows.marker(in: viewport, contentHeight: content.size.height) {
                                Capsule().fill(ChatInk.greetingInk.opacity(0.67))
                                    .frame(width: mark.width, height: mark.height)
                                    .position(x: mark.midX, y: mark.midY)
                            }
                        }
                        .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .scrollTargetBehavior(GuiguiGreetingRows(step: pairHeight - firstHeight))
                .scrollIndicators(.hidden)
                .id(words)
                .accessibilityIdentifier("home.greeting.scroll")
            }
            .padding(.vertical, GuiguiGreetingLayout.verticalInset)
        }
        .background {
            GreetingPaper().fill(ChatInk.greetingPaper)
                .shadow(color: .black.opacity(0.09), radius: 8, y: 4)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

struct GuiguiGreetingRows: ScrollTargetBehavior {
    let step: CGFloat

    // Viewport and marker are both in the text's coordinates. Stay inside
    // the existing trailing inset and clamp the position during rubber-banding.
    static func marker(in viewport: CGRect, contentHeight: CGFloat) -> CGRect? {
        let extent = contentHeight - viewport.height
        guard extent > 0.5, viewport.height > 4 else { return nil }
        let track = viewport.height - 4
        let length = min(36, max(16, track * viewport.height / contentHeight))
        let fraction = min(1, max(0, viewport.minY / extent))
        return CGRect(x: viewport.maxX - 6, y: viewport.minY + 2 + (track - length) * fraction,
                      width: 3, height: length)
    }

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        target.rect.origin.y = stop(at: target.rect.minY, extent: context.contentSize.height - context.containerSize.height)
    }

    func stop(at proposed: CGFloat, extent: CGFloat) -> CGFloat {
        guard step > 0, extent > 0 else { return proposed }
        // Distribute pixel rounding across the rows and keep the very end reachable.
        let rows = max(1, (extent / step).rounded())
        let row = min(rows, max(0, (proposed / extent * rows).rounded()))
        return extent * row / rows
    }
}

private struct GreetingPaper: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        guard w > 0, h > 0 else { return Path() }
        let r = min(21, w / 2, h / 2)
        var p = Path()
        p.move(to: CGPoint(x: r, y: 0))
        p.addLine(to: CGPoint(x: w - r, y: 0))
        p.addArc(center: CGPoint(x: w - r, y: r), radius: r, startAngle: .degrees(-90), endAngle: .zero, clockwise: false)
        p.addArc(center: CGPoint(x: w - r, y: h - r), radius: r, startAngle: .zero, endAngle: .degrees(90), clockwise: false)
        let x = w * 0.5
        p.addLine(to: CGPoint(x: x + 7, y: h))
        p.addQuadCurve(to: CGPoint(x: x + 14, y: h + 10), control: CGPoint(x: x + 8, y: h + 6))
        p.addQuadCurve(to: CGPoint(x: x - 8, y: h), control: CGPoint(x: x, y: h + 9))
        p.addArc(center: CGPoint(x: r, y: h - r), radius: r, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addArc(center: CGPoint(x: r, y: r), radius: r, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        return p
    }
}

// SwiftUI measures the actual text, including fallback fonts, emoji and Dynamic Type.
struct GuiguiGreetingLayout: Layout {
    static let inset: CGFloat = 16
    static let verticalInset: CGFloat = 11
    static let lineSpacing: CGFloat = 3
    let width: CGFloat
    let hasBreak: Bool

    func bubbleSize(measure: (CGFloat?) -> CGSize) -> CGSize {
        let limit = max(1, width - 32)
        let natural = measure(nil)
        var bubble = natural
        if natural.width > limit {
            bubble = measure(limit)
            if !hasBreak && natural.width < 2 * limit {
                let lineHeight = natural.height
                // Multiline text can have a different baseline step than a single line.
                // Round only the row count. The measured height must still match exactly.
                let rows = (bubble.height + Self.lineSpacing) / (lineHeight + Self.lineSpacing)
                if natural.width / 3 <= 4 * lineHeight && rows.rounded() == 3 {
                    let balanced = measure(min(limit, ceil(natural.width / 3 + lineHeight)))
                    if balanced.height == bubble.height && balanced.width < bubble.width { bubble = balanced }
                } else {
                    // Leave about one glyph of slack for punctuation at the midpoint.
                    let balanced = measure(min(limit, ceil(natural.width / 2) + Self.inset + lineHeight))
                    if balanced.height <= bubble.height { bubble = balanced }
                }
            }
        }

        return bubble
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        bubbleSize { width in subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil)) }
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

struct GuiguiImpressionSheet: View {
    @EnvironmentObject private var store: GuiguiStore

    var body: some View {
        GuiguiImpressionView(model: store.impressions)
            .task { await store.impressions.perform("open") }
            .onDisappear { store.impressions.close() }
    }
}

// Keep a row's identity when its title changes. Only the original chart shortcut is shared.
struct GuiguiQuickEntries: View {
    @EnvironmentObject private var store: GuiguiStore
    @Environment(\.colorScheme) private var scheme
    @Binding var prompts: GuiguiQuickPrompts?
    @State private var departing: GuiguiQuickPrompts?
    let star: Bool
    let rowHeight: CGFloat
    let onChart: () -> Void
    let spiritQuestion: String
    let onSpirit: () -> Void

    var body: some View {
        if let current = departing ?? prompts {
            let titles = current.titles(star: star, suitable: store.dailyFortune?.suitable.first)
            VStack(spacing: 0) {
                ForEach(titles.indices, id: \.self) { slot in
                    if slot != 0 || store.profileLoaded || !star {
                        let chart = slot == 0 && (!store.canReadBirth || current.showsDayMaster)
                        let title = slot == 0 && !store.canReadBirth
                            ? (store.profile == nil ? "填写生辰资料" : "补全生辰资料") : titles[slot]
                        if slot == 0 && !star {
                            // The name question is independent of the rotating prompt deck.
                            HStack(spacing: 6) {
                                spiritEntry
                                if store.profileLoaded {
                                    Rectangle().fill(ChatInk.line.opacity(0.4)).frame(width: 0.5, height: 18)
                                    entry(slot: slot, title: title, chart: chart)
                                }
                            }
                        } else {
                            entry(slot: slot, title: title, chart: chart)
                        }
                        if slot < titles.count - 1 {
                            Rectangle().fill(ChatInk.line.opacity(star ? 0.40 : 0.34)).frame(height: 0.5)
                        }
                    }
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
    }

    private var spiritEntry: some View {
        Button(action: onSpirit) {
            HStack(spacing: 5) {
                ViewThatFits(in: .horizontal) {
                    Text(spiritQuestion).fixedSize()
                    Text(verbatim: "为什么\n你叫\(store.spiritName)").fixedSize()
                }
                .font(GuiguiType.text(.subheadline, emphasis: true))
                .multilineTextAlignment(.leading)
                Image(systemName: "chevron.right")
                    .font(.caption).foregroundStyle(ChatInk.secondary).fixedSize()
            }
            .foregroundStyle(ChatInk.ivory)
            .padding(.horizontal, 5)
            .frame(minHeight: rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spiritQuestion)
        .accessibilityHint("打开小精灵图鉴")
        .accessibilityIdentifier("home.spirit.question")
    }

    private func entry(slot: Int, title: String, chart: Bool) -> some View {
        Button {
            guard departing == nil, !store.sending, !store.loadingMessages, store.chat.allowsQuickQuestions else { return }
            // Retain the tapped text through the send transition. The next list uses the new deck.
            if !chart { departing = prompts }
            if !chart || store.canReadBirth { prompts?.use(slot: slot, star: star) }
            if chart {
                onChart()
            } else {
                Task { await store.send(question: title) }
            }
        } label: {
            HStack(spacing: 8) {
                if chart && !star { Image(systemName: "square.grid.2x2").font(.body) }
                Text(star ? GuiguiTopicClassifier.styled(title, scheme: scheme) : AttributedString(title))
                    .font(star ? GuiguiType.font(slot == 0 ? 16 : 15, emphasis: slot == 0)
                               : GuiguiType.text(chart ? .body : .subheadline, emphasis: chart))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .background {
                        if !star && !chart {
                            // Fade beyond the last glyph so the reeds cannot cross the question.
                            ChatInk.stage.opacity(scheme == .dark ? 0.80 : 0.68)
                                .padding(.horizontal, -12).padding(.vertical, -5)
                                .blur(radius: 6)
                                .allowsHitTesting(false)
                        }
                    }
                Spacer(minLength: 0)
                Image(systemName: chart ? "chevron.right" : "arrow.up.right").font(.caption)
                    .foregroundStyle(ChatInk.secondary).fixedSize()
            }
            .foregroundStyle(ChatInk.ivory)
            .padding(.horizontal, star ? 0 : 5)
            .padding(.vertical, 5)
            .frame(minHeight: rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint(chart ? "" : "发送这条问题")
        .accessibilityIdentifier(chart ? "home.chartAction" : "home.question." + String(slot == 0 ? 2 : slot - 1))
    }
}

struct GuiguiThinkingCaption: View {
    @EnvironmentObject private var store: GuiguiStore
    let progress: GuiguiThinkingProgress
    let startedAt: Date
    @State private var index = 0

    var body: some View {
        let captions = progress.captions(spiritName: store.spiritName)
        VStack(spacing: 6) {
            HStack(spacing: 9) {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text(progress.stage).font(GuiguiType.text(.subheadline, emphasis: true))
                    .accessibilityIdentifier("chat.thinking.phase")
                TimelineView(.periodic(from: startedAt, by: 1)) { time in
                    Text("已等待 \(max(0, Int(time.date.timeIntervalSince(startedAt)))) 秒")
                        .font(GuiguiType.text(.footnote).monospacedDigit())
                        .foregroundStyle(ChatInk.secondary)
                        .accessibilityIdentifier("chat.thinking.elapsed")
                }
            }
            .foregroundStyle(ChatInk.ivory)
            Text(verbatim: captions[index % captions.count])
                .font(GuiguiType.text(.footnote))
                .foregroundStyle(ChatInk.ivory)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .accessibilityIdentifier("chat.thinking.status")
        }
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(ChatInk.stage.opacity(0.88))
                .padding(.horizontal, -11).padding(.vertical, -8)
                .blur(radius: 6)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .padding(.bottom, 8)
        .task(id: progress) {
            index = 0
            guard captions.count > 1 else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(3.5)) } catch { return }
                index = (index + 1) % captions.count
            }
        }
    }
}

// Neutral paper and ink follow the current view's appearance.
enum ChatInk {
    private static func adaptive(_ day: UInt32, _ night: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? night : day
            return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
    static let ivory = adaptive(0x202020, 0xF5F4F2)
    static let greetingPaper = adaptive(0xFFFEFA, 0xFFF4DF)
    static let greetingInk = adaptive(0x32423F, 0x252E30)
    static let secondary = adaptive(0x494847, 0xD2D0CD)
    static let surface = adaptive(0xFAF9F7, 0x161617)
    static let stage = adaptive(0xF9F8F6, 0x0E0E10)
    static let bubble = adaptive(0xE7E6E4, 0x343434)
    static let field = adaptive(0xF5F4F2, 0x262626)
    static let line = adaptive(0x94918E, 0x878481)
}

private struct ChatToolbarGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.background {
            Group {
                if opaque {
                    Capsule().fill(ChatInk.field)
                } else if #available(iOS 26, *) {
                    Capsule().fill(ChatInk.surface.opacity(0.08))
                        .glassEffect(.clear.tint(ChatInk.field.opacity(0.18)).interactive(), in: Capsule())
                } else {
                    Capsule().fill(.regularMaterial)
                }
            }
            .overlay { Capsule().strokeBorder(
                LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0.16), .white.opacity(0.53)],
                               startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1) }
            .overlay { if contrast == .increased { Capsule().strokeBorder(ChatInk.ivory.opacity(0.6)) } }
            .shadow(color: .black.opacity(0.12), radius: 7, y: 3)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

extension View {
    func chatToolbarGlass() -> some View { modifier(ChatToolbarGlass()) }
}

private struct ChatToolPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed && !reduced ? 0.94 : 1)
            .animation(reduced ? nil : .spring(duration: 0.22, bounce: 0.13), value: configuration.isPressed)
    }
}

// Only the latest reply opts into this gesture. Dragging the text scrolls the transcript.
private struct RenliExpandKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

private extension EnvironmentValues {
    var renliExpand: (() -> Void)? {
        get { self[RenliExpandKey.self] }
        set { self[RenliExpandKey.self] = newValue }
    }
}

private struct RenliCompanionDrag: ViewModifier {
    @Environment(\.renliExpand) private var expand

    func body(content: Content) -> some View {
        content.highPriorityGesture(
            DragGesture(minimumDistance: 10, coordinateSpace: .global).onEnded { drag in
                let dy = drag.translation.height
                guard dy > abs(drag.translation.width),
                      dy >= 54 || (dy >= 20 && drag.predictedEndTranslation.height > 120) else { return }
                expand?()
            }, including: expand == nil ? .subviews : .all
        )
    }
}

extension View {
    func renliCompanionDrag() -> some View { modifier(RenliCompanionDrag()).guiguiPageSwipeExcluded() }
}
