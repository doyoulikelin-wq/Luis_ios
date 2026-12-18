#if DEBUG && targetEnvironment(simulator)
import SwiftUI
import WebKit

/// An opt-in landing page. The three links open the original app surfaces.
struct GuiguiRipplePreview: View {
    @EnvironmentObject private var store: GuiguiStore
    let profile: GuiguiProfile?
    @Binding var selection: Int
    let onChat: () -> Void
    let onBirth: () -> Void
    let onShape: () -> Void
    let onSettings: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var input: BirthInput?
    @State private var reading: RippleReading?
    @State private var explaining = false
    @State private var failed = false

    private let names = ["流年", "流月", "流日", "流时"]
    private func song(_ size: CGFloat) -> Font {
        .custom("GuiguiInkSong-Regular", fixedSize: size)
    }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 700 || geometry.size.width < 390
            let margin: CGFloat = compact ? 22 : 28
            VStack(spacing: 0) {
                TimelineView(.everyMinute) { time in
                    calendar(time.date, compact: compact)
                }
                .padding(.leading, margin).padding(.trailing, margin - 10)
                .frame(height: compact ? 59 : 74)
                ZStack {
                    Image("RippleNight").resizable().accessibilityHidden(true)
                        .mask(LinearGradient(stops: [
                            .init(color: .clear, location: 0), .init(color: .black, location: 0.07),
                            .init(color: .black, location: 0.90), .init(color: .clear, location: 1)
                        ], startPoint: .top, endPoint: .bottom))
                    if let input {
                        RippleWeb(input: input, selection: selection, reading: $reading, failed: $failed)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                VStack(alignment: .leading, spacing: 0) {
                    if !store.profileLoaded {
                        if store.profileLoadIssue != nil {
                            Text("暂时未能读取生辰资料").font(song(21))
                            Button("重新读取") { Task { await store.loadProfile() } }
                                .font(song(16)).frame(minHeight: 44)
                        } else {
                            ProgressView()
                        }
                    } else if profile == nil {
                        Text("还差一点生辰资料").font(song(24))
                        Button("去设置填写", action: onSettings)
                            .font(song(16)).frame(minHeight: 44)
                            .accessibilityIdentifier("ripple.complete")
                    } else if failed {
                        Text("暂时无法绘制生辰核").font(song(18))
                    } else if let reading {
                        summary(reading, compact: compact)
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity, minHeight: compact ? 118 : 145, alignment: .leading)
                .padding(.horizontal, margin)
                .padding(.bottom, compact ? 10 : 21)
                HStack(spacing: 0) {
                    link("问癸癸", "ripple.chat", onChat)
                    rule
                    link("命盘", "home.birth", onBirth)
                    rule
                    link("命的形状", "home.shape", onShape)
                }
                .frame(height: compact ? 60 : 72)
                .overlay(alignment: .top) { Color.white.opacity(0.24).frame(height: 0.5) }
                .padding(.horizontal, margin - 4)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .accessibilityHidden(explaining)
        .overlay {
            if explaining {
                DaoVerses { explaining = false }
            }
        }
        .buttonStyle(.plain)
        .background(Color.black.ignoresSafeArea())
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

    private var rule: some View { Color.white.opacity(0.23).frame(width: 0.5, height: 17) }

    private func link(_ label: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(song(18)).tracking(1)
                .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
        }
        .accessibilityIdentifier(id)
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
        return HStack(spacing: 14) {
            Text(String(civil.day!)).font(.custom("Baskerville", fixedSize: compact ? 44 : 50))
            Color.white.opacity(0.58).frame(width: 0.5, height: 34)
            VStack(alignment: .leading, spacing: 4) {
                Text(month + "月   周" + week).tracking(1.3)
                Text(formatter.string(from: date) + lunarDay).tracking(0.8)
            }
            .font(song(compact ? 14 : 15))
            Spacer()
            Button(action: onSettings) {
                Image(systemName: "slider.horizontal.3").font(.system(size: 20, weight: .light))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("设置").accessibilityIdentifier("home.settings")
        }
    }

    private func summary(_ value: RippleReading, compact: Bool) -> some View {
        let percent = String(format: "%.1f%%", value.turbidity)
        let state = value.settle ? "宜静" : "宜动"
        let dayHour = switch value.index {
        case 2: "流时 · " + value.hour
        case 3: "流日 · " + value.day
        default: value.day + "日   " + value.hour + "时"
        }
        let stamp = names[value.index] + " · " + value.pillar
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                periodMenu(stamp)
                Spacer()
                Text(dayHour).font(song(compact ? 14 : 16)).tracking(1)
                    .foregroundStyle(.white.opacity(0.70))
                    .accessibilityIdentifier("ripple.dayHour")
            }
            HStack(spacing: 0) {
                Text(state)
                    .font(.custom("GuiguiBrush-Regular", fixedSize: compact ? 34 : 39))
                    .tracking(2).fixedSize()
                    .accessibilityIdentifier("ripple.guidance")
                Button { explaining = true } label: {
                    Image(systemName: "info.circle").font(.system(size: 16, weight: .light))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("清浊 · 道德经").accessibilityIdentifier("home.ripple.info")
                HStack(spacing: 1) {
                    Text("清").fixedSize()
                    InkBalance(bias: (value.turbidity - 50) / 50)
                        .frame(height: compact ? 51 : 59)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.55), value: value.turbidity)
                    Text("浊").fixedSize()
                }
                .font(.custom("GuiguiBrush-Regular", fixedSize: compact ? 25 : 29))
                .accessibilityHidden(true)
                Text(verbatim: percent)
                    .font(.custom("SnellRoundhand-Bold", fixedSize: compact ? 32 : 37))
                    .lineLimit(1).minimumScaleFactor(0.72)
                    .frame(width: compact ? 78 : 86, alignment: .trailing)
                    .padding(.leading, 5)
                    .accessibilityLabel("浊度" + percent)
                    .accessibilityIdentifier("ripple.percent")
            }
            .padding(.top, compact ? 0 : 5)
        }
    }

    private func periodMenu(_ stamp: String) -> some View {
        Menu {
            ForEach(names.indices, id: \.self) { i in
                Button {
                    selection = i
                } label: {
                    if i == selection { Label(names[i], systemImage: "checkmark") }
                    else { Text(names[i]) }
                }.accessibilityIdentifier("ripple.\(i)")
            }
        } label: {
            HStack(spacing: 10) {
                Text(stamp).font(song(17)).tracking(1.8)
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .medium))
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(stamp).accessibilityIdentifier("ripple.period")
    }
}

/// The heavier side descends. The cords stay vertical as the beam tilts.
private struct InkBalance: View, Animatable {
    var bias: Double
    var animatableData: Double {
        get { bias }
        set { bias = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let ink = Color(red: 0.96, green: 0.94, blue: 0.88)
            context.scaleBy(x: size.width / 100, y: size.height / 62)
            func stroke(_ points: [CGPoint], _ width: CGFloat, opacity: Double = 1) {
                var line = Path()
                line.addLines(points)
                context.stroke(line, with: .color(ink.opacity(opacity)),
                               style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }

            stroke([CGPoint(x: 50, y: 11), CGPoint(x: 50, y: 53)], 2.4)
            stroke([CGPoint(x: 37, y: 55), CGPoint(x: 63, y: 55)], 2.4)
            stroke([CGPoint(x: 46, y: 52), CGPoint(x: 54, y: 52)], 2)
            let tilt = CGFloat(bias) * 13
            stroke([CGPoint(x: 18, y: 20 - tilt), CGPoint(x: 82, y: 20 + tilt)], 2.5)
            let hub = Path(ellipseIn: CGRect(x: 45.5, y: 15.5, width: 9, height: 9))
            context.fill(hub, with: .color(.black))
            context.stroke(hub, with: .color(ink), lineWidth: 2)

            for side: CGFloat in [-1, 1] {
                let x = 50 + side * 32, y = 20 + side * tilt
                let weight = 0.78 + 0.22 * Double(side) * bias
                let left = CGPoint(x: x - 13, y: y + 17), right = CGPoint(x: x + 13, y: y + 17)
                stroke([left, CGPoint(x: x, y: y), right], 1.6, opacity: weight)
                context.fill(Path(ellipseIn: CGRect(x: x - 2.4, y: y - 2.4, width: 4.8, height: 4.8)),
                             with: .color(ink))
                var pan = Path()
                pan.move(to: left)
                pan.addQuadCurve(to: right, control: CGPoint(x: x, y: y + 34))
                pan.closeSubpath()
                context.fill(pan, with: .color(ink.opacity(weight)))
                stroke([left, right], 1.6, opacity: weight)
            }
        }
    }
}

private struct DaoVerses: View {
    let close: () -> Void

    var body: some View {
        GeometryReader { proxy in
            let size = min(34, (proxy.size.width - 50) / 11)
            ZStack {
                Color.black.ignoresSafeArea()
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
                        .foregroundStyle(.white.opacity(0.72)).frame(width: 48, height: 48)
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
                .font(.custom("GuiguiBrush-Regular", fixedSize: size))
                .lineSpacing(size * 0.55).tracking(size * 0.04)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("《道德经》" + chapter)
                .font(.custom("GuiguiBrush-Regular", fixedSize: size * 0.60))
                .tracking(1).foregroundStyle(.white.opacity(0.66))
                .padding(.trailing, size * 0.5)
        }
    }
}

private struct RippleReading {
    let day: String
    let hour: String
    let index: Int
    let pillar: String
    let settle: Bool
    let turbidity: Double
}

private struct RippleWeb: UIViewRepresentable {
    let input: BirthInput
    let selection: Int
    @Binding var reading: RippleReading?
    @Binding var failed: Bool

    final class Bridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var index: Int
        var ready = false
        let report: (RippleReading?) -> Void
        init(index: Int, report: @escaping (RippleReading?) -> Void) {
            self.index = index
            self.report = report
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            refresh(webView)
        }

        func refresh(_ webView: WKWebView) {
            if ready { webView.evaluateJavaScript("refresh(\(index))") }
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let payload = message.body as? [String: Any], let i = payload["index"] as? Int, i == index else { return }
            guard let pillar = payload["pillar"] as? String, let day = payload["day"] as? String,
                  let hour = payload["hour"] as? String, let settle = payload["settle"] as? Bool,
                  let turbidity = payload["turbidity"] as? Double, (0...100).contains(turbidity) else {
                report(nil)
                return
            }
            report(RippleReading(day: day, hour: hour, index: i, pillar: pillar,
                                 settle: settle, turbidity: turbidity))
        }
    }

    func makeCoordinator() -> Bridge {
        Bridge(index: selection) { value in reading = value; failed = value == nil }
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

    func updateUIView(_ view: WKWebView, context: Context) {
        if context.coordinator.index != selection {
            context.coordinator.index = selection
            context.coordinator.refresh(view)
        }
    }
}
#endif
