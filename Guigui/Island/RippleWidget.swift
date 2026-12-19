import SwiftUI
import WidgetKit

private struct RippleEntry: TimelineEntry {
    let date: Date
    let path: Data?
    var rank = 0.0
    var settle = false
    var animated = true

    static let sample = RippleEntry(date: .now, path: RippleDust.sample, rank: 0.24)
}

private struct RippleProvider: TimelineProvider {
    func placeholder(in context: Context) -> RippleEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (RippleEntry) -> Void) {
        completion(context.isPreview ? .sample : entries(at: .now).first!)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RippleEntry>) -> Void) {
        let now = Date()
        let timeline = entries(at: now)
        let policy: TimelineReloadPolicy = timeline.count > 2 ? .after(timeline[1].date) : .never
        completion(Timeline(entries: timeline, policy: policy))
    }

    private func entries(at now: Date) -> [RippleEntry] {
        guard let schedule = RippleSchedule.load(), let current = schedule.slot(at: now) else {
            return [RippleEntry(date: now, path: nil)]
        }
        // Only chart changes belong on the timeline. The display clock advances the particles.
        let slots = [current] + schedule.slots.filter { $0.date > now }
        // Archive motion for the current and next two readings. Keep the remaining
        // readings as stills so even a delayed reload changes the hour on time.
        var entries = slots.enumerated().map { index, slot in
            RippleEntry(date: max(now, slot.date), path: schedule.paths[slot.path],
                        rank: slot.rank, settle: slot.settle, animated: index < 3)
        }
        entries.append(RippleEntry(date: schedule.expires, path: nil))
        return entries
    }
}

private struct RippleClock: View {
    let entry: RippleEntry
    let points: Data
    let side: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.redactionReasons) private var redaction

    private var stride: Int {
        if !entry.animated || reduceMotion || dimmed || !redaction.isEmpty { return RippleDust.frameCount }
        if #available(iOS 18, *) { return 1 }
        return 5
    }

    // The last clock glyph is a stencil, never a visible clock. The bundled
    // RippleDial font maps s.t to one cell; iOS 17 uses the seconds digit.
    private var time: Text {
        if #available(iOS 18, *) {
            return Text(.currentDate, format: .dateTime.minute(.twoDigits).second(.twoDigits)
                .secondFraction(.fractional(1)))
        }
        return Text(timerInterval: entry.date...entry.date.addingTimeInterval(86400),
                    countsDown: false, showsHours: false)
    }

    private func window(_ frame: Int) -> some View {
        let cell: CGFloat = 30
        return time
            .environment(\.locale, Locale(identifier: "en_US_POSIX"))
            .font(.custom("RippleDial-Regular", fixedSize: cell))
            .multilineTextAlignment(.trailing)
            .lineLimit(1)
            .frame(width: cell * 8, height: cell, alignment: .trailing)
            .frame(width: cell, height: cell, alignment: .trailing).clipped()
            .scaleEffect(x: 10 * side / cell, y: 5 * side / cell, anchor: .topLeading)
            .offset(x: -CGFloat(frame % 10) * side, y: -CGFloat(frame / 10) * side)
            .frame(width: side, height: side, alignment: .topLeading).clipped()
    }

    var body: some View {
        let step = stride
        ZStack {
            ForEach(0..<(RippleDust.frameCount / step), id: \.self) { index in
                let frame = index * step
                let image = Image(uiImage: RippleDust.render(points: points, rank: entry.rank, phase: frame))
                    .resizable().frame(width: side, height: side)
                if frame == 0 {
                    image
                } else {
                    image.mask { window(frame) }
                }
            }
        }.accessibilityHidden(true)
    }
}

private struct RippleTile: View {
    let entry: RippleEntry

    var body: some View {
        GeometryReader { bounds in
            let side = min(bounds.size.width, bounds.size.height)
            if let points = entry.path {
                VStack(spacing: 0) {
                    RippleClock(entry: entry, points: points, side: side * 0.74)
                    Text(entry.settle ? "宜静" : "宜动")
                        .font(.custom("GuiguiXingkai-Regular", fixedSize: side * 0.165))
                        .foregroundStyle(.white)
                        .frame(height: side * 0.22)
                        .accessibilityHint("打开生辰核，可拖动旋转")
                }
                .frame(width: bounds.size.width, height: bounds.size.height)
                .background(.black)
                .privacySensitive()
            } else {
                Text("打开癸癸").font(.subheadline).foregroundStyle(.white)
                    .frame(width: bounds.size.width, height: bounds.size.height)
            }
        }
        .containerBackground(.black, for: .widget)
        .widgetURL(entry.path == nil ? nil : URL(string: "guigui://ripple"))
    }
}

struct RippleWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: RippleSchedule.kind, provider: RippleProvider()) { entry in
            RippleTile(entry: entry)
        }
        .configurationDisplayName("生辰核")
        .description("星砂自动流转，随时辰看宜动、宜静。轻点可放大并拖动旋转。")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}
