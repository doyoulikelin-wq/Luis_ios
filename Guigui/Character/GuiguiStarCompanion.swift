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
        case .land: return Array(58...66) + Array(185...203)
        case .celebrate: return Array(22...124)
        case .air: return Array(36...108)
        }
    }

    func samples(right: Bool, reduced: Bool) -> (indices: [Int], period: Duration) {
        let frames = starFrames
        if reduced { return ([frames[frames.count / 2]], .milliseconds(850)) }
        guard self == .air else { return (frames, .seconds(1.0 / 24)) }
        // Cover both ends of the suspended pose in the track's short flight.
        let flight = right ? 0.44 : 0.35
        let count = Int((flight * 24).rounded())
        let indices = (0..<count).map { frames[$0 * (frames.count - 1) / (count - 1)] }
        return (indices, .seconds(flight / Double(count)))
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

struct StarCue: Equatable {
    let step: Int
    let landing: Int
    let taps: Int
    let thinking: Bool
    let moving: Bool
    let keyboard: Bool
    let reduced: Bool
    let active: Bool
}

struct StarPlayback {
    private var settled: StarCue?
    private(set) var facingRight = false
    private var latest: StarCue?
    var flight: StarCue?
    var taskCue: StarCue? { flight ?? latest }

    // A first token or a completed answer can arrive before #110 touches down.
    // Keep the task identity through that flight, but let interaction interrupt it.
    mutating func receive(_ cue: StarCue) {
        latest = cue
        if let flight, cue.step != flight.step || cue.taps != flight.taps ||
            cue.moving || cue.reduced || !cue.active {
            self.flight = nil
        }
    }

    // Only the final action loops. Keep the previous stop during a scrub so
    // crossing several indices in one gesture produces one jump on release.
    mutating func sequence(for cue: StarCue, topic: String) -> [GuiguiAction] {
        // The first pending question creates a new orbit. Resume an existing
        // orbit at its current position without replaying the entrance.
        guard cue.active else { settled = cue; return [] }
        if settled?.active == false { settled = cue }
        let firstQuestion = settled == nil && cue.step == 0 && cue.thinking
        let previous = settled ?? cue
        let changed = firstQuestion || cue.step != previous.step
        if changed { facingRight = firstQuestion || cue.step > previous.step }
        if cue.moving && !cue.reduced {
            if settled == nil { settled = cue }
            return [.run]
        }
        settled = cue

        let answered = cue.landing != previous.landing
        let tapped = cue.taps != previous.taps
        if cue.reduced {
            let rest: GuiguiAction = cue.thinking ? .thinking : (cue.keyboard ? .look : .idle)
            if tapped { return [.wave, rest] }
            if rest != .idle { return [rest] }
            return changed || answered ? [.response(to: topic)] : [.idle]
        }

        var actions: [GuiguiAction] = changed ? [.air] : []
        if tapped {
            actions.append(.wave)
        } else if answered || (changed && !cue.thinking) {
            actions += [.land, .response(to: topic)]
        }
        if cue.thinking { return actions + [.thinking] }
        if !cue.keyboard { return actions + [.idle] }
        if actions.last != .look { actions.append(.look) }
        return actions + [.recording]
    }
}

struct GuiguiStarCompanion: View {
    let topic: String
    let thinking: Bool
    let keyboard: Bool
    let moving: Bool
    let step: Int
    let landing: Int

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
        let right: Bool
    }

    var body: some View {
        let cue = StarCue(step: step, landing: landing, taps: taps, thinking: thinking,
                          moving: moving, keyboard: keyboard, reduced: reduceMotion, active: enabled && scene == .active)
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            Color.clear.overlay(alignment: .bottom) {
                if let frame {
                    if !reduceMotion && (frame.action == .land || frame.action == .wave) {
                        let t = frame.progress * (frame.action == .land ? 2 : 8)
                        if t < 1 { stardust(t).allowsHitTesting(false) }
                    }
                    sprite(frame, side: side)
                        .id(frame.action)
                        .transition(reduceMotion ? .opacity : .identity)
                        .allowsHitTesting(false)
                } else if let poster = Self.poster {
                    Image(decorative: poster, scale: 1).resizable()
                        .frame(width: side * 672 / 384, height: side)
                        .offset(y: side * 9 / 384).allowsHitTesting(false)
                }
            }
            .animation(reduceMotion ? .easeInOut(duration: 0.16) : nil, value: frame?.action)
        }
        .overlay {
            // A preloaded pose must not create a second interactive character in Renli.
            if enabled {
                Color.clear
                    .contentShape(Circle())
                    .simultaneousGesture(TapGesture().onEnded { wave() })
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("guigui.character")
                    .accessibilityLabel("癸癸")
                    .accessibilityValue(frame?.action == .wave ? "正在挥手" : (thinking ? "正在思考" : ""))
                    .accessibilityHint("轻点和癸癸互动")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { wave() }
            }
        }
        .onReceive(GuiguiActionPack.shared.$isInstalled) { installed in
            // Reduced Motion may have finished its task with a single downloaded pose.
            if !installed, frame?.action == .knock { frame = nil }
        }
        .onChange(of: cue, initial: true) { _, next in playback.receive(next) }
        .task(id: playback.taskCue) { [request = playback.taskCue] in
            if let request { await play(request) }
        }
    }

    private static let poster = Bundle.main.url(forResource: "poster", withExtension: "png",
                                                 subdirectory: "GuiguiCharacterAssets")
        .flatMap { UIImage(contentsOfFile: $0.path)?.cgImage }

    private func wave() {
        GuiguiUsage.shared.record("character.tap")
        taps += 1
    }

    private func stardust(_ t: CGFloat) -> some View {
        Canvas { context, size in
            let radius = size.width * (0.12 + 0.37 * t)
            let silver = GraphicsContext.Shading.color(.white.opacity(0.75 * (1 - t)))
            let ring = CGRect(x: size.width / 2 - radius, y: size.height - radius / 8,
                              width: 2 * radius, height: radius / 4)
            context.stroke(Path(ellipseIn: ring), with: silver, lineWidth: 0.8)
            for i in 0..<9 {
                let angle = CGFloat(i) * .pi / 8
                let x = size.width / 2 + cos(angle) * radius
                let y = size.height - sin(angle) * radius * (i.isMultiple(of: 2) ? 0.8 : 0.5)
                context.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: silver)
            }
        }
    }

    private func sprite(_ frame: Sprite, side: CGFloat) -> some View {
        let airborne = frame.action == .air
        let u = frame.progress
        let zoom = airborne && frame.right ? 0.66 + 0.34 * u : 1
        let lift: CGFloat = keyboard ? 0.2 : (frame.right ? 0.48 : 0.35)
        let height = airborne ? 4 * u * (1 - u) * lift : 0
        let mirror: CGFloat = frame.action == .run && frame.right ? -1 : 1
        // Full canvas, including wide props. Feet rest at y≈375; the suspended
        // pose already has 54 px of transparent space beneath it.
        let footInset: CGFloat = airborne ? 54 : 9
        return Image(decorative: frame.image, scale: 1)
            .resizable()
            .frame(width: side * 672 / 384, height: side)
            .offset(y: side * footInset / 384)
            .scaleEffect(x: mirror * zoom, y: zoom, anchor: .bottom)
            .offset(y: -side * height)
    }

    private func play(_ cue: StarCue) async {
        guard !Task.isCancelled, playback.taskCue == cue else { return }
        let actions = playback.sequence(for: cue, topic: topic)
        let pack = GuiguiActionPack.shared
        // Warm only the first pose while the empty stage is covered. Never
        // advance the hidden animation or replace a pose when resuming.
        if actions.isEmpty {
            if !enabled, frame == nil,
               let url = pack.clipURL(GuiguiAction.idle.rawValue),
               let image = await decoder.image(url, at: 0), !Task.isCancelled {
                frame = Sprite(image: image, action: .idle, progress: 0, right: false)
            }
            return
        }
        let right = playback.facingRight
        let clock = ContinuousClock()
        var deadline = clock.now
        func render(_ action: GuiguiAction, last: Bool) async -> Bool {
            guard let url = pack.clipURL(action.rawValue) else { return false }
            let (indices, period) = action.samples(right: right, reduced: cue.reduced)
            repeat {
                for (tick, index) in indices.enumerated() {
                    guard !Task.isCancelled, let image = await decoder.image(url, at: index),
                          !Task.isCancelled, action != .knock || pack.isInstalled else { return false }
                    let progress = CGFloat(tick) / CGFloat(max(1, indices.count - 1))
                    frame = Sprite(image: image, action: action, progress: progress, right: right)
                    if cue.reduced && last { return true }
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
