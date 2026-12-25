import CoreText
import SwiftUI
import UIKit
import WebKit

enum NatalElement: String, CaseIterable, Identifiable {
    // Clockwise, in the generating cycle. Moving two vertices clockwise is the controlling cycle.
    case fire = "火", earth = "土", metal = "金", water = "水", wood = "木"

    var id: Self { self }

    var identifier: String {
        switch self {
        case .fire: "fire"
        case .earth: "earth"
        case .metal: "metal"
        case .water: "water"
        case .wood: "wood"
        }
    }

    var color: Color {
        let hex: Int
        switch self {
        case .wood: hex = 0x8dceb0
        case .fire: hex = 0xf08e73
        case .earth: hex = 0xd5ab84
        case .metal: hex = 0xefcf82
        case .water: hex = 0x8bbbdc
        }
        return Color(.sRGB, red: Double(hex >> 16) / 255,
                     green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }

    init?(symbol: Character) {
        switch symbol {
        case "甲", "乙", "寅", "卯": self = .wood
        case "丙", "丁", "巳", "午": self = .fire
        case "戊", "己", "丑", "辰", "未", "戌": self = .earth
        case "庚", "辛", "申", "酉": self = .metal
        case "壬", "癸", "亥", "子": self = .water
        default: return nil
        }
    }
}

struct ShapeSkyReading: Equatable {
    var title = "生辰核"
    var caption = ""
    var channelLabels: [String] = []
    var linkIndex = 0
    var selected = "natal"
    var screen = "map"
    var loading = false
    var empty = false
    var split = false
    var error = false
    var epochMs: Double?
    var pillar: String?
    var channel: String?
    var targetSlot: Int?
    var relation = ""
}

struct ShapeSkyChannelCommand: Equatable {
    let id: UUID
    let index: Int
}

/// The web artwork uses the same resolved natal/flow coordinates as the native orbit viewer.
/// JS owns the camera and display mode. Native code owns the profile, calendar and integration.
struct NatalElementStage: View {
    @Environment(\.guiguiFontRevision) private var fontRevision
    let orbit: FlowStore
    let isActive: Bool
    let collapsed: Bool
    let onLayer: (Bool) -> Void
    let onNow: () -> Void
    let onReading: (ShapeSkyReading) -> Void
    let linkSelection: ShapeSkyChannelCommand?
    var restoring: GuiguiShapeContext? = nil
    @State private var problem: String?
    @State private var reloadID = 0

    var body: some View {
        ZStack(alignment: collapsed ? .top : .center) {
            NatalSkyWeb(orbit: orbit, fontRevision: fontRevision, frameID: orbit.frameID, busy: orbit.isLoading,
                        playing: orbit.isPlaying, isActive: isActive, collapsed: collapsed,
                        onLayer: onLayer, onNow: onNow,
                        onReading: onReading, linkSelection: linkSelection, restoring: restoring,
                        onError: { issue in
                            problem = issue
                            if let issue { onReading(ShapeSkyReading(caption: issue, error: true)) }
                        })
                .id(reloadID)
                .allowsHitTesting(problem == nil)
                .accessibilityHidden(problem != nil)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let problem {
                VStack(spacing: 6) {
                    if !collapsed { Text(problem).font(GuiguiType.text(.footnote)) }
                    Button { self.problem = nil; reloadID += 1 } label: {
                        Text("重新载入星图").font(GuiguiType.text(.body)).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityHint(problem)
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: collapsed ? .infinity : nil, minHeight: 51)
                .background(.black, in: RoundedRectangle(cornerRadius: collapsed ? 0 : 12))
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            }
        }
    }
}

private enum SkyPeriod: String, CaseIterable {
    case dayun, year, month, day, hour
    var index: Int {
        switch self { case .dayun: 0; case .year: 1; case .month: 2; case .day: 3; case .hour: 4 }
    }
    var label: String { ["大运","流年","流月","流日","流时"][index] }
}

// WebKit can miss an installed Core Text face. Render only the short labels used by
// this diagram, in memory. Keep the original DOM text and controls in the page.
@MainActor private enum SkyLabels {
    static func picture(_ text: String, size: CGFloat, bold: Bool = false, tracking: CGFloat = 0,
                        outline: Bool = false) -> String? {
        guard let name = GuiguiType.name(emphasis: bold), let font = UIFont(name: name, size: size),
              font.fontName == name else { return nil }
        let mark = text.count == 1
        let width = mark ? size * 1.5 : size * CGFloat(text.count) + tracking * CGFloat(text.count - 1)
        let box = CGSize(width: width, height: size * 1.5)
        var traits: [NSAttributedString.Key: Any] = [.font: font, .kern: tracking, .foregroundColor: UIColor.white]
        if outline {
            let edge = text == "生" || text == "克"
            traits[.strokeWidth] = edge ? 29 : 7
            traits[.strokeColor] = edge ? UIColor(red: 18/255, green: 15/255, blue: 19/255, alpha: 1)
                                        : UIColor(red: 17/255, green: 14/255, blue: 16/255, alpha: 1)
        }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: traits))
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let data = UIGraphicsImageRenderer(size: box, format: format).pngData { renderer in
            let ctx = renderer.cgContext
            ctx.translateBy(x: box.width / 2, y: box.height / 2)
            ctx.scaleBy(x: 1, y: -1)
            ctx.textPosition = CGPoint(x: -bounds.midX, y: -bounds.midY)
            ctx.setLineJoin(.round)
            CTLineDraw(line, ctx)
        }
        return "data:image/png;base64," + data.base64EncodedString()
    }

    static func diagram() -> [String: Any] {
        var plain: [String: String] = [:], selected: [String: String] = [:]
        for text in ["本命"] + SkyPeriod.allCases.map(\.label) {
            plain[text] = picture(text, size: 16, tracking: 2)
            selected[text] = picture(text, size: 16, bold: true, tracking: 2)
        }
        for text in ["总览", "合核", "分开", "对照"] {
            plain[text] = picture(text, size: 15)
        }
        var marks: [String: [String]] = [:]
        for text in NatalElement.allCases.map(\.rawValue) + ["生", "克"] {
            let size: CGFloat = (text == "生" || text == "克") ? 18 : 40
            if let fill = picture(text, size: size, bold: true),
               let border = picture(text, size: size, bold: true, outline: true) {
                marks[text] = [fill, border]
            }
        }
        return ["plain": plain, "selected": selected, "marks": marks]
    }
}

@MainActor private struct NatalSkyWeb: UIViewRepresentable {
    let orbit: FlowStore
    let fontRevision: Int
    // These observation dependencies cause SwiftUI to refresh the bridge on accepted frames,
    // on a seek before the frame changes, and on pausing a continuous playback.
    let frameID: Int
    let busy: Bool
    let playing: Bool
    let isActive: Bool
    let collapsed: Bool
    let onLayer: (Bool) -> Void
    let onNow: () -> Void
    let onReading: (ShapeSkyReading) -> Void
    let linkSelection: ShapeSkyChannelCommand?
    let restoring: GuiguiShapeContext?
    let onError: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "sky")
        #if GUIGUI_STREAM_TEST && targetEnvironment(simulator)
        // Pixel comparisons need a fixed clock, while camera gestures remain enabled.
        if ProcessInfo.processInfo.environment["GUIGUI_STILL_SKY"] == "1" {
            config.userContentController.addUserScript(WKUserScript(
                source: "window.guiguiStillSky = true", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        #endif
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        // The renderer consumes two-finger input to move its own camera.
        web.scrollView.bouncesZoom = false
        web.scrollView.pinchGestureRecognizer?.isEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.allowsLinkPreview = false
        web.accessibilityIdentifier = "shape.sky.web"
        context.coordinator.open(web)
        return web
    }
    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.host = self
        context.coordinator.sync()
    }
    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.close()
        web.navigationDelegate = nil
        web.configuration.userContentController.removeScriptMessageHandler(forName: "sky")
        web.stopLoading()
    }

    @MainActor final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var host: NatalSkyWeb
        private weak var web: WKWebView?
        private var ready = false
        private var document = 0
        private var file: URL?
        private var sentNatal: String?
        private var sentActive: Bool?
        private var sentFontRevision: Int?
        private var selected: SkyPeriod?
        private var reading: ShapeSkyReading?
        private var consumedSelection: UUID?
        private var layerTask: Task<Void, Never>?
        private var workKey: LayerKey?
        private var taskID = 0
        private var delivered: FrameKey?
        private var pendingText: FrameKey?
        private var sentAt = Date.distantPast
        private let engine = OrbitEngine()
        private let clock: DateFormatter = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.calendar = Calendar(identifier: .gregorian)
            f.dateFormat = "yyyy-MM-dd HH:mm:ss"
            return f
        }()
        private struct LayerKey: Equatable {
            let natal: String
            let period: SkyPeriod
            let pillar: String
        }
        private struct FrameKey: Equatable {
            let key: LayerKey
            let ms: Double
        }
        init(_ host: NatalSkyWeb) { self.host = host }

        func open(_ web: WKWebView) {
            self.web = web
            guard let url = Bundle.main.url(forResource: "natal-sky", withExtension: "html")
                ?? Bundle.main.url(forResource: "natal-sky", withExtension: "html", subdirectory: "Resources") else {
                DispatchQueue.main.async { [weak self] in self?.host.onError("找不到本地星图文件。") }
                return
            }
            file = url
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        func close() {
            ready = false; document += 1
            cancelLayer()
            web = nil
        }
        private func cancelLayer() {
            taskID += 1; layerTask?.cancel(); layerTask = nil; workKey = nil
        }
        private func resetDocument() {
            ready = false; document += 1; sentNatal = nil; sentActive = nil; sentFontRevision = nil
            selected = nil; delivered = nil; pendingText = nil
            reading = nil; consumedSelection = host.linkSelection?.id
            cancelLayer()
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            resetDocument()
            host.onReading(ShapeSkyReading(loading: true))
            host.onLayer(false)
            if let file { webView.loadFileURL(file, allowingReadAccessTo: file.deletingLastPathComponent()) }
        }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = action.request.url?.standardizedFileURL.resolvingSymlinksInPath()
            let local = file?.standardizedFileURL.resolvingSymlinksInPath()
            decisionHandler(url != nil && url == local && action.targetFrame?.isMainFrame == true ? .allow : .cancel)
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // A file navigation may succeed even if one of the bundled scripts failed to initialize.
            guard !ready else { return }
            let doc = document
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self, self.document == doc, !self.ready, self.web != nil else { return }
                self.host.onError("本地星图未完成加载。")
            }
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            guard (error as NSError).code != NSURLErrorCancelled else { return }
            host.onError("本地星图载入失败。")
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            host.onError("本地星图载入失败。")
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, message.webView === web,
                  let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            switch type {
            case "tap":
                if ready, let code = body["code"] as? String, code.hasPrefix("shape.") { GuiguiUsage.shared.record(code) }
            case "ready":
                resetDocument(); ready = true; host.onError(nil); host.onLayer(false); sync()
            case "legendLabels":
                guard ready, let request = body["request"] as? Int,
                      let texts = body["texts"] as? [String], texts.count == 2,
                      texts.allSatisfy({ (1...16).contains($0.utf16.count) }) else { return }
                let labels = texts.map { SkyLabels.picture($0, size: 13, tracking: 0.6) ?? "" }
                sendLabels(["request": request, "legend": labels])
            case "reading":
                guard ready else { return }
                receiveReading(body)
            case "layer":
                guard ready, let id = body["id"] as? String, id == "natal" || SkyPeriod(rawValue: id) != nil else { return }
                cancelLayer(); delivered = nil; pendingText = nil
                selected = SkyPeriod(rawValue: id)
                consumedSelection = host.linkSelection?.id
                host.onLayer(selected != nil)
                sync()
            case "now":
                guard ready else { return }
                host.onNow(); sync()
            default: break
            }
        }
        private func receiveReading(_ body: [String: Any]) {
            guard let title = body["title"] as? String, let caption = body["caption"] as? String,
                  let labels = body["channelLabels"] as? [String], let index = body["linkIndex"] as? Int,
                  let selected = body["selected"] as? String, let screen = body["screen"] as? String else { return }
            let next = ShapeSkyReading(title: title, caption: caption, channelLabels: labels,
                linkIndex: labels.indices.contains(index) ? index : 0, selected: selected, screen: screen,
                loading: body["loading"] as? Bool ?? false, empty: body["empty"] as? Bool ?? false,
                split: body["split"] as? Bool ?? false, error: body["error"] as? Bool ?? false,
                epochMs: body["epochMs"] as? Double, pillar: body["pillar"] as? String,
                channel: body["channel"] as? String, targetSlot: body["targetSlot"] as? Int,
                relation: body["relation"] as? String ?? "")
            guard next != reading else { return }
            reading = next
            host.onReading(next)
        }

        private func applyLinkSelection() {
            guard let command = host.linkSelection, consumedSelection != command.id else { return }
            consumedSelection = command.id
            guard let reading, reading.channelLabels.indices.contains(command.index), !reading.loading,
                  !host.orbit.isLoading, selected?.rawValue == reading.selected else { return }
            call("selectLink", command.index)
        }

        private func call(_ name: String, _ payload: Any) {
            guard ready, let web else { return }
            let doc = document
            web.callAsyncJavaScript("window.NatalSky." + name + "(value); return true;",
                                    arguments: ["value":payload], in: nil, in: .page) { [weak self] result in
                guard let self, doc == self.document, self.ready else { return }
                if case .failure = result { self.host.onError("星图显示未完成，请重新载入。") }
            }
        }

        private func natalKey(_ input: BirthInput) -> String {
            [input.birth, input.gender, input.observationZone, input.pillars.joined()].joined(separator: "|")
        }
        private func currentMoment() -> (BirthInput, FrameKey)? {
            let orbit = host.orbit
            guard let selected, let input = orbit.input, let frame = orbit.frame else { return nil }
            let pillars = [frame.dayun] + frame.flowPillars
            guard pillars.indices.contains(selected.index) else { return nil }
            return (input, FrameKey(key: LayerKey(natal: natalKey(input), period: selected,
                                                 pillar: pillars[selected.index]), ms: frame.epochMs))
        }
        private func sendLabels(_ payload: [String: Any]) {
            guard let web else { return }
            #if DEBUG || GUIGUI_STREAM_TEST
            let revision = host.fontRevision
            let light = GuiguiType.name() ?? "system"
            let bold = GuiguiType.name(emphasis: true) ?? "system"
            #endif
            web.callAsyncJavaScript("return await window.NatalSky.setLabels(value);",
                                    arguments: ["value": payload], in: nil, in: .page) { result in
                #if DEBUG || GUIGUI_STREAM_TEST
                let report = (try? result.get()) as? String ?? "fallback"
                NSLog("GX35 sky fonts rev=%ld %@ %@ %@", revision, light, bold, report)
                #endif
            }
        }

        func sync() {
            guard ready else { return }
            if sentFontRevision != host.fontRevision {
                sentFontRevision = host.fontRevision
                sendLabels(SkyLabels.diagram())
            }
            // Folding pauses the canvas only. The time tabs and reading still need layer updates.
            let animate = host.isActive && !host.collapsed
            if sentActive != animate {
                sentActive = animate; call("setActive", animate)
            }
            guard host.isActive else { cancelLayer(); return }
            let orbit = host.orbit
            guard let input = orbit.input, let frame = orbit.frame, !orbit.natal.isEmpty else { return }
            let nk = natalKey(input)
            if sentNatal != nk {
                sentNatal = nk
                delivered = nil
                call("setNatal", ["key": nk, "natal": orbit.natal, "pillars": frame.birthPillars,
                                  "hiddenStems": frame.hiddenStems] as [String: Any])
                if let ref = host.restoring, let args = try? GuiguiAPI.json(ref) { call("restore", args) }
            }
            applyLinkSelection()
            guard let (_, moment) = currentMoment() else { return }
            if orbit.isSeeking || orbit.isLoading {
                if workKey != nil { cancelLayer() }
                let pending = FrameKey(key: moment.key, ms: orbit.seekTargetMs ?? moment.ms)
                if pendingText != pending {
                    pendingText = pending; delivered = nil
                    sendLayer(pending, snapshot: nil, loading: true)
                }
                return
            }
            guard delivered != moment else { return }
            if orbit.isPlaying, delivered?.key == moment.key, Date().timeIntervalSince(sentAt) < 0.5 { return }
            if workKey == moment.key { return }
            cancelLayer()
            if moment.key.pillar == "未起运" {
                sendLayer(moment, snapshot: nil); delivered = moment; pendingText = nil
                return
            }
            if delivered?.key != moment.key && pendingText?.key != moment.key {
                pendingText = moment; sendLayer(moment, snapshot: nil, loading: true)
            }
            workKey = moment.key
            let request = taskID
            layerTask = Task { [weak self, engine] in
                do {
                    let slice = try await engine.layerSnapshot(input, epochMs: moment.ms, index: moment.key.period.index,
                                                               pillar: moment.key.pillar)
                    guard !Task.isCancelled else { return }
                    self?.finish(request, key: moment.key, slice: slice, error: nil)
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.finish(request, key: moment.key, slice: nil, error: error.localizedDescription)
                }
            }
        }
        private func finish(_ request: Int, key: LayerKey, slice: FlowLayerSnapshot?, error: String?) {
            guard request == taskID, ready, host.isActive else { return }
            workKey = nil; layerTask = nil
            guard !host.orbit.isLoading, let (_, latest) = currentMoment(), latest.key == key else {
                sync(); return
            }
            delivered = latest; pendingText = nil; sentAt = Date()
            sendLayer(latest, snapshot: slice, error: error)
        }
        private func sendLayer(_ moment: FrameKey, snapshot: FlowLayerSnapshot?, loading: Bool = false, error: String? = nil) {
            let zone = host.orbit.observationZone
            clock.timeZone = zone
            let time = clock.string(from: Date(timeIntervalSince1970: moment.ms/1000)) + " " + zone.identifier
            let key = moment.key
            let links: [[String: Any]] = snapshot?.links.map {
                ["source":$0.source, "target":$0.target, "element":$0.element, "relation":$0.relation,
                 "strength":$0.strength, "layerFraction":$0.layerFraction, "natalFraction":$0.natalFraction,
                 "channel":$0.channel, "targetSlot":$0.targetSlot]
            } ?? []
            var data: [String: Any] = ["id":key.period.rawValue, "label":key.period.label,
                "pillar":loading ? "" : key.pillar, "active":snapshot != nil, "loading":loading,
                "samples":snapshot?.samples ?? [], "elements":snapshot?.elements ?? [], "links":links,
                "epochMs":moment.ms, "displayTime":time]
            if let error { data["error"] = error }
            call("setLayer", data)
        }
    }
}
