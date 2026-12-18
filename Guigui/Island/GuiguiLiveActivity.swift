import ActivityKit
import SwiftUI
import WidgetKit

private struct IslandPortrait: View {
    let state: GuiguiActivityAttributes.ContentState
    var compact = false
    var body: some View {
        let name = state.wave == 1 ? "IslandWave" : switchImage
        Image(name + (compact ? "Compact" : ""))
            .renderingMode(.original)
            .resizable()
            .scaledToFit()
            .id(name)
            .transition(.scale(scale: 0.86).combined(with: .opacity))
            .animation(.easeInOut(duration: 0.30), value: name)
            .accessibilityLabel("癸癸")
    }
    private var switchImage: String {
        switch state.phase {
        case .idle: return "IslandIdle"
        case .thinking: return "IslandThink"
        case .answering: return "IslandRecord"
        }
    }
}

private func favorable(_ context: ActivityViewContext<GuiguiActivityAttributes>) -> String {
    context.state.visibleFavorable(at: Date(), stale: context.isStale) ?? "待更新"
}

private struct ValidityTime: View {
    let context: ActivityViewContext<GuiguiActivityAttributes>
    var compact = false
    var body: some View {
        if !context.isStale, let expiry = context.state.validUntilEpoch, context.state.favorable != nil {
            let end = Date(timeIntervalSince1970: expiry)
            // The OS can keep a previously rendered activity past staleDate. Show the original deadline with the reading.
            Text("至\(end, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))")
                .font(compact ? .system(size: 8, weight: .regular) : .caption2)
                .foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
        }
    }
}

private struct TouchPetButton: View {
    let id: String
    var body: some View {
        Button(intent: GuiguiPetIntent(activityID: id)) {
            Image(systemName: "hand.tap").font(.body).frame(minWidth: 32, minHeight: 32)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("摸摸癸癸")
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
                IslandPortrait(state: context.state).frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(context.attributes.nickname).font(.headline)
                    Text("此刻喜用 · \(favorable(context))").font(.subheadline)
                        .privacySensitive()
                    ValidityTime(context: context)
                }
                Spacer()
                TouchPetButton(id: context.activityID)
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
                    IslandPortrait(state: context.state).frame(width: 66, height: 60)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.attributes.nickname).font(.headline)
                        Text("此刻喜用 · \(favorable(context))").font(.subheadline).lineLimit(2).privacySensitive()
                        ValidityTime(context: context)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) { TouchPetButton(id: context.activityID).tint(.white) }
            } compactLeading: {
                IslandPortrait(state: context.state, compact: true).frame(width: 23, height: 23)
            } compactTrailing: {
                VStack(spacing: 0) {
                    Text(favorable(context)).font(.system(size: 11, weight: .medium))
                        .lineLimit(1).minimumScaleFactor(0.64).privacySensitive()
                        .accessibilityLabel(favorable(context))
                    ValidityTime(context: context, compact: true)
                }
            } minimal: {
                IslandPortrait(state: context.state, compact: true)
            }
            .keylineTint(Color(white: 0.72))
        }
    }
}
