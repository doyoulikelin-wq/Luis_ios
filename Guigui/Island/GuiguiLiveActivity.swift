import ActivityKit
import SwiftUI
import WidgetKit

private struct IslandPortrait: View {
    let context: ActivityViewContext<GuiguiActivityAttributes>
    var compact = false

    var body: some View {
        let index = context.attributes.portraitIndex
        let waving = context.state.wave == 1
        let pose = "\(context.state.phase.rawValue)-\(context.state.wave)"
        // Mirror the same spirit when petted, retaining its phase and the
        // original island footprint. 知春 faces left in the source atlas.
        let angle = tilt * (index == 5 ? -1 : 1) * (waving ? -1 : 1)
        Image("IslandSpirit\(index)" + (compact ? "Compact" : ""))
            .renderingMode(.original)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .scaleEffect(x: waving ? -1 : 1, y: 1)
            .rotationEffect(.degrees(angle))
            .scaleEffect(1 - CGFloat(abs(angle)) / 100)
            .id(pose)
            .transition(.scale(scale: 0.86).combined(with: .opacity))
            .animation(.easeInOut(duration: 0.30), value: pose)
            .accessibilityLabel(context.attributes.nickname)
    }

    private var tilt: Double {
        switch context.state.phase {
        case .idle: return context.state.wave == 1 ? -10 : 0
        case .thinking: return -16
        case .answering: return 10
        }
    }
}

private func favorable(_ context: ActivityViewContext<GuiguiActivityAttributes>) -> String {
    context.state.visibleFavorable(at: Date(), stale: context.isStale) ?? "待更新"
}

private func compactFavorable(_ value: String) -> String {
    if value.hasPrefix("无需") { return "无需" }
    if value.hasSuffix("未填") { return "未填" }
    let label = value.filter { !$0.isWhitespace && $0 != "、" }
    if label.contains("或") { return label.count <= 3 ? label : "多组" }
    // Push updates can mark members of a single group as 主 or 辅.
    let group = value.contains("、") ? label.filter { $0 != "主" && $0 != "辅" } : label
    return group.count <= 3 ? group : "详见"
}

private struct ValidityTime: View {
    let context: ActivityViewContext<GuiguiActivityAttributes>
    var compact = false
    var body: some View {
        if !context.isStale, let expiry = context.state.validUntilEpoch, context.state.favorable != nil {
            let end = Date(timeIntervalSince1970: expiry)
            // The OS can keep a previously rendered activity past staleDate. Show the original deadline with the reading.
            // Xingkai SC has proportional digits even with tabular figures requested.
            let time = Text(end, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                .font(compact ? .system(size: 8) : .caption).monospacedDigit()
            Text("至\(time)")
                .font(compact ? GuiguiType.fixed(8) : GuiguiType.text(.caption, emphasis: true))
                .foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

private struct TouchPetButton: View {
    let context: ActivityViewContext<GuiguiActivityAttributes>
    var body: some View {
        Button(intent: GuiguiPetIntent(activityID: context.activityID)) {
            Image(systemName: "hand.tap").font(.body).frame(minWidth: 32, minHeight: 32)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("摸摸\(context.attributes.nickname)")
    }
}

@main
struct GuiguiWidgets: WidgetBundle {
    var body: some Widget {
        RippleWidget()
        GuiguiLiveActivity()
    }
}

struct GuiguiLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GuiguiActivityAttributes.self) { context in
            HStack(spacing: 12) {
                IslandPortrait(context: context).frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(context.attributes.nickname).font(GuiguiType.text(.headline, emphasis: true))
                    Text("此刻喜用 · \(favorable(context))").font(GuiguiType.text(.subheadline))
                        .privacySensitive()
                    ValidityTime(context: context)
                }
                Spacer()
                TouchPetButton(context: context)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .activityBackgroundTint(.black)
            .foregroundStyle(.white)
            .tint(.white)
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    IslandPortrait(context: context).frame(width: 66, height: 60)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.attributes.nickname).font(GuiguiType.text(.headline, emphasis: true))
                        Text("此刻喜用 · \(favorable(context))").font(GuiguiType.text(.subheadline))
                            .lineLimit(2).privacySensitive()
                        ValidityTime(context: context)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) { TouchPetButton(context: context).tint(.white) }
            } compactLeading: {
                IslandPortrait(context: context, compact: true).frame(width: 23, height: 23)
            } compactTrailing: {
                VStack(spacing: 0) {
                    let full = favorable(context)
                    let label = compactFavorable(full)
                    Text(label).font(GuiguiType.fixed(label.count == 3 ? 9 : 11, emphasis: true))
                        .lineLimit(1).fixedSize(horizontal: true, vertical: false).privacySensitive()
                        .accessibilityLabel(full)
                    ValidityTime(context: context, compact: true)
                        .offset(y: -3)
                }
            } minimal: {
                IslandPortrait(context: context, compact: true)
            }
            .keylineTint(Color(white: 0.72))
        }
    }
}
