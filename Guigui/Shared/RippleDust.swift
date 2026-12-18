import UIKit

/// Widget-sized projection of the same arc-length samples as core-ripple.js.
/// The path positions grains; it is never stroked.
enum RippleDust {
    // Gallery illustration only. No saved account or birth data is used.
    static let sample: Data = {
        var data = Data()
        for i in 0...1440 {
            let t = Double(i) * .pi / 720
            let r = 0.64 + 0.29 * cos(5 * t)
            let x = r * cos(3 * t)
            let y = r * sin(3 * t)
            let z = 0.54 * sin(5 * t)
            for value in [x, y, z] {
                data.append(UInt8(bitPattern: Int8((127 * value).rounded())))
            }
        }
        return data
    }()

    private struct Grain {
        let x, y, radius, intensity: Double
    }

    static func render(points: Data, rank: Double, phase: Int) -> UIImage {
        let path = (points.count >= 6 ? points : sample).map { Double(Int8(bitPattern: $0)) / 127 }
        let segments = path.count / 3 - 1
        let angle = Double(phase % 12) * .pi / 6
        let a = cos(angle - 0.7), b = sin(angle - 0.7)
        let c = cos(-1.03), d = sin(-1.03)
        let amplitude = 0.084 * rank * (0.44 + 0.56 * rank)
        let brightness = 1 + 0.28 * (1 - rank)
        var cloud = [Grain]()
        cloud.reserveCapacity(2400)
        var left = Double.infinity, right = -Double.infinity
        var top = Double.infinity, bottom = -Double.infinity
        for i in 0..<2400 {
            let n = Double(i)
            let weight = Double(i * 37 % 101) / 100
            let spread = 0.006 + 0.012 * weight + 0.053 * pow(weight, 4)
            let u = n * 0.618033989 + Double(i % 7 + 1) * angle * 0.003
            let position = (u - floor(u)) * Double(segments)
            let j = Int(position) * 3, fraction = position - floor(position)
            func interpolate(_ k: Int) -> Double {
                path[k] + (path[k + 3] - path[k]) * fraction
            }
            let spin = (n + 0.5) * 2.399963
            let size = sin(n * 743.71)
            let x = interpolate(j) + cos(spin) * spread
            let y = interpolate(j + 1) + sin(spin) * spread
            let z = interpolate(j + 2) + size * spread
            let side = b * x + a * y
            let depth = c * side - d * z
            let scale = 1 / (1 - 0.075 * depth)
            let flicker = sin(n * 78.233 + 1.17) * 43758.5453
            let pulse = sin(2 * .pi * flicker + angle * Double(1 + i % 4))
            let px = scale * (a * x - b * y)
            let py = scale * (-d * side - c * z) + amplitude * (0.35 + 0.65 * weight) * pulse
            let glint = pow(max(0, pulse), 6)
            let light = max(0.22, 0.70 + 0.36 * depth)
            let core = min(1, hypot(px, py) / 0.51)
            let intensity = (0.55 + 0.45 * glint + 0.25 * weight) * brightness * light * (0.37 + 0.63 * core)
            let radius = (3.5 + 1.4 * size) * (0.83 + 0.32 * light + 0.3 * glint)
            cloud.append(Grain(x: px, y: py, radius: radius, intensity: min(1, intensity)))
            left = min(left, px)
            right = max(right, px)
            top = min(top, py)
            bottom = max(bottom, py)
        }

        let zoom = 336 / max(right - left, bottom - top)
        let midX = (left + right) / 2, midY = (top + bottom) / 2
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: CGSize(width: 360, height: 360), format: format).image { renderer in
            let context = renderer.cgContext
            context.setBlendMode(.plusLighter)
            let stops = [1.0, 0.95, 0.38, 0.095, 0].map { CGColor(gray: 1, alpha: $0) }
            guard let star = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(), colors: stops as CFArray,
                                        locations: [0, 0.14, 0.26, 0.46, 1]) else { return }
            for grain in cloud {
                let p = CGPoint(x: 180 + (grain.x - midX) * zoom, y: 180 + (grain.y - midY) * zoom)
                context.setAlpha(grain.intensity)
                context.drawRadialGradient(star, startCenter: p, startRadius: 0,
                                           endCenter: p, endRadius: grain.radius, options: [])
            }
        }
    }
}
