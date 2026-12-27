import SwiftUI

struct GuiguiPairResult: View {
    let match: GuiguiPairMatch
    let total: Int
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
                    GuiguiPairReadingBody(match: match, total: total, compact: height < 620,
                                          firstPageHeight: limit - topInset)
                        .padding(.horizontal, min(26, space.size.width * 0.06))
                        .padding(.top, topInset)
                        .padding(.bottom, 4)
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { readingHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: expanded ? 0 : min(readingHeight ?? limit, limit))
                .clipped()
                .allowsHitTesting(!expanded)
                .accessibilityHidden(expanded)
                .accessibilityIdentifier("pair.reading")
                GuiguiPairFollowup(first: match.first, second: match.second, expanded: $expanded)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct GuiguiPairReadingBody: View {
    let match: GuiguiPairMatch
    let total: Int
    let compact: Bool
    var firstPageHeight: CGFloat = .infinity
    @ScaledMetric(relativeTo: .body) private var nameLineHeight: CGFloat = 21
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var numeralSize: CGFloat = 42

    private var colors: PairColors { PairColors(dark: scheme == .dark) }
    private var diameter: CGFloat { compact ? 100 : 116 }
    private var portrait: CGFloat { compact ? 52 : 62 }

    var body: some View {
        let advice = GuiguiPairAdvice.make(match.first, match.second)
        let layout = typeSize.isAccessibilitySize || typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        VStack(alignment: .leading, spacing: compact ? 12 : 18) {
            HStack(alignment: .top, spacing: 4) {
                participant(match.first, seat: .upper)
                score
                participant(match.second, seat: .lower)
            }
            Divider()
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
            layout {
                tip("建议", advice.suggestion, color: .upper)
                tip("避免", advice.avoid, color: .lower)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func participant(_ person: GuiguiPairPerson, seat: PairSeat) -> some View {
        // With the keyboard up, keep the two names together below the fold if even one line cannot fit.
        let avatarBottom = (diameter + portrait) / 2
        let deferNames = typeSize.isAccessibilitySize && firstPageHeight < avatarBottom + 6 + nameLineHeight
        return VStack(spacing: 6) {
            GuiguiPairAvatar(person: person, seat: seat, size: portrait)
                .padding(.top, (diameter - portrait) / 2)
                .frame(minHeight: deferNames ? firstPageHeight : nil, alignment: .top)
            PairName(person: person, centered: true)
                .font(GuiguiType.font(17, emphasis: true))
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minWidth: 0, maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(person.label)
        .accessibilityIdentifier("pair.result.\(seat.id)")
    }

    private var score: some View {
        PairInkText(value: String(total), size: numeralSize * diameter / 116,
                    tone: colors.pine, withUnit: true)
            .frame(width: diameter, height: diameter)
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
