#if DEBUG && targetEnvironment(simulator)
import SwiftUI
import WebKit

/// The simulator prototype uses the same resolved pillars as the shape window.
struct GuiguiRipplePreview: View {
    let profile: GuiguiProfile
    let height: CGFloat
    @Binding var expanded: Bool
    @State private var input: BirthInput?
    @State private var explaining = false
    @State private var failed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black
            if let input {
                RippleWeb(input: input)
                    .allowsHitTesting(expanded)
                    .accessibilityHidden(!expanded)
            } else if failed {
                Text("暂时无法绘制生辰核").font(.footnote)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if expanded {
                Button { resize(false) } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 52, height: 52).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(.black)
                .accessibilityLabel("返回首页")
                .accessibilityIdentifier("ripple.close")
            } else {
                HStack(spacing: 0) {
                    Button { resize(true) } label: {
                        Color.clear.contentShape(Rectangle())
                    }
                    .accessibilityLabel("展开生辰核")
                    .accessibilityIdentifier("home.ripple")
                    Button { explaining = true } label: {
                        Image(systemName: "info.circle").font(.system(size: 16))
                            .foregroundStyle(.secondary)
                            .frame(width: 46, height: 46).contentShape(Rectangle())
                    }
                    .accessibilityLabel("生辰核说明")
                    .accessibilityIdentifier("home.ripple.info")
                    .alert("生辰核的动静", isPresented: $explaining) {
                        Button("知道了", role: .cancel) {}
                    } message: {
                        Text("星砂贴着轨迹走，表示流盘对本命的作用较轻。跳得越远，作用越强，做决定前不妨多想一拍。\n\n点生辰核，切换流年、流月、流日和流时。动静不分吉凶。")
                    }
                }
                .buttonStyle(.plain)
                .padding(.trailing, 8)
            }
        }
        .frame(height: height)
        .clipped()
        .task(id: profile) {
            let snapshot = profile
            do {
                let resolved = try await Task.detached(priority: .userInitiated) {
                    try CalendarEngine.orbitInput(snapshot)
                }.value
                if !Task.isCancelled { input = resolved }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    private func resize(_ value: Bool) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.28)) { expanded = value }
    }
}

private struct RippleWeb: UIViewRepresentable {
    let input: BirthInput

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        // BirthInput carries only the resolved model input, never the address or account.
        if let data = try? JSONEncoder().encode(input) {
            let source = "window.rippleInput = " + String(decoding: data, as: UTF8.self) + ";"
            config.userContentController.addUserScript(
                WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let view = WKWebView(frame: .zero, configuration: config)
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.isScrollEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        if let page = Bundle.main.url(forResource: "core-ripple", withExtension: "html") {
            view.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}
#endif
