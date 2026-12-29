import SwiftUI

struct PairHeaderLayout {
    let compact: Bool
    static let gap: CGFloat = 4
    static func inset(_ width: CGFloat) -> CGFloat { min(26, width * 0.06) }

    var diameter: CGFloat { compact ? 100 : 116 }
    var portrait: CGFloat { compact ? 52 : 62 }
}

// Each seat owns its clock. A second tap starts at the current pose, even mid-jump.
struct PairSpiritMotion {
    struct Pose: Equatable {
        var lift = 0.0
        var squeeze = 0.0
        var tilt = 0.0
        var light = 0.0
    }

    let started: ContinuousClock.Instant
    private(set) var tapped: ContinuousClock.Instant?
    private var origin = Pose()

    init(at now: ContinuousClock.Instant = .now) { started = now }

    mutating func tap(at now: ContinuousClock.Instant, reduced: Bool) {
        origin = bounce(at: now, reduced: reduced)
        tapped = now
    }

    mutating func finish(_ tap: ContinuousClock.Instant) {
        if tapped == tap { tapped = nil }
    }

    private func bounce(at now: ContinuousClock.Instant, reduced: Bool) -> Pose {
        guard let tapped else { return Pose() }
        let t = tapped.duration(to: now) / .seconds(1)
        if reduced {
            let pulse = sin(.pi * min(1, t / 0.30))
            return Pose(light: max(origin.light * max(0, 1 - t / 0.1), 0.23 * pulse))
        }
        let press = min(1, t / 0.07)
        let air = max(0, min(1, (t - 0.07) / 0.36))
        let settle = max(0, min(1, (t - 0.43) / 0.23))
        let lift = 1 - (air < 0.5 ? 1 - origin.lift : 1) * pow(1 - 2 * air, 2)
        let spring = sin(2 * .pi * settle) * pow(1 - settle, 2)
        let squeeze = origin.squeeze * (1 - press) + 0.10 * sin(.pi * press) - 0.04 * lift * press + 0.16 * spring
        return Pose(lift: lift, squeeze: squeeze,
                    tilt: origin.tilt * (1 - press) + 0.14 * sin(.pi * air) - 0.07 * spring)
    }

    func pose(at now: ContinuousClock.Instant, seat: PairSeat, reduced: Bool) -> Pose {
        var pose = bounce(at: now, reduced: reduced)
        guard !reduced else { return pose }
        let age = started.duration(to: now) / .seconds(1)
        let upper = seat == .upper
        let phase = 2 * .pi * age / (upper ? 3.2 : 3.9) + (upper ? 0 : 2.2)
        let idle = min(1, age / 0.55) * (1 - pose.lift)
        pose.lift = 14 * pose.lift + 1.8 * idle * (1 - cos(phase))
        pose.squeeze += 0.022 * idle * sin(phase)
        pose.tilt += 0.045 * idle * sin(phase * 0.63)
        if !upper { pose.tilt = -pose.tilt }
        return pose
    }
}

struct PairSpiritPortrait: View {
    let spirit: PairSpirit
    let seat: PairSeat
    let flight: PairFusionScene?
    let active: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene
    @State private var visible = true
    @State private var motion: PairSpiritMotion?

    private var interactive: Bool { active && visible && scene == .active && flight == nil }

    var body: some View {
        // Measure the unmoving name column. The same image flies back to zero
        // offset and stays mounted when the ink clears and the score fades in.
        GeometryReader { slot in
            let bounds = flight?.bounds ?? .zero
            let landing = flight == nil ? CGRect(origin: .zero, size: slot.size)
                : slot.frame(in: .global).offsetBy(dx: -bounds.minX, dy: -bounds.minY)
            let flying = !reduceMotion && flight?.playback.running == true
            let responding = motion?.tapped != nil
            let playing = interactive && motion != nil && (!reduceMotion || responding)
            let fps = flying || responding ? 60.0 : 15.0
            TimelineView(.animation(minimumInterval: 1 / fps, paused: !flying && !playing)) { _ in
                let progress = reduceMotion ? 1 : flight?.playback.progress(at: .now) ?? 1
                let frame = PairFusionFrame(size: bounds.size, dark: scheme == .dark)
                let pose = frame.pose(for: seat, progress: progress, landing: landing)
                let play = (playing ? motion?.pose(at: .now, seat: seat, reduced: reduceMotion) : nil) ?? .init()
                let x = (spirit.mirrored(at: seat) ? -pose.scale : pose.scale) * (1 + play.squeeze * 0.6)
                let dy = play.squeeze * landing.height / 2 - play.lift
                Image(spirit.assetName)
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(x: x, y: pose.scale * (1 - play.squeeze))
                    .brightness(play.light)
                    .shadow(color: scheme == .dark ? .white.opacity(0.40) : .clear, radius: 5)
                    .rotationEffect(.radians(pose.tilt + play.tilt))
                    .offset(x: pose.center.x - landing.midX, y: pose.center.y - landing.midY + dy)
                    .opacity(flying && bounds.isEmpty ? 0 : pose.opacity)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            if flight == nil {
                Button {
                    motion?.tap(at: .now, reduced: reduceMotion)
                } label: {
                    Color.clear
                        .frame(width: slot.size.width + 12, height: slot.size.height + 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .offset(x: -6, y: -14)
                .disabled(!interactive)
                .accessibilityIdentifier("pair.spirit.\(seat.id)")
                .accessibilityLabel("\(seat.title)精灵，\(spirit.name)")
                .accessibilityValue(responding ? (reduceMotion ? "正在回应" : "正在跳跃") : "")
                .accessibilityHint("轻点互动")
            }
        }
        .transaction { $0.animation = nil }
        .onGeometryChange(for: Bool.self) { proxy in
            guard let viewport = proxy.bounds(of: .scrollView) else { return true }
            return viewport.intersects(CGRect(origin: .zero, size: proxy.size))
        } action: { visible = $0 }
        .onChange(of: interactive, initial: true) { motion = interactive ? PairSpiritMotion() : nil }
        .onChange(of: reduceMotion) { motion = interactive ? PairSpiritMotion() : nil }
        .onDisappear { motion = nil }
        .task(id: motion?.tapped) {
            guard let tap = motion?.tapped else { return }
            do { try await Task.sleep(for: .milliseconds(reduceMotion ? 300 : 660)) }
            catch { return }
            motion?.finish(tap)
        }
    }
}

struct GuiguiPairResult: View {
    let match: GuiguiPairMatch
    let total: Int
    let flight: PairFusionScene?
    let active: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var readingHeight: CGFloat?
    @State private var expanded = false

    var body: some View {
        GeometryReader { space in
            let height = space.size.height
            // Short readings end at the ink washes. Long ones scroll above the question area.
            let reserved: CGFloat = typeSize.isAccessibilitySize ? min(300, max(210, height * 0.46)) : 204
            // Reclaim the top inset before clipping the 100 pt ring above a short keyboard viewport.
            let limit = max(min(114, height * 0.42), height - reserved)
            let topInset = min(10, max(0, limit - 104))
            VStack(spacing: 0) {
                ScrollView {
                    GuiguiPairReadingBody(match: match, total: total, compact: height < 620, flight: flight,
                                          active: active && !expanded,
                                          firstPageHeight: limit - topInset)
                        // A zero-height scroll view can still expose its content to VoiceOver.
                        .accessibilityElement(children: expanded ? .ignore : .contain)
                        .accessibilityHidden(expanded)
                        .padding(.horizontal, PairHeaderLayout.inset(space.size.width))
                        .padding(.top, topInset)
                        .padding(.bottom, 4)
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { readingHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: flight != nil ? height : expanded ? 0 : min(readingHeight ?? limit, limit))
                .clipped()
                .allowsHitTesting(!expanded)
                .accessibilityHidden(expanded)
                .accessibilityIdentifier("pair.reading")
                if flight == nil {
                    GuiguiPairFollowup(first: match.first, second: match.second, expanded: $expanded)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.opacity)
                }
            }
        }
    }
}

struct GuiguiPairReadingBody: View {
    let match: GuiguiPairMatch
    let total: Int
    let compact: Bool
    let flight: PairFusionScene?
    let active: Bool
    var firstPageHeight: CGFloat = .infinity
    @ScaledMetric(relativeTo: .body) private var nameLineHeight: CGFloat = 21
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var numeralSize: CGFloat = 42

    private var colors: PairColors { PairColors(dark: scheme == .dark) }
    private var header: PairHeaderLayout { PairHeaderLayout(compact: compact) }

    var body: some View {
        let advice = GuiguiPairAdvice.make(match.first, match.second)
        let layout = typeSize.isAccessibilitySize || typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        VStack(alignment: .leading, spacing: compact ? 12 : 18) {
            HStack(alignment: .top, spacing: PairHeaderLayout.gap) {
                participant(match.first, seat: .upper)
                score
                    .opacity(flight == nil ? 1 : 0)
                participant(match.second, seat: .lower)
            }
            Divider().opacity(flight == nil ? 1 : 0)
            VStack(alignment: .leading, spacing: 8) {
                Text("相处小结")
                    .font(GuiguiType.font(18, emphasis: true))
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: advice.summary)
                    .font(GuiguiType.font(17))
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("pair.summary")
            }
            .opacity(flight == nil ? 1 : 0)
            layout {
                tip("建议", advice.suggestion, color: .upper)
                tip("避免", advice.avoid, color: .lower)
            }
            .fixedSize(horizontal: false, vertical: true)
            .opacity(flight == nil ? 1 : 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func participant(_ person: GuiguiPairPerson, seat: PairSeat) -> some View {
        let spirit = PairSpirit(person)
        let portrait = header.portrait
        let diameter = header.diameter
        // With the keyboard up, keep the two names together below the fold if even one line cannot fit.
        let avatarBottom = (diameter + portrait) / 2
        let deferNames = typeSize.isAccessibilitySize && firstPageHeight < avatarBottom + 6 + nameLineHeight
        return VStack(spacing: 6) {
            if let spirit {
                PairSpiritPortrait(spirit: spirit, seat: seat, flight: flight, active: active)
                    .frame(width: portrait, height: portrait)
                    .padding(.top, (diameter - portrait) / 2)
                    .frame(minHeight: deferNames ? firstPageHeight : nil, alignment: .top)
            }
            PairName(person: person, centered: true)
                .font(GuiguiType.font(17, emphasis: true))
                .opacity(flight == nil ? 1 : 0)
                .accessibilityIdentifier("pair.result.\(seat.id)")
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minWidth: 0, maxWidth: .infinity)
    }

    private var score: some View {
        PairInkText(value: String(total), size: numeralSize * header.diameter / 116,
                    tone: colors.pine, withUnit: true)
            .frame(width: header.diameter, height: header.diameter)
            .background { GuiguiPairInkRing(tone: colors.pine, style: .total) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("合盘总分 \(total) 分")
            .accessibilityIdentifier("pair.total")
            .allowsHitTesting(false)
    }

    private func tip(_ title: String, _ text: String, color: PairSeat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title)
                .font(GuiguiType.font(17, emphasis: true))
                .foregroundStyle(colors.tint(color))
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: text)
                .font(GuiguiType.font(16))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(color == .upper ? "pair.suggestion" : "pair.avoid")
        }
        .padding(.horizontal, compact ? 14 : 16)
        .padding(.vertical, compact ? 12 : 15)
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            GuiguiPairInkWash(tone: colors.tint(color), mirrored: color == .lower)
        }
    }
}
