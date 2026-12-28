import SwiftUI

// The landscape stays full-screen behind the safe areas and the keyboard.
struct InkChatBackdrop: View {
    let star: Bool
    let landing: Bool
    @Environment(\.colorScheme) private var scheme

    private var asset: String {
        if star { return scheme == .dark ? "InkTianjiNight" : "InkTianjiDay" }
        return scheme == .dark ? "InkRenliNight" : "InkRenliDay"
    }

    var body: some View {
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

// Only the rail scrolls horizontally. The background and touch ink belong to Home.
struct GuiguiStarSky: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    let turns: [GuiguiStarTurn]
    let selected: String
    let select: (GuiguiStarTurn) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(turns.indices, id: \.self) { index in
                        star(turns[index], number: index + 1).id(turns[index].id)
                    }
                }
                .padding(.horizontal, 12)
            }
            .defaultScrollAnchor(.center)
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("chat.timeline")
            .onChange(of: selected, initial: true) { old, id in
                withAnimation(old == id || reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
            .onChange(of: typeSize) { proxy.scrollTo(selected, anchor: .center) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .background {
            GeometryReader { area in
                let w = area.size.width
                let y = area.size.height * 0.5
                Path { path in
                    path.move(to: CGPoint(x: 0.08 * w, y: y + 15))
                    path.addQuadCurve(to: CGPoint(x: 0.92 * w, y: y + 15),
                                      control: CGPoint(x: 0.5 * w, y: y - 15))
                }
                .stroke(LinearGradient(colors: [.clear, Color.orange.opacity(0.52), .clear],
                                       startPoint: .leading, endPoint: .trailing), lineWidth: 0.8)
            }
            .allowsHitTesting(false)
        }
        .padding(.top, 4)
    }

    private func star(_ turn: GuiguiStarTurn, number: Int) -> some View {
        let current = turn.id == selected
        let gold = Color(red: 1, green: 0.86, blue: 0.54)
        return Button { select(turn) } label: {
            HStack(spacing: 5) {
                Image(systemName: "sparkle")
                    .font(.system(size: 14))
                    .foregroundStyle(current ? gold : Color(red: 0.69, green: 0.85, blue: 0.96))
                    .shadow(color: current ? .orange : .clear, radius: 6)
                Text(verbatim: turn.orbitLabel(number: number))
                    .font(GuiguiType.font(16, emphasis: current))
                    .foregroundStyle(current ? gold : .white)
                    .fixedSize()
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .background(
                EllipticalGradient(colors: [.black.opacity(0.84), .clear], startRadiusFraction: 0.25,
                                   endRadiusFraction: 0.54)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("第\(number)问，\(turn.question?.content ?? turn.topic)")
        .accessibilityValue(turn.dateLabel)
        .accessibilityAddTraits(current ? .isSelected : [])
        .accessibilityIdentifier("chat.star.turn." + turn.starID)
    }
}
