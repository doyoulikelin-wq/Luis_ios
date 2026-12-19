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

    static let frameCount = 50
    private static let side = 168
    private static let grains = 2700
    private static let stridePerTurn = 54

    // After one revolution, each grain takes the starting position and
    // lighting of the grain one stride ahead, including at the loop seam.
    private struct Grain {
        let dx, dy, dz, weight, seed, rate, radius: Double
    }

    private static let pattern: [Grain] = (0..<stridePerTurn).map { i in
        let n = Double(i)
        let weight = Double(i * 37 % 101) / 100
        let spread = 0.006 + 0.012 * weight + 0.053 * pow(weight, 4)
        let spin = (n + 0.5) * 2.399963
        let size = sin(n * 743.71)
        let seed = sin(n * 78.233 + 1.17) * 43758.5453
        return Grain(dx: cos(spin) * spread, dy: sin(spin) * spread, dz: size * spread,
                     weight: weight, seed: 2 * .pi * seed, rate: Double(2 + i % 3),
                     radius: 1.0 + 0.36 * size)
    }

    static func render(points: Data, rank: Double, phase: Int) -> UIImage {
        let path = (points.count >= 6 ? points : sample).map { Double(Int8(bitPattern: $0)) / 127 }
        let segments = path.count / 3 - 1
        let turn = Double(phase % frameCount) / Double(frameCount)
        let angle = 2 * Double.pi * turn
        let a = cos(angle - 0.7), b = sin(angle - 0.7)
        // Precess the viewing axis so the depth stays visible even for near-axial paths.
        let tilt = -1.03 + 0.27 * cos(angle)
        let roll = 0.32 * sin(angle)
        let c = cos(tilt), d = sin(tilt)
        let cr = cos(roll), sr = sin(roll)
        let amplitude = 0.084 * rank * (0.44 + 0.56 * rank)
        let brightness = 1 + 0.28 * (1 - rank)
        // One byte per pixel. Use the same camera distance for all views.
        let center = Double(side - 1) * 0.5, zoom = center * 0.91
        var pixels = [UInt8](repeating: 0, count: side * side)
        for i in 0..<grains {
            let grain = pattern[i % stridePerTurn]
            let u = (Double(i) + turn * Double(stridePerTurn)) / Double(grains)
            let position = (u - floor(u)) * Double(segments)
            let j = Int(position) * 3, fraction = position - floor(position)
            func interpolate(_ k: Int) -> Double {
                path[k] + (path[k + 3] - path[k]) * fraction
            }
            let x = interpolate(j) + grain.dx
            let y = interpolate(j + 1) + grain.dy
            let z = interpolate(j + 2) + grain.dz
            let lateral = b * x + a * y
            let depth = c * lateral - d * z
            let scale = 1 / (1 - 0.075 * depth)
            let pulse = sin(grain.seed + angle * grain.rate)
            let horizontal = scale * (a * x - b * y)
            let vertical = scale * (-d * lateral - c * z)
            let px = cr * horizontal - sr * vertical
            let py = sr * horizontal + cr * vertical + amplitude * (0.35 + 0.65 * grain.weight) * pulse
            let glint = pow(max(0, pulse), 6)
            let light = max(0.22, 0.70 + 0.36 * depth)
            let core = min(1, hypot(px, py) / 0.51)
            let intensity = (0.55 + 0.45 * glint + 0.25 * grain.weight) * brightness * light * (0.37 + 0.63 * core)
            let radius = grain.radius * (0.87 + 0.3 * light + 0.3 * glint)
            let sx = center + zoom * px, sy = center + zoom * py
            let cx = Int(sx.rounded()), cy = Int(sy.rounded())
            guard cx >= 1, cy >= 1, cx < side - 1, cy < side - 1 else { continue }
            for row in cy-1...cy+1 {
                let dy = Double(row) - sy
                for col in cx-1...cx+1 {
                    let dx = Double(col) - sx
                    let glow = max(0, 1 - (dx * dx + dy * dy) / (radius * radius))
                    let offset = row * side + col
                    pixels[offset] = UInt8(min(255, Int(pixels[offset]) + Int(intensity * glow * glow * 238)))
                }
            }
        }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8,
                            bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                            bitmapInfo: [], provider: provider, decode: nil, shouldInterpolate: true,
                            intent: .defaultIntent)!
        return UIImage(cgImage: image)
    }
}
