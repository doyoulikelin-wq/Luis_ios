import AVFoundation
import SwiftUI
import WebKit

struct DaoWebView: UIViewRepresentable {
    let home: URL

    func makeCoordinator() -> Coordinator { Coordinator(home: home) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        configuration.userContentController.add(context.coordinator, name: "daoVoice")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.load(URLRequest(url: home))
        return view
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.stopSpeaking()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "daoVoice")
        webView.stopLoading()
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        private let home: URL
        private let root: String
        private let synthesizer = AVSpeechSynthesizer()

        init(home: URL) {
            self.home = home
            root = "/" + home.path.split(separator: "/").dropLast().joined(separator: "/") + "/"
            super.init()
            synthesizer.usesApplicationAudioSession = false
            NotificationCenter.default.addObserver(self, selector: #selector(stopSpeaking),
                name: UIApplication.didEnterBackgroundNotification, object: nil)
        }

        deinit { NotificationCenter.default.removeObserver(self) }

        private func isLocal(_ url: URL) -> Bool {
            url.scheme == home.scheme && url.host == home.host && url.port == home.port &&
                url.user == nil && url.password == nil && url.standardized.path.hasPrefix(root)
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url else { decisionHandler(.cancel); return }
            if isLocal(url) {
                decisionHandler(.allow)
                return
            }
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated, action.sourceFrame.isMainFrame, url.scheme == "https" {
                UIApplication.shared.open(url)
            }
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if action.targetFrame == nil, let url = action.request.url {
                if isLocal(url) { webView.load(action.request) }
                else if action.navigationType == .linkActivated, action.sourceFrame.isMainFrame, url.scheme == "https" {
                    UIApplication.shared.open(url)
                }
            }
            return nil
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            stopSpeaking()
        }

        #if DEBUG
        // simctl's opt-in smoke run records what the real WKWebView has drawn.
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            let args = ProcessInfo.processInfo.arguments
            guard let index = args.firstIndex(of: "--luis-ui-smoke"), index + 1 < args.count,
                  let nonce = UUID(uuidString: args[index + 1]), webView.url == home else { return }
            checkSmoke(webView, nonce: nonce.uuidString, attempts: 100)
        }

        private func checkSmoke(_ view: WKWebView, nonce: String, attempts: Int) {
            guard view.url == home else { return }
            let query = """
                (() => ({
                  topics: document.querySelectorAll('#topic-grid .topic-card').length,
                  canAsk: document.querySelector('#submit-question')?.disabled === false,
                  drawnClip: document.querySelector('#pet-canvas')?.dataset.clip || '',
                  voiceBridge: typeof window.webkit?.messageHandlers?.daoVoice?.postMessage === 'function'
                }))()
                """
            view.evaluateJavaScript(query) { [weak self, weak view] result, _ in
                let state = result as? [String: Any] ?? [:]
                let ready = state["topics"] as? Int == 20 && state["canAsk"] as? Bool == true &&
                    state["drawnClip"] as? String == "01" && state["voiceBridge"] as? Bool == true
                if !ready, attempts > 1, let view = view {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self, weak view] in
                        if let view = view { self?.checkSmoke(view, nonce: nonce, attempts: attempts - 1) }
                    }
                    return
                }
                guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
                      let data = try? JSONSerialization.data(withJSONObject: ["nonce": nonce, "ready": ready, "page": state])
                else { return }
                try? data.write(to: caches.appendingPathComponent("luis-ui-smoke.json"), options: .atomic)
            }
        }
        #endif

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            stopSpeaking()
            webView.load(URLRequest(url: home))
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            let frame = message.frameInfo
            guard message.name == "daoVoice", frame.isMainFrame, let url = frame.request.url, isLocal(url),
                  ["index.html", "actions.html"].contains(url.lastPathComponent),
                  frame.securityOrigin.protocol == "http", frame.securityOrigin.host == home.host,
                  frame.securityOrigin.port == home.port,
                  let payload = message.body as? [String: Any], let type = payload["type"] as? String else { return }
            if type == "cancel" {
                stopSpeaking()
            } else if type == "speak", let text = payload["text"] as? String,
                      !text.isEmpty, text.utf16.count <= 3000 {
                stopSpeaking()
                let utterance = AVSpeechUtterance(string: text)
                utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
                utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.96
                synthesizer.speak(utterance)
            }
        }

        @objc func stopSpeaking() { synthesizer.stopSpeaking(at: .immediate) }
    }
}
