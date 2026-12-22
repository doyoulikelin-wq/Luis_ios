import SwiftUI

private let starSilver = Color(red: 224 / 255, green: 232 / 255, blue: 248 / 255)

struct GuiguiStarSky: View, Animatable {
    var position: CGFloat
    private var keyboardProgress: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isEnabled) private var enabled

    init(position: CGFloat, keyboard: Bool) {
        self.position = position
        keyboardProgress = keyboard ? 1 : 0
    }

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(position, keyboardProgress) }
        set { position = newValue.first; keyboardProgress = newValue.second }
    }

    var body: some View {
        let travel = reduceMotion ? 0 : position * 145 - keyboardProgress * 55
        let horizon = 96 - 68 * keyboardProgress
        let turn = reduceMotion ? 0 : position
        ZStack {
            Canvas(rendersAsynchronously: true) { context, size in
                // Two elliptical washes share the tilt of the fine star band.
                let w = size.width, h = size.height
                let drift = sin(travel / 420) * 18
                context.translateBy(x: w * 0.52, y: h * 0.13 + drift)
                context.rotate(by: .degrees(-24))
                context.scaleBy(x: w * 0.83, y: h * 0.16)
                let disc = Path(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2))
                context.fill(disc, with: .radialGradient(Gradient(colors: [
                    starSilver.opacity(0.12), starSilver.opacity(0.046), .clear
                ]), center: .zero, startRadius: 0, endRadius: 1))
                context.translateBy(x: 0.22, y: -0.12)
                context.scaleBy(x: 0.62, y: 0.68)
                context.fill(disc, with: .radialGradient(Gradient(colors: [
                    starSilver.opacity(0.065), .clear
                ]), center: .zero, startRadius: 0, endRadius: 1))
            }
            // Only the shimmer needs a clock. Dragging and snapping use the parent's timeline.
            TimelineView(.animation(minimumInterval: 1.0 / 10, paused: !enabled || reduceMotion || scenePhase != .active)) { tick in
                let time = reduceMotion ? 0 : tick.date.timeIntervalSinceReferenceDate
                Canvas(rendersAsynchronously: true) { context, size in
                    StarDust.draw(in: context, size: size, travel: travel, time: time)
                }
            }
            Canvas(rendersAsynchronously: true) { context, size in
                Self.drawTrack(in: context, size: size, horizon: horizon, turn: turn)
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static func drawTrack(in context: GraphicsContext, size: CGSize, horizon: CGFloat, turn: CGFloat) {
        let cx = size.width / 2
        let top = min(horizon, size.height / 3)
        let start = CGPoint(x: cx, y: top), end = CGPoint(x: cx, y: size.height)
        func point(_ side: CGFloat, _ depth: CGFloat) -> CGPoint {
            let halfWidth = (48 + 168 * depth) * size.width / 371
            return CGPoint(x: cx + side * halfWidth, y: top + depth * (size.height - top))
        }
        var bed = Path()
        bed.addLines([point(-1, 0), point(1, 0), point(1, 1), point(-1, 1)])
        bed.closeSubpath()
        let ink = Color(red: 16 / 255, green: 20 / 255, blue: 30 / 255)
        context.fill(bed, with: .linearGradient(Gradient(colors: [
            ink.opacity(0), ink.opacity(0.22), ink.opacity(0.48)
        ]), startPoint: start, endPoint: end))

        // Keep the fractional turn positive even during spring overshoot before the first turn.
        let phase = turn - floor(turn)
        for i in 0..<9 {
            let u = pow((CGFloat(i) + phase) / 9, 2.05)
            var sleeper = Path()
            sleeper.addLines([point(-1, u), point(1, u)])
            context.stroke(sleeper, with: .color(starSilver.opacity(0.04 + 0.22 * u)), lineWidth: 0.5 + 0.9 * u)
        }
        let rail = GraphicsContext.Shading.linearGradient(Gradient(stops: [
            .init(color: starSilver.opacity(0.04), location: 0),
            .init(color: starSilver.opacity(0.24), location: 0.3),
            .init(color: starSilver.opacity(0.48), location: 1)
        ]), startPoint: start, endPoint: end)
        for side: CGFloat in [-1, 1] {
            var outer = Path(), inner = Path()
            outer.addLines([point(side, 0), point(side, 1)])
            inner.addLines([point(side * 0.62, 0), point(side * 0.62, 1)])
            context.stroke(outer, with: rail, lineWidth: 1.2)
            context.stroke(inner, with: rail, style: StrokeStyle(lineWidth: 0.6, dash: [4, 6]))
        }
        var axis = Path()
        axis.addLines([start, end])
        context.stroke(axis, with: .color(starSilver.opacity(0.09)), lineWidth: 0.6)
    }
}

private struct StarDust {
    let x, y, radius, parallax: CGFloat
    let alpha, speed, phase: Double
    var glint = false

    // Stable coordinates across body updates, keyboard resizing and timeline changes.
    private static let field: [StarDust] = {
        var seed = 20_261_221
        func random() -> CGFloat {
            seed = (seed * 16_807) % 2_147_483_647
            return CGFloat(seed - 1) / 2_147_483_646
        }
        var stars = [StarDust]()
        for _ in 0..<160 {
            let along = random(), spread = random() + random() - 1
            let x = along * 1.15 - 0.06 + spread * 0.18
            stars.append(StarDust(x: x - floor(x), y: 0.54 - along * 0.56 + spread * 0.13,
                                  radius: 0.48 + random() * 0.72, parallax: 0.05,
                                  alpha: 0.22 + random() * 0.45, speed: 0.5 + random() * 1.6,
                                  phase: Double(random()) * 2 * Double.pi))
        }
        for _ in 0..<88 {
            let bright = random() > 0.82
            stars.append(StarDust(x: random(), y: pow(random(), 1.32) * 0.8,
                                  radius: bright ? 1.4 + random() * 0.52 : 0.78 + random() * 0.68,
                                  parallax: bright ? 0.16 : 0.10,
                                  alpha: bright ? 0.72 + random() * 0.26 : 0.28 + random() * 0.42,
                                  speed: 0.5 + random() * 1.7, phase: Double(random()) * 2 * Double.pi,
                                  glint: bright))
        }
        return stars
    }()

    static func draw(in context: GraphicsContext, size: CGSize, travel: CGFloat, time: Double) {
        guard size.height > 0 else { return }
        let span = size.height * 0.88
        for star in field {
            let raw = star.y * size.height + travel * star.parallax
            let y = raw - floor(raw / span) * span
            let fade = min(1, y / 10, (span - y) / (size.height * 0.2))
            let pulse = 0.68 + 0.32 * sin(time * star.speed + star.phase)
            let x = star.x * size.width, r = star.radius
            var light = context
            light.opacity = star.alpha * pulse * fade
            let center = CGPoint(x: x, y: y)
            light.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                       with: .color(starSilver))
            if star.glint {
                let halo = r * 5.8, arm = r * 4.2
                let rect = CGRect(x: x - halo, y: y - halo, width: halo * 2, height: halo * 2)
                light.fill(Path(ellipseIn: rect), with: .radialGradient(
                    Gradient(colors: [starSilver.opacity(0.44), starSilver.opacity(0.09), .clear]), center: center,
                    startRadius: 0, endRadius: halo))
                var glint = Path()
                glint.move(to: CGPoint(x: x - arm, y: y))
                glint.addLine(to: CGPoint(x: x + arm, y: y))
                glint.move(to: CGPoint(x: x, y: y - arm))
                glint.addLine(to: CGPoint(x: x, y: y + arm))
                light.stroke(glint, with: .color(starSilver.opacity(0.34)), lineWidth: 0.65)
            }
        }
    }
}

struct GuiguiStarInscription: View {
    let text: String
    let imageCount: Int
    private var hasImage: Bool { imageCount > 0 }
    let reference: String?
    let compact: Bool

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width, height = proxy.size.height
            let inline = height < 50
            let tight = compact || height < 82
            let lines = height < 72 ? 1 : (height < (tight ? 104 : 120) ? 2 : 3)
            let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let citation = reference?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let words = question.isEmpty ? (citation.isEmpty && hasImage ? "图片" : citation) : question
            if !words.isEmpty {
                let title = heading(citation, showTitle: !inline && !question.isEmpty)
                let message = Text(verbatim: words)
                    .font(.custom("GuiguiInkSong-Regular", fixedSize: inline ? 15 : (tight ? 16 : 17.5)))
                    .tracking(tight ? 0.6 : 1.2)
                    .lineSpacing(tight ? 3 : 5)
                    .lineLimit(lines)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Color(red: 240 / 255, green: 243 / 255, blue: 250 / 255))
                    .shadow(color: .black.opacity(0.85), radius: 1, y: 2)
                    .shadow(color: starSilver.opacity(0.24), radius: 8)

                VStack(spacing: inline ? 2 : (tight ? 3 : 6)) {
                    thread.frame(width: width * 0.72)
                    if inline {
                        HStack(spacing: 7) {
                            title.fixedSize()
                            message
                        }
                    } else {
                        title
                        message
                    }
                    thread.frame(width: width * 0.88)
                }
                // Reserve space for the nearer edge to widen under perspective.
                .frame(maxWidth: max(0, width - min(height, 118) * 0.68))
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: width)
                .rotation3DEffect(.degrees(48), axis: (x: 1, y: 0, z: 0),
                                  anchor: .top, anchorZ: 0, perspective: 0.85)
                .frame(width: width, height: height)
                .offset(y: min(height, 90) * 0.075)
                .accessibilityElement(children: .combine)
            }
        }
        .clipped()
        .allowsHitTesting(false)
    }

    private var thread: some View {
        LinearGradient(colors: [.clear, starSilver.opacity(0.32), .clear], startPoint: .leading, endPoint: .trailing)
            .frame(height: 0.7)
            .accessibilityHidden(true)
    }

    private func heading(_ citation: String, showTitle: Bool) -> some View {
        HStack(spacing: 6) {
            Text("你问").font(.custom("GuiguiInkSong-Regular", fixedSize: 11)).tracking(2.4).fixedSize()
            if hasImage {
                Image(systemName: imageCount > 1 ? "photo.stack" : "photo").accessibilityLabel("图片")
                if imageCount > 1 { Text("\(imageCount)张") }
            }
            if !citation.isEmpty {
                Image(systemName: "quote.opening").accessibilityLabel("引用")
                if showTitle { Text(verbatim: citation).lineLimit(1) }
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(starSilver.opacity(hasImage || !citation.isEmpty ? 0.8 : 0.55))
    }
}

// Prepare the textured mountain and the background gradient once, behind the reading surfaces.
// The star field and track stay live only while Tianji is visible.
struct StarBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(stops: [
                .init(color: Color(red: 23 / 255, green: 39 / 255, blue: 72 / 255), location: 0),
                .init(color: Color(red: 10 / 255, green: 21 / 255, blue: 44 / 255), location: 0.44),
                .init(color: Color(red: 5 / 255, green: 13 / 255, blue: 29 / 255), location: 1)
            ], startPoint: .top, endPoint: .bottom)
            Image(decorative: "shape-paper").resizable(resizingMode: .tile)
                .opacity(0.13).blendMode(.softLight)
            GeometryReader { proxy in
                Image(decorative: "RippleNight").resizable().scaledToFill()
                    .frame(width: proxy.size.width, height: min(250, proxy.size.height * 0.42), alignment: .top)
                    .clipped()
                    .mask(LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.48), location: 0.44),
                        .init(color: .black.opacity(0.88), location: 0.76),
                        .init(color: .black.opacity(0.22), location: 1)
                    ], startPoint: .top, endPoint: .bottom))
                    .opacity(0.34).blendMode(.screen)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }.clipped().allowsHitTesting(false).accessibilityHidden(true)
    }
}
