import SwiftUI
import WebKit

private struct SpiritActivity: EnvironmentKey {
    static let defaultValue = true
}

extension View {
    /// A horizontal pager can keep its offscreen pages in the window.
    func guiguiSpiritActive(_ active: Bool) -> some View {
        environment(\.guiguiSpiritActive, active)
    }
}

private extension EnvironmentValues {
    var guiguiSpiritActive: Bool {
        get { self[SpiritActivity.self] }
        set { self[SpiritActivity.self] = newValue }
    }
}

struct GuiguiCharacterView: View {
    let controller: GuiguiCharacterController
    var decorative = false
    @EnvironmentObject private var store: GuiguiStore
    @Environment(\.guiguiSpiritActive) private var active

    var body: some View {
        SpiritPage(controller: controller, index: store.spiritIndex, name: store.spiritName,
                   gallery: false, decorative: decorative, active: active)
            .guiguiPageSwipeExcluded(!decorative)
    }
}

struct GuiguiSpiritGallery: View {
    let index: Int
    @EnvironmentObject private var controller: GuiguiCharacterController

    var body: some View {
        SpiritPage(controller: controller, index: index, name: "", gallery: true, decorative: false, active: true)
    }
}

private struct SpiritPage: UIViewRepresentable {
    let controller: GuiguiCharacterController
    let index: Int
    let name: String
    let gallery: Bool
    let decorative: Bool
    let active: Bool
    @Environment(\.isEnabled) private var enabled

    func makeUIView(context: Context) -> InkSpiritSurface {
        InkSpiritSurface(gallery: gallery)
    }

    func updateUIView(_ view: InkSpiritSurface, context: Context) {
        view.configure(controller, index: index, name: name, decorative: decorative, active: active && enabled)
    }

    static func dismantleUIView(_ view: InkSpiritSurface, coordinator: ()) {
        view.close()
    }
}

/// Keep the stage one native button. The gallery exposes its own HTML controls.
@MainActor
final class InkSpiritSurface: UIView {
    private let gallery: Bool
    fileprivate let gallerySpinner: UIActivityIndicatorView?
    private var player: InkSpiritPlayer?
    private weak var controller: GuiguiCharacterController?
    private var index = 0
    private var decorative = false
    private var active = false
    private var playing = false
    private var thinking = false
    private var interaction: Task<Void, Never>?

    init(gallery: Bool) {
        self.gallery = gallery
        gallerySpinner = gallery ? UIActivityIndicatorView(style: .medium) : nil
        super.init(frame: .zero)
        isOpaque = false
        if let gallerySpinner {
            gallerySpinner.isUserInteractionEnabled = false
            gallerySpinner.hidesWhenStopped = true
            gallerySpinner.accessibilityIdentifier = "guigui.spirit.gallery.loading"
            addSubview(gallerySpinner)
        } else {
            accessibilityTraits = .button
            accessibilityHint = "轻点互动，按住蓄力，滑动引导视线"
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func configure(_ controller: GuiguiCharacterController, index: Int, name: String,
                   decorative: Bool, active: Bool) {
        if self.controller !== controller {
            self.controller?.presentSpirit(self, visible: false)
            self.controller = controller
            player = nil
        }
        self.index = index
        self.decorative = decorative
        self.active = active && (0..<10).contains(index)
        accessibilityLabel = gallery ? nil : name
        accessibilityIdentifier = gallery ? "guigui.spirit.gallery" : (decorative ? nil : "guigui.character")
        updateHost()
        updateAccessibility()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateHost()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        gallerySpinner?.center = CGPoint(x: bounds.midX, y: bounds.midY)
        updateHost()
    }

    private func updateHost() {
        // SwiftUI may attach the representable before its first size proposal.
        controller?.presentSpirit(self, visible: active && window != nil && !bounds.isEmpty)
        if playing { player?.show(in: self, index: index) }
    }

    private func updateAccessibility() {
        isUserInteractionEnabled = playing && !decorative
        isAccessibilityElement = playing && !decorative && !gallery
        accessibilityElementsHidden = !playing || decorative
        accessibilityValue = isAccessibilityElement && thinking && interaction == nil ? "正在思考" : nil
    }

    override func accessibilityActivate() -> Bool {
        guard isAccessibilityElement else { return false }
        controller?.tapCharacter()
        return true
    }

    func showThinking(_ enabled: Bool) {
        thinking = enabled
        updateAccessibility()
    }

    private func interacting() {
        guard thinking && !gallery else { return }
        interaction?.cancel()
        interaction = Task { [weak self] in
            // The original jump includes the wind-up, flight and landing.
            do { try await Task.sleep(for: .milliseconds(1300)) } catch { return }
            self?.interaction = nil
            self?.updateAccessibility()
        }
        updateAccessibility()
    }

    fileprivate func receiveTap() {
        guard playing, !decorative else { return }
        controller?.recordCharacterTap()
        interacting()
    }

    func react() {
        guard playing, !gallery else { return }
        player?.tap()
        interacting()
    }

    func setPlaying(_ value: Bool) {
        guard playing != value else { return }
        playing = value
        if value {
            if player == nil { player = gallery ? InkSpiritPlayer(gallery: true) : controller?.spiritStage }
            player?.show(in: self, index: index)
        } else {
            interaction?.cancel()
            interaction = nil
            player?.pause()
        }
        updateAccessibility()
    }

    func close() {
        gallerySpinner?.stopAnimating()
        controller?.presentSpirit(self, visible: false)
        controller = nil
        player = nil
    }
}

@MainActor
final class InkSpiritPlayer: NSObject, WKNavigationDelegate {
    private final class Touch: NSObject, WKScriptMessageHandler {
        weak var owner: InkSpiritPlayer?

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let owner, message.webView === owner.web, message.frameInfo.isMainFrame,
                  message.name == "inkTouch", message.body as? String == "tap" else { return }
            owner.surface?.receiveTap()
        }
    }

    private static let file = Bundle.main.url(forResource: "InkSpirit", withExtension: "html")
    private let gallery: Bool
    private weak var surface: InkSpiritSurface?
    private var web: WKWebView?
    private var index = 0
    private var selected: Int?
    private var ready = false
    private var pendingTap = false

    init(gallery: Bool) {
        self.gallery = gallery
    }

    func show(in host: InkSpiritSurface, index: Int) {
        let moved = surface !== host
        let changed = self.index != index
        surface = host
        self.index = index
        guard let web else { open(); return }
        if changed {
            web.alpha = 0
            pendingTap = false
        }
        if web.superview !== host || web.frame != host.bounds {
            UIView.performWithoutAnimation {
                web.frame = host.bounds
                if web.superview !== host { host.addSubview(web) }
            }
        }
        if moved || changed { synchronize() }
    }

    func pause() {
        surface = nil
        pendingTap = false
        synchronize()
    }

    func tap() {
        if ready { web?.evaluateJavaScript("window.inkTap()") }
        else { pendingTap = true }
    }

    private func open() {
        guard let surface, let file = Self.file,
              var address = URLComponents(url: file, resolvingAgainstBaseURL: false) else { return }
        address.fragment = (gallery ? "gallery-" : "stage-") + String(index)
        guard let url = address.url else { return }
        surface.gallerySpinner?.startAnimating()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.isTextInteractionEnabled = false
        let touch = Touch()
        touch.owner = self
        configuration.userContentController.add(touch, name: "inkTouch")
        let page = WKWebView(frame: surface.bounds, configuration: configuration)
        page.navigationDelegate = self
        page.isOpaque = false
        page.backgroundColor = .clear
        page.underPageBackgroundColor = .clear
        page.scrollView.backgroundColor = .clear
        page.scrollView.contentInsetAdjustmentBehavior = .never
        page.scrollView.isScrollEnabled = gallery
        page.scrollView.bounces = gallery
        page.scrollView.scrollsToTop = false
        page.scrollView.pinchGestureRecognizer?.isEnabled = gallery
        page.allowsLinkPreview = false
        page.accessibilityElementsHidden = !gallery
        page.alpha = 0
        web = page
        surface.addSubview(page)
        page.loadFileURL(url, allowingReadAccessTo: file)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let target = action.request.url
        let local = target?.isFileURL == true && target?.standardizedFileURL.path == Self.file?.standardizedFileURL.path
        decisionHandler(local && action.targetFrame?.isMainFrame == true ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === web else { return }
        ready = true
        synchronize()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if webView === web { surface?.gallerySpinner?.stopAnimating() }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if webView === web { surface?.gallerySpinner?.stopAnimating() }
    }

    private func synchronize() {
        guard ready, let web else { return }
        guard surface != nil else {
            web.evaluateJavaScript("window.inkPause(true)")
            return
        }
        // Only select when the native identity has changed. In particular,
        // refreshing a parent must not reset the reader's gallery selection.
        let requested = index
        var command = ""
        if selected != requested {
            command += "window.inkSelect(\(requested));"
            selected = requested
        }
        command += "window.inkPause(false);"
        if pendingTap { command += "window.inkTap();"; pendingTap = false }
        web.evaluateJavaScript(command + "true") { [weak self, weak web] _, error in
            guard let self, let web, web === self.web, self.index == requested else { return }
            // Navigation can finish before the first selection is ready to show.
            self.surface?.gallerySpinner?.stopAnimating()
            if error == nil { web.alpha = 1 }
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === web else { return }
        web?.navigationDelegate = nil
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "inkTouch")
        web?.stopLoading()
        web?.removeFromSuperview()
        web = nil
        selected = nil
        ready = false
        if surface != nil { open() }
    }
}
