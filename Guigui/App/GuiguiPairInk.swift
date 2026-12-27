import SwiftUI

/// A square frame sets the brush diameter. Text and interaction belong to the caller.
struct GuiguiPairInkRing: View {
    enum Style { case total, portrait, chosen }

    // The pair root can call this before its first swipe. Subsequent calls
    // share the same task and the three immutable masks.
    static func prewarm() { _ = preparation }

    private static let preparation = Task.detached(priority: .utility) {
        _ = PairInk.ring
        _ = PairInk.selection
        _ = PairInk.wash
    }

    let tone: Color
    let style: Style
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduced

    var body: some View {
        let emphasis = style == .portrait ? 0.70 : 1.0
        ZStack {
            if style == .chosen {
                PairInk.selection.resizable()
            }
            PairInk.ring.resizable()
                .opacity(emphasis)
        }
        .aspectRatio(1, contentMode: .fit)
        .foregroundStyle(tone)
        .opacity(reduced ? 1 : scheme == .dark ? 0.86 : 0.95)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct GuiguiPairInkWash: View {
    let tone: Color
    let mirrored: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduced

    var body: some View {
        PairInk.wash.resizable()
            .scaleEffect(x: mirrored ? -1 : 1, y: mirrored ? -1 : 1)
            .foregroundStyle(tone)
            .opacity(reduced ? 0.65 : scheme == .dark ? 0.82 : 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct GuiguiPairStartStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        let dark = scheme == .dark
        let ink = enabled ? (configuration.isPressed ? 0.30 : 0.06) : 0.77
        let lettering = enabled ? 1.0 : 0.24
        configuration.label
            .foregroundStyle(Color(white: dark ? 1 - lettering : lettering))
            .background {
                PairInk.start.resizable(capInsets: EdgeInsets(top: 11, leading: 0, bottom: 11, trailing: 0))
                    .foregroundStyle(Color(white: dark ? 1 - ink : ink))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

// Static, colourless brush impressions. Reuse the same fibres in light and dark
// appearances and let the page supply its own ink colour.
private enum PairInk {
    private static func smooth(_ x: Double) -> Double {
        let t = max(0, min(1, x))
        return t * t * (3 - 2 * t)
    }

    private static let grains: [Double] = {
        var seed: UInt32 = 4916
        return (0..<4096).map { _ in
            seed = seed &* 1664525 &+ 1013904223
            return Double(seed) / 2147483648 - 1
        }
    }()

    private static func noise(_ x: Double, _ y: Double = 0) -> Double {
        let i = floor(x), j = floor(y)
        let a = smooth(x - i), b = smooth(y - j)
        let k = (Int(i) + Int(j) * 127) & 4095
        let u = grains[k] * (1 - a) + grains[(k + 1) & 4095] * a
        let v = grains[(k + 127) & 4095] * (1 - a) + grains[(k + 128) & 4095] * a
        return u * (1 - b) + v * b
    }

    private static func printImage(_ width: Int, _ height: Int,
                                   opacity: (Double, Double) -> Double) -> Image {
        var data = [UInt8](repeating: 0, count: 2 * width * height)
        for j in 0..<height {
            let y = (Double(j) + 0.5) / Double(height)
            for i in 0..<width {
                let x = (Double(i) + 0.5) / Double(width)
                data[(j * width + i) * 2 + 1] = UInt8(clamping: Int(255 * opacity(x, y)))
            }
        }
        let bytes = CGDataProvider(data: Data(data) as CFData)!
        let mask = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 16,
                           bytesPerRow: 2 * width, space: CGColorSpaceCreateDeviceGray(),
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                           provider: bytes, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        return Image(decorative: mask, scale: 3).renderingMode(.template)
    }

    // A loaded heel, a quiet bed for the four characters, then a dry rising tip.
    static let start = printImage(672, 112) { x, y in
        let lift = smooth((x - 0.84) * 6.5)
        let heel = smooth((0.16 - x) * 7)
        let grain = noise(x * 630, y * 104)
        let flow = y + 0.025 * sin(x * 7.2 - 0.35) + 0.058 * lift
            + 0.007 * noise(x * 11, y * 3)
        let hair = noise(x * 4, flow * 84)
        let strand = noise(x * 5, flow * 23)
        let pool = noise(x * 6, flow * 5)
        let top = 0.077 + 0.024 * sin(x * 9) + 0.064 * heel + 0.063 * lift
        let bottom = 0.923 - 0.016 * cos(x * 14) - 0.082 * heel - 0.12 * lift
        let edge = min(flow - top, bottom - flow) + 0.014 * noise(x * 28)
            + 0.008 * grain + 0.009 * strand
        let left = 0.025 + 0.042 * (flow - 0.57) * (flow - 0.57)
            + 0.021 * (0.5 - flow) + 0.009 * strand + 0.009 * hair
        let right = 0.97 - 0.047 * flow + 0.015 * strand + 0.025 * hair + 0.012 * pool
        let margin = min(edge, 6 * min(x - left, right - x) + 0.022 * grain)
        let dry = max(lift, 1 - smooth(edge * 6), heel * 0.53)
        let fibres = smooth(1.02 + dry * (hair * 0.76 + strand * 0.53 - 0.34 + grain * 0.15))
        let ink = 0.829 + 0.068 * pool + 0.05 * hair + 0.03 * grain + 0.041 * strand
        let bleed = smooth(0.64 + 7 * margin) * (0.13 - 0.10 * lift)
        let sweep = smooth(0.52 + (23 - 18 * lift) * margin) * ink * fibres
        let wisp = smooth(1 - abs(flow - bottom - 0.035) * 53) * smooth(hair + 0.36)
        return (bleed + sweep + 0.56 * wisp) * smooth(min(x, 1 - x) * 90)
    }

    // Wind the brush clockwise. The first press carries a pool of ink. Near the
    // lifted end, the hairs separate and run out of ink at different lengths.
    static let ring = printImage(336, 336) { x, y in
        let dx = x - 0.5, dy = y - 0.5
        let r = sqrt(dx * dx + dy * dy)
        guard r > 0.334, r < 0.486 else { return 0 }
        let angle = (atan2(dy, dx) + 0.85) / (2 * .pi)
        let t = angle < 0 ? angle + 1 : angle
        let edge = 0.0015 * noise(t * 26) + 0.0009 * noise(t * 159)
        let outer = 0.453 + 0.003 * sin(t * 17) + 0.003 * cos(t * 23) - 0.006 * cos(t * 6.28 - 0.81) + edge
        let press = 0.055 + 0.013 * cos(t * 7.5 - 0.32)
            + 0.009 * sin(t * 18 - 0.9) - 0.007 * sin(t * 8 + 0.25)
        let balanced = press + 0.003 * cos(t * 6.28 - 0.85) - 0.004 * sin(t * 6.28 - 0.85)
        let width = balanced * (1 - 0.64 * smooth((t - 0.82) / 0.16))
        let v = (outer - r) / width
        let drift = 0.046 * sin(t * 19 + v) + 0.06 * noise(t * 15, v * 1.5)
        let band = v + drift
        let bristles = noise(t * 8, band * 25)
        let grain = noise(x * 340, y * 340)
        let f = noise(t * 18, band * 7)
        let broad = noise(t * 10, band * 2.2)
        let tip = smooth((t - 0.78) / 0.18)
        let dryness = 0.38 + 0.44 * smooth(t / 0.65) + 0.31 * tip
        let start = 0.014 + 0.027 * (v - 0.26) * (v - 0.26) + 0.0023 * f + 0.0016 * bristles
        let end = 0.988 - 0.065 * v + 0.022 * bristles + 0.026 * f
        let load = smooth((t - start) * 170) * smooth((end - t) * 32)
        let d = min(v, 1 - v) + 0.045 * bristles + 0.053 * grain + 0.058 * f
        let wet = smooth(0.69 + d * 1.65) * (0.22 - 0.11 * tip)
        let hair = smooth(1.13 + dryness * (0.86 * bristles + 0.59 * f - 0.34 + 0.09 * grain))
        let pigment = 0.72 + 0.10 * cos(17 * t) + 0.24 * broad + 0.10 * grain + 0.09 * f
        let ink = smooth(0.52 + d * 7) * pigment * hair
        let thread = smooth(1 - abs(v + 0.16 + drift * 1.4) * 14) * smooth(f + 0.32) * 0.48
        return load * (ink + wet + thread)
    }

    static let selection = printImage(136, 136) { x, y in
        let dx = x - 0.5, dy = y - 0.5
        let r = sqrt(dx * dx + dy * dy)
        let t = atan2(dy, dx)
        let taper = smooth(1 - abs(t - 2.49) / 0.92)
        let press = 0.012 + 0.02 * taper
        let side = smooth(1 - abs(r - 0.464 - 0.004 * sin(12 * t)) / press)
        return taper * side * 0.84 + smooth((0.45 - r) * 13) * 0.14
    }

    // Keep the reading area quiet. The brush pools along the lower edge and
    // breaks into a few lighter strands towards the end of the horizontal sweep.
    static let wash = printImage(320, 192) { x, y in
        let grain = noise(x * 410, y * 260)
        let flow = y + 0.04 * x - 0.017 * sin(x * 6.5) + 0.021 * sin(x * 5 + y * 2) + 0.005 * noise(x * 8, y * 4)
        let strands = noise(x * 4, flow * 96)
        let soft = noise(x * 5, flow * 6)
        let fuzz = noise(x * 61, y * 45)
        let left = 0.036 + 0.019 * noise(y * 8) + 0.009 * strands + 0.04 * (y - 0.42) * (y - 0.42)
        let right = 0.942 + 0.022 * noise(y * 9 + 26) + 0.018 * strands + 0.013 * soft
        let width = min(x - left, right - x)
        let height = min(flow - 0.073, 0.945 - flow) + 0.010 * noise(x * 18)
        let margin = min(width, height) + 0.009 * fuzz + 0.005 * grain
        let bleed = smooth(0.55 + 9 * margin)
        let body = smooth(0.53 + 21 * margin) * smooth(1.12 + 0.60 * strands + 10 * (0.868 - x))
        let edge = 1 - smooth(margin * 7)
        let ink = 0.075 + 0.019 * soft + 0.011 * grain + edge * (0.034 + 0.032 * strands)
        let dry = smooth(1 - abs(flow - 0.963) * 33) * smooth(strands + 0.25) * smooth(width * 7)
        let paper = smooth(min(x, 1 - x) * 54) * smooth(min(y, 1 - y) * 42)
        return (0.029 * bleed + body * ink + 0.060 * dry) * paper
    }
}
