import Combine
import ImageIO
import SwiftUI
import UIKit

enum GuiguiAction: String {
    case idle = "01", look = "03", wave = "04", fan = "15", run = "44", knock = "45"
    case land = "48", thinking = "74", celebrate = "76", air = "110", recording = "113"

    var fallback: Self? { self == .knock ? .wave : nil }

    func resolved(packInstalled: Bool) -> Self {
        packInstalled ? self : (fallback ?? self)
    }
}

private struct AnimationCatalog: Decodable {
    let fps: Int
}

struct GuiguiTouchDeck {
    private var ids: [String]
    private var remaining: [String] = []
    private var last: String?

    init(ids: [String]) { self.ids = ids }

    mutating func update(ids: [String]) -> Bool {
        guard self.ids != ids else { return false }
        self.ids = ids
        remaining.removeAll()
        return true
    }

    mutating func reserve(excluding missing: Set<String>) -> String? {
        remaining.removeAll { missing.contains($0) }
        if remaining.isEmpty {
            remaining = ids.filter { !missing.contains($0) }.shuffled()
            if remaining.count > 1 && remaining.last == last {
                remaining.swapAt(0, remaining.count - 1)
            }
        }
        return remaining.last
    }

    mutating func displayed(_ id: String) {
        if remaining.last == id { remaining.removeLast() }
        last = id
    }
}

private struct AnimationLibrary {
    let directory: URL
    let catalog: AnimationCatalog

    static func bundled() -> Self? {
        guard let url = Bundle.main.url(forResource: "animations", withExtension: "json",
                                        subdirectory: "GuiguiCharacterAssets"),
              let data = try? Data(contentsOf: url),
              let catalog = try? JSONDecoder().decode(AnimationCatalog.self, from: data),
              (1...60).contains(catalog.fps) else { return nil }
        return Self(directory: url.deletingLastPathComponent(), catalog: catalog)
    }
}

private struct DecodedFrame {
    let index: Int
    let image: CGImage
    let centeredWidth: CGFloat
}

private struct FrameBatch {
    let frames: [DecodedFrame]
    let total: Int
}

/// The authored WebPs clear their frame rectangles to transparent and replace them
/// on every frame. Decode those independent subimages directly: requesting the
/// nth animated frame through iOS ImageIO can replay frames 0...n for each request.
struct IndependentWebPFrames {
    private struct Frame {
        let payload: Range<Int>
        let x: Int, y: Int, width: Int, height: Int
    }

    private let data: Data
    private let width: Int
    private let height: Int
    private let frames: [Frame]
    var count: Int { frames.count }
    // Reserve the widest authored effect for the whole clip, never resize per frame.
    let centeredWidth: Int

    init?(url: URL) {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count >= 12 else { return nil }
        func tag(_ offset: Int) -> String {
            String(decoding: data[offset..<offset + 4], as: UTF8.self)
        }
        func littleEndian(_ offset: Int, _ bytes: Int) -> Int {
            (0..<bytes).reduce(0) { $0 | (Int(data[offset + $1]) << (8 * $1)) }
        }
        guard tag(0) == "RIFF", tag(8) == "WEBP" else { return nil }
        var offset = 12, width = 0, height = 0
        var transparentBackground = false
        var centeredWidth = 0
        var frames: [Frame] = []
        while offset + 8 <= data.count {
            let length = littleEndian(offset + 4, 4)
            let start = offset + 8, end = start + length
            guard end <= data.count else { return nil }
            switch tag(offset) {
            case "VP8X":
                guard length == 10 else { return nil }
                width = littleEndian(start + 4, 3) + 1
                height = littleEndian(start + 7, 3) + 1
            case "ANIM":
                guard length >= 6 else { return nil }
                transparentBackground = data[start + 3] == 0
            case "ANMF":
                // A different blend/disposal contract may rely on previous frames.
                // Refuse this fast path and let ImageIO composite that kind of file.
                guard length >= 24, data[start + 15] == 3 else { return nil }
                let frame = Frame(payload: start + 16..<end, x: 2 * littleEndian(start, 3),
                                  y: 2 * littleEndian(start + 3, 3), width: littleEndian(start + 6, 3) + 1,
                                  height: littleEndian(start + 9, 3) + 1)
                guard frame.x + frame.width <= width, frame.y + frame.height <= height else { return nil }
                let inset = min(frame.x, width - frame.x - frame.width)
                centeredWidth = max(centeredWidth, width - 2 * inset)
                frames.append(frame)
            default: break
            }
            offset = end + (length % 2)
        }
        guard transparentBackground, !frames.isEmpty else { return nil }
        self.data = data
        self.width = width
        self.height = height
        self.frames = frames
        self.centeredWidth = centeredWidth
    }

    func image(at index: Int, colorSpace: CGColorSpace) -> CGImage? {
        guard frames.indices.contains(index) else { return nil }
        let frame = frames[index]
        // Wrap the original compressed ALPH/VP8 payload as one extended WebP.
        // RIFF length excludes its first eight bytes; VP8X dimensions are minus one.
        var still = Data([0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50,
                          0x56, 0x50, 0x38, 0x58, 10, 0, 0, 0, 0x10, 0, 0, 0,
                          0, 0, 0, 0, 0, 0])
        func put(_ value: Int, at offset: Int, bytes: Int) {
            for i in 0..<bytes { still[offset + i] = UInt8(truncatingIfNeeded: value >> (8 * i)) }
        }
        put(22 + frame.payload.count, at: 4, bytes: 4)
        put(frame.width - 1, at: 24, bytes: 3)
        put(frame.height - 1, at: 27, bytes: 3)
        still.append(data[frame.payload])
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(still as CFData, options),
              let raw = CGImageSourceCreateImageAtIndex(source, 0, options),
              let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: colorSpace,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // WebP specifies the rectangle from the top left. Quartz draws bottom up.
        bitmap.draw(raw, in: CGRect(x: frame.x, y: height - frame.y - frame.height,
                                    width: frame.width, height: frame.height))
        return bitmap.makeImage()
    }
}

/// A serial reader owns just one compressed source and hands back independent
/// bitmaps. Core Animation never decodes a WebP in its display callback.
actor FrameDecoder {
    private var currentURL: URL?
    private var independent: IndependentWebPFrames?
    private var source: CGImageSource?
    private let options = [kCGImageSourceShouldCache: false] as CFDictionary
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    func releaseSource() { currentURL = nil; independent = nil; source = nil }

    func image(_ url: URL, at index: Int) -> CGImage? {
        read(url, from: index, limit: 1)?.frames.first?.image
    }

    private func sourceImage(at index: Int) -> CGImage? {
        if let independent { return independent.image(at: index, colorSpace: colorSpace) }
        guard let source else { return nil }
        return CGImageSourceCreateImageAtIndex(source, index, options)
    }

    fileprivate func read(_ url: URL, from index: Int, limit: Int) -> FrameBatch? {
        if currentURL != url {
            releaseSource()
            independent = IndependentWebPFrames(url: url)
            if independent == nil { source = CGImageSourceCreateWithURL(url as CFURL, options) }
            currentURL = url
        }
        let total = independent?.count ?? source.map(CGImageSourceGetCount) ?? 0
        guard total > 0 else { return nil }
        // Negative indices select an authored ending when the answer interrupts thinking.
        let first = index < 0 ? max(0, total + index) : index
        guard first < total else { return FrameBatch(frames: [], total: total) }
        var frames: [DecodedFrame] = []
        for i in first..<min(first + limit, total) {
            let frame: CGImage? = autoreleasepool {
                // Clip 15 has a black fan at zero-based frames 15 and 16. Keep both
                // time slots, dissolving between the original frames 14 and 17.
                let repairFan = (15...16).contains(i) && url.lastPathComponent == "15.webp"
                guard let raw = sourceImage(at: repairFan ? 14 : i) else { return nil }
                if independent != nil && !repairFan { return raw }
                guard let bitmap = CGContext(data: nil, width: raw.width, height: raw.height,
                                            bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
                let rect = CGRect(x: 0, y: 0, width: raw.width, height: raw.height)
                if repairFan, let next = sourceImage(at: 17) {
                    let fraction = CGFloat(i - 14) / 3
                    bitmap.setAlpha(1 - fraction)
                    bitmap.draw(raw, in: rect)
                    // Add weighted premultiplied colors so opaque areas stay opaque.
                    bitmap.setBlendMode(.plusLighter)
                    bitmap.setAlpha(fraction)
                    bitmap.draw(next, in: rect)
                } else {
                    bitmap.draw(raw, in: rect)
                }
                return bitmap.makeImage()
            }
            guard let frame else { return nil }
            frames.append(DecodedFrame(index: i, image: frame,
                                       centeredWidth: CGFloat(independent?.centeredWidth ?? frame.width)))
        }
        return FrameBatch(frames: frames, total: total)
    }
}

@MainActor
private final class DisplayTarget: NSObject {
    weak var owner: GuiguiCharacterController?
    @objc func advance(_ link: CADisplayLink) { owner?.tick(link) }
}

@MainActor
final class GuiguiCharacterController: ObservableObject {
    #if DEBUG
    var frameObserver: ((String, Int, CFTimeInterval) -> Void)?
    #endif
    @Published private(set) var centeredWidth: CGFloat = 352
    @Published private(set) var isDailyFanning = false
    var hapticsEnabled = true
    private let haptic = UIImpactFeedbackGenerator(style: .light)
    private let library = AnimationLibrary.bundled()
    private let decoder = FrameDecoder()
    private let displayTarget = DisplayTarget()
    private let surfaces = NSHashTable<CharacterSurface>.weakObjects()
    private let pack = GuiguiActionPack.shared
    private var packChanges: AnyCancellable?
    private var deck: GuiguiTouchDeck
    private var unavailable: Set<String> = []
    private var displayLink: CADisplayLink?
    private var observers: [NSObjectProtocol] = []
    private var foreground = UIApplication.shared.applicationState != .background

    private enum Playback: Equatable {
        case idle, dailyFan, thinking, finishingThought, touch(String), reaction(GuiguiAction)

        var id: String {
            switch self {
            case .idle: return "01"
            case .dailyFan: return GuiguiAction.fan.rawValue
            case .thinking, .finishingThought: return GuiguiAction.thinking.rawValue
            case .touch(let id): return id
            case .reaction(let action): return action.rawValue
            }
        }

        var loops: Bool { self == .idle || self == .thinking }
    }

    private var playback = Playback.idle
    private var dailyFanPending = false
    private var thinking = false
    private var afterThought: GuiguiAction?
    private var generation: UInt = 0
    private var reading = false
    private var nextIndex = 0
    private var frameCount: Int?
    private var buffer: [DecodedFrame] = []
    private var lastFrame: CGImage?
    private var firstFrame = true
    private var softenEntry = false
    private var deadline: CFTimeInterval?

    init() {
        deck = GuiguiTouchDeck(ids: pack.availableIDs)
        packChanges = pack.$isInstalled.dropFirst().sink { [weak self] _ in
            // @Published sends before the pack's new URLs are visible.
            Task { @MainActor in self?.refreshPack() }
        }
        displayTarget.owner = self
        let center = NotificationCenter.default
        for (notification, visible) in [(UIApplication.didBecomeActiveNotification, true),
                                        (UIApplication.willResignActiveNotification, false)] {
            observers.append(center.addObserver(forName: notification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.setForeground(visible) }
            })
        }
        observers.append(center.addObserver(forName: UIAccessibility.reduceMotionStatusDidChangeNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                if UIAccessibility.isReduceMotionEnabled { self?.stopDailyFan() }
            }
        })
        observers.append(center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.foreground || self.surfaces.anyObject == nil else { return }
                self.suspend()
            }
        })
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        displayLink?.invalidate()
    }

    private var canPlayDailyFan: Bool {
        !thinking && foreground && UIApplication.shared.applicationState == .active &&
            surfaces.anyObject != nil && !UIAccessibility.isReduceMotionEnabled && library != nil &&
            !unavailable.contains(GuiguiAction.fan.rawValue) && pack.clipURL(GuiguiAction.fan.rawValue) != nil
    }

    // True accepts this visit's one request. Only isDailyFanning starts the wind.
    @discardableResult
    func startDailyFan() -> Bool {
        guard !dailyFanPending, canPlayDailyFan else { return false }
        switch playback {
        case .idle: begin(.dailyFan, soften: true)
        case .touch, .reaction, .finishingThought: dailyFanPending = true
        case .thinking, .dailyFan: return false
        }
        return true
    }

    func stopDailyFan() {
        dailyFanPending = false
        guard playback == .dailyFan else { return }
        begin(.idle, soften: true)
    }

    func setThinking(_ enabled: Bool) {
        guard thinking != enabled else { return }
        thinking = enabled
        afterThought = nil
        if enabled {
            begin(.thinking, soften: true)
        } else if playback == .thinking && !firstFrame {
            begin(.finishingThought, soften: true)
        } else if playback == .thinking {
            begin(.idle, soften: true)
        }
    }

    private func refreshPack() {
        let ids = pack.availableIDs
        guard deck.update(ids: ids) else { return }
        unavailable.removeAll()
        guard !ids.contains(playback.id) else { return }
        // Invalidate queued frames and any in-flight read from the removed pack.
        if let fallback = GuiguiAction(rawValue: playback.id)?.fallback {
            begin(.reaction(fallback), soften: true)
        } else {
            begin(thinking ? .thinking : .idle, soften: true)
        }
    }

    func perform(_ requested: GuiguiAction) {
        guard !thinking else { return }
        refreshPack()
        let action = requested.resolved(packInstalled: pack.isInstalled)
        if playback == .finishingThought { afterThought = action; return }
        if case .touch = playback { return }
        guard playback != .reaction(action) else { return }
        begin(.reaction(action), soften: true)
    }

    // The compact reply can provide a full-size button around its scaled sprite.
    func tapCharacter() {
        GuiguiUsage.shared.record("character.tap")
        if hapticsEnabled { haptic.impactOccurred() }
        if !UIAccessibility.isReduceMotionEnabled {
            for surface in surfaces.allObjects { surface.showTapFeedback() }
        }
        performTouch()
    }

    func performTouch() {
        // Even a tap coalesced before the first frame cancels an earlier request.
        dailyFanPending = false
        refreshPack()
        guard let id = deck.reserve(excluding: unavailable) else { return }
        // Coalesce taps while the first frame is loading; after it actually plays,
        // another tap draws the next action immediately, even in the middle of a clip.
        if playback == .touch(id) && firstFrame { return }
        afterThought = nil
        begin(.touch(id), soften: true)
    }

    private func begin(_ show: Playback, soften: Bool) {
        if playback == .dailyFan { lastFrame = nil }
        if show == .idle || show == .thinking || show == .dailyFan { dailyFanPending = false }
        playback = show
        generation &+= 1
        buffer.removeAll(keepingCapacity: true)
        nextIndex = show == .finishingThought ? -14 : 0
        frameCount = nil
        firstFrame = true
        softenEntry = soften
        deadline = nil
        let fanning = show == .dailyFan
        if isDailyFanning != fanning { isDailyFanning = fanning }
        refill()
    }

    private func skipUnavailable() {
        unavailable.insert(playback.id)
        if case .touch = playback, let next = deck.reserve(excluding: unavailable) {
            begin(.touch(next), soften: true)
        } else if case .reaction(let action) = playback, let fallback = action.fallback {
            begin(.reaction(fallback), soften: true)
        } else if playback != .idle {
            begin(.idle, soften: true)
        }
    }

    private func refill() {
        guard foreground, surfaces.anyObject != nil, !reading, buffer.count <= 2,
              library != nil else { return }
        if let frameCount, nextIndex >= frameCount {
            guard playback.loops else { return }
            nextIndex = 0
        }
        guard !unavailable.contains(playback.id), let url = pack.clipURL(playback.id) else {
            if playback != .idle || !unavailable.contains(playback.id) { skipUnavailable() }
            return
        }
        let ticket = generation, start = nextIndex
        // The first read is short to minimize touch latency. Subsequent batches
        // keep at most six ready frames, independent of catalog and clip length.
        let amount = buffer.isEmpty && firstFrame ? 1 : 4
        reading = true
        Task { [weak self, decoder] in
            let batch = await decoder.read(url, from: start, limit: amount)
            guard let self else { return }
            reading = false
            guard ticket == generation else { refill(); return }
            guard let batch, let last = batch.frames.last else {
                skipUnavailable()
                return
            }
            frameCount = batch.total
            nextIndex = last.index + 1
            buffer.append(contentsOf: batch.frames)
            refill()
        }
    }

    fileprivate func attach(_ view: CharacterSurface) {
        surfaces.add(view)
        if let lastFrame { view.display(lastFrame, blend: false) }
        else if let library,
                let poster = UIImage(contentsOfFile: library.directory.appendingPathComponent("poster.png").path)?.cgImage {
            view.display(poster, blend: false)
        }
        view.accessibilityValue = playback == .thinking && !firstFrame ? "正在思考" : nil
        if displayLink == nil {
            let link = CADisplayLink(target: displayTarget, selector: #selector(DisplayTarget.advance(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 60)
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        displayLink?.isPaused = !foreground
        refill()
    }

    fileprivate func detach(_ view: CharacterSurface) {
        surfaces.remove(view)
        if surfaces.anyObject == nil {
            dailyFanPending = false
            displayLink?.isPaused = true
            deadline = nil
            // Dismantling a UIViewRepresentable happens during a SwiftUI update.
            // Publish the stop afterwards, only for the clip that lost its surface.
            if playback == .dailyFan {
                let ticket = generation
                Task { @MainActor [weak self] in
                    guard let self, generation == ticket else { return }
                    stopDailyFan()
                }
            }
        }
    }

    private func setForeground(_ visible: Bool) {
        foreground = visible
        displayLink?.isPaused = !visible || surfaces.anyObject == nil
        if visible { deadline = nil; refill() } else { suspend() }
    }

    private func suspend() {
        afterThought = nil
        begin(thinking ? .thinking : .idle, soften: false)
        Task { [decoder] in await decoder.releaseSource() }
    }

    fileprivate func tick(_ link: CADisplayLink) {
        guard foreground, surfaces.anyObject != nil, let fps = library?.catalog.fps else { return }
        let now = link.timestamp
        if let deadline, now + 0.001 < deadline { return }
        guard !buffer.isEmpty else {
            if let frameCount, nextIndex >= frameCount, !playback.loops, !reading {
                let next: Playback
                if let afterThought, playback == .finishingThought { next = .reaction(afterThought) }
                else if dailyFanPending && canPlayDailyFan { next = .dailyFan }
                else { next = thinking ? .thinking : .idle }
                afterThought = nil
                begin(next, soften: next == .dailyFan)
            } else { refill() }
            return
        }
        let frame = buffer.removeFirst()
        if firstFrame {
            let width = max(352, frame.centeredWidth)
            if centeredWidth != width { centeredWidth = width }
        }
        lastFrame = frame.image
        let blend = firstFrame && softenEntry && !UIAccessibility.isReduceMotionEnabled
        let value = playback == .thinking ? "正在思考" : nil
        for surface in surfaces.allObjects {
            surface.display(frame.image, blend: blend)
            if surface.accessibilityValue != value { surface.accessibilityValue = value }
        }
        if firstFrame, case .touch(let id) = playback { deck.displayed(id) }
        firstFrame = false
        #if DEBUG
        frameObserver?(playback.id, frame.index, CACurrentMediaTime())
        #endif
        let period = 1.0 / Double(fps)
        deadline = max((deadline ?? now) + period, now + 0.001)
        refill()
    }
}

@MainActor
final class CharacterSurface: UIView {
    private let sprite = CALayer()
    weak var controller: GuiguiCharacterController?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        sprite.contentsGravity = .resize
        sprite.minificationFilter = .linear
        sprite.magnificationFilter = .linear
        layer.addSublayer(sprite)
        accessibilityLabel = "癸癸"
        accessibilityHint = "轻点和癸癸互动"
        accessibilityTraits = .button
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(touch)))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The common canvas is 672 × 384, with the resting figure centered in
        // its middle 352 pixels. Wide effects can extend beyond the circular hit area.
        let scale = min(bounds.width / 352, bounds.height / 384)
        let size = CGSize(width: 672 * scale, height: 384 * scale)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sprite.frame = CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                              width: size.width, height: size.height)
        CATransaction.commit()
    }

    fileprivate func display(_ image: CGImage, blend: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if blend, sprite.contents != nil {
            let transition = CATransition()
            transition.type = .fade
            transition.duration = 0.14
            sprite.add(transition, forKey: "entry")
        }
        sprite.contents = image
        CATransaction.commit()
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if bounds.width <= 44 && bounds.height <= 44 { return bounds.contains(point) }
        let radius = min(bounds.width, bounds.height) / 2
        return radius > 0 && hypot(point.x - bounds.midX, point.y - bounds.midY) <= radius
    }

    @objc private func touch() { controller?.tapCharacter() }

    fileprivate func showTapFeedback() {
        let feedback = CAKeyframeAnimation(keyPath: "transform.scale")
        feedback.values = [1, 0.965, 1]
        feedback.keyTimes = [0, 0.36, 1]
        feedback.duration = 0.18
        sprite.add(feedback, forKey: "touch")
    }

    override func accessibilityActivate() -> Bool {
        guard isAccessibilityElement else { return false }
        touch()
        return true
    }
}

struct GuiguiCharacterView: UIViewRepresentable {
    let controller: GuiguiCharacterController
    var decorative: Bool = false

    func makeUIView(context: Context) -> CharacterSurface {
        let view = CharacterSurface()
        configure(view)
        return view
    }
    func updateUIView(_ view: CharacterSurface, context: Context) {
        configure(view)
    }
    private func configure(_ view: CharacterSurface) {
        // An enclosing reply button owns both the tap and the VoiceOver action.
        view.isUserInteractionEnabled = !decorative
        view.isAccessibilityElement = !decorative
        view.accessibilityElementsHidden = decorative
        view.accessibilityIdentifier = decorative ? nil : "guigui.character"
        if view.controller !== controller {
            view.controller?.detach(view)
            view.controller = controller
            controller.attach(view)
        }
    }
    static func dismantleUIView(_ uiView: CharacterSurface, coordinator: ()) {
        uiView.controller?.detach(uiView)
    }
}
