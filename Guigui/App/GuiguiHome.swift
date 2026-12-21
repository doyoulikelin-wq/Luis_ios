import SwiftUI

private enum GuiguiSheet: String, Identifiable {
    case settings, history, birth, createProfile, dayMaster, widgetGuide
    var id: Self { self }
}

struct GuiguiHome: View {
    @EnvironmentObject var store: GuiguiStore
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject var character: GuiguiCharacterController
    @ObservedObject var island: GuiguiIslandController
    let enterManagement: () -> Void
    @ScaledMetric(relativeTo: .footnote) private var captionSpace: CGFloat = 78
    @State private var sheet: GuiguiSheet?
    @State private var showingShape = false
    @State private var openManagementAfterSettings = false
    @State private var guide: GuiguiGuideStep?
    @State private var replayAfterSettings = false
    @State private var editingBirth = false
    @State private var shapeRestoration: GuiguiShapeContext?
    @State private var focusAfterShape = false
    @State private var rippleSelection = 2
    @State private var inCompanion = false
    private var starChat: Bool { store.chat.displayMode == .tianji }
    @State private var starPosition = GuiguiStarPosition()
    @State private var upgradeGuide = false
    @State private var savingGuide = false
    @StateObject private var dictation = GuiguiDictation()
    @State private var photoTask: Task<Void, Never>?
    @State private var companionExpanded = false
    @GestureState(resetTransaction: Transaction(animation: .easeOut(duration: 0.20)))
    private var companionDrag: CGFloat = 0
    @State private var favorableSeen: String?
    @ScaledMetric(relativeTo: .body) private var homeFieldHeight: CGFloat = 88
    @ScaledMetric(relativeTo: .subheadline) private var suggestionHeight: CGFloat = 44
    private static let suggestions = ["八字里的日主怎么看？", "大运和流年有什么区别？"]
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

    private var companion: some View {
        GeometryReader { geometry in
            let w = geometry.size.width
            let h = geometry.size.height
            let chat = store.chatStarted
            let thinking = store.thinkingProgress != nil
            let attached = store.shapeCandidate?.mode == "explicit"
            let photoAttached = store.draftImage != nil || photoTask != nil
            let showSuggestions = !photoAttached && dictation.status == nil && !dictation.isActive && !chat && !focused && store.draft.isEmpty && !attached
            let lineHeight = min(68, max(44, suggestionHeight))
            let fieldHeight = !focused && store.draft.isEmpty ? min(132, homeFieldHeight) : homeFieldHeight
            let inputHeight = min(h * 0.39, max(84, fieldHeight + (focused ? 26 : 0)))
            let mediaHeight: CGFloat = (photoAttached ? 64 : 0) + (dictation.status == nil ? 0 : 44)
            let homePanelHeight = inputHeight + mediaHeight + 24 + (attached ? 44 : 0) + (showSuggestions ? 3 * lineHeight + 6 : 0)
            let headerH = thinking ? min(450, h * 0.51) : chat ? min(114, h * 0.22) : max(54, h - homePanelHeight)
            let captionH = min(captionSpace, headerH * 0.45)
            let inkUnit = min(24, (w - 34) / 17.2)
            let inkY = 64 + inkUnit * 1.8
            let inkBottom = inkY + inkUnit * 1.8
            let hideInk = chat || headerH < inkBottom + 100
            // The idle animation occupies rows 62...374 in the 384 pt canvas.
            // Reserve that silhouette, leaving gesture animations free to cross the lettering.
            let idleTop = hideInk ? 0 : inkBottom + 10
            let idleHeight = min(headerH * 0.83, 400, (headerH - idleTop - 8) * 384 / 313)
            let roleH = thinking ? max(1, headerH - captionH - 14)
                : chat ? min(109, headerH - 4) : max(100, idleHeight)
            let roleWidth = chat && !thinking ? 125.0 : 300.0
            let canExpand = chat && !store.sending && !thinking
            let travel = max(1, h - headerH)
            let reveal = canExpand ? min(1, max(0, (companionExpanded ? 1 : 0) + companionDrag / travel)) : 0
            let stageHeight = headerH + travel * reveal
            let largeHeight = min(h * 0.83, 400)
            let characterHeight = roleH + (largeHeight - roleH) * reveal
            let characterWidth = min(w - 92, roleWidth + (300 - roleWidth) * reveal)
            let roleScale = min(characterWidth / 352, characterHeight / 384)
            let idleY = max(headerH * 0.51, idleTop + 130 * roleScale)
            let compactY = thinking ? (headerH - captionH) / 2 + 4 : chat ? headerH / 2 : idleY
            ZStack(alignment: .topLeading) {
                GuiguiStyle.stage.ignoresSafeArea()
                VStack(spacing: 0) {
                    ZStack {
                        // Keep the ordinary scroll view, its open citations and its loaded pages intact.
                        VStack(spacing: 0) {
                            Color.clear.frame(height: chat ? headerH : nil)
                                .animation(reduceMotion ? nil : .easeInOut(duration: 0.36), value: chat)
                                .animation(reduceMotion ? nil : .easeInOut(duration: 0.32), value: thinking)
                            if chat {
                                GuiguiTranscript(onShape: restoreShape, covered: starChat).layoutPriority(1)
                            }
                            if showSuggestions && !starChat { suggestions(rowHeight: lineHeight) }
                        }
                        .opacity(starChat ? 0 : 1)
                        .allowsHitTesting(!starChat)
                        .accessibilityHidden(starChat)
                        if starChat {
                            GuiguiStarTrackStage(reading: starPosition, focused: $focused,
                                canSuggest: !photoAttached && !dictation.isActive && !attached && store.draft.isEmpty,
                                onChart: openDayMaster, onShape: restoreShape)
                                .id(store.selection)
                                .padding(.top, 44)
                        }
                    }
                    .layoutPriority(1)
                    GuiguiChatComposer(expanded: !chat && !starChat, homeHeight: inputHeight,
                                       focused: $focused, dictation: dictation, photoTask: $photoTask,
                                       starPosition: starChat ? starPosition : nil)
                        .onChange(of: sheet) { _, value in if value != nil { dictation.stop() } }
                        .onChange(of: showingShape) { _, value in if value { dictation.stop() } }
                        .onChange(of: companionExpanded) { _, value in if value { dictation.stop() } }
                        .layoutPriority(2)
                }
                .frame(height: h, alignment: .bottom)
                .opacity(companionExpanded ? 0 : 1)
                .disabled(companionExpanded)
                .accessibilityHidden(companionExpanded)
                .allowsHitTesting(!companionExpanded)
                if !starChat {
                    ZStack(alignment: .topLeading) {
                        GuiguiStyle.stage.allowsHitTesting(false)
                        ZStack {
                            if !hideInk, let reading = store.dailyFortune {
                                GuiguiFortuneHeader(reading: reading, unit: inkUnit)
                                    .transition(.guiguiInkDispersion)
                            }
                        }
                        .frame(width: w, height: inkUnit * 3.6)
                        .position(x: w / 2, y: inkY)
                        .animation(.linear(duration: hideInk ? 0.73 : 0.32), value: hideInk)
                        .allowsHitTesting(false)
                        if canExpand {
                            Color.clear.contentShape(Rectangle())
                                .gesture(companionPan(travel: travel))
                                .padding(.top, 44)
                                .accessibilityHidden(true)
                        }
                        if sheet == nil && !showingShape {
                            // Keep the sprite's frame stable while changing poses. Animate one
                            // transform so an outgoing pose never lingers at the old size.
                            GuiguiCharacterView(controller: character)
                                .frame(width: 352, height: 384)
                                .scaleEffect(roleScale)
                                .simultaneousGesture(companionPan(travel: travel), including: canExpand ? .all : .subviews)
                                .accessibilityIdentifier("guigui.character")
                                .position(x: w / 2, y: compactY + (h * 0.5 - compactY) * reveal)
                                .animation(reduceMotion ? nil : .easeOut(duration: 0.26), value: thinking)
                                .animation(reduceMotion ? nil : .easeInOut(duration: 0.36), value: chat)
                        }
                        if showSuggestions && !chat {
                            let bottom = compactY + 182 * roleScale
                            if headerH - bottom > 44 {
                                Text("今天过得怎么样？")
                                    .font(.custom("GuiguiInkSong-Regular", size: 16)).tracking(1.6)
                                    .foregroundStyle(GuiguiStyle.ivory.opacity(0.83))
                                    .position(x: w / 2, y: (bottom + headerH) / 2)
                                    .allowsHitTesting(false)
                            }
                        }
                        if let progress = store.thinkingProgress {
                            GuiguiThinkingCaption(progress: progress, startedAt: store.chat.startedAt)
                                .padding(.horizontal, 20)
                                .frame(maxWidth: .infinity, minHeight: captionH)
                                .frame(maxHeight: .infinity, alignment: .bottom)
                        }
                    }
                    .frame(width: w, height: stageHeight)
                    .animation(.easeInOut(duration: 0.36), value: chat)
                    .animation(.easeInOut(duration: 0.32), value: thinking)
                    .transaction { if reduceMotion { $0.animation = nil } }
                    .overlay(alignment: .bottomTrailing) {
                        if canExpand {
                            Button { setCompanionExpanded(!companionExpanded) } label: {
                                if companionExpanded {
                                    Label("返回对话", systemImage: "chevron.up").font(.subheadline.weight(.medium))
                                        .padding(.horizontal, 14).frame(minHeight: 44).contentShape(Rectangle())
                                } else {
                                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold))
                                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                        .frame(width: 44, height: 44).contentShape(Rectangle())
                                }
                            }
                            .buttonStyle(.plain).foregroundStyle(GuiguiStyle.secondary)
                            .padding(.trailing, 12)
                            .accessibilityLabel(companionExpanded ? "返回对话" : "展开癸癸")
                            .accessibilityHint(companionExpanded ? "也可以从角色区域上滑" : "也可以从角色区域下拉")
                            .accessibilityIdentifier(companionExpanded ? "home.companion.close" : "home.companion.expand")
                        }
                    }
                }
                if !starChat && !companionExpanded && guide == nil {
                    let starX: CGFloat = chat && (!thinking || compactY < 66)
                        ? max(CGFloat(121), w / 2 - 62) : max(30, w / 2 - 142 * roleScale - 20)
                    let starY: CGFloat = chat ? max(22, min(compactY, headerH - 22)) : max(66, compactY)
                    GuiguiStarToggle(active: starChat)
                        .position(x: starX, y: starY)
                }
                HStack(spacing: w < 390 ? 2 : 4) {
                    if guide == nil {
                        Button {
                            focused = false
                            companionExpanded = false
                            store.chat.show(.renli)
                            inCompanion = false
                        } label: {
                            Image(systemName: "chevron.backward").frame(width: 44, height: 44).contentShape(Rectangle())
                        }.accessibilityLabel("返回首页").accessibilityIdentifier("ripple.back")
                    }
                    Button { GuiguiUsage.shared.record("history.open"); focused = false; sheet = .history } label: {
                        Image(systemName: "text.bubble").frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel("对话记录").accessibilityIdentifier("home.history").guideTarget(.history)
                    Spacer(minLength: 0)
                    if starChat {
                        GuiguiStarToggle(active: starChat)
                        Text("癸癸").font(.custom("GuiguiInkSong-Regular", fixedSize: 17))
                        Spacer(minLength: 0)
                    }
                    Button {
                        openShape()
                    } label: {
                        Text("命的形状").frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .font(.system(size: w < 390 ? 14 : 15, weight: .medium))
                    .accessibilityIdentifier("home.shape")
                    .guideTarget(.shape)
                    Button(action: openBirth) {
                        Text("命盘").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .font(.system(size: w < 390 ? 14 : 15, weight: .medium))
                    .accessibilityLabel("基本信息与排盘").accessibilityIdentifier("home.birth")
                    .guideTarget(.birth)
                    Button(action: openSettings) {
                        Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel("设置").accessibilityIdentifier("home.settings").guideTarget(.profile)
                }
                .font(.system(size: 18, weight: .regular)).foregroundStyle(GuiguiStyle.ivory)
                .lineLimit(1)
                .padding(.horizontal, w < 390 ? 7 : 9)
            }
            // The icon labels already include their tap targets. System button
            // chrome would add padding over the centered character and editor.
            .buttonStyle(.plain)
        }
    }

    private var showingRipple: Bool {
        if let guide { return guide != .history && guide != .chat }
        return !inCompanion
    }

    private var guideSteps: [GuiguiGuideStep] {
        var steps: [GuiguiGuideStep] = upgradeGuide ? [] : [.profile, .birth, .shape]
        if store.canReadBirth { steps.append(.sky) }
        else if upgradeGuide { steps.append(.profile) }
        steps.append(.rhythm)
        if !upgradeGuide { steps.append(.history) }
        steps.append(.chat)
        return steps
    }

    private var featureGuideKey: String { "guigui.waterGuide.v1." + (store.session?.username ?? "") }

    private func beginGuide(upgrade: Bool) {
        focused = false
        store.chat.show(.renli)
        companionExpanded = false
        upgradeGuide = upgrade
        guide = guideSteps.first
    }

    private func endGuide() {
        if store.guideCompleted == true { UserDefaults.standard.set(true, forKey: featureGuideKey) }
        guide = nil
    }

    private func completeGuide() {
        savingGuide = true
        Task {
            defer { savingGuide = false }
            do {
                try await store.finishGuide()
                endGuide()
            } catch {
                store.error = "暂时无法保存指引进度，请重试或关闭。"
            }
            sheet = nil
        }
    }

    @ViewBuilder private var homeContent: some View {
        if showingRipple {
            GuiguiRipplePreview(profile: store.canReadBirth ? store.profile : nil,
                                selection: $rippleSelection, onChat: openCompanion,
                                onBirth: openBirth, onShape: { openShape() }, onSettings: openSettings)
                .id(store.profileRevision)
        } else {
            companion
        }
    }

    private var presentedHome: some View {
        homeContent
        .allowsHitTesting(guide == nil)
        .accessibilityHidden(guide != nil)
        .overlayPreferenceValue(GuideAnchors.self) { targets in
            if sheet == nil, let guide, let anchor = targets[guide] {
                GuiguiGuide(step: guide, steps: guideSteps, anchor: anchor, showProfile: {
                    self.guide = .birth
                    upgradeGuide = false
                    sheet = .createProfile
                }, select: { next in
                    if let next { self.guide = next }
                    else { endGuide() }
                }, showWidget: { sheet = .widgetGuide })
                .id(guide)
            }
        }
        .onChange(of: store.guideCompleted, initial: true) { old, completed in
            guard let completed, guide == nil, old != false else { return }
            if !completed || !UserDefaults.standard.bool(forKey: featureGuideKey) {
                beginGuide(upgrade: completed)
            }
        }
        .sheet(item: $sheet, onDismiss: {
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
                GuiguiWidgetGuide(onDone: completeGuide)
                    .disabled(savingGuide)
                    .interactiveDismissDisabled(savingGuide)
            case .history: GuiguiHistory()
            case .settings:
                GuiguiSettings(island: island, enterManagement: {
                    guard store.session?.role == "admin" else { return }
                    openManagementAfterSettings = true
                    sheet = nil
                }, replayGuide: {
                    replayAfterSettings = true
                    sheet = nil
                })
            case .createProfile:
                NavigationStack {
                    GuiguiProfileEditor(initial: store.profile)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { sheet = nil } } }
                }
            case .birth, .dayMaster:
                NavigationStack {
                    GuiguiBirthWindow(onBack: showingRipple ? { sheet = nil } : nil,
                                      onChat: { openCompanion(); sheet = nil }, onEdit: { editingBirth = true },
                                      opensDayMaster: which == .dayMaster, onAsk: { question in
                        guard !store.sending, !store.loadingMessages else { return }
                        openCompanion()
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
                GuiguiShapeWindow(onChat: { showingShape = false }, onEdit: { editingBirth = true },
                                  backLabel: showingRipple ? "返回首页" : "返回聊天",
                                  restoring: shapeRestoration, onAsk: {
                    openCompanion()
                    companionExpanded = false
                    focusAfterShape = true
                    showingShape = false
                })
                    .navigationDestination(isPresented: $editingBirth) {
                        GuiguiProfileEditor(initial: store.profile)
                    }
            }
        }
    }

    private var conversation: some View {
        presentedHome
        .onChange(of: store.selection) { _, _ in starPosition = GuiguiStarPosition() }
        .onChange(of: focused) { _, editing in
            if editing { store.chat.keepReading() }
        }
        .onChange(of: store.messages.count) { (before: Int, after: Int) in
            if after < before && starPosition.past == nil { starPosition.expanded = nil }
        }
        .onChange(of: store.thread?.id) { _, _ in companionExpanded = false }
        .onChange(of: store.sending) { _, busy in
            if busy { companionExpanded = false }
            if busy && !starChat { starPosition.followLatest() }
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
            if !store.canReadBirth {
                if sheet == .dayMaster { sheet = nil }
                shapeRestoration = nil
                askIsland = false
            }
            syncIsland()
        }
        .onChange(of: store.session?.token) { _, _ in syncIsland() }
        .onChange(of: store.session?.expires_at) { _, _ in
            boundToken = nil
            syncIsland()
        }
        .onChange(of: store.chart?.validUntil) { _, _ in syncIsland() }
        .onChange(of: favorable) { _, _ in syncIsland() }
        .onChange(of: store.islandEnabled) { _, _ in syncIsland() }
        .onChange(of: scene) { _, phase in
            if phase == .active { syncIsland() }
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
        .alert("在灵动岛显示癸癸和此刻喜用？", isPresented: $askIsland) {
            Button("开启") { store.chooseIsland(true) }
            Button("暂不开启", role: .cancel) { store.chooseIsland(false) }
        } message: { Text("离开 App 后，可在灵动岛和锁屏上查看。") }
    }

    private func companionPan(travel: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($companionDrag) { value, offset, transaction in
                let dy = value.translation.height
                guard abs(dy) > abs(value.translation.width) else { return }
                transaction.animation = nil
                offset = dy
            }
            .onEnded { value in
                let dy = value.translation.height
                guard abs(dy) > abs(value.translation.width) else { return }
                let distance = companionExpanded ? -dy : dy
                let projected = (companionExpanded ? -1.0 : 1.0) * value.predictedEndTranslation.height
                if distance >= min(84, travel * 0.20) || (distance >= 20 && projected > 120) {
                    setCompanionExpanded(!companionExpanded)
                }
            }
    }

    private func setCompanionExpanded(_ expanded: Bool) {
        guard expanded != companionExpanded else { return }
        GuiguiUsage.shared.record(expanded ? "character.expand" : "character.collapse")
        if expanded { focused = false }
        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.90)) {
            companionExpanded = expanded
        }
    }

    private func openCompanion() {
        inCompanion = true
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
        sheet = .birth
    }

    private func openSettings() {
        GuiguiUsage.shared.record("settings.open")
        focused = false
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
        island.refresh(enabled: store.islandEnabled, phase: store.thinkingProgress != nil ? .thinking : .idle, favorable: favorable, validUntil: [store.chart?.validUntil, session.deadline].compactMap { $0 }.min())
    }

    private func suggestions(rowHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.profileLoaded {
                Button(action: openDayMaster) {
                    HStack {
                        Image(systemName: "square.grid.2x2")
                        Text(store.canReadBirth ? "从日主读我的盘" : (store.profile == nil ? "填写生辰资料" : "补全生辰资料")).fontWeight(.semibold)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }
                    .padding(.horizontal, 5).frame(minHeight: rowHeight).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("home.chartAction")
                Divider().overlay(GuiguiStyle.line.opacity(0.35))
            }
            ForEach(Self.suggestions.indices, id: \.self) { index in
                Button {
                    guard !store.sending, !store.loadingMessages, store.draft.isEmpty else { return }
                    Task { await store.send(question: Self.suggestions[index]) }
                } label: {
                    HStack {
                        Text(Self.suggestions[index])
                            .font(.subheadline)
                            .foregroundStyle(GuiguiStyle.ivory)
                        Spacer()
                        HStack(spacing: 4) {
                            Text("问天机")
                            Image(systemName: "arrow.up.right")
                        }
                            .font(.caption).foregroundStyle(GuiguiStyle.secondary)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 5)
                    .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("发送并切到天机")
                .accessibilityIdentifier("home.question." + String(index))
                if index == 0 { Divider().overlay(GuiguiStyle.line.opacity(0.35)) }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.top, 5).padding(.horizontal, 20)
        .background(GuiguiStyle.surface)
    }
}

struct GuiguiThinkingCaption: View {
    let progress: GuiguiThinkingProgress
    let startedAt: Date
    @State private var index = 0

    var body: some View {
        let captions = progress.captions
        VStack(spacing: 6) {
            HStack(spacing: 9) {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text(progress.stage).font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("chat.thinking.phase")
                TimelineView(.periodic(from: startedAt, by: 1)) { time in
                    Text("已等待 \(max(0, Int(time.date.timeIntervalSince(startedAt)))) 秒")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(GuiguiStyle.secondary)
                        .accessibilityIdentifier("chat.thinking.elapsed")
                }
            }
            .foregroundStyle(GuiguiStyle.ivory)
            Text(verbatim: captions[index % captions.count])
                .font(.footnote)
                .foregroundStyle(GuiguiStyle.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .accessibilityIdentifier("chat.thinking.status")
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
