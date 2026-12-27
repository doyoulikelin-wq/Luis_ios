import SwiftUI
import UIKit

private struct InkExcludedAreas: PreferenceKey {
    static var defaultValue: [Anchor<CGRect>] { [] }
    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    func guiguiPageSwipeExcluded(_ excluded: Bool = true) -> some View {
        anchorPreference(key: InkExcludedAreas.self, value: .bounds) { excluded ? [$0] : [] }
    }
}

struct GuiguiInkPager<Pulse: View, Renli: View, Pair: View>: View {
    @Binding private var selection: GuiguiHomePage
    private let enabled: Bool
    private let pulse: Pulse
    private let renli: Renli
    private let pair: Pair

    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @State private var drag: GuiguiInkTravel?
    @State private var brushes: GuiguiInkBrushes?
    @State private var pulseMounted = false

    init(selection: Binding<GuiguiHomePage>, enabled: Bool,
         @ViewBuilder pulse: () -> Pulse, @ViewBuilder renli: () -> Renli,
         @ViewBuilder pair: () -> Pair) {
        _selection = selection
        self.enabled = enabled
        self.pulse = pulse()
        self.renli = renli()
        self.pair = pair()
    }

    private var interactive: Bool { enabled && phase == .active }

    var body: some View {
        GeometryReader { geo in
            let motion = interactive && !reduced && drag?.origin == selection ? drag : nil
            let position = motion?.position ?? CGFloat(selection.rawValue)
            ZStack {
                // A direct link or an early drag can beat the initial warm-up.
                // Retain the same sky on return. The parent owns profile identity.
                if pulseMounted || position < 1 {
                    page(pulse, .pulse, position, geo.size)
                        .onAppear { pulseMounted = true }
                }
                page(renli, .renli, position, geo.size)
                page(pair, .pair, position, geo.size)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .overlay {
                if let motion, let brushes, motion.offset != 0 {
                    let dark = scheme == .dark
                    Canvas { context, size in
                        brushes.draw(in: context, size: size, travel: motion, dark: dark)
                    }
                    .ignoresSafeArea(.container)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.identity)
                }
            }
            .overlayPreferenceValue(InkExcludedAreas.self) { anchors in
                GeometryReader { bounds in
                    InkPanReader(page: selection, enabled: interactive, reduced: reduced,
                                 excluded: anchors.map { bounds[$0] }) { frame, landing in
                        drag = frame
                        if let landing, selection != landing { selection = landing }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
        }
        .onChange(of: selection) { drag = nil }
        .onChange(of: interactive) { drag = nil }
        .onChange(of: reduced) { drag = nil }
        .onDisappear { drag = nil }
        .accessibilityScrollAction { edge in
            guard interactive, drag == nil else { return }
            switch edge {
            case .leading: selection = GuiguiHomePage(rawValue: selection.rawValue - 1) ?? selection
            case .trailing: selection = GuiguiHomePage(rawValue: selection.rawValue + 1) ?? selection
            default: break
            }
        }
        .task(id: phase) {
            guard phase == .active, !pulseMounted else { return }
            // Give the initial home layout a head start before WebKit is attached.
            try? await Task.sleep(for: .milliseconds(50))
            if !Task.isCancelled { pulseMounted = true }
        }
        .task(id: reduced) {
            guard !reduced, brushes == nil else { return }
            let prepared = await Task.detached(priority: .userInitiated) { GuiguiInkBrushes.shared }.value
            if !Task.isCancelled { brushes = prepared }
        }
    }

    private func page<Content: View>(_ content: Content, _ id: GuiguiHomePage,
                                     _ position: CGFloat, _ size: CGSize) -> some View {
        let distance = CGFloat(id.rawValue) - position
        return content
            .frame(width: size.width, height: size.height)
            .offset(x: distance * size.width)
            .opacity(abs(distance) < 1 ? 1 : 0)
            .allowsHitTesting(selection == id && drag == nil)
            .accessibilityHidden(selection != id)
            .transformPreference(InkExcludedAreas.self) { areas in
                if selection != id { areas.removeAll() }
            }
            .transition(.identity)
    }
}

// Observe the hosting controller's touches without putting a hit-test shield
// over buttons, scroll views, or the character. No window-wide recognizer.
private struct InkPanReader: UIViewRepresentable {
    let page: GuiguiHomePage
    let enabled: Bool
    let reduced: Bool
    let excluded: [CGRect]
    let update: (GuiguiInkTravel?, GuiguiHomePage?) -> Void

    func makeUIView(context: Context) -> InkPanView { InkPanView() }

    func updateUIView(_ view: InkPanView, context: Context) {
        view.configure(self)
    }

    static func dismantleUIView(_ view: InkPanView, coordinator: ()) {
        view.detach()
    }
}

private final class InkPanView: UIView, UIGestureRecognizerDelegate {
    private let pan = UIPanGestureRecognizer()
    private var reader: InkPanReader?
    private var start: GuiguiInkTravel?
    private var current: GuiguiInkTravel?
    private var settling: (from: GuiguiInkTravel, to: GuiguiHomePage, time: CFTimeInterval)?
    private var displayLink: CADisplayLink?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        pan.addTarget(self, action: #selector(handlePan))
    }

    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { detach(); return }
        var owner = next
        while let responder = owner {
            if let controller = responder as? UIViewController {
                controller.view.addGestureRecognizer(pan)
                return
            }
            owner = responder.next
        }
    }

    func configure(_ value: InkPanReader) {
        if reader?.page != value.page || reader?.enabled != value.enabled || reader?.reduced != value.reduced {
            reset()
        }
        reader = value
        pan.isEnabled = value.enabled
    }

    func detach() {
        reset()
        pan.view?.removeGestureRecognizer(pan)
    }

    private func reset() {
        displayLink?.invalidate()
        displayLink = nil
        settling = nil
        start = nil
        current = nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let point = touch.location(in: self)
        guard let reader, reader.enabled, bounds.contains(point),
              !reader.excluded.contains(where: { $0.contains(point) }) else { return false }
        var hit = touch.view
        while let view = hit, view !== pan.view {
            if view is UIControl || view is UITextView { return false }
            if let scroll = view as? UIScrollView, scroll.isScrollEnabled,
               scroll.alwaysBounceHorizontal || scroll.contentSize.width > scroll.bounds.width + 1 {
                return false
            }
            hit = view.superview
        }
        return true
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard bounds.width > 0, bounds.height > 0, let reader, reader.enabled else { return false }
        let delta = pan.translation(in: self)
        guard GuiguiInkTravel.isHorizontal(delta) else { return false }
        if settling != nil { return true }
        return delta.x > 0 ? reader.page != .pulse : reader.page != .pair
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        guard let scroll = other.view as? UIScrollView else { return false }
        return other === scroll.panGestureRecognizer
    }

    @objc private func handlePan() {
        guard let reader, reader.enabled, bounds.width > 0 else { return }
        let delta = pan.translation(in: self)
        if pan.state == .began {
            let height = (pan.location(in: self).y - delta.y) / bounds.height
            let anchor = current ?? GuiguiInkTravel(origin: reader.page, height: height)
            reset()
            start = anchor
        }
        guard let start else { return }
        let travel = start.moved(by: delta.x / bounds.width)
        switch pan.state {
        case .began, .changed:
            current = travel
            if !reader.reduced { reader.update(travel, nil) }
        case .ended, .cancelled, .failed:
            self.start = nil
            let cancelled = pan.state != .ended
            let from = cancelled ? current ?? start : travel
            let target = from.destination(speed: pan.velocity(in: self).x / bounds.width, cancelled: cancelled)
            guard !reader.reduced, abs(from.distance(to: target)) > 0.001 else {
                finish(target)
                return
            }
            current = from
            settling = (from, target, CACurrentMediaTime())
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            displayLink = link
            link.add(to: .main, forMode: .common)
        default: break
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let settling, link === displayLink else { return }
        let duration = 0.155 + 0.095 * abs(settling.from.distance(to: settling.to))
        let fraction = (link.targetTimestamp - settling.time) / duration
        if fraction >= 1 {
            finish(settling.to)
        } else {
            let frame = settling.from.settling(to: settling.to, fraction: fraction)
            current = frame
            reader?.update(frame, nil)
        }
    }

    private func finish(_ target: GuiguiHomePage) {
        reset()
        reader?.update(nil, target)
    }
}
