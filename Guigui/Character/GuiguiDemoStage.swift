#if DEBUG
import CoreMotion
import SwiftUI

enum DemoPhase {
    case idle, listening, thinking, found, speaking, done, reading
}

private struct DemoSpring {
    var value = 0.0
    var velocity = 0.0

    mutating func move(to target: Double, time: Double, speed: Double, damping: Double = 1) {
        // Substep through slower frames so release overshoot stays consistent.
        let count = max(1, Int(ceil(time * 120)))
        let dt = time / Double(count)
        for _ in 0..<count {
            velocity += ((target - value) * speed * speed - 2 * damping * speed * velocity) * dt
            value += velocity * dt
        }
    }
}

@MainActor
private final class DemoMotion {
    enum Part { case space, hair, cheek, curl, robe }
    let motion = CMMotionManager()
    private let haptic = UIImpactFeedbackGenerator(style: .soft)
    private var touch: Part?
    private var start = CGPoint.zero, point = CGPoint.zero
    private var pressed = 0.0, released = -10.0, lastPoke = -10.0
    private var poke = 0.0, side = 1.0, rub = 0.0
    private var nextPulse = 0.0
    private var previous = 0.0, clock = 0.0
    private var eyeX = DemoSpring(), eyeY = DemoSpring(), head = DemoSpring()
    private var tilt = DemoSpring(), pat = DemoSpring(), shy = DemoSpring()
    private var flow = DemoSpring(), left = DemoSpring(), right = DemoSpring()
    private var vitality = DemoSpring(), sparkle = DemoSpring(), lean = DemoSpring(), warm = DemoSpring()
    private var whisper = "", said = -10.0

    func track(_ p: CGPoint) {
        let now = CACurrentMediaTime()
        if touch == nil {
            start = p
            pressed = now
            side = p.x < 0 ? -1 : 1
            let x = abs(p.x)
            if x < 78 && (65..<196).contains(p.y) {
                touch = .hair
                rub = 0
                nextPulse = now + 0.25
            } else if x < 61 && (196..<243).contains(p.y) {
                touch = .cheek
                poke = now - lastPoke < 0.75 ? min(1, abs(poke) + 0.37) : 0.42
                lastPoke = now
                poke *= -side
                say(abs(poke) > 0.7 ? "又来？我要躲啦。" : "唔，痒！")
            } else if x > 36 && x < 133 && (220...346).contains(p.y) {
                touch = .curl
            } else if x <= 52 && (243...374).contains(p.y) {
                touch = .robe
                say("嗯，我在。")
            } else {
                touch = .space
            }
            if touch != .space { haptic.impactOccurred(intensity: 0.42) }
        } else if touch == .hair {
            rub += min(30, abs(p.x - point.x))
        }
        point = p
    }

    func release(vital: Bool, speak: ((String) -> Void)? = nil) {
        guard let touch else { return }
        released = CACurrentMediaTime()
        if touch == .hair {
            say(pat.value > 0.65 ? "好舒服，再摸一下嘛。" : "摸摸头，慢慢来。")
        } else if touch == .curl {
            say(vital ? "趁这会儿，先写下一句吧。" : "先歇一歇，等水慢慢清。")
            speak?(whisper)
            haptic.impactOccurred(intensity: 0.55)
        }
        self.touch = nil
    }

    func clearWhisper() { said = -10 }

    private func say(_ line: String) {
        whisper = line
        said = CACurrentMediaTime()
    }

    struct Frame {
        let shader: Shader
        let message: String
        let opacity: Double
        let scale: Double
        let finger: CGPoint?
    }

    func frame(phase: DemoPhase, vital: Bool, voice: GuiguiDemoVoice, reduced: Bool) -> Frame {
        let now = CACurrentMediaTime()
        let dt = min(max(now - previous, 0), 0.06)
        previous = now
        let moving = reduced ? 0.0 : 1.0
        vitality.move(to: vital ? 1 : 0, time: dt, speed: 7)
        let energy = vitality.value
        clock += dt * (1.28 + 1.25 * energy)
        let breath = sin(clock) * moving
        let follow = touch != nil || now - released < 0.35
        let lookX = follow ? point.x / 108 : phase == .thinking ? -0.65 : sin(clock * 0.54) * 0.14 * moving
        let lookY = follow ? (point.y - 208) / 130 : phase == .reading ? 1 : phase == .thinking ? -0.73 : 0.0
        eyeX.move(to: min(1, max(-1, lookX)), time: dt, speed: 32)
        eyeY.move(to: min(1, max(-1, lookY)), time: dt, speed: 32)
        head.move(to: eyeX.value, time: dt, speed: 13, damping: 0.76)
        let gravity = motion.deviceMotion?.gravity.x ?? 0
        let drag = touch == .space ? point.x / 180 : 0
        tilt.move(to: min(1, max(-1, 2.2 * gravity + drag)), time: dt, speed: 10)
        let pressure = touch == .hair ? min(1, (now - pressed) * 0.72 + rub / 230) : 0
        pat.move(to: pressure, time: dt, speed: touch == .hair ? 14 : 5.5)
        if pressure > 0 && now >= nextPulse {
            haptic.impactOccurred(intensity: 0.22 + 0.6 * pressure)
            nextPulse = now + 0.30
        }
        shy.move(to: now - lastPoke < 0.45 ? poke : 0, time: dt, speed: 18, damping: 0.58)
        let pull = touch == .curl ? min(27, max(-27, (point.x - start.x) * 0.62 + side * 7)) : 0
        left.move(to: side < 0 ? pull : 0, time: dt, speed: 19, damping: 0.32)
        right.move(to: side > 0 ? pull : 0, time: dt, speed: 19, damping: 0.32)
        flow.move(to: 13 * tilt.value + sin(clock + 0.6) * (2.3 + energy * 3.2) - 3 * head.value,
                  time: dt, speed: 9, damping: 0.44)
        sparkle.move(to: phase == .found ? 1 : 0, time: dt, speed: 12, damping: 0.5)
        lean.move(to: phase == .listening || touch == .robe ? 1 : 0, time: dt, speed: 10)
        let encouraging = voice.speaking && voice.spoken.count >= 10
        warm.move(to: encouraging ? 1 : 0, time: dt, speed: 6)
        let nod = lean.value * (3 + 4 * sin(now * 8)) + (voice.speaking ? (1.5 + warm.value) * sin(now * 5) : 0)
        let bob = (-2.2 - 1.35 * energy) * breath
        let blink = max(0, 1 - abs(now.truncatingRemainder(dividingBy: 4.13) - 2.1) * 8.0)
        let rest = (1 - energy) * 0.22 + (voice.speaking ? 0.19 * (1 - warm.value) : 0)
        let closed = max(pat.value, blink, phase == .reading ? 0.47 : rest)
        let frown = min(abs(shy.value), 1)
        let smile = min(1, pat.value + 0.22 * energy + 0.75 * warm.value)
        let roll = -0.10 * head.value + 0.15 * shy.value + 0.09 * tilt.value + 0.022 * breath
        let dy = 6 * eyeY.value + nod + 11 * pat.value - 5 * sparkle.value
        let shader = ShaderLibrary.guiguiDemoRig(
            .float4((7 * head.value + 18 * shy.value) * moving, dy * moving, roll * moving, bob),
            .float4(eyeX.value, eyeY.value, min(1, closed), sparkle.value),
            .float4(voice.mouth, smile, min(1, pat.value + frown + 0.12), frown),
            .float4(moving * flow.value, left.value, right.value, moving * (flow.value * 0.5 + sparkle.value * 13))
        )
        let elapsed = now - said
        let stroking = pressure > 0.4
        let message = stroking ? "嗯……" : whisper
        let opacity = stroking ? 1 : min(1, elapsed * 8, max(0, (2.8 - elapsed) * 1.8))
        return Frame(shader: shader, message: message, opacity: opacity,
                     scale: 1 + moving * (0.038 * lean.value + 0.012 * sparkle.value),
                     finger: touch == nil ? nil : point)
    }
}

struct GuiguiDemoStage: View {
    let phase: DemoPhase
    let vital: Bool
    let voice: GuiguiDemoVoice
    let compact: Bool
    let onWhisper: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scene
    @State private var rig = DemoMotion()
    @GestureState private var tracking = false
    private static let poster = Bundle.main.url(forResource: "poster", withExtension: "png", subdirectory: "GuiguiCharacterAssets")
        .flatMap { UIImage(contentsOfFile: $0.path) }

    var body: some View {
        GeometryReader { g in
            let h = g.size.height, w = g.size.width
            let scale = max(0.01, min((w - 8) / 308, (h - 14) / 350))
            let center = CGPoint(x: w / 2, y: h / 2 - 23 * scale)
            TimelineView(.animation(minimumInterval: 1.0/60, paused: scene != .active)) { _ in
                let frame = rig.frame(phase: phase, vital: vital, voice: voice, reduced: reduced)
                ZStack {
                    if let poster = Self.poster {
                        Image(uiImage: poster).resizable().frame(width: 672, height: 384)
                            .frame(width: 336, height: 384).clipped().drawingGroup()
                            .layerEffect(frame.shader, maxSampleOffset: .init(width: 66, height: 38))
                            .scaleEffect(scale * frame.scale)
                            .position(center)
                    }
                    if !compact && phase == .idle {
                        Text(frame.message)
                            .accessibilityIdentifier("demo.whisper")
                            .font(.system(size: 17, design: .serif)).tracking(1)
                            .foregroundStyle(GuiguiStyle.ivory)
                            .opacity(frame.opacity).offset(y: 6 * (1 - frame.opacity))
                            .position(x: w / 2, y: 15)
                    }
                    if let finger = frame.finger {
                        Circle().stroke(.white.opacity(0.8), lineWidth: 1).background(.white.opacity(0.15), in: Circle())
                            .frame(width: 27, height: 27).overlay(Circle().fill(.white).frame(width: 6, height: 6))
                            .position(x: center.x + scale * finger.x, y: center.y + scale * (finger.y - 192))
                    }
                }
            }
            .frame(width: w, height: h)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($tracking) { _, active, _ in active = true }
                .onChanged { drag in
                    rig.track(CGPoint(x: (drag.location.x - center.x) / scale,
                                      y: (drag.location.y - center.y) / scale + 192))
                }
                .onEnded { _ in rig.release(vital: vital, speak: onWhisper) })
            .onChange(of: tracking) { _, active in if !active { rig.release(vital: vital) } }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("癸癸")
            .accessibilityIdentifier("demo.stage")
            .accessibilityAction(named: "打招呼") {
                rig.track(CGPoint(x: 0, y: 260))
                rig.release(vital: vital)
            }
        }
        .onChange(of: scene, initial: true) { _, value in
            if value == .active && rig.motion.isDeviceMotionAvailable {
                rig.motion.deviceMotionUpdateInterval = 1.0 / 30
                rig.motion.startDeviceMotionUpdates()
            } else {
                rig.motion.stopDeviceMotionUpdates()
                rig.release(vital: vital)
            }
        }
        .onChange(of: phase) { rig.clearWhisper() }
        .onChange(of: vital) { rig.clearWhisper() }
        .onDisappear { rig.motion.stopDeviceMotionUpdates() }
    }
}
#endif
