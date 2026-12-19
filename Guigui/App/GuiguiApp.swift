import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import AVFoundation
import ImageIO

@main
struct GuiguiApp: App {
    @StateObject private var store = GuiguiStore()
    @State private var showRipple = false
    @StateObject private var character = GuiguiCharacterController()
    @Environment(\.scenePhase) private var scene

    var body: some Scene {
        WindowGroup {
            Group {
                if let issue = store.restoreIssue {
                    VStack(spacing: 18) {
                        Text("登录状态已保留").font(.headline)
                        Text(issue).multilineTextAlignment(.center)
                        Text("稍后将自动重试。")
                            .foregroundStyle(GuiguiStyle.secondary)
                        if store.checking { ProgressView() }
                        else {
                            Button("重新连接") { Task { await store.start() } }
                                .accessibilityIdentifier("session.retry")
                        }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(GuiguiStyle.stage)
                    .task(id: scene) {
                        guard scene == .active else { return }
                        var delay = 5
                        while !Task.isCancelled {
                            try? await Task.sleep(for: .seconds(delay))
                            guard !Task.isCancelled, store.canRetryRestore else { return }
                            await store.start()
                            delay = min(delay * 2, 60)
                        }
                    }
                } else if store.checking {
                    VStack(spacing: 24) {
                        GuiguiCharacterView(controller: character).frame(width: 110, height: 125)
                        ProgressView()
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).background(GuiguiStyle.stage)
                }
                else if let session = store.session {
                    GuiguiSignedIn().id(session.token)
                }
                else { GuiguiLogin() }
            }
            .environmentObject(store)
            .environmentObject(character)
            .onReceive(store.$hapticsEnabled) { character.hapticsEnabled = $0 }
            .tint(GuiguiStyle.ivory)
            .preferredColorScheme(.dark)
            .task { await store.start() }
            .onOpenURL { url in
                guard url.scheme == "guigui", url.host == "ripple" else { return }
                showRipple = store.checking || (store.session != nil && (!store.profileLoaded || store.canReadBirth))
            }
            .onChange(of: store.checking) { _, checking in
                if !checking && store.session == nil { showRipple = false }
            }
            .onChange(of: store.session?.token) { _, token in
                if token == nil { showRipple = false }
            }
            .onChange(of: store.profileLoaded) { _, loaded in
                if loaded && !store.canReadBirth { showRipple = false }
            }
            .sheet(isPresented: Binding(get: { showRipple && store.canReadBirth && store.session != nil },
                                        set: { showRipple = $0 })) {
                if let profile = store.profile { RipplePlayback(profile: profile).id(store.session?.token) }
            }
            .onChange(of: scene) { _, phase in
                if phase == .active { Task { await store.onForeground() } }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
                if scene == .active { Task { await store.onForeground() } }
            }
            .alert("提示", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
                Button("好") { store.error = nil }
            } message: { Text(store.error ?? "") }
        }
    }
}

enum GuiguiStyle {
    static let stage = Color.black
    static let surface = Color(red: 0.058, green: 0.058, blue: 0.054)
    static let field = Color(red: 0.103, green: 0.103, blue: 0.096)
    static let bubble = Color(red: 0.191, green: 0.185, blue: 0.167)
    static let line = Color(red: 0.42, green: 0.41, blue: 0.37)
    static let ivory = Color(red: 0.938, green: 0.925, blue: 0.873)
    static let secondary = Color(red: 0.72, green: 0.70, blue: 0.65)
    static let switchOn = Color(red: 0.42, green: 0.40, blue: 0.34)
}

private struct GuiguiTaiji: View {
    var body: some View {
        Canvas { context, size in
            let diameter = min(size.width, size.height) - 1.5
            let disc = CGRect(x: (size.width - diameter) / 2, y: (size.height - diameter) / 2,
                              width: diameter, height: diameter)
            let outline = Path(ellipseIn: disc)
            let radius = diameter / 2
            let light = GraphicsContext.Shading.color(GuiguiStyle.ivory)
            let dark = GraphicsContext.Shading.color(GuiguiStyle.surface)
            context.fill(outline, with: light)
            var half = context
            half.clip(to: outline)
            half.fill(Path(CGRect(x: disc.minX, y: disc.minY, width: radius, height: diameter)), with: dark)
            for (centerY, lobe, eye) in [(disc.minY + radius / 2, light, dark), (disc.maxY - radius / 2, dark, light)] {
                let circle = CGRect(x: disc.midX - radius / 2, y: centerY - radius / 2, width: radius, height: radius)
                context.fill(Path(ellipseIn: circle), with: lobe)
                let dot = radius * 0.32
                context.fill(Path(ellipseIn: CGRect(x: disc.midX - dot / 2, y: centerY - dot / 2,
                                                     width: dot, height: dot)), with: eye)
            }
            context.stroke(outline, with: .color(GuiguiStyle.secondary.opacity(0.65)), lineWidth: 0.7)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private struct GuiguiLogin: View {
    @EnvironmentObject var character: GuiguiCharacterController
    @EnvironmentObject var store: GuiguiStore
    private enum Mode { case login, register, recover }
    private enum Field { case phone, name, password, message }
    @State private var mode = Mode.login
    @State private var phone = ""
    @State private var username = ""
    @State private var password = ""
    @State private var message = ""
    @State private var receipt = false
    @State private var submitting = false
    @State private var issue: String?
    @FocusState private var field: Field?

    private var cleanPhone: String { phone.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var cleanName: String { username.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var title: String {
        switch mode {
        case .login: "登录"
        case .register: "注册账号"
        case .recover: "找回密码"
        }
    }
    private var canSubmit: Bool {
        guard !submitting, !cleanPhone.isEmpty, !cleanName.isEmpty else { return false }
        switch mode {
        case .login: return !password.isEmpty
        case .register: return !password.isEmpty
        case .recover: return !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && message.count <= 500 && !receipt
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                HStack(spacing: 14) {
                    GuiguiCharacterView(controller: character).frame(width: 64, height: 75)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("癸癸").font(.subheadline.weight(.semibold)).foregroundStyle(GuiguiStyle.secondary)
                        Text(title).font(.title.bold())
                    }
                }.padding(.bottom, 4)
                if mode == .login || mode == .register {
                    Picker("账号操作", selection: Binding(get: { mode }, set: { switchMode($0) })) {
                        Text("登录").tag(Mode.login)
                        Text("注册").tag(Mode.register)
                    }.pickerStyle(.segmented).disabled(submitting)
                } else {
                    Button("返回登录", systemImage: "chevron.left") { switchMode(.login) }.disabled(submitting)
                }
                if mode == .recover {
                    Text("填写手机号和用户名，给管理员留个言。管理员会核实账号，并与你联系设置新密码。")
                        .font(.footnote).foregroundStyle(GuiguiStyle.secondary)
                }
                VStack(alignment: .leading, spacing: 0) {
                    TextField("手机号（国际号码请加区号）", text: $phone)
                        .textContentType(.telephoneNumber).keyboardType(.phonePad)
                        .focused($field, equals: .phone).accessibilityIdentifier("login.phone")
                    entryDivider
                    TextField("用户名", text: $username)
                        .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($field, equals: .name).submitLabel(.next)
                        .onSubmit { field = mode == .recover ? .message : .password }
                        .accessibilityIdentifier("login.username")
                    if mode != .recover {
                        entryDivider
                        SecureField(mode == .register ? "设置密码（至少 8 位）" : "密码", text: $password)
                            .textContentType(mode == .register ? .newPassword : .password)
                            .focused($field, equals: .password).submitLabel(.done).onSubmit { field = nil }
                            .accessibilityIdentifier("login.password")
                    } else {
                        entryDivider
                        Text("给管理员留言").font(.subheadline.weight(.semibold))
                        TextField("简述遇到的问题和方便联系的方式，请勿填写密码", text: $message, axis: .vertical)
                            .lineLimit(3...6).focused($field, equals: .message)
                            .accessibilityIdentifier("recovery.message")
                            .padding(.top, 6)
                        if message.count > 500 {
                            Text("留言最多 500 字").font(.caption).foregroundStyle(.red)
                        }
                    }
                }
                .padding(18).background(GuiguiStyle.field, in: RoundedRectangle(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(GuiguiStyle.line, lineWidth: 0.7).allowsHitTesting(false) }
                .disabled(submitting || receipt)
                if receipt {
                    Label("留言已收到。管理员会核实你的申请，你可以返回登录页。", systemImage: "checkmark.circle")
                        .font(.subheadline).accessibilityIdentifier("recovery.receipt")
                }
                if let issue { Text(issue).font(.footnote).foregroundStyle(.red).accessibilityIdentifier("login.error") }
                Button(action: submit) {
                    Group {
                        if submitting { ProgressView() }
                        else { Text(mode == .recover ? (receipt ? "已提交" : "提交留言") : title).fontWeight(.semibold) }
                    }
                    .foregroundStyle(canSubmit ? GuiguiStyle.stage : GuiguiStyle.secondary)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(canSubmit ? GuiguiStyle.ivory : GuiguiStyle.bubble, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain).disabled(!canSubmit).accessibilityIdentifier("login.submit")
                if mode == .login {
                    Button("忘记密码？") { switchMode(.recover) }
                        .font(.subheadline).foregroundStyle(GuiguiStyle.secondary)
                        .disabled(submitting).accessibilityIdentifier("login.recover")
                }
            }.padding(.horizontal, 25).padding(.vertical, 26).frame(maxWidth: 500)
            .frame(maxWidth: .infinity)
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("收起键盘") { field = nil }.accessibilityIdentifier("login.hideKeyboard")
            }
        }
        .scrollDismissesKeyboard(.interactively).background(GuiguiStyle.stage.ignoresSafeArea())
        .onAppear { GuiguiIslandController().stop() }
    }

    private var entryDivider: some View { Divider().padding(.vertical, 14) }

    private func switchMode(_ next: Mode) {
        guard !submitting, next != mode else { return }
        field = nil; issue = nil; password = ""; message = ""; receipt = false
        mode = next
    }

    private func submit() {
        guard canSubmit else { return }
        field = nil; issue = nil
        var body: [String: Any] = ["phone": cleanPhone, "username": cleanName]
        let path: [String]
        switch mode {
        case .login:
            path = ["login"]; body["password"] = password
        case .register:
            path = ["register"]; body["password"] = password
        case .recover:
            path = ["account", "recovery-requests"]; body["message"] = message.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        submitting = true
        Task {
            defer { submitting = false }
            do {
                if mode == .recover {
                    _ = try await GuiguiAPI.request(GuiguiAPI.OK.self, "POST", path, body: body)
                    receipt = true
                } else {
                    try await store.authenticate(path, body: body)
                }
            }
            catch { issue = error.localizedDescription }
        }
    }
}

private struct GuiguiSignedIn: View {
    @EnvironmentObject private var store: GuiguiStore
    @StateObject private var island = GuiguiIslandController()
    @State private var managing = false

    var body: some View {
        Group {
            if managing, store.session?.role == "admin" {
                GuiguiManagerHome(island: island, returnHome: { managing = false })
            } else {
                GuiguiHome(island: island, enterManagement: {
                    if store.session?.role == "admin" { managing = true }
                })
            }
        }
        .onChange(of: store.session?.role) { _, role in
            if role != "admin" { managing = false }
        }
    }
}

private struct GuiguiManagerHome: View {
    @ObservedObject var island: GuiguiIslandController
    let returnHome: () -> Void
    @State private var settings = false

    var body: some View {
        NavigationStack {
            GuiguiAdminView()
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("返回首页", systemImage: "house", action: returnHome)
                            .accessibilityIdentifier("admin.exit")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("设置", systemImage: "gearshape") { settings = true }
                            .accessibilityIdentifier("admin.settings")
                    }
                }
        }
        .sheet(isPresented: $settings) { GuiguiSettings(island: island) }
    }
}

private enum GuiguiSheet: String, Identifiable {
    case settings, history, birth, createProfile, dayMaster, widgetGuide
    var id: Self { self }
}

private struct GuiguiHome: View {
    @EnvironmentObject var store: GuiguiStore
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject var character: GuiguiCharacterController
    @ObservedObject var island: GuiguiIslandController
    let enterManagement: () -> Void
    @ScaledMetric(relativeTo: .footnote) private var captionSpace: CGFloat = 49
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
    @State private var upgradeGuide = false
    @State private var savingGuide = false
    @StateObject private var dictation = GuiguiDictation()
    @State private var photoItem: PhotosPickerItem?
    @State private var showLibrary = false
    @State private var showCamera = false
    @State private var photoTask: Task<Void, Never>?
    @State private var photoIssue: String?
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
            let lineHeight = max(44, suggestionHeight)
            let inputHeight = min(h * 0.39, max(84, homeFieldHeight + (focused ? 26 : 0)))
            let mediaHeight: CGFloat = (photoAttached ? 64 : 0) + (dictation.status == nil ? 0 : 44)
            let homePanelHeight = inputHeight + mediaHeight + 24 + (attached ? 36 : 0) + (showSuggestions ? 3 * lineHeight + 6 : 0)
            let headerH = thinking ? min(450, h * 0.51) : chat ? min(114, h * 0.22) : max(54, h - homePanelHeight)
            let captionH = min(captionSpace, headerH * 0.30)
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
                    // Keep the transcript's layout and scroll anchor intact beneath the expanding stage.
                    Color.clear.frame(height: chat ? headerH : nil)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.36), value: chat)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.32), value: thinking)
                    if chat {
                        GuiguiTranscript { saved in
                            guard store.accepts(saved) else { return }
                            openShape(restoring: saved)
                        }.layoutPriority(1)
                    }
                    if showSuggestions { suggestions(rowHeight: lineHeight) }
                    composer(expanded: !chat, homeHeight: inputHeight)
                        .layoutPriority(2)
                }
                .frame(height: h, alignment: .bottom)
                .opacity(companionExpanded ? 0 : 1)
                .disabled(companionExpanded)
                .accessibilityHidden(companionExpanded)
                .allowsHitTesting(!companionExpanded)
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
                    if let progress = store.thinkingProgress {
                        GuiguiThinkingCaption(progress: progress)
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
                                    .padding(.horizontal, 14).frame(minHeight: 44)
                            } else {
                                Image(systemName: "chevron.down").font(.footnote.weight(.semibold))
                                    .frame(width: 44, height: 44)
                            }
                        }
                        .buttonStyle(.plain).foregroundStyle(GuiguiStyle.secondary)
                        .padding(.trailing, 12)
                        .accessibilityLabel(companionExpanded ? "返回对话" : "展开癸癸")
                        .accessibilityHint(companionExpanded ? "也可以从角色区域上滑" : "也可以从角色区域下拉")
                        .accessibilityIdentifier(companionExpanded ? "home.companion.close" : "home.companion.expand")
                    }
                }
                HStack(spacing: 4) {
                    if guide == nil {
                        Button {
                            focused = false
                            companionExpanded = false
                            inCompanion = false
                        } label: {
                            Image(systemName: "chevron.backward").frame(width: 44, height: 44)
                        }.accessibilityLabel("返回首页").accessibilityIdentifier("ripple.back")
                    }
                    Button { GuiguiUsage.shared.record("history.open"); focused = false; sheet = .history } label: {
                        Image(systemName: "text.bubble").frame(width: 44, height: 44)
                    }.accessibilityLabel("对话记录").accessibilityIdentifier("home.history").guideTarget(.history)
                    Spacer()
                    Button {
                        openShape()
                    } label: {
                        Text("命的形状").frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .font(.subheadline.weight(.medium))
                    .accessibilityIdentifier("home.shape")
                    .guideTarget(.shape)
                    Button(action: openBirth) {
                        Text("命盘").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .font(.subheadline.weight(.medium))
                    .accessibilityLabel("基本信息与排盘").accessibilityIdentifier("home.birth")
                    .guideTarget(.birth)
                    Button(action: openSettings) {
                        Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
                    }.accessibilityLabel("设置").accessibilityIdentifier("home.settings").guideTarget(.profile)
                }
                .font(.system(size: 18, weight: .regular)).foregroundStyle(GuiguiStyle.ivory)
                .padding(.horizontal, 9)
            }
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

    var body: some View {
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
        .onChange(of: store.thinkingProgress != nil, initial: true) { _, waiting in
            character.setThinking(waiting)
            syncIsland()
        }
        .onChange(of: store.thread?.id) { _, _ in companionExpanded = false }
        .onChange(of: store.sending) { _, busy in
            if busy { companionExpanded = false }
            if !busy, store.failedDraft == nil, store.messages.last?.role == "assistant" { character.perform(.recording) }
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

    private var canSend: Bool {
        !store.sending && !store.loadingMessages &&
            !dictation.isActive && photoTask == nil &&
            (store.draftImage != nil || !store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func suggestions(rowHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.profileLoaded {
                Button {
                    editingBirth = false
                    sheet = store.canReadBirth ? .dayMaster : .createProfile
                } label: {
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
                        Image(systemName: "arrow.up.right")
                            .font(.caption).foregroundStyle(GuiguiStyle.secondary)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 5)
                    .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.question." + String(index))
                if index == 0 { Divider().overlay(GuiguiStyle.line.opacity(0.35)) }
            }
        }
        .padding(.top, 5).padding(.horizontal, 20)
        .background(GuiguiStyle.surface)
    }

    private func attach(_ source: ChatPhotoSource) {
        let selection = store.selection
        store.draftImage = nil
        photoTask = Task {
            let jpeg = await source.jpeg()
            guard !Task.isCancelled, store.selection == selection else { return }
            photoTask = nil
            if let jpeg { store.draftImage = jpeg }
            else { photoIssue = "无法读取或压缩这张图片，请重新选择。" }
        }
    }

    private var photoMenu: some View {
        Menu {
            Button("从相册选择", systemImage: "photo") { focused = false; showLibrary = true }
                .accessibilityIdentifier("chat.image.library")
            Button("拍照", systemImage: "camera") {
                focused = false
                guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                    photoIssue = "此设备的相机不可用，请从相册选择。"
                    return
                }
                Task {
                    if await AVCaptureDevice.requestAccess(for: .video) { showCamera = true }
                    else { photoIssue = "请在系统设置中允许癸癸访问相机，或从相册选择。" }
                }
            }.accessibilityIdentifier("chat.image.camera")
            PasteButton(supportedContentTypes: [.image]) { providers in
                if let first = providers.first { attach(.paste(first)) }
            }.accessibilityIdentifier("chat.image.paste")
        } label: {
            Image(systemName: "photo.badge.plus").frame(width: 44, height: 44)
        }
        .accessibilityLabel(store.draftImage == nil ? "添加图片" : "更换图片")
        .accessibilityIdentifier("chat.image.add")
        .disabled(store.sending || store.loadingMessages || photoTask != nil || dictation.isActive)
        .photosPicker(isPresented: $showLibrary, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            if let item { attach(.library(item)); photoItem = nil }
        }
        .fullScreenCover(isPresented: $showCamera) {
            ChatCamera { image in
                showCamera = false
                if let image { attach(.pixels(image)) }
            }.ignoresSafeArea()
        }
        .alert("添加图片", isPresented: Binding(get: { photoIssue != nil }, set: { if !$0 { photoIssue = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(photoIssue ?? "") }
    }

    private var microphone: some View {
        Button {
            focused = false
            dictation.toggle(draft: $store.draft)
        } label: {
            Image(systemName: dictation.isActive ? "stop.circle.fill" : "mic")
                .font(.title3).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(store.sending || store.loadingMessages)
        .accessibilityLabel(dictation.isActive ? "停止听写" : "语音输入")
        .accessibilityIdentifier("chat.mic")
        .alert("使用 Apple 联网听写？", isPresented: $dictation.needsNetworkConsent) {
            Button("取消", role: .cancel) { dictation.cancel() }
            Button("继续") { dictation.confirmNetwork() }
        } message: { Text("此设备暂不支持本机中文识别。继续后，语音会发给 Apple 转成文字。") }
        .onChange(of: store.selection) { _, _ in
            dictation.discard()
            photoTask?.cancel()
            photoTask = nil
        }
        .onChange(of: sheet) { _, value in if value != nil { dictation.stop() } }
        .onChange(of: showingShape) { _, value in if value { dictation.stop() } }
        .onChange(of: companionExpanded) { _, value in if value { dictation.stop() } }
        .onDisappear { dictation.discard() }
    }

    @ViewBuilder private var mediaRows: some View {
        if let status = dictation.status {
            HStack {
                if dictation.isRecording { Image(systemName: "waveform") }
                Text(status).font(.footnote).accessibilityIdentifier("chat.mic.status")
                Spacer()
                Button(dictation.isActive ? "取消" : "关闭") {
                    if dictation.isActive { dictation.cancel() } else { dictation.dismissStatus() }
                }.font(.footnote).frame(minWidth: 44, minHeight: 44)
            }.padding(.horizontal, 20)
        }
        if photoTask != nil || store.draftImage != nil {
            HStack {
                if photoTask != nil { ProgressView().frame(width: 56, height: 56) }
                else if let data = store.draftImage {
                    ChatPhoto(data: data, draft: true).accessibilityIdentifier("chat.image.preview")
                }
                Text(photoTask != nil ? "正在处理图片…" : "发送后，图片将交给模型识别")
                    .font(.footnote).foregroundStyle(GuiguiStyle.secondary)
                Spacer()
                Button {
                    photoTask?.cancel()
                    photoTask = nil
                    store.draftImage = nil
                } label: {
                    Image(systemName: "xmark.circle").frame(width: 44, height: 44)
                }.accessibilityLabel("移除图片").accessibilityIdentifier("chat.image.remove")
            }.padding(.horizontal, 20).padding(.vertical, 4)
        }
    }

    private func composer(expanded: Bool, homeHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            mediaRows
            if !store.sending, let ref = store.shapeCandidate, ref.mode == "explicit" {
                HStack {
                    Label(ref.label, systemImage: "sparkles").font(.footnote)
                    Spacer()
                    Button { store.removeShape() } label: {
                        Image(systemName: "xmark.circle").frame(width: 44, height: 36)
                    }.accessibilityLabel(ref.isRipple ? "移除时辰引用" : "移除星图引用").accessibilityIdentifier("chat.shape.remove")
                }
                .padding(.horizontal, 20).accessibilityIdentifier("chat.shape.attachment")
            }
            if let _ = store.failedDraft {
                HStack {
                    Text(store.turnIssue ?? "上一条消息未完成").font(.footnote)
                        .accessibilityIdentifier("chat.issue")
                    Spacer()
                    Button("重试") { Task { await store.send(retrying: true) } }.font(.footnote.weight(.medium))
                    Button("重新编辑") { store.editFailed(); focused = true }.font(.footnote)
                }.padding(.horizontal, 20).padding(.vertical, 7)
                .disabled(dictation.isActive || photoTask != nil)
            }
            ZStack(alignment: expanded ? .topLeading : .leading) {
                RoundedRectangle(cornerRadius: expanded ? 22 : 24)
                    .fill(GuiguiStyle.field)
                    .overlay {
                        RoundedRectangle(cornerRadius: expanded ? 22 : 24)
                            .strokeBorder(GuiguiStyle.line, lineWidth: 0.75)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { if !dictation.isActive { focused = true } }
                    .accessibilityHidden(true)
                TextField("和癸癸聊聊…", text: $store.draft,
                          prompt: Text("和癸癸聊聊…").foregroundColor(GuiguiStyle.secondary), axis: .vertical)
                    .focused($focused).lineLimit(1...3).disabled(dictation.isActive)
                    .foregroundStyle(GuiguiStyle.ivory)
                    .padding(.leading, expanded ? 18 : 51).padding(.trailing, expanded ? 18 : 96)
                    .padding(.top, expanded ? 11 : 0).padding(.bottom, expanded ? 39 : 0)
                    .accessibilityIdentifier("chat.input")
            }
            .overlay(alignment: expanded ? .bottomLeading : .leading) {
                HStack(spacing: 0) {
                    if expanded { GuiguiTaiji().frame(width: 24, height: 24).padding(.horizontal, 12) }
                    photoMenu
                }.padding(.leading, 6).padding(.bottom, expanded ? 2 : 0)
            }
            .overlay(alignment: expanded ? .bottomTrailing : .trailing) {
                microphone.padding(.trailing, 50).padding(.bottom, expanded ? 2 : 0)
            }
            .overlay(alignment: expanded ? .bottomTrailing : .trailing) {
                Button {
                    if store.sending { store.stopAnswer() }
                    else { focused = false; Task { await store.send() } }
                } label: {
                    Image(systemName: store.sending ? "stop.fill" : "arrow.up").font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(canSend || store.sending ? GuiguiStyle.stage : GuiguiStyle.secondary)
                        .frame(width: 34, height: 34)
                        .background(canSend || store.sending ? GuiguiStyle.ivory : GuiguiStyle.bubble, in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(!canSend && !store.sending)
                .padding(.trailing, 6).padding(.bottom, expanded ? 2 : 0)
                .accessibilityLabel(store.sending ? "停止生成" : "发送")
                .accessibilityIdentifier(store.sending ? "chat.stop" : "chat.send")
            }
            .frame(minHeight: expanded ? homeHeight : 48, maxHeight: expanded ? homeHeight : (store.draft.count > 30 ? 80 : 50))
            .guideTarget(.chat)
            .padding(.horizontal, 16).padding(.top, expanded ? 8 : 7).padding(.bottom, expanded ? 16 : 4)
        }
        .background(GuiguiStyle.surface.ignoresSafeArea(edges: .bottom))
    }
}

private struct GuiguiTranscript: View {
    let onShape: (GuiguiShapeContext) -> Void
    @EnvironmentObject var store: GuiguiStore
    @State private var followsBottom = true
    @State private var nearBottom = true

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
                        .font(.footnote).foregroundStyle(GuiguiStyle.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityIdentifier("chat.earlier")
                    }
                    ForEach(store.messages[start...]) { message in
                        if message.role == "user" {
                            HStack {
                                Spacer(minLength: 29)
                                VStack(alignment: .trailing, spacing: 4) {
                                    if let data = message.localImage {
                                        ChatPhoto(data: data)
                                    } else if let id = message.image_id, let token = store.session?.token {
                                        HistoryPhoto(id: id, token: token, viewportHeight: viewport.size.height)
                                            .id(id).accessibilityIdentifier("chat.image." + message.id)
                                    }
                                    if !message.content.isEmpty {
                                        Text(verbatim: message.content).textSelection(.enabled).padding(.vertical, 10).padding(.horizontal, 14)
                                            .background(GuiguiStyle.bubble, in: RoundedRectangle(cornerRadius: 17))
                                    }
                                    if let ref = message.shape_context, !ref.isRipple || ref.mode == "explicit" {
                                        let tag = store.accepts(ref) ? ref.label : ref.label + " · 资料已更改"
                                        if ref.isRipple {
                                            Text(tag).font(.footnote).foregroundStyle(GuiguiStyle.secondary)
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
                        } else if message.role == "assistant" {
                            VStack(alignment: .leading, spacing: 7) {
                                GuiguiAnswerText(text: message.content, streaming: false)
                                    .accessibilityIdentifier("chat.answer." + message.id)
                                GuiguiCitations(citations: message.citations, detail: message.detail) {
                                    // Keep the conclusion and the beginning of a long analysis in view.
                                    followsBottom = false
                                    proxy.scrollTo(message.id, anchor: .top)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    if store.thinkingProgress == nil && (store.sending || store.failedDraft != nil) {
                        GuiguiPendingAnswer(stream: store.streaming)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(18)
                .background {
                    if #unavailable(iOS 18.0) {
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
            .overlay(alignment: .bottomTrailing) {
                if !followsBottom && !nearBottom {
                    Button(action: followLatest) {
                        Image(systemName: "arrow.down").frame(width: 38, height: 38)
                            .background(GuiguiStyle.bubble, in: Circle())
                    }
                    .buttonStyle(.plain).padding(.trailing, 15).padding(.bottom, 8)
                    .accessibilityLabel("回到最新回答").accessibilityIdentifier("chat.latest")
                }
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
            .onChange(of: store.messages.last?.id) { _, _ in
                requestScrollIfFollowing()
            }
        }
        .foregroundStyle(GuiguiStyle.ivory).background(GuiguiStyle.surface)
    }

    private func followLatest() {
        followsBottom = true
        requestScrollIfFollowing()
    }

    private func requestScrollIfFollowing() {
        if followsBottom { scrollRequest &+= 1 }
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

private struct GuiguiThinkingCaption: View {
    let progress: GuiguiThinkingProgress
    @State private var index = 0

    var body: some View {
        let captions = progress.captions
        Text(verbatim: captions[index % captions.count])
            .font(.footnote)
            .foregroundStyle(GuiguiStyle.secondary)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .accessibilityIdentifier("chat.thinking.status")
            .task(id: progress) {
                index = 0
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(3.5)) } catch { return }
                    index = (index + 1) % captions.count
                }
            }
    }
}

private struct GuiguiPendingAnswer: View {
    @ObservedObject var stream: GuiguiStreamingText
    var body: some View {
        if !stream.text.isEmpty {
            GuiguiAnswerText(text: stream.text, streaming: true)
                .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("chat.partial")
        }
    }
}

/// Keep finished paragraphs in independent text layouts while the last one grows.
/// A single selectable text view for a multi-screen answer reshapes the whole answer on every delta.
private struct GuiguiAnswerText: View {
    let text: String
    let streaming: Bool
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
                Text(verbatim: parts[i]).lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        Group {
            if streaming { paragraphs } else { paragraphs.textSelection(.enabled) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: text))
        .accessibilityAddTraits(.isStaticText)
        .contextMenu {
            Button("复制全文") { UIPasteboard.general.string = text }
        }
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
                        Text("《\(entry.book)》 · \(entry.chapter)")
                            .font(.footnote).foregroundStyle(GuiguiStyle.secondary).textSelection(.enabled)
                    }
                }
                if readingDetail, let detail {
                    GuiguiAnswerText(text: detail, streaming: false)
                        .accessibilityIdentifier("chat.detail.text")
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
            .background(GuiguiStyle.field, in: Capsule())
            .overlay { Capsule().strokeBorder(GuiguiStyle.line, lineWidth: 0.65) }
            .frame(minHeight: hasDetail ? 44 : nil)
            .contentShape(Rectangle())
        }
        .font(.footnote).foregroundStyle(GuiguiStyle.ivory).buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityValue(isOpen.wrappedValue ? "已展开" : "已收起")
    }
}

private enum ChatPhotoSource {
    case library(PhotosPickerItem)
    case paste(NSItemProvider)
    case pixels(UIImage)

    func jpeg() async -> Data? {
        let image: UIImage
        switch self {
        case .library(let item):
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2048
                  ] as CFDictionary) else { return nil }
            image = UIImage(cgImage: thumbnail)
        case .paste(let provider):
            let pasted: UIImage? = await withCheckedContinuation { continuation in
                provider.loadObject(ofClass: UIImage.self) { value, _ in
                    continuation.resume(returning: value as? UIImage)
                }
            }
            guard let pasted else { return nil }
            image = pasted
        case .pixels(let original):
            image = original
        }
        return Self.encode(image)
    }

    // Draw upright pixels on white, without copying EXIF or location data.
    static func encode(_ image: UIImage) -> Data? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 1
        format.preferredRange = .standard
        let scale = min(image.scale, 2048 / max(size.width, size.height))
        let rect = CGRect(x: 0, y: 0, width: max(1, floor(size.width * scale)), height: max(1, floor(size.height * scale)))
        let output = UIGraphicsImageRenderer(bounds: rect, format: format).image { context in
            UIColor.white.setFill()
            context.fill(rect)
            image.draw(in: rect)
        }
        for quality: CGFloat in [0.91, 0.80, 0.64, 0.46, 0.30] {
            if let jpeg = output.jpegData(compressionQuality: quality), jpeg.count <= 2 * 1024 * 1024 { return jpeg }
        }
        return nil
    }
}

private struct ChatCamera: UIViewControllerRepresentable {
    let complete: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(complete) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        camera.sourceType = .camera
        camera.delegate = context.coordinator
        return camera
    }
    func updateUIViewController(_ camera: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let complete: (UIImage?) -> Void
        init(_ complete: @escaping (UIImage?) -> Void) { self.complete = complete }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { complete(nil) }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            complete(info[.originalImage] as? UIImage)
        }
    }
}

private struct ChatPhoto: View {
    let data: Data
    var draft = false
    @State private var preview = false

    var body: some View {
        if let image = UIImage(data: data) {
            Button { preview = true } label: {
                Image(uiImage: image).resizable().aspectRatio(contentMode: draft ? .fill : .fit)
                    .frame(width: draft ? 56 : 172, height: draft ? 56 : 146)
                    .background(GuiguiStyle.bubble).clipShape(RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("查看大图")
            .fullScreenCover(isPresented: $preview) {
                ZStack(alignment: .topTrailing) {
                    Color.black.ignoresSafeArea()
                    ChatPhotoZoom(image: image)
                    Button { preview = false } label: {
                        Image(systemName: "xmark.circle.fill").font(.title).foregroundStyle(.white, .black.opacity(0.6))
                            .frame(width: 52, height: 52)
                    }.accessibilityLabel("关闭大图").accessibilityIdentifier("chat.image.close")
                }
            }
        }
    }
}

private struct ChatPhotoZoom: UIViewRepresentable {
    let image: UIImage
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.maximumZoomScale = 6
        scroll.delegate = context.coordinator
        let picture = UIImageView(image: image)
        picture.contentMode = .scaleAspectFit
        picture.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        picture.frame = scroll.bounds
        scroll.addSubview(picture)
        return scroll
    }
    func updateUIView(_ scroll: UIScrollView, context: Context) {}
    final class Coordinator: NSObject, UIScrollViewDelegate {
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { scrollView.subviews.first { $0 is UIImageView } }
    }
}

private struct HistoryPhoto: View {
    let id: String
    let token: String
    let viewportHeight: CGFloat
    @State private var data: Data?
    @State private var failed = false

    var body: some View {
        GeometryReader { frame in
            let bounds = frame.frame(in: .named("transcript"))
            let visible = bounds.maxY > 0 && bounds.minY < viewportHeight
            ZStack {
                if !visible {
                    Color.clear
                } else if let data {
                    ChatPhoto(data: data)
                } else if failed {
                    Button("点按重新加载图片") { failed = false }.font(.footnote)
                } else {
                    ProgressView()
                }
            }
            .frame(width: 172, height: 146)
            .task(id: visible && !failed) {
                guard visible, !failed, data == nil else { return }
                do {
                    let bytes = try await GuiguiAPI.image(id: id, token: token)
                    guard !Task.isCancelled else { return }
                    if UIImage(data: bytes) != nil { data = bytes } else { failed = true }
                } catch {
                    if !Task.isCancelled { failed = true }
                }
            }
        }
        .frame(width: 172, height: 146)
    }
}
