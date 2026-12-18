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

    @State private var input: BirthInput?
    @State private var reading: RippleReading?
    @State private var explaining = false
    @State private var failed = false

    private let names = ["流年", "流月", "流日", "流时"]
    private let advice = [
        ["按自己的节奏，把最想做的事做好。", "给今年的计划留一点余地。", "定方向前，先想想还有哪些选择。"],
        ["一次做好一件事。", "给这个月的日程留几天空白。", "排满日程前，先选一件可以放下的事。"],
        ["照自己的步子走，做好手头的事。", "今天留点空，给临时的变化。", "重要的决定，留一点时间再答复。"],
        ["不必赶，照自己的节奏来。", "拿不准的地方，多问一句。", "先停一拍，想清楚再答应。"]
    ]

    private func song(_ size: CGFloat) -> Font {
        .custom("GuiguiInkSong-Regular", fixedSize: size)
    }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 700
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
        let state = ["平稳", "轻动", "脉动"][value.band]
        let percent = value.band == 0 ? 100 - value.motion : value.motion
        let stamp = names[value.index] + " · " + value.pillar
        return VStack(alignment: .leading, spacing: 0) {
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
            HStack(spacing: 0) {
                Text(state).font(song(compact ? 36 : 42)).tracking(3)
                Button { explaining = true } label: {
                    Image(systemName: "info.circle").font(.system(size: 16, weight: .light))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("生辰核说明").accessibilityIdentifier("home.ripple.info")
                .alert("怎么看生辰核", isPresented: $explaining) {
                    Button("知道了", role: .cancel) {}
                } message: {
                    Text("\(stamp)　平稳 \(100 - value.motion)% · 波动 \(value.motion)%\n\n把这张命盘与六十组干支逐一比较，作用越强，波动值越高。平稳时显示平稳值，轻动和脉动时显示波动值。\n\n星砂随生辰核流动。波动值越高，星砂上下振动的幅度越大。平稳时，星砂更明亮。数字表示相对强度，供你把握节奏。")
                }
                Text(verbatim: "\(percent)%")
                    .font(.custom("SnellRoundhand-Bold", fixedSize: compact ? 39 : 46))
                    .padding(.leading, 9)
                    .accessibilityLabel((value.band == 0 ? "平稳" : "波动") + "\(percent)%")
                    .accessibilityIdentifier("ripple.percent")
            }
            Text(advice[value.index][value.band]).font(song(compact ? 15 : 16)).tracking(0.6)
                .foregroundStyle(GuiguiStyle.ivory.opacity(0.84))
                .padding(.top, compact ? 6 : 11)
        }
    }
}

private struct RippleReading {
    let index: Int
    let pillar: String
    let band: Int
    let motion: Int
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
            guard let pillar = payload["pillar"] as? String, let band = payload["band"] as? Int, (0...2).contains(band),
                  let motion = payload["motion"] as? Int, (0...100).contains(motion) else {
                report(nil)
                return
            }
            report(RippleReading(index: i, pillar: pillar, band: band, motion: motion))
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
