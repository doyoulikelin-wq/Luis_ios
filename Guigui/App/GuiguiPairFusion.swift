import SwiftUI

// One clock for the full-screen ink and both portraits in the scrollable reading.
@Observable final class PairFusionScene {
    var playback = PairFusionPlayback()
    var bounds: CGRect = .zero
}

struct GuiguiPairFusion: View {
    let first: GuiguiPairPerson
    let second: GuiguiPairPerson
    let flight: PairFusionScene
    let onComplete: () -> Void

    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let duration: Duration = reduceMotion ? .milliseconds(330) : .milliseconds(2600)
        let period = scene == .active ? duration : .zero
        let pillars = [first.pillars, second.pillars]
        let dark = scheme == .dark
        let reduced = reduceMotion
        GeometryReader { geometry in
            let font = GuiguiType.fixed(min(35, geometry.size.width * 0.0825, geometry.size.height * 0.04), emphasis: true)
            let frame = PairFusionFrame(size: geometry.size, dark: dark)
            TimelineView(.animation(minimumInterval: 1.0 / (reduced ? 30 : 60), paused: !flight.playback.running)) { _ in
                let progress = flight.playback.progress(at: .now)
                Canvas { context, _ in
                    frame.draw(in: &context, progress: progress, reduced: reduced, pillars: pillars, font: font)
                }
            }
        }
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { flight.bounds = $0 }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: period) {
            guard let remaining = flight.playback.schedule(period, at: .now) else { return }
            do {
                try await Task.sleep(for: remaining)
            } catch { return }
            guard !Task.isCancelled, flight.playback.finish() else { return }
            onComplete()
        }
        .onDisappear { flight.playback.cancel() }
    }
}

// A paused scene keeps its position. Dismissing the overlay retires this run.
struct PairFusionPlayback {
    private var start: ContinuousClock.Instant?
    private var period: Duration = .zero
    private var fraction = 0.0
    private var ended = false

    var running: Bool { start != nil }

    func progress(at now: ContinuousClock.Instant) -> Double {
        guard let start else { return fraction }
        return min(1, fraction + start.duration(to: now) / period)
    }

    mutating func schedule(_ duration: Duration, at now: ContinuousClock.Instant) -> Duration? {
        guard !ended else { return nil }
        fraction = progress(at: now)
        period = duration
        start = duration > .zero ? now : nil
        return running ? duration * (1 - fraction) : nil
    }

    mutating func cancel() {
        start = nil
        ended = true
        fraction = 1
    }

    mutating func finish() -> Bool {
        guard running else { return false }
        cancel()
        return true
    }
}

// All grains in the same ink and density share one draw call.
private struct InkGrains {
    struct Seed {
        let angle, phase, noise, size, drift: Double
        let gold: Bool
    }

    static let count = 1800
    static let seeds: [Seed] = {
        var state: UInt32 = 1717
        func random() -> Double {
            state = 1664525 &* state &+ 1013904223
            return Double(state) / 4294967296
        }
        return (0..<(count * 2)).map { i in
            let angle = (Double(i) * 0.618033989).truncatingRemainder(dividingBy: 1) * 2 * Double.pi
            let spread = 0.013 + 0.11 * pow(random(), 4)
            return Seed(angle: angle, phase: random() * 2 * .pi, noise: (2 * random() - 1) * spread,
                        size: 0.55 + random() * 0.76, drift: random(), gold: random() < 0.04)
        }
    }()

    static let day = [Color(red: 0.04, green: 0.25, blue: 0.21),
                      Color(red: 0.24, green: 0.24, blue: 0.26),
                      Color(red: 0.67, green: 0.44, blue: 0.17)]
    static let night = [Color(red: 0.63, green: 0.89, blue: 0.86),
                        Color(red: 0.85, green: 0.87, blue: 0.96),
                        Color(red: 1, green: 0.82, blue: 0.53)]

    private var paths = Array(repeating: Path(), count: 3 * 8)

    mutating func add(x: Double, y: Double, diameter: Double, opacity: Double, tone: Int) {
        guard opacity > 0.025 else { return }
        let bin = tone * 8 + min(7, Int(opacity * 8))
        let r = diameter / 2
        paths[bin].addEllipse(in: CGRect(x: x - r, y: y - r, width: diameter, height: diameter))
    }

    func paint(in context: inout GraphicsContext, dark: Bool) {
        let palette = dark ? Self.night : Self.day
        var ink = context
        if dark { ink.blendMode = .plusLighter }
        for (index, path) in paths.enumerated() where !path.isEmpty {
            let opacity = (Double(index % 8) + 0.5) / 8
            ink.fill(path, with: .color(palette[index / 8].opacity(opacity)))
        }
    }
}

struct PairFusionFrame {
    let size: CGSize
    let dark: Bool

    private var unit: Double { min(size.width / 412, size.height / 802) }
    private var palette: [Color] { dark ? InkGrains.night : InkGrains.day }

    private func ease(_ a: Double, _ b: Double, _ t: Double) -> Double {
        let k = max(0, min(1, (t - a) / (b - a)))
        return k * k * (3 - 2 * k)
    }

    struct Pose {
        let center: CGPoint
        let scale, tilt, opacity: Double
    }

    func pose(for seat: PairSeat, progress p: Double, landing: CGRect) -> Pose {
        if p >= 0.985 {
            return Pose(center: CGPoint(x: landing.midX, y: landing.midY), scale: 1, tilt: 0, opacity: 1)
        }
        let side: Double = seat == .upper ? 1 : -1
        let mid = size.width / 2
        let offset = abs(landing.midX - mid)
        let scale = min(1.12, 68 * unit / max(1, landing.width))

        // Leave the two rows of glyphs clear, then lean into the rotating cores.
        if p < 0.72 {
            let core = center(seat.id, progress: p)
            let appear = ease(0, 0.10, p)
            let flight = ease(0.32, 0.72, p)
            let wing = side * offset * 0.92 - (core.x - mid) * 0.55
            let x = mid - wing * (1 - flight)
            let y = core.y - side * unit * (98 + 9 * sin(.pi * appear)) * (1 - flight)
            let tilt = side * (0.11 * sin(.pi * appear) + 0.19 * sin(.pi * flight))
            return Pose(center: CGPoint(x: x, y: y),
                        scale: scale * (0.78 + 0.22 * appear) * (1 - 0.76 * ease(0.52, 0.72, p)),
                        tilt: tilt, opacity: appear * (1 - ease(0.57, 0.71, p)))
        }

        // Open out of the shared glow, settling over the two name columns.
        let home = ease(0.76, 0.985, p)
        let arc = sin(.pi * home)
        let glow = center(seat.id, progress: 0.72)
        let x = mid + (landing.midX - mid) * home
        let y = glow.y + (landing.midY - glow.y) * home - 30 * unit * arc
        return Pose(center: CGPoint(x: x, y: y), scale: 0.24 + 0.76 * home + 0.09 * arc,
                    tilt: -side * 0.17 * arc, opacity: ease(0.77, 0.85, p))
    }

    // Each pillar has its stem above its branch. The grains and glyphs share their starting points.
    private func offset(_ slot: Int) -> CGPoint {
        let dx = (Double(slot % 4) - 1.5) * size.width * 0.219
        let dy = min(size.width * 0.064, size.height * 0.029) * (slot < 4 ? -1 : 1)
        return CGPoint(x: dx, y: dy + 8 * unit)
    }

    func draw(in context: inout GraphicsContext, progress p: Double, reduced: Bool, pillars: [[String]], font: Font) {
        guard unit > 0, p < 1 else { return }
        if reduced {
            // Static cross-fade, without rotation, particle travel or a flash.
            let blend = ease(0, 0.56, p)
            glyphs(in: &context, pillars: pillars, font: font, scale: 1, opacity: 1 - blend)
            guard blend > 0 else { return }
            var still = context
            still.opacity = blend * (1 - ease(0.66, 1, p))
            clouds(in: &still, progress: 0.72)
        } else {
            if p > 0 { clouds(in: &context, progress: p) }
            let scale = 1 - ease(0, 0.25, p)
            glyphs(in: &context, pillars: pillars, font: font, scale: scale, opacity: min(1, scale * 2.1))
        }
    }

    private func glyphs(in context: inout GraphicsContext, pillars: [[String]], font: Font, scale: Double, opacity: Double) {
        guard opacity > 0 else { return }
        let normal = dark ? Color(white: 0.96) : Color(white: 0.11)
        let accents = dark ? [palette[0], palette[2]] : [palette[0], Color(red: 0.54, green: 0.27, blue: 0.07)]
        for (person, columns) in pillars.enumerated() {
            let origin = center(person, progress: 0)
            for (column, pillar) in columns.prefix(4).enumerated() {
                for (row, character) in pillar.prefix(2).enumerated() {
                    let delta = offset(column + 4 * row)
                    var ink = context
                    ink.translateBy(x: origin.x + delta.x * scale, y: origin.y + delta.y * scale)
                    let factor = 0.22 + 0.78 * scale
                    ink.scaleBy(x: factor, y: factor)
                    ink.opacity = opacity
                    let color = column == 2 && row == 0 ? accents[person] : normal
                    ink.draw(Text(verbatim: String(character)).font(font).foregroundColor(color), at: .zero)
                }
            }
        }
    }

    private func center(_ person: Int, progress p: Double) -> CGPoint {
        let attraction = ease(0.30, 0.72, p)
        let angle = 1.48 * attraction + 0.1 * sin(.pi * attraction)
        let midpoint = size.height * (0.59 - 0.125 * ease(0.25, 0.72, p))
        let distance = size.height * 0.168 * (1 - attraction) * (person == 0 ? 1 : -1)
        return CGPoint(x: size.width / 2 + distance * sin(angle), y: midpoint - distance * cos(angle))
    }

    private func mist(in context: inout GraphicsContext, center: CGPoint, radius: Double, color: Color, opacity: Double) {
        guard opacity > 0.001 else { return }
        let bounds = CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
        let stops = Gradient(stops: [.init(color: color.opacity(opacity), location: 0),
                                     .init(color: color.opacity(opacity * 0.38), location: 0.33),
                                     .init(color: color.opacity(0), location: 1)])
        context.fill(Path(ellipseIn: bounds), with: .radialGradient(stops, center: center, startRadius: 0, endRadius: radius))
    }

    private func clouds(in context: inout GraphicsContext, progress p: Double) {
        let merge = ease(0.53, 0.72, p)
        let bloom = ease(0.72, 0.84, p) * (1 - ease(0.84, 0.96, p))
        let fade = ease(0.87, 1, p)
        let radius = unit * (87 + 37 * merge + 5 * bloom)
        let top = center(0, progress: p), bottom = center(1, progress: p)
        var dots = InkGrains()
        for (person, point) in [top, bottom].enumerated() {
            let glow = ease(0, 0.07, p) * (1 - ease(0.08, 0.19, p))
            if glow > 0 {
                let scale = 1 - ease(0, 0.25, p)
                for slot in 0..<8 {
                    let delta = offset(slot)
                    let source = CGPoint(x: point.x + scale * delta.x, y: point.y + scale * delta.y)
                    mist(in: &context, center: source, radius: 25 * unit, color: palette[2], opacity: glow * 0.28)
                }
            }
            mist(in: &context, center: point, radius: radius * 1.23, color: palette[person],
                 opacity: 0.12 * ease(0.08, 0.25, p) * (1 - fade))
            nucleus(&dots, at: point, person: person, radius: radius, progress: p, merge: merge, fade: fade)
        }

        let link = ease(0.25, 0.44, p) * (1 - ease(0.50, 0.67, p))
        if link > 0 {
            let dx = bottom.x - top.x, dy = bottom.y - top.y
            let distance = hypot(dx, dy)
            for (i, g) in InkGrains.seeds.prefix(350).enumerated() {
                let t = (g.angle / (2 * .pi) + p * (0.6 + g.drift * 0.6)).truncatingRemainder(dividingBy: 1)
                let thread = sin(2 * .pi * t + 0.45) * (i.isMultiple(of: 2) ? 21.0 : -21.0)
                let side = unit * (thread + g.noise * 180) / distance
                dots.add(x: top.x + t * dx + side * dy, y: top.y + t * dy - side * dx,
                         diameter: unit * 1.6 * g.size, opacity: link * (0.16 + 0.56 * sin(.pi * t)),
                         tone: g.gold ? 2 : i % 2)
            }
        }
        if bloom > 0 {
            mist(in: &context, center: top, radius: radius * 1.4, color: palette[2], opacity: bloom * 0.13)
            mist(in: &context, center: top, radius: radius * 0.55, color: InkGrains.night[2], opacity: bloom * 0.34)
            mist(in: &context, center: top, radius: 19 * unit, color: Color(white: 1), opacity: bloom * 0.63)
            let wave = ease(0.70, 0.94, p)
            for g in InkGrains.seeds.prefix(330) {
                let angle = g.angle + wave * 0.79
                let r = radius * (0.77 + 0.64 * wave + 0.42 * pow(g.drift, 6) + 2.1 * g.noise)
                dots.add(x: top.x + cos(angle) * r, y: top.y + sin(angle) * r * 0.96,
                         diameter: 2 * unit * g.size, opacity: bloom * (0.46 + 0.25 * cos(2 * angle)), tone: 2)
            }
        }
        dots.paint(in: &context, dark: dark)
    }

    // Project eight twisting strands per chart. Complementary rotations form one shell at 72%.
    private func nucleus(_ dots: inout InkGrains, at point: CGPoint, person: Int, radius: Double,
                         progress p: Double, merge: Double, fade: Double) {
        let sign: Double = person == 0 ? 1 : -1
        let turn = sign * (0.32 + p * 0.96) * (1 - merge) + (0.16 - Double(person) * 3 * .pi / 8 + p * 0.81) * merge
        let twist = (person == 0 ? 0.84 : 1.19) * (1 - merge) + 1.06 * merge
        let tilt = (person == 0 ? 0.46 : 0.67) * (1 - merge) + 0.51 * merge
        let roll = sign * (0.18 + 0.33 * ease(0.30, 0.72, p)) * (1 - merge) - 0.12 * merge
        let ct = cos(tilt), st = sin(tilt), cr = cos(roll), sr = sin(roll)
        let scale = 1 - ease(0, 0.25, p)
        let rim = ease(0.13, 0.25, p) * (1 - fade)
        let count = InkGrains.count
        let unit = self.unit
        for i in 0..<count {
            let g = InkGrains.seeds[i + count * person]
            let slot = i % 8
            let strand = Double(slot) * .pi / 4
            let phase = (g.angle + p * (0.45 + 0.38 * g.drift)).truncatingRemainder(dividingBy: 2 * .pi)
            let v = phase + 0.3 * sin(phase)
            let r = 0.005 + 0.95 * pow(0.5 - 0.5 * cos(v), 1.27)
            let arm = strand + 0.11 * sin(2 * strand + 0.4) + 0.09 * cos(3 * strand + 0.1)
            let a = arm + turn + (0.7 * v + 0.16 * sin(v)) * twist
            let x = cos(a) * r + g.noise
            let y = sin(a) * r + g.noise * cos(g.phase)
            let z = sin(v) * (0.62 + 0.32 * r) + g.noise * sin(g.phase)
            let projection = y * st - z * ct, depth = y * ct + z * st
            let extent = radius * (1 + fade * (0.16 + 0.86 * g.drift)) / (1 - 0.105 * depth)
            var dx = (cr * x - sr * projection) * extent
            var dy = (sr * x + cr * projection) * extent
            var alpha = 1 - fade
            if p < 0.25 {
                let k = ease(0.035 + 0.082 * g.drift, 0.21 + 0.04 * g.drift, p)
                let origin = offset(slot)
                let arc = sign * 1.2 * k * (1 - k)
                dx = dx * k + origin.x * scale - arc * origin.y + cos(g.phase) * unit * 8 * (1 - k)
                dy = dy * k + origin.y * scale + arc * origin.x + sin(g.phase) * unit * 8 * (1 - k)
                alpha *= ease(0.005, 0.085, p) * (0.15 + 0.85 * k)
            }
            let shine = pow(max(0, sin(g.phase + p * 5.1)), 6)
            let light = 0.74 + 0.41 * depth
            let surface = min(1, (abs(dx) + abs(dy)) / (radius * 0.53))
            let energy = (0.41 + 0.24 * g.drift + 0.4 * shine) * light * (0.24 + 0.76 * surface)
            let size = unit * g.size * (1.38 + 0.66 * light + 0.50 * shine)
            dots.add(x: point.x + dx, y: point.y + dy, diameter: size * (g.gold ? 1.42 : 1),
                     opacity: alpha * energy * (g.gold ? 1.65 : 1.14), tone: g.gold ? 2 : person)

            if i < 350, rim > 0 {
                let angle = g.angle + sign * turn
                let edgeRadius = radius * (0.97 + 0.068 * sin(3 * angle + turn) + 1.78 * g.noise)
                    * (1 + fade * g.drift)
                let edge = 0.5 + 0.5 * sin(angle + turn * 0.6)
                dots.add(x: point.x + edgeRadius * cos(angle), y: point.y + 0.97 * edgeRadius * sin(angle),
                         diameter: unit * g.size * 1.4, opacity: rim * (0.08 + 0.55 * edge * edge), tone: person)
            }
        }
    }
}
