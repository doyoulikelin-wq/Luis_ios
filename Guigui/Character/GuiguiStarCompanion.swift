import SwiftUI

extension GuiguiAction {
    // Inclusive, zero-based frame numbers from the authored 24 fps clips.
    private var starFrames: [Int] {
        switch self {
        case .idle: return Array(0...120)
        case .look: return Array(18...138)
        case .wave: return Array(12...118)
        case .fan, .thinking, .recording: return Array(24...144)
        case .run: return Array(44...96)
        case .knock: return Array(22...118)
        // The recovery of #48 and the feet-down ending of #76 keep the footer still.
        case .land: return Array(198...204)
        case .celebrate: return Array(86...110)
        // Match the feet in #110 to one rise and fall, skipping the long hover.
        case .air: return [18, 22, 23, 25, 28, 32, 34, 187, 191, 197, 202, 206, 216]
        }
    }

    func samples(right _: Bool, reduced: Bool) -> (indices: [Int], period: Duration) {
        let frames = starFrames
        if reduced { return ([frames[frames.count / 2]], .milliseconds(850)) }
        return (frames, self == .air ? .milliseconds(30) : .seconds(1.0 / 24))
    }

    fileprivate static func response(to topic: String) -> Self {
        if topic == "心境安顿" || topic.contains("调养") { return .fan }
        if topic == "人际往来" || topic.contains("避忌") { return .knock }
        if topic == "择日择时" || topic == "穿搭器物" || topic.contains("情缘") || topic.contains("考运") {
            return .celebrate
        }
        if topic == "星图观象" || topic == "出行迁徙" { return .look }
        if topic == "日常闲叙" { return .wave }
        return .recording
    }
}

struct StarHop {
    // Let the card decelerate first. The apex follows the 0.32 s page spring.
    static let preparation: Duration = .milliseconds(180)
    let rise: CGFloat

    init(progress: CGFloat) {
        rise = sin(.pi * min(progress, 1 - progress))
    }

    // In the 384 px artwork the shoes already lift 42 px. Move the whole
    // sprite another 18 px, keeping the original 7 px inset at touchdown.
    private var extraLift: CGFloat { 18 * rise }
    var imageY: CGFloat { 7 - extraLift }
    var arcLift: CGFloat { 42 * rise + extraLift }
}

struct StarCue: Equatable {
    let step: Int
    let landing: Int
    let taps: Int
    let thinking: Bool
    let moving: Bool
    let keyboard: Bool
    let reduced: Bool
    let active: Bool
    var userSelected: Bool = false
}

struct StarPlayback {
    private(set) var settled: StarCue?
    private(set) var facingRight = false
    private var latest: StarCue?
    var flight: StarCue?
    var taskCue: StarCue? { flight ?? latest }

    // A first token or a completed answer can arrive before #110 touches down.
    // Keep the task identity through that flight, but let interaction interrupt it.
    mutating func receive(_ cue: StarCue) {
        latest = cue
        if let flight, cue.step != flight.step || cue.taps != flight.taps ||
            cue.moving || cue.keyboard || cue.reduced || !cue.active {
            self.flight = nil
        }
    }

    // Initial placement, paging and new questions change the index too.
    // Only a confirmed user selection gets both the short delay and the hop.
    func shouldJump(to cue: StarCue) -> Bool {
        guard let settled, settled.active else { return false }
        return cue.active && cue.userSelected && cue.step != settled.step && cue.taps == settled.taps
            && !cue.moving && !cue.keyboard && !cue.reduced
    }

    // Only the final action loops. Keep the previous stop during a scrub so
    // crossing several indices in one gesture produces one jump on release.
    mutating func sequence(for cue: StarCue, topic: String) -> [GuiguiAction] {
        // Resume at the current position without replaying the entrance.
        guard cue.active else { settled = cue; return [] }
        if settled?.active == false { settled = cue }
        if cue.moving {
            if settled == nil { settled = cue }
            return cue.reduced || cue.keyboard ? [.idle] : [.land]
        }
        let previous = settled ?? cue
        let jump = shouldJump(to: cue)
        settled = cue
        let rest: GuiguiAction = cue.thinking ? .thinking : (cue.keyboard ? .look : .idle)
        if cue.taps != previous.taps { return [.wave, rest] }
        if cue.keyboard || cue.reduced { return [rest] }
        if jump {
            facingRight = cue.step > previous.step
            return [.air, rest]
        }
        // Only a finished answer gets a themed reaction. Reading an old card
        // should not replay that answer's entire routine after every jump.
        if cue.step == previous.step && cue.landing != previous.landing {
            return [.land, .response(to: topic), rest]
        }
        return [rest]
    }
}

struct GuiguiStarCompanion: View {
    let topic: String
    let thinking: Bool
    let keyboard: Bool
    let moving: Bool
    let step: Int
    let landing: Int
    var trackPosition: CGFloat? = nil
    var userSelected: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    @State private var decoder = FrameDecoder()
    @State private var taps = 0
    @State private var playback = StarPlayback()
    @State private var frame: Sprite?

    private struct Sprite {
        let image: CGImage
        let action: GuiguiAction
        let progress: CGFloat
    }

    var body: some View {
        // Fractional changes only tilt the arc. Keep the decoder on one pose
        // while a finger crosses a whole page of timeline dots.
        let origin = playback.settled?.step ?? step
        let cue = StarCue(step: moving ? origin : step, landing: landing, taps: taps,
                          thinking: !moving && thinking, moving: moving, keyboard: keyboard,
                          reduced: reduceMotion, active: enabled && scene == .active,
                          userSelected: !moving && userSelected)
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let delta = (trackPosition ?? CGFloat(step)) - CGFloat(origin)
            let tracking = moving && !keyboard && !reduceMotion
            let air = frame?.action == .air && playback.flight?.step == step &&
                playback.flight?.taps == taps && cue.active && !moving && !keyboard && !reduceMotion
            let hop = StarHop(progress: air ? (frame?.progress ?? 0) : 0)
            let rise = hop.rise
            let tilt = tracking ? delta / (1 + abs(delta)) : (playback.facingRight ? rise : -rise) * 0.5
            // Hold the grounded last pose while the next clip decodes.
            let image = frame?.action == .air && !air && frame?.progress != 1 ? nil : frame?.image
            ZStack(alignment: .bottom) {
                Ellipse()
                    .fill((colorScheme == .dark ? Color.white : .black).opacity(0.16 - 0.09 * Double(rise)))
                    .frame(width: side * (0.40 - 0.08 * rise), height: side * 0.055)
                    .blur(radius: side * 0.015)
                portrait(image ?? Self.poster, side: side, tilt: tilt, tracking: tracking, hop: hop)
            }
            .frame(width: side, height: side, alignment: .bottom)
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .overlay {
            // A preloaded pose must not create a second interactive character in Renli.
            if enabled {
                Color.clear
                    .contentShape(Circle())
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.35, maximumDistance: 9)
                            .exclusively(before: TapGesture())
                            .onEnded { if case .second = $0 { wave() } }
                    )
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("guigui.character")
                    .accessibilityLabel("经典角色")
                    .accessibilityValue(frame?.action == .wave ? "正在挥手" : (thinking ? "正在思考" : ""))
                    .accessibilityHint("轻点让角色挥手")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { wave() }
            }
        }
        .onReceive(GuiguiActionPack.shared.$isInstalled) { installed in
            if !installed, frame?.action == .knock { frame = nil }
        }
        .onChange(of: cue, initial: true) { _, next in playback.receive(next) }
        .onDisappear { playback.flight = nil }
        .task(id: playback.taskCue) { [request = playback.taskCue] in
            if let request { await play(request) }
        }
    }

    private static let poster = Bundle.main.url(forResource: "poster", withExtension: "png",
                                                 subdirectory: "GuiguiCharacterAssets")
        .flatMap { UIImage(contentsOfFile: $0.path)?.cgImage }

    private func wave() {
        guard !moving else { return }
        GuiguiUsage.shared.record("character.tap")
        taps += 1
    }

    // Keep the full-width sprite and the rotating arc inside a single square
    // drawing surface. Transparent artwork must not enlarge the button's AX frame.
    private func portrait(_ image: CGImage?, side: CGFloat, tilt: CGFloat, tracking: Bool, hop: StarHop) -> some View {
        let dark = colorScheme == .dark
        let silver = dark ? Color(red: 0.84, green: 0.90, blue: 1)
                          : Color(red: 0.33, green: 0.39, blue: 0.49)
        return Canvas { context, size in
            let s = size.width
            context.clip(to: Path(CGRect(origin: .zero, size: size)))
            let center = CGPoint(x: s * 0.91, y: s * 0.46)
            // During flight rotate around the glint so direction cannot add
            // or subtract height from its path relative to the shoulder.
            let pivot = tracking ? CGPoint(x: s / 2, y: s / 2) : center
            let arcOffset = tracking ? s * 0.025 : -s * hop.arcLift / 384
            var orbit = context
            orbit.translateBy(x: pivot.x, y: pivot.y + arcOffset)
            orbit.rotate(by: .degrees(Double(tilt * 13)))
            orbit.translateBy(x: -pivot.x, y: -pivot.y)
            var arc = Path()
            arc.move(to: CGPoint(x: s * 0.20, y: s * 0.76))
            arc.addCurve(to: center,
                         control1: CGPoint(x: -s * 0.36, y: s * 0.66),
                         control2: CGPoint(x: s * 0.81, y: s * 0.28))
            arc.addQuadCurve(to: CGPoint(x: s * 0.78, y: s * 0.62),
                             control: CGPoint(x: s * 0.96, y: s * 0.53))
            let gradient = Gradient(colors: [silver.opacity(0.88), silver.opacity(0.28), silver])
            orbit.stroke(arc, with: .linearGradient(gradient, startPoint: .zero,
                         endPoint: CGPoint(x: s, y: 0)), lineWidth: max(0.8, s * 0.013))
            let r = max(2.1, s * 0.048)
            var star = Path()
            star.move(to: CGPoint(x: center.x, y: center.y - r))
            star.addQuadCurve(to: CGPoint(x: center.x + r, y: center.y), control: center)
            star.addQuadCurve(to: CGPoint(x: center.x, y: center.y + r), control: center)
            star.addQuadCurve(to: CGPoint(x: center.x - r, y: center.y), control: center)
            star.addQuadCurve(to: CGPoint(x: center.x, y: center.y - r), control: center)
            orbit.fill(star, with: .color(silver))

            guard let image else { return }
            // Scale uniformly by height and keep the 7 px foot inset of the 384 px clips.
            let scale = s / CGFloat(image.height)
            let width = CGFloat(image.width) * scale
            let rect = CGRect(x: (s - width) / 2, y: hop.imageY * scale, width: width, height: s)
            context.draw(Image(decorative: image, scale: 1), in: rect)
        }
        .frame(width: side, height: side)
    }

    private func play(_ cue: StarCue) async {
        // A new drag or tap cancels this short preparation before the
        // destination is committed. Text and selection never wait for it.
        if playback.shouldJump(to: cue) {
            try? await Task.sleep(for: StarHop.preparation)
        }
        guard !Task.isCancelled, playback.taskCue == cue else { return }
        let actions = playback.sequence(for: cue, topic: topic)
        let pack = GuiguiActionPack.shared
        // Warm only the first pose while the empty stage is covered. Never
        // advance the hidden animation or replace a pose when resuming.
        if actions.isEmpty {
            if !enabled, frame == nil,
               let url = pack.clipURL(GuiguiAction.idle.rawValue),
               let image = await decoder.image(url, at: 0), !Task.isCancelled {
                frame = Sprite(image: image, action: .idle, progress: 0)
            }
            return
        }
        let right = playback.facingRight
        let clock = ContinuousClock()
        var deadline = clock.now
        func render(_ action: GuiguiAction, last: Bool) async -> Bool {
            guard let url = pack.clipURL(action.rawValue) else { return false }
            let still = cue.reduced || cue.moving || cue.keyboard
            let (indices, period) = action.samples(right: right, reduced: still)
            repeat {
                for (tick, index) in indices.enumerated() {
                    guard !Task.isCancelled, let image = await decoder.image(url, at: index),
                          !Task.isCancelled, action != .knock || pack.isInstalled else { return false }
                    let progress = CGFloat(tick) / CGFloat(max(1, indices.count - 1))
                    frame = Sprite(image: image, action: action, progress: progress)
                    if still && last { return true }
                    deadline = max(deadline + period, clock.now)
                    do { try await clock.sleep(until: deadline) } catch { return false }
                }
            } while last
            return true
        }

        for (position, action) in actions.enumerated() {
            let last = position == actions.count - 1
            if action == .air { playback.flight = cue }
            // Resolve each clip at playback time. A replacement owns its frame
            // interval, pose and accessibility feedback, including in reduced motion.
            var candidate: GuiguiAction? = action.resolved(packInstalled: pack.isInstalled)
            while let current = candidate {
                if await render(current, last: last) { break }
                guard !Task.isCancelled else { return }
                candidate = current.fallback ?? (last && current != .idle ? .idle : nil)
            }
            if action == .air {
                playback.flight = nil
                if playback.taskCue != cue { return }
            }
        }
    }
}
