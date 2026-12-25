import SwiftUI

/// All lines have a bounded glyph count. Scale the composition together, including the divider.
struct GuiguiFortuneHeader: View {
    let reading: GuiguiDailyFortune
    let unit: CGFloat
    private let gold = Color(red: 0.44, green: 0.28, blue: 0.10)
    private let vermilion = Color(red: 0.56, green: 0.17, blue: 0.13)

    private func lettering(_ text: String, size: CGFloat = 1, emphasis: Bool = false) -> some View {
        Text(verbatim: text)
            .font(GuiguiType.fixed(unit * size, emphasis: emphasis))
            .fixedSize()
    }

    private func line(_ title: String, _ phrases: [String], tint: Color) -> some View {
        HStack(spacing: 0) {
            lettering(title, size: 1.07, emphasis: true).foregroundStyle(tint)
                .frame(width: unit * 2.2)
                .padding(.trailing, unit * 0.4)
            lettering(phrases[0])
            Circle().fill(gold.opacity(0.72))
                .frame(width: unit * 0.13, height: unit * 0.13)
                .frame(width: unit * 0.62)
            lettering(phrases[1])
        }
        .frame(height: unit * 1.65)
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                lettering("今日运势", size: 0.98, emphasis: true).tracking(unit * 0.10)
                    .frame(height: unit * 1.65)
                lettering(reading.scoreText, size: 1.2, emphasis: true)
                    .foregroundStyle(gold)
                    .frame(height: unit * 1.65)
            }
            .frame(width: unit * 4.9)
            LinearGradient(colors: [.clear, gold.opacity(0.72), .clear], startPoint: .top, endPoint: .bottom)
                .frame(width: 0.8, height: unit * 3.6)
                .frame(width: unit * 1.08)
            VStack(spacing: 0) {
                line("宜", reading.suitable, tint: gold)
                line("不宜", reading.avoid, tint: vermilion)
            }
        }
        .foregroundStyle(ChatInk.ivory)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("home.dailyFortune")
        .accessibilityLabel("今日运势，\(reading.score)分。宜，\(reading.suitable.joined(separator: "、"))。不宜，\(reading.avoid.joined(separator: "、"))。")
    }
}
