import SwiftUI
import Foundation

// The paper, wet bleed and flying-white fibres are prepared once off the main
// thread. A drag only places small masks, with no screenshots or live blur.
struct GuiguiInkBrushes: Sendable {
    static let shared = GuiguiInkBrushes()

    private struct Palette {
        let wash, stroke, edge: Image
        let color: Color
    }
    private let fog: Image
    private let day: Palette
    private let night: Palette

    private init() {
        let grain = Paper()
        let wash = grain.brush(dry: false)
        let stroke = grain.brush(dry: true)
        func palette(_ dark: Bool) -> Palette {
            let ink = dark ? Color(red: 0.77, green: 0.83, blue: 0.82)
                           : Color(red: 0.14, green: 0.21, blue: 0.22)
            return Palette(wash: wash, stroke: stroke, edge: grain.edge(dark: dark), color: ink)
        }
        fog = grain.mountainFog()
        day = palette(false)
        night = palette(true)
    }

    // Each transform starts at the moving seam. There is no independent ink
    // clock, so reversing through the same point restores the same fibres.
    func draw(in context: GraphicsContext, size: CGSize, travel: GuiguiInkTravel, dark: Bool) {
        let t = abs(travel.offset)
        guard t > 0, t < 1, size.width > 0, size.height > 0 else { return }
        let w = size.width, h = size.height
        let length = min(w, h * 0.53)
        let spread = sin(.pi * t)
        let strength = fade(t / 0.24) * fade((1 - t) / 0.29)
        let reach = length * (0.42 + 0.58 * spread)
        let center = min(0.80, max(0.21, travel.height)) * h
        let drift = length * (t - 0.5)
        var ground = context
        ground.translateBy(x: w * travel.seam, y: 0)
        var brush = ground
        brush.scaleBy(x: travel.offset < 0 ? 1 : -1, y: 1)
        let palette = dark ? night : day
        var wash = brush.resolve(palette.wash)
        var stroke = brush.resolve(palette.stroke)
        wash.shading = .color(palette.color)
        stroke.shading = wash.shading
        func lay(_ tip: GraphicsContext.ResolvedImage, _ x: CGFloat, _ y: CGFloat,
                 _ width: CGFloat, _ height: CGFloat, _ angle: CGFloat, _ opacity: CGFloat, lift: Bool = false) {
            var pen = brush
            pen.translateBy(x: x, y: y)
            pen.rotate(by: .radians(angle))
            if lift { pen.blendMode = .destinationOut }
            pen.opacity = strength * opacity
            pen.draw(tip, in: CGRect(x: -width / 2, y: -height / 2, width: width, height: height))
        }
        let far = h * 0.155 + center * 0.15
        let near = h * 0.69 + center * 0.16
        lay(wash, -0.03 * reach, far - 0.02 * length, reach * 0.48, length * 0.16, -0.32, 0.19)
        lay(wash, 0.045 * reach, far + 0.02 * length, reach * 0.30, length * 0.26, -0.12, 0.12)
        lay(wash, 0.04 * reach, near, reach * 0.56, length * 0.29, -0.22, 0.18)
        lay(wash, -0.02 * reach, near - 0.05 * length, reach * 0.60, length * 0.15, -0.22, 0.62, lift: true)
        let bloom = length * (0.10 + 0.29 * spread * spread)
        lay(wash, drift * 0.10 - reach * 0.038, center - reach * 0.082, reach * 0.47, bloom, -0.39, 0.24)
        lay(wash, reach * 0.063, center - 0.024 * length, reach * 0.51, length * 0.16, -0.57, 0.21)
        lay(wash, reach * 0.036, center - 0.041 * length, reach * 0.59, length * 0.11, -0.37, 0.93, lift: true)
        lay(wash, drift * 0.05 - reach * 0.043, center + 0.015 * length, reach * 0.32, length * 0.13, -0.50, 0.37)
        lay(stroke, drift * 0.16 - reach * 0.037, center + 0.012 * length, reach * 0.515,
            length * 0.21, -0.52 + 0.5 * (t - 0.5), 0.41)
        lay(wash, reach * 0.026 + drift * 0.07, center + 0.056 * length, reach * 0.36, length * 0.18, -0.52, 0.20)
        lay(wash, -reach * 0.03, center + 0.008 * length, reach * 0.18, length * 0.12, -0.47, 0.41)
        for (x, y, radius) in Self.drops {
            let r = length * radius / 420
            let cy = center + length * y / 420 * (0.55 + 0.45 * spread * spread)
            brush.opacity = strength * (0.19 + 0.16 * radius)
            let dot = CGRect(x: reach * x / 420 - r, y: cy - r, width: 2 * r, height: 2 * r)
            brush.fill(Path(ellipseIn: dot), with: .color(palette.color))
        }

        // The pulse landscape is always to the left, even on the return trip.
        ground.blendMode = .destinationOver
        if travel.touchesPulse && !dark {
            var fogTip = ground.resolve(fog)
            fogTip.shading = .color(Color(white: 0.95))
            ground.opacity = fade(min(t, 1 - t) / 0.16)
            ground.draw(fogTip, in: CGRect(x: -reach * 0.27, y: h * 0.195, width: reach * 0.33, height: h * 0.55))
        }
        let half = length * 0.047
        ground.opacity = fade(min(t, 1 - t) / 0.065)
        ground.draw(palette.edge, in: CGRect(x: -half, y: 0, width: 2 * half, height: h))
    }

    private static let drops: [(CGFloat, CGFloat, CGFloat)] = [
        (-51, -17, 1.14), (-57, -11, 0.6), (-32, -4, 2.13), (-55, -26, 0.8), (-65, -23, 0.72),
        (-18, 21, 1.54), (-26, 26, 0.5), (-34, 28, 0.98), (-4, 27, 0.75), (13, 16, 1.39),
        (12, -27, 2.41), (20, -32, 1.13), (24, -28, 0.57), (19, -47, 0.69), (34, -53, 0.75),
        (46, -54, 1.17), (49, -51, 0.73), (56, -68, 0.53), (58, -74, 1.59), (63, -78, 0.6)
    ]
}

private func fade(_ value: CGFloat) -> CGFloat {
    let t = min(1, max(0, value))
    return t * t * (3 - 2 * t)
}

private struct Paper {
    let grain: [CGFloat]

    init() {
        var seed: UInt32 = 4861
        grain = (0..<65536).map { _ in
            seed = seed &* 1664525 &+ 1013904223
            return CGFloat(seed) / 2147483648 - 1
        }
    }

    private func noise(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
        let i = floor(x), j = floor(y)
        let a = fade(x - i), b = fade(y - j)
        let k = (Int(i) + Int(j) * 256) & 65535
        let u = grain[k] * (1 - a) + grain[(k + 1) & 65535] * a
        let v = grain[(k + 256) & 65535] * (1 - a) + grain[(k + 257) & 65535] * a
        return u * (1 - b) + v * b
    }

    private func mask(_ width: Int, _ height: Int, ink: (CGFloat, CGFloat) -> CGFloat) -> Image {
        var gray = [UInt8](repeating: 0, count: width * height * 2)
        for j in 0..<height {
            for i in 0..<width {
                let opacity = ink((CGFloat(i) + 0.5) / CGFloat(width), (CGFloat(j) + 0.5) / CGFloat(height))
                gray[(j * width + i) * 2 + 1] = UInt8(clamping: Int(255 * opacity))
            }
        }
        let bytes = CGDataProvider(data: Data(gray) as CFData)!
        let alpha = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 16,
                            bytesPerRow: width * 2, space: CGColorSpaceCreateDeviceGray(),
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                            provider: bytes, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        return Image(decorative: alpha, scale: 1).renderingMode(.template)
    }

    func brush(dry: Bool) -> Image {
        mask(dry ? 416 : 272, dry ? 148 : 168) { s, t in
            let x = 2 * s - 1, y = 2 * t - 1
            let u = 4 * x + 7, v = 2.7 * y + 4
            let fiber = noise(s * 600, t * 293)
            let m = noise(u * 1.9, v * 2)
            let f = noise(u * 4, v * 5) * 0.52 + noise(u * 12, v * 10) * 0.3 + noise(u * 27, v * 23) * 0.18
            let root = 1 - x * x
            let intensity: CGFloat
            if dry {
                let sweep = 0.3 * x - 0.42 * x * x - 0.27 * sin(4 * x + 0.7) + 0.11
                let k = (y - sweep * 0.76) / (0.03 + 0.35 * root - 0.03 * x)
                let hair = noise(x * 3.7, 35 * k + m * 0.42 + 0.82 * f)
                let split = noise(x * 2.3 + 1, 6 * k + f * 0.22)
                let width = 0.64 - abs(k + m * 0.24) + 0.40 * split + 0.17 * hair + 0.20 * f + 0.22 * fiber
                let edge = fade(0.56 - 0.15 * x + 0.62 * hair + 0.46 * split + 0.51 * fiber)
                let tip = fade(0.84 * root + 0.47 * split + 0.38 * hair - 0.03)
                intensity = fade(1.85 * width + 0.21) * edge * tip * fade((0.9 - x) * 2.8)
            } else {
                let cloud = noise(u + 0.6 * m + 0.24 * f, v + 0.45 * m + 0.35 * f)
                let d = 0.54 - 1.08 * x * x - 1.23 * y * y + 0.47 * cloud + 0.22 * m + 0.21 * f
                let edge = fade(1 - 18 * abs(d - 0.14))
                let body = 0.58 + 0.32 * cloud + 0.23 * m + 0.21 * f + 0.16 * fiber
                intensity = body * fade(1.23 * d + 0.30) + 0.13 * edge
            }
            return intensity * fade(8 * root) * fade(7 * (1 - y * y))
        }
    }

    func mountainFog() -> Image {
        mask(144, 560) { u, v in
            let depth = 0.48 + noise(3.5, v * 5) * 0.25 + 0.13 * noise(0.1, v * 13)
            let fibers = noise(u * 68, v * 285) * 0.042 + noise(u * 16, v * 56) * 0.09
            let swell = noise(2 * u, 7 * v) * 0.22 + noise(u * 6, v * 18) * 0.14
            let irregular = (swell + fibers) * fade((0.81 - u) * 4)
            let a = fade(1 + (u - 0.81) / depth + irregular) * fade((1 - u) * 5.3)
            return a * fade(10 * v) * fade(10 - 10 * v)
        }
    }

    // A feathered sliver of sky, mist and water at the meeting edge, rather
    // than a page-sized mask that would composite the text and WebKit surfaces.
    func edge(dark: Bool) -> Image {
        let width = 88, height = 768
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0..<height {
            let y = CGFloat(row) / CGFloat(height)
            let ridge = fade(1 - abs(y - 0.225) * 9)
            let water = fade((y - 0.68) * 12)
            let bank = fade((y - 0.88) * 8)
            let shade = dark ? 17 + 7 * ridge + 17 * water - 9 * bank
                             : 246 - 17 * ridge - 11 * water - 24 * bank
            let ripple = noise(1, y * 240) * water * 7
            for col in 0..<width {
                let x = abs((CGFloat(col) + 0.5) * 2 / CGFloat(width) - 1)
                let fiber = noise(CGFloat(col) * 0.24, y * 183)
                let alpha = fade(1 - x * (1.18 + 0.12 * fiber))
                let gray = shade + ripple + fiber * 3
                let k = 4 * (row * width + col)
                pixels[k] = UInt8((gray + (dark ? 0 : 2)) * alpha)
                pixels[k + 1] = UInt8((gray + (dark ? 1 : 0)) * alpha)
                pixels[k + 2] = UInt8((gray + (dark ? 2 : -2)) * alpha)
                pixels[k + 3] = UInt8(alpha * 255)
            }
        }
        let bytes = CGDataProvider(data: Data(pixels) as CFData)!
        let edge = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: bytes, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        return Image(decorative: edge, scale: 1)
    }
}
