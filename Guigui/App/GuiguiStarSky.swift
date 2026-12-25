import SwiftUI

// The landscape stays full-screen behind the safe areas and the keyboard.
struct InkChatBackdrop: View {
    let star: Bool
    @EnvironmentObject private var store: GuiguiStore
    @Environment(\.colorScheme) private var scheme

    private var asset: String {
        if star { return scheme == .dark ? "InkTianjiNight" : "InkTianjiDay" }
        return scheme == .dark ? "InkRenliNight" : "InkRenliDay"
    }

    var body: some View {
        let landing = !star && !store.chatStarted
        let image = Image(decorative: asset)
        Canvas { context, size in
            let w = size.width, h = size.height
            guard w > 0, h > 0 else { return }
            let art = context.resolve(image)
            // Give the fortune header room above the arch and keep the pavilion below the toolbar.
            let landmark = landing ? min(228, h * 0.30) : min(star ? 123 : 121, h * 0.16)
            let ridge: CGFloat = star ? 0.119 : 0.133
            let inset = max(0, (landmark - h * ridge) / (1 - ridge))
            let bleed = w * (landing ? 0.17 : (star ? 0.11 : 0))
            let rect = CGRect(x: -bleed, y: inset, width: w + bleed, height: h - inset)
            // Stretch only the blank sky above the ridge. Both pieces meet at the same source row.
            if inset > 0 {
                let join = inset + rect.height * 0.075
                var top = context
                top.clip(to: Path(CGRect(x: 0, y: 0, width: w, height: join + 1)))
                top.draw(art, in: CGRect(x: -bleed, y: 0, width: rect.width, height: join / 0.075))
                context.clip(to: Path(CGRect(x: 0, y: join, width: w, height: h - join)))
            }
            context.draw(art, in: rect)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// The question slip and the input use the same paper, hairline and ink in each appearance.
struct InkChatPalette {
    let star: Bool
    let dark: Bool

    private func color(_ day: UInt32, _ night: UInt32) -> Color {
        let rgb = dark ? night : day
        return Color(red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255,
                     blue: Double(rgb & 255) / 255)
    }

    var ink: Color { star ? color(0x202827, 0xF5F6F4) : color(0x202020, 0xF2F2F2) }
    var secondary: Color { star ? color(0x665D51, 0xD5CEBF) : color(0x5A5A5A, 0xC6C6C6) }
    var tint: Color { star ? color(0x80602F, 0xE3C58D) : color(0x535353, 0xBCBCBC) }
    var title: Color { star ? color(0x61451F, 0xF2D9AA) : color(0x282828, 0xEDEDED) }
    var send: Color { star ? color(0x6D5025, 0xEED39E) : color(0x303030, 0xDEDEDE) }
    var paper: Color { star ? color(0xFFFEFA, 0x212121) : color(0xFFFFFF, 0x272727) }
    var wash: Color { star ? color(0xF0ECE1, 0x2B2924) : color(0xF6F6F6, 0x212121) }
    var rule: Color { tint.opacity(star ? (dark ? 0.36 : 0.32) : (dark ? 0.29 : 0.21)) }
    var question: Color { color(0x332921, 0xF6EFE2) }
    var slip: Color { color(0xF0EBDF, 0x2F2C26) }
}

struct GuiguiStarSky: View, Animatable {
    var position: CGFloat
    private var keyboardProgress: CGFloat
    private let waypoints: [CGPoint]
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // StarTrackStage supplies the actual centres of the visible stars, oldest first.
    init(position: CGFloat, keyboard: Bool, waypoints: [CGPoint] = []) {
        self.position = position
        keyboardProgress = keyboard ? 1 : 0
        self.waypoints = waypoints
    }

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(position, keyboardProgress) }
        set { position = newValue.first; keyboardProgress = newValue.second }
    }

    var body: some View {
        let gold = InkChatPalette(star: true, dark: scheme == .dark).tint
        let travel = reduceMotion ? 0 : position * 0.85 + keyboardProgress
        ZStack {
            Canvas { context, size in
                let height = min(220, size.height * 0.43)
                for (index, point) in Self.lights.enumerated() {
                    let phase = travel + CGFloat(index) * 2.7
                    let r: CGFloat = index.isMultiple(of: 4) ? 1.2 : 0.7
                    let x = point.x * size.width
                    let y = point.y * height + 3 * sin(phase)
                    let dot = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
                    context.fill(Path(ellipseIn: dot), with: .color(gold.opacity(0.48 + 0.21 * cos(Double(phase)))))
                }
            }
            ForEach(waypoints.indices.dropFirst(), id: \.self) { i in
                StarArc(start: waypoints[i - 1], end: waypoints[i])
                    .stroke(gold.opacity(scheme == .dark ? 0.44 : 0.37), lineWidth: 0.8)
            }
        }
        .transaction { if reduceMotion { $0.animation = nil } }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static let lights: [CGPoint] = [
        CGPoint(x: 0.044, y: 0.27), CGPoint(x: 0.072, y: 0.39), CGPoint(x: 0.29, y: 0.12),
        CGPoint(x: 0.38, y: 0.33), CGPoint(x: 0.48, y: 0.022), CGPoint(x: 0.17, y: 0.64),
        CGPoint(x: 0.053, y: 0.78), CGPoint(x: 0.61, y: 0.08), CGPoint(x: 0.93, y: 0.11)
    ]
}

private struct StarArc: Shape {
    var start: CGPoint
    var end: CGPoint

    var animatableData: AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData> {
        get { AnimatablePair(start.animatableData, end.animatableData) }
        set { start.animatableData = newValue.first; end.animatableData = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: start.x + (end.x - start.x) * x, y: start.y + (end.y - start.y) * y)
        }
        let forward = end.x > start.x
        var path = Path()
        path.move(to: start)
        path.addCurve(to: end, control1: forward ? point(0.18, 0.45) : point(0.37, 0.01),
                     control2: forward ? point(0.52, 0.93) : point(0.78, 0.22))
        return path
    }
}

struct GuiguiStarInscription: View {
    let text: String
    let imageCount: Int
    let reference: String?
    let compact: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    private var palette: InkChatPalette { InkChatPalette(star: true, dark: scheme == .dark) }

    var body: some View {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let citation = reference?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let words = question.isEmpty ? (citation.isEmpty && imageCount > 0 ? "图片" : citation) : question
        if !words.isEmpty {
            let shape = UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 14,
                                               bottomTrailingRadius: 4, topTrailingRadius: 14)
            // The stage aligns the button to the bottom of its slot. Only paint the chosen preview.
            ViewThatFits(in: .vertical) {
                sheet(words, question: question, citation: citation, lines: 4, tight: compact)
                sheet(words, question: question, citation: citation, lines: 3, tight: true)
                sheet(words, question: question, citation: citation, lines: 2, tight: true)
                sheet(words, question: question, citation: citation, lines: 1, tight: true)
                HStack(spacing: 6) {
                    HStack(spacing: 4) {
                        Text("你问").font(GuiguiKai.font(13, emphasis: true))
                        indicators(citation: citation, showReference: false)
                        wordCount(question)
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .fixedSize()
                    message(words, size: 15, lines: 1, tight: true)
                }
                .padding(.horizontal, 10).padding(.vertical, 3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(palette.title)
            .background {
                shape.fill(LinearGradient(colors: [palette.wash, palette.slip],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                    .opacity(opaque || contrast == .increased ? 1 : 0.92)
                    .overlay { shape.strokeBorder(contrast == .increased ? palette.tint : palette.rule, lineWidth: 0.85) }
            }
            .accessibilityElement(children: .combine)
            .allowsHitTesting(false)
        }
    }

    private func sheet(_ words: String, question: String, citation: String, lines: Int, tight: Bool) -> some View {
        VStack(alignment: .leading, spacing: tight ? 3 : 6) {
            heading(question: question, citation: citation)
                .fixedSize(horizontal: false, vertical: true)
            message(words, size: tight ? 16 : 17, lines: lines, tight: tight)
        }
        .padding(.horizontal, tight ? 12 : 18)
        .padding(.vertical, tight ? 5 : 10)
    }

    private func message(_ words: String, size: CGFloat, lines: Int, tight: Bool) -> some View {
        Text(verbatim: words)
            .font(GuiguiType.font(size))
            .foregroundStyle(palette.question)
            .tracking(tight ? 0.3 : 0.6)
            .lineSpacing(tight ? 2 : 4)
            .multilineTextAlignment(.leading)
            .lineLimit(lines)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func wordCount(_ question: String) -> some View {
        if !question.isEmpty {
            Text("\(question.count) 字")
                .font(GuiguiType.font(12).monospacedDigit())
                .foregroundStyle(palette.secondary)
                .fixedSize()
        }
    }

    private func heading(question: String, citation: String) -> some View {
        HStack(spacing: 6) {
            indicators(citation: citation, showReference: !question.isEmpty)
            wordCount(question)
            LinearGradient(colors: [.clear, palette.rule], startPoint: .leading, endPoint: .trailing)
                .frame(minWidth: 8, maxWidth: .infinity).frame(height: 1)
                .overlay(alignment: .trailing) {
                    Rectangle().stroke(palette.tint, lineWidth: 0.8)
                        .frame(width: 5, height: 5).rotationEffect(.degrees(45))
                }
            Text("你问").font(GuiguiKai.font(14, emphasis: true)).tracking(1.4)
                .padding(.leading, 3).fixedSize()
        }
        .lineLimit(1)
    }

    private func indicators(citation: String, showReference: Bool) -> some View {
        HStack(spacing: 4) {
            if imageCount > 0 {
                Image(systemName: imageCount > 1 ? "photo.stack" : "photo")
                    .font(.footnote).accessibilityLabel("图片")
                if imageCount > 1 { Text("\(imageCount)张").font(GuiguiType.font(13)).fixedSize() }
            }
            if !citation.isEmpty {
                Image(systemName: "quote.opening").font(.footnote).accessibilityLabel("引用")
                if showReference { Text(verbatim: citation).font(GuiguiType.font(13)).lineLimit(1) }
            }
        }
        .foregroundStyle(palette.secondary)
    }
}
