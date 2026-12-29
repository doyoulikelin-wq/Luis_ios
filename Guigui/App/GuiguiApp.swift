import SwiftUI

@main
struct GuiguiApp: App {
    @StateObject private var store = GuiguiStore()
    @State private var showRipple = false
    @StateObject private var character = GuiguiCharacterController()
    @Environment(\.scenePhase) private var scene

    init() {
        GuiguiAppFonts.refresh()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let issue = store.restoreIssue {
                    VStack(spacing: 18) {
                        Text("登录状态已保留").font(GuiguiType.text(.headline, emphasis: true))
                        Text(issue).font(GuiguiType.text(.body)).multilineTextAlignment(.center)
                        Text("稍后将自动重试。")
                            .font(GuiguiType.text(.body))
                            .foregroundStyle(GuiguiStyle.secondary)
                        if store.checking { ProgressView() }
                        else {
                            Button("重新连接") { Task { await store.start() } }
                                .font(GuiguiType.text(.body, emphasis: true))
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
            // A stream may end after UIKit backgrounds the app but before
            // SwiftUI renders the corresponding scene phase.
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                store.chat.setBackground(true)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                store.chat.setBackground(false)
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
            .modifier(GuiguiTypography())
            .modifier(GuiguiLocalAppearance())
        }
    }
}

enum GuiguiStyle {
    static func adaptive(_ day: Color, _ night: Color) -> Color {
        let light = UIColor(day), dark = UIColor(night)
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }

    private static let day = InkChatPalette(star: false, dark: false)
    // The first SwiftUI frame and the launch screen share the same paper.
    static let stage = Color("StageBlack")
    static let surface = adaptive(day.paper, Color(red: 0.058, green: 0.058, blue: 0.054))
    static let field = adaptive(day.paper, Color(red: 0.103, green: 0.103, blue: 0.096))
    static let bubble = adaptive(Color(white: 0.90), Color(red: 0.191, green: 0.185, blue: 0.167))
    static let line = adaptive(Color(white: 0.76), Color(red: 0.42, green: 0.41, blue: 0.37))
    static let nightIvory = Color(red: 0.938, green: 0.925, blue: 0.873)
    static let ivory = adaptive(day.ink, nightIvory)
    static let secondary = adaptive(day.secondary, Color(red: 0.72, green: 0.70, blue: 0.65))
    static let errorText = adaptive(Color(red: 0.56, green: 0.17, blue: 0.13),
                                    Color(red: 1, green: 0.66, blue: 0.60))
    static let switchOn = adaptive(day.tint, Color(red: 0.42, green: 0.40, blue: 0.34))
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
        .modifier(AdminModelWatch(managing: $managing))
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
