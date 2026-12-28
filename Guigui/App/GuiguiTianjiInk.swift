import SwiftUI
import UIKit

/// Overlay the cropped artwork, inside the same mask as the picture.
struct TianjiCardShimmer: View {
    let compact: Bool
    var anchorY: CGFloat? = nil
    @State private var visible = true

    var body: some View {
        Color.clear
            .overlay {
                if visible {
                    TianjiLight(anchorY: anchorY ?? (compact ? 0.67 : 0.74), compact: compact)
                }
            }
            .onGeometryChange(for: Bool.self) { proxy in
                guard let viewport = proxy.bounds(of: .scrollView) else { return true }
                return viewport.intersects(CGRect(origin: .zero, size: proxy.size))
            } action: { visible = $0 }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Only the landscape. The reader owns the contrast gradient for its text.
struct TianjiInkBackground: View {
    var body: some View {
        GeometryReader { proxy in
            let rect = TianjiLight.artwork(in: proxy.size, anchorY: 0.70)
            Image(decorative: "TianjiLandscape")
                .resizable()
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
        }
        .overlay { TianjiLight(anchorY: 0.70, compact: false) }
        .clipped()
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct TianjiLight: View {
    let anchorY: CGFloat
    let compact: Bool
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduced

    // The painting and the glints use the same aspect-fill transform, in source pixels.
    static func artwork(in size: CGSize, anchorY: CGFloat) -> CGRect {
        let scale = max(size.width / 851, size.height / 1847)
        let width = 851 * scale, height = 1847 * scale
        return CGRect(x: (size.width - width) * 0.5, y: (size.height - height) * anchorY,
                      width: width, height: height)
    }

    var body: some View {
        if !reduced && scene == .active {
            TimelineView(.animation(minimumInterval: 1.0 / 20)) { time in
                Canvas { context, size in
                    let rect = Self.artwork(in: size, anchorY: anchorY)
                    Self.paint(&context, rect: rect, compact: compact, time: time.date.timeIntervalSinceReferenceDate)
                }
            }
            .onAppear { _ = TianjiBrush.prepared }
        }
    }

    // Golden ridges, one lit window and the two isolated stars in the upper margin.
    private static let lights: [CGPoint] = [
        .init(x: 280, y: 774), .init(x: 340, y: 801), .init(x: 514, y: 1087),
        .init(x: 678, y: 1300), .init(x: 474, y: 1111), .init(x: 781, y: 405),
        .init(x: 72, y: 211)
    ]
    private static let river = Path { p in
        p.move(to: CGPoint(x: 443, y: 1419))
        p.addCurve(to: CGPoint(x: 465, y: 1470), control1: CGPoint(x: 806, y: 1447),
                   control2: CGPoint(x: 463, y: 1442))
        p.addCurve(to: CGPoint(x: 658, y: 1544), control1: CGPoint(x: 455, y: 1490),
                   control2: CGPoint(x: 689, y: 1487))
        p.addCurve(to: CGPoint(x: 194, y: 1693), control1: CGPoint(x: 621, y: 1610),
                   control2: CGPoint(x: 65, y: 1616))
    }

    static func paint(_ context: inout GraphicsContext, rect: CGRect, compact: Bool, time: Double) {
        let scale = rect.width / 851
        guard scale > 0 else { return }
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: scale, y: scale)
        let unit = min(compact ? 0.77 : 1.12, scale * 4) / scale
        let gold = Color(red: 1, green: 0.82, blue: 0.47)
        let blue = Color(red: 0.31, green: 0.87, blue: 1)
        for (i, pt) in lights.enumerated() {
            let wave = 0.5 + 0.5 * cos(time * (1.66 + 0.12 * Double(i)) + Double(i) * 2.45)
            let strength = wave * wave
            let color = i < 5 ? gold : blue
            let r = (i < 5 ? 1.0 : 0.65) * unit * (0.75 + strength)
            let radius = r * 6
            let halo = Path(ellipseIn: CGRect(x: pt.x - radius, y: pt.y - radius,
                                              width: radius * 2, height: radius * 2))
            context.fill(halo, with: .radialGradient(Gradient(colors: [color.opacity(0.57 * strength), .clear]),
                                                     center: pt, startRadius: 0, endRadius: radius))
            context.fill(Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)),
                         with: .color(.white.opacity(0.85 * strength)))
            if i < 5 {
                for j in 0..<3 {
                    let phase = (time * 0.37 + Double(i) * 0.43 + Double(j) / 3).truncatingRemainder(dividingBy: 1)
                    let x = pt.x + 18 * sin(phase * 2.8 + Double(j * 2 + i))
                    let y = pt.y - 5 - phase * 65
                    let d = (1.0 + Double(j) * 0.46) * unit
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: d, height: d)),
                                 with: .color(gold.opacity(0.85 * sin(phase * .pi))))
                }
            }
        }
        for i in 0..<2 {
            let f = (time / 6.2 + 0.5 * Double(i)).truncatingRemainder(dividingBy: 1)
            let stream = river.trimmedPath(from: f, to: min(1, f + 0.14))
            let fade = sin(f * .pi)
            context.stroke(stream, with: .color(blue.opacity(0.18 * fade)),
                           style: .init(lineWidth: 7 * unit, lineCap: .round))
            context.stroke(stream, with: .color(.white.opacity(0.50 * fade)),
                           style: .init(lineWidth: 1.12 * unit, lineCap: .round))
        }
    }
}

extension View {
    /// Apply once to the stationary, full-screen reader, outside the scrolling text.
    func tianjiInkInteraction() -> some View {
        overlay { TianjiTouchInk().allowsHitTesting(false).accessibilityHidden(true) }
    }
}

private struct TianjiTouchInk: UIViewRepresentable {
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduced

    func makeUIView(context: Context) -> InkSurface { InkSurface() }

    func updateUIView(_ view: InkSurface, context: Context) {
        view.active = scene == .active && !reduced
    }

    static func dismantleUIView(_ view: InkSurface, coordinator: ()) { view.active = false }
}

// A passive observer of the nearest hosting controller. It never recognizes,
// delays, cancels or competes with a button, pan, text selection or keyboard.
private final class InkObserver: UIGestureRecognizer {
    weak var surface: InkSurface?
    private weak var tracking: UITouch?

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard tracking == nil, let touch = touches.first, let surface,
              surface.bounds.contains(touch.location(in: surface)) else {
            state = .failed
            return
        }
        tracking = touch
        surface.begin(at: touch.location(in: surface))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if let tracking, let surface, touches.contains(tracking) {
            surface.move(to: tracking.location(in: surface))
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
    override func reset() {
        super.reset()
        tracking = nil
    }
}

private final class InkSurface: UIView {
    private let observer = InkObserver(target: nil, action: nil)
    private var pigment: CGImage?
    private var last = CGPoint.zero
    private var index = 0
    private var marks: [CALayer] = []
    var active = false {
        didSet { if active != oldValue { attach() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        isUserInteractionEnabled = false
        clipsToBounds = true
        observer.surface = self
        observer.cancelsTouchesInView = false
        observer.delaysTouchesBegan = false
        observer.delaysTouchesEnded = false
        observer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
    }

    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        attach()
    }

    private func attach() {
        observer.view?.removeGestureRecognizer(observer)
        guard window != nil, active else {
            for mark in marks {
                mark.removeAllAnimations()
                mark.removeFromSuperlayer()
            }
            marks.removeAll()
            index = 0
            return
        }
        var owner = next
        while let responder = owner {
            if let controller = responder as? UIViewController {
                controller.view.addGestureRecognizer(observer)
                Task { [weak self] in
                    let texture = await TianjiBrush.prepared.value
                    self?.pigment = texture
                }
                return
            }
            owner = responder.next
        }
    }

    func begin(at point: CGPoint) {
        last = point
        // Two brush ends open at different angles; leave a dry seam between them.
        stamp(at: point, angle: -0.38, length: 114, breadth: 78, strength: 0.82, duration: 0.82)
        stamp(at: point, angle: 2.45, length: 82, breadth: 92, strength: 0.60, duration: 0.66)
    }

    func move(to point: CGPoint) {
        guard bounds.contains(point), bounds.contains(last) else { last = point; return }
        let dx = point.x - last.x, dy = point.y - last.y
        let distance = hypot(dx, dy)
        guard distance >= 9 else { return }
        let angle = atan2(dy, dx)
        let middle = CGPoint(x: last.x + dx * 0.5, y: last.y + dy * 0.5)
        last = point
        let spread = min(1, distance / 34)
        let width = 44 - spread * 13 + 5 * sin(CGFloat(index) * 1.7)
        stamp(at: middle, angle: angle, length: 32 + distance * 1.4, breadth: width,
              strength: 0.44 + Float(spread) * 0.25, duration: 0.48)
    }

    // A bounded pool of small texture layers. Each animation ends at zero model
    // opacity on the render server, with no display link, timer or per-frame layout.
    private func stamp(at point: CGPoint, angle: CGFloat, length: CGFloat, breadth: CGFloat,
                       strength: Float, duration: Double) {
        guard let pigment else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let mark: CALayer
        if index == marks.count {
            mark = CALayer()
            mark.contents = pigment
            mark.opacity = 0
            marks.append(mark)
            layer.addSublayer(mark)
        } else {
            mark = marks[index]
        }
        index = (index + 1) % 36
        mark.position = point
        mark.bounds = CGRect(x: 0, y: 0, width: length, height: breadth)
        mark.setAffineTransform(CGAffineTransform(rotationAngle: angle).scaledBy(x: 1, y: index.isMultiple(of: 2) ? -1 : 1))

        let fade = CAKeyframeAnimation(keyPath: "opacity")
        // Keep the type legible while crossing the upper reading area.
        let peak = strength * (point.y < bounds.height * 0.64 ? 0.76 : 1)
        fade.values = [peak * 0.57, peak, peak * 0.38, 0]
        fade.keyTimes = [0, 0.11, 0.52, 1]
        let bleed = CABasicAnimation(keyPath: "bounds.size")
        let tap = duration > 0.5
        bleed.fromValue = CGSize(width: length * (tap ? 0.33 : 0.93), height: breadth * 0.36)
        bleed.toValue = CGSize(width: length * 1.14, height: breadth * 1.48)
        bleed.timingFunction = CAMediaTimingFunction(name: .easeOut)
        let rise = CABasicAnimation(keyPath: "position.y")
        rise.fromValue = point.y
        rise.toValue = point.y - (tap ? 15 : 8)
        let group = CAAnimationGroup()
        let changes = [fade, bleed, rise]
        for change in changes { change.duration = duration }
        group.animations = changes
        group.duration = duration
        mark.add(group, forKey: "ink")
    }
}

private enum TianjiBrush {
    // Start on the first visible card. Never wait synchronously in a touch handler.
    static let prepared = Task.detached(priority: .userInitiated) { makeImpression() }

    // One translucent pigment impression. Turbulence bends both the wet edge and
    // the dry blue fibres; the tiny warm inclusions separate as the ink spreads.
    static func makeImpression() -> CGImage {
        let w = 216, h = 128
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                          bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let data = c.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
        var seed: UInt32 = 5516
        func random() -> Double {
            seed = 1664525 &* seed &+ 1013904223
            return Double(seed) / 4294967296
        }
        let values = (0..<1024).map { _ in random() * 2 - 1 }
        func noise(_ x: Double, _ y: Double) -> Double {
            let i = floor(x), j = floor(y)
            let dx = x - i, dy = y - j
            let a = dx * dx * (3 - 2 * dx), b = dy * dy * (3 - 2 * dy)
            let k = (Int(i) + Int(j) * 37) & 1023
            let lo = values[k] * (1 - a) + values[(k + 1) & 1023] * a
            let hi = values[(k + 37) & 1023] * (1 - a) + values[(k + 38) & 1023] * a
            return lo * (1 - b) + hi * b
        }
        for j in 0..<h {
            for i in 0..<w {
                let x = Double(i) * 2 / Double(w) - 1, y = Double(j) * 2 / Double(h) - 1
                let flow = y + 0.095 * sin(5 * x) + 0.055 * noise(x * 5, y * 2)
                let warp = noise(x * 4, flow * 4) + 0.43 * noise(x * 11, flow * 8)
                let vein = flow + 0.115 * warp
                let fiber = noise(x * 5, vein * 38) + 0.38 * noise(x * 12, vein * 88)
                let edge = 1 - x * x - 1.28 * y * y
                let pool = max(0, min(1, 1.4 * edge - 0.3 + 0.40 * warp))
                let silk = max(0, 1 - abs(vein * 3.7)) * max(0, 0.7 + fiber)
                let lit = min(1, silk + 0.13 + 0.32 * pool)
                let mist = 0.18 * max(0, edge) + pool * (0.27 + 0.13 * warp + 0.09 * fiber)
                let alpha = min(1, max(0, edge * 5)) * min(1, max(0, mist + 0.53 * silk))
                let k = (j * w + i) * 4
                data[k] = UInt8((5 + 53 * lit) * alpha)
                data[k + 1] = UInt8((76 + 146 * lit) * alpha)
                data[k + 2] = UInt8(255 * alpha)
                data[k + 3] = UInt8(255 * alpha)
            }
        }
        for n in 0..<21 {
            let x = 24 + random() * 162
            let y = (n % 2 == 0 ? 34 : 91) + random() * 24 - 12
            let r = n < 3 ? 2.7 : 0.65 + random()
            c.setFillColor(red: 1, green: 0.84, blue: 0.50, alpha: 0.56 + random() * 0.44)
            c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }
        return c.makeImage()!
    }
}
