import SwiftUI

/// Pair the complete thread before taking the transcript's visible page. A local
/// question is the anchor until the server replaces it with the finished pair.
struct TianjiReplyStyle {
    let topic: String
    let compact: Bool

    static func index(_ messages: [GuiguiMessage], visibleFrom start: Int,
                      pending: String?) -> [String: Self] {
        let turns = GuiguiStarTurn.pair(messages, pendingReference: nil, startedAt: nil)
        var result: [String: Self] = [:]
        var previousProfessional = false
        let visible = Set(messages.dropFirst(start).map(\.id))
        for turn in turns {
            let professional = turn.answer?.answerMode == .tianji
            let id = turn.answer?.id ?? turn.id
            if visible.contains(id), professional || id == pending {
                result[id] = Self(topic: turn.topic, compact: previousProfessional)
            }
            previousProfessional = professional
        }
        return result
    }
}

struct GuiguiTianjiReply: View {
    let id: String
    let summary: String
    let style: TianjiReplyStyle
    let streaming: Bool
    let showsShimmer: Bool
    @EnvironmentObject private var store: GuiguiStore
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let ink = Color(red: 0.012, green: 0.067, blue: 0.122)
    private let gold = Color(red: 1, green: 0.87, blue: 0.62)
    private let cyan = Color(red: 0.70, green: 0.92, blue: 1)
    private var stacked: Bool { size >= .xxLarge || summary.count > 54 }
    private var radius: CGFloat { style.compact ? 16 : 22 }
    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: style.compact ? radius : 5,
                               bottomTrailingRadius: radius, topTrailingRadius: radius)
    }

    var body: some View {
        Button(action: open) {
            layout
                .lineLimit(nil)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { landscape }
                .background(ink)
                .clipShape(shape)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .anchorPreference(key: TianjiAnswerAnchorKey.self, value: .bounds) { [id: $0] }
        .contextMenu {
            if !summary.isEmpty {
                Button("复制摘要") { UIPasteboard.general.string = summary }
            }
        }
        .accessibilityRepresentation {
            VStack {
                if !summary.isEmpty {
                    Text(verbatim: summary)
                        .accessibilityIdentifier(streaming ? "chat.partial" : "chat.answer." + id)
                        .accessibilityAction(named: "复制摘要") { UIPasteboard.general.string = summary }
                }
                Button("展开", action: open)
                    .accessibilityValue(Text(style.compact ? "寸景" : "远岫"))
                    .accessibilityHint(Text("展开这一轮的天机回答，" + style.topic))
                    .accessibilityIdentifier(streaming ? "chat.tianji.pending" : "chat.tianji." + id)
            }
            .accessibilityElement(children: .contain)
        }
    }

    private func open() {
        _ = store.chat.openTianji(id)
    }

    @ViewBuilder private var layout: some View {
        if stacked {
            VStack(alignment: .leading, spacing: 12) {
                if style.compact {
                    HStack(spacing: 14) {
                        medallion.frame(width: 68, height: 68)
                        heading
                    }
                } else {
                    heading.padding(.top, 72)
                }
                excerpt
                expand
            }
            .padding(18)
        } else if style.compact {
            HStack(spacing: 16) {
                medallion.frame(width: 88, height: 88)
                VStack(alignment: .leading, spacing: 7) {
                    heading
                    excerpt
                    expand
                }
            }
            .padding(16)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                heading
                excerpt
                expand.padding(.top, 4)
            }
            .padding(.leading, 20).padding(.trailing, 118).padding(.vertical, 19)
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("天机", systemImage: "sparkle")
                .font(GuiguiType.text(.subheadline, emphasis: true)).foregroundStyle(gold)
            Text(verbatim: style.topic)
                .font(GuiguiType.font(style.compact ? 19 : 22, emphasis: true))
                .foregroundStyle(.white)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var excerpt: some View {
        Text(verbatim: summary)
            .font(.custom("PingFangSC-Regular", size: 17, relativeTo: .body)).lineSpacing(4)
            .foregroundStyle(Color(red: 0.90, green: 0.96, blue: 1))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var expand: some View {
        HStack(spacing: 6) {
            Text("展开").font(GuiguiType.text(.subheadline))
            Image(systemName: "arrow.up.right").font(.footnote)
        }
        .foregroundStyle(cyan)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var medallion: some View {
        mountain.clipShape(Circle())
            .overlay { Circle().stroke(gold.opacity(0.8), lineWidth: 1).padding(-3) }
    }

    @ViewBuilder private var landscape: some View {
        if style.compact {
            LinearGradient(colors: [Color(red: 0.025, green: 0.19, blue: 0.30), ink],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        } else if stacked {
            VStack(spacing: 0) {
                mountain.frame(height: 140)
                    .mask(LinearGradient(stops: [.init(color: .white, location: 0.35),
                                                  .init(color: .clear, location: 0.82)],
                                         startPoint: .top, endPoint: .bottom))
                Spacer(minLength: 0)
            }
        } else {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                mountain.frame(width: 216)
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                                  .init(color: .white.opacity(0.16), location: 0.46),
                                                  .init(color: .white, location: 0.74)],
                                         startPoint: .leading, endPoint: .trailing))
            }
        }
    }

    // Keep the bend in the river visible without stretching the portrait artwork.
    private var mountain: some View {
        GeometryReader { proxy in
            Image("TianjiLandscape")
                .resizable().scaledToFill()
                .frame(width: proxy.size.width, height: proxy.size.height)
                .offset(y: -max(0, proxy.size.width * 1847 / 851 - proxy.size.height) * (style.compact ? 0.17 : 0.24))
        }
        .clipped()
        .overlay {
            if showsShimmer && !reduceMotion {
                TianjiCardShimmer(compact: style.compact)
                    .allowsHitTesting(false)
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}
