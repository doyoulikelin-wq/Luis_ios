import SwiftUI
import WebKit

// Only these lightweight controls change branches. The WKWebView keeps its canvas
// and drag position while the pager renders a noninteractive preview.
extension View {
    @ViewBuilder func guiguiPageControls(active: Bool) -> some View {
        if active {
            self
        } else {
            self.accessibilityRepresentation { EmptyView() }
                .accessibilityHidden(true)
        }
    }
}

struct GuiguiRipplePreview: View {
    @EnvironmentObject private var store: GuiguiStore
    @Environment(\.colorScheme) private var scheme
    let profile: GuiguiProfile?
    let active: Bool
    @Binding var selection: Int
    @Binding var explaining: Bool
    let onChat: () -> Void
    let onAsk: () -> Void
    let onBirth: () -> Void
    let onShape: () -> Void
    let onSettings: () -> Void

    @State private var input: BirthInput?
    @State private var reading: RippleReading?
    @State private var failed = false

    private let names = ["流年", "流月", "流日", "流时"]

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 700 || geometry.size.width < 390
            let margin: CGFloat = compact ? 22 : 28
            VStack(spacing: 0) {
                Group {
                    if active {
                        TimelineView(.everyMinute) { time in
                            calendar(time.date, compact: compact)
                        }
                    } else {
                        calendar(Date(), compact: compact).guiguiPageControls(active: false)
                    }
                }
                .padding(.leading, margin).padding(.trailing, margin - 10)
                .frame(height: compact ? 59 : 74)
                ZStack {
                    // Fade only the landscape into the page. The white particles need the dark centre.
                    Image("RippleNight").resizable().accessibilityHidden(true)
                        .mask(LinearGradient(stops: [
                            .init(color: .clear, location: scheme == .dark ? 0 : 0.03),
                            .init(color: .black, location: scheme == .dark ? 0.07 : 0.17),
                            .init(color: .black, location: scheme == .dark ? 0.90 : 0.83),
                            .init(color: .clear, location: 1)
                        ], startPoint: .top, endPoint: .bottom))
                    if let input {
                        RippleWeb(input: input, active: active, selection: selection, reading: $reading, failed: $failed)
                            .background {
                                // core-ripple.html rotates the stars only inside its canvas.
                                GeometryReader { web in
                                    Color.clear
                                        .frame(height: web.size.height * 0.82)
                                        .guiguiPageSwipeExcluded()
                                        .padding(.top, web.size.height * 0.09)
                                }
                            }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .padding(.top, compact ? 32 : 36)
                .overlay(alignment: .topLeading) {
                    Group {
                        if let reading, profile != nil, !failed {
                            periodMenu(reading, compact: compact)
                        } else if profile != nil {
                            Text(failed ? "生辰核暂不可用" : "正在读取流日与流时")
                                .font(GuiguiType.fixed(15)).foregroundStyle(.secondary).frame(height: 44)
                        }
                    }
                    .guiguiPageControls(active: active)
                    .guideTarget(.sky)
                    .padding(.leading, margin)
                }
                VStack(alignment: .leading, spacing: 0) {
                    if !store.profileLoaded {
                        if store.profileLoadIssue != nil {
                            Text("暂时未能读取生辰资料").font(GuiguiType.fixed(21, emphasis: true))
                            Button("重新读取") { Task { await store.loadProfile() } }
                                .font(GuiguiType.fixed(16)).frame(minHeight: 44)
                        } else {
                            ProgressView()
                        }
                    } else if profile == nil {
                        Text("还差一点生辰资料").font(GuiguiType.fixed(24, emphasis: true))
                        Button("去设置填写", action: onSettings)
                            .font(GuiguiType.fixed(16)).frame(minHeight: 44)
                            .accessibilityIdentifier("ripple.complete")
                    } else if failed {
                        Text("暂时无法绘制生辰核").font(GuiguiType.fixed(18))
                    } else if let reading {
                        summary(reading, compact: compact)
                        if let scope = store.shapeScope {
                            Button {
                                let reference = GuiguiShapeContext(profile_revision: scope.revision, layer: "ripple",
                                    observed_at: reading.observedAt, timezone: reading.timezone, screen: "ripple",
                                    pillar: reading.hour, day: reading.day, clarity: reading.clarity, settle: reading.settle)
                                store.rememberShape(reference, scope: scope, explicit: true)
                                onAsk()
                            } label: {
                                Text("问\(store.spiritName)").font(GuiguiType.fixed(compact ? 16 : 17, emphasis: true)).tracking(1)
                                    .padding(.horizontal, 19).frame(height: compact ? 32 : 35)
                                    .background(GuiguiStyle.ivory.opacity(0.07), in: Capsule())
                                    .overlay(Capsule().strokeBorder(GuiguiStyle.ivory.opacity(0.38), lineWidth: 0.6))
                                    .frame(height: 44).contentShape(Capsule())
                            }
                            .disabled(store.loadingMessages || store.sending)
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier("ripple.ask")
                        }
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity, minHeight: compact ? 78 : 101, alignment: .leading)
                .guiguiPageControls(active: active)
                .guideTarget(.rhythm)
                .padding(.horizontal, margin)
                .padding(.bottom, compact ? 10 : 21)
                HStack(spacing: 0) {
                    link(store.spiritName, "ripple.chat", onChat)
                    rule
                    link("命盘", "home.birth", onBirth)
                    rule
                    link("命的形状", "home.shape", onShape)
                }
                .guiguiPageControls(active: active)
                .frame(height: compact ? 60 : 72)
                .overlay(alignment: .top) { Color.primary.opacity(0.24).frame(height: 0.5) }
                .padding(.horizontal, margin - 4)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .overlay {
            if explaining {
                DaoVerses { explaining = false }
            }
        }
        .buttonStyle(.plain)
        .background(GuiguiStyle.stage.ignoresSafeArea())
        .foregroundStyle(GuiguiStyle.ivory)
        .task(id: profile) {
            input = nil
            reading = nil
            failed = false
            guard let profile else { return }
            do {
                let resolved = try await Task.detached(priority: .userInitiated) {
                    try CalendarEngine.orbitInput(profile)
                }.value
                if !Task.isCancelled { input = resolved }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    private var rule: some View { Color.primary.opacity(0.23).frame(width: 0.5, height: 17) }

    private func link(_ label: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(GuiguiType.fixed(18)).tracking(1)
                .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
        }
        .accessibilityIdentifier(active ? id : "")
    }

    private func calendar(_ date: Date, compact: Bool) -> some View {
        let civil = Calendar(identifier: .gregorian).dateComponents([.day, .month, .weekday], from: date)
        let month = ["一", "二", "三", "四", "五", "六", "七", "八", "九", "十", "十一", "十二"][civil.month! - 1]
        let week = ["日", "一", "二", "三", "四", "五", "六"][civil.weekday! - 1]
        let lunar = Calendar(identifier: .chinese)
        let day = lunar.component(.day, from: date)
        let numerals = ["十", "一", "二", "三", "四", "五", "六", "七", "八", "九"]
        let lunarDay = [20: "二十", 30: "三十"][day] ?? (day <= 10 ? "初" : day < 20 ? "十" : "廿") + numerals[day % 10]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = lunar
        formatter.dateFormat = "U年  MMMM"
        return HStack(spacing: compact ? 6 : 10) {
            Button(action: onChat) {
                Image(systemName: "chevron.backward").font(.system(size: 18))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("返回人理首页")
            .accessibilityIdentifier("pulse.home")
            Text(String(civil.day!)).font(GuiguiType.fixed(compact ? 44 : 50, emphasis: true).monospacedDigit())
            Color.primary.opacity(0.58).frame(width: 0.5, height: 34)
            VStack(alignment: .leading, spacing: 4) {
                Text(month + "月   周" + week).tracking(1.3)
                Text(formatter.string(from: date) + lunarDay).tracking(0.8)
            }
            .font(GuiguiType.fixed(compact ? 14 : 15))
            .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            Button(action: onSettings) {
                Image(systemName: "slider.horizontal.3").font(.system(size: 20, weight: .light))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("设置").accessibilityIdentifier(active ? "home.settings" : "")
        }
    }

    private func summary(_ value: RippleReading, compact: Bool) -> some View {
        HStack(spacing: 0) {
            Text(value.settle ? "宜静" : "宜动")
                .font(GuiguiType.fixed(compact ? 37 : 43, emphasis: true))
                .fixedSize()
                .accessibilityIdentifier("ripple.guidance")
            Button { explaining = true } label: {
                Image(systemName: "info.circle").font(.system(size: 16, weight: .light))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("道德经").accessibilityIdentifier("home.ripple.info")
            Spacer(minLength: 8)
            Text(verbatim: value.clarity)
                .font(GuiguiType.fixed(compact ? 34 : 39, emphasis: true))
                .lineLimit(1).minimumScaleFactor(0.80)
                .accessibilityIdentifier("ripple.clarity")
        }
    }

    private func periodMenu(_ value: RippleReading, compact: Bool) -> some View {
        let dayHour = switch value.index {
        case 2: "流时 · " + value.hour
        case 3: "流日 · " + value.day
        default: value.day + "日   " + value.hour + "时"
        }
        let stamp = names[value.index] + " · " + value.pillar
        return Menu {
            ForEach(names.indices, id: \.self) { i in
                Button {
                    selection = i
                } label: {
                    if i == selection {
                        Label {
                            Text(names[i]).font(GuiguiType.text(.body, emphasis: true))
                        } icon: {
                            Image(systemName: "checkmark").font(.body)
                        }
                    } else {
                        Text(names[i]).font(GuiguiType.text(.body))
                    }
                }.accessibilityIdentifier("ripple.\(i)")
            }
        } label: {
            HStack(spacing: compact ? 14 : 18) {
                Text(stamp)
                Text(dayHour).foregroundStyle(Color.primary.opacity(0.76))
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .medium))
            }
            .font(GuiguiType.fixed(compact ? 15 : 17)).tracking(1.2)
            .fixedSize()
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(stamp + "，" + dayHour)
        .accessibilityIdentifier("ripple.period")
    }
}

private struct DaoVerses: View {
    let close: () -> Void

    var body: some View {
        GeometryReader { proxy in
            let size = min(34, (proxy.size.width - 50) / 11)
            ZStack {
                GuiguiStyle.stage.ignoresSafeArea()
                VStack(spacing: min(80, proxy.size.height * 0.095)) {
                    stanza("孰能浊以静之徐清？\n孰能安以久动之徐生？", chapter: "第十五章", size: size)
                    stanza("重为轻根，静为躁君。", chapter: "第二十六章", size: size)
                }
                .frame(width: size * 10.8)
                .offset(y: -proxy.size.height * 0.025)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture(perform: close)
            .overlay(alignment: .topTrailing) {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 17, weight: .light))
                            .foregroundStyle(Color.primary.opacity(0.72)).frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                }
                .padding(.trailing, 14)
                .accessibilityLabel("关闭").accessibilityIdentifier("ripple.verses.close")
            }
            .accessibilityAction(.escape, close)
        }
    }

    private func stanza(_ words: String, chapter: String, size: CGFloat) -> some View {
        VStack(alignment: .trailing, spacing: size * 0.73) {
            Text(words)
                .font(GuiguiType.fixed(size))
                .lineSpacing(size * 0.55).tracking(size * 0.04)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("《道德经》" + chapter)
                .font(GuiguiType.fixed(size * 0.60))
                .tracking(1).foregroundStyle(Color.primary.opacity(0.66))
                .padding(.trailing, size * 0.5)
        }
    }
}


/// Opened by tapping the widget caption. The full app can animate continuously.
struct RipplePlayback: View {
    let profile: GuiguiProfile
    @State private var input: BirthInput?
    @State private var reading: RippleReading?
    @State private var failed = false

    var body: some View {
        VStack(spacing: 12) {
            if failed {
                Text("暂时无法绘制生辰核").font(GuiguiType.text(.body))
            } else if let input {
                RippleWeb(input: input, active: true, selection: 2, reading: $reading, failed: $failed)
                    .aspectRatio(1, contentMode: .fit)
                if let reading {
                    Text(reading.settle ? "宜静" : "宜动")
                        .font(GuiguiType.fixed(44, emphasis: true))
                        .accessibilityIdentifier("widget.guidance")
                }
            } else {
                ProgressView()
            }
        }
        .foregroundStyle(.white)
        .tint(GuiguiStyle.nightIvory)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .presentationDragIndicator(.visible)
        .task(id: profile) {
            do {
                let resolved = try await Task.detached { try CalendarEngine.orbitInput(profile) }.value
                if !Task.isCancelled { input = resolved }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

private struct RippleReading {
    let observedAt: String
    let timezone: String
    let day: String
    let hour: String
    let index: Int
    let pillar: String
    let settle: Bool
    let clarity: String
}

private struct RippleWeb: UIViewRepresentable {
    let input: BirthInput
    let active: Bool
    let selection: Int
    @Binding var reading: RippleReading?
    @Binding var failed: Bool

    final class Bridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var index: Int
        var active: Bool
        var ready = false
        let report: (RippleReading?) -> Void
        init(index: Int, active: Bool, report: @escaping (RippleReading?) -> Void) {
            self.active = active
            self.index = index
            self.report = report
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            refresh(webView)
        }

        func refresh(_ webView: WKWebView) {
            if ready { webView.evaluateJavaScript("setRippleActive(\(index), \(active))") }
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let payload = message.body as? [String: Any], let i = payload["index"] as? Int, i == index else { return }
            guard let observedAt = payload["observed_at"] as? String,
                  let pillar = payload["pillar"] as? String, let day = payload["day"] as? String,
                  let hour = payload["hour"] as? String, let settle = payload["settle"] as? Bool,
                  let clarity = payload["clarity"] as? String, clarity.hasPrefix("清"), clarity.hasSuffix("成") else {
                report(nil)
                return
            }
            report(RippleReading(observedAt: observedAt, timezone: TimeZone.current.identifier,
                                 day: day, hour: hour, index: i, pillar: pillar,
                                 settle: settle, clarity: clarity))
        }
    }

    func makeCoordinator() -> Bridge {
        Bridge(index: selection, active: active) { value in reading = value; failed = value == nil }
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "ripple")
        if let data = try? JSONEncoder().encode(input) {
            let source = "window.rippleInput = " + String(decoding: data, as: UTF8.self) + ";"
            config.userContentController.addUserScript(
                WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let view = WKWebView(frame: .zero, configuration: config)
        view.accessibilityElementsHidden = !active
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        if let page = Bundle.main.url(forResource: "core-ripple", withExtension: "html") {
            view.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        }
        return view
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Bridge) {
        view.navigationDelegate = nil
        view.configuration.userContentController.removeScriptMessageHandler(forName: "ripple")
        view.stopLoading()
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        if context.coordinator.index != selection || context.coordinator.active != active {
            view.accessibilityElementsHidden = !active
            context.coordinator.active = active
            context.coordinator.index = selection
            context.coordinator.refresh(view)
        }
    }
}
