import AppIntents
import CoreText
import SwiftUI
import UIKit
import WidgetKit
#if DEBUG
import os
#endif

struct TurnRippleIntent: AppIntent {
    static let title: LocalizedStringResource = "转动生辰核"
    static let isDiscoverable = false
    static var phase: Int { UserDefaults.standard.integer(forKey: "ripple.angle") }

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set((Self.phase + 1) % 12, forKey: "ripple.angle")
        return .result()
    }
}

private struct RippleEntry: TimelineEntry {
    let date: Date
    let path: Data?
    var rank = 0.0
    var settle = false
    var phase = 0
    var sampleTitle: UIImage?

    var title: String { settle ? "宜静" : "宜动" }
}

private struct RippleProvider: TimelineProvider {
    func placeholder(in context: Context) -> RippleEntry { sample(in: context) }

    func getSnapshot(in context: Context, completion: @escaping (RippleEntry) -> Void) {
        completion(context.isPreview ? sample(in: context) : entries(at: .now).first!)
    }

    private func sample(in context: Context) -> RippleEntry {
        var entry = RippleEntry(date: .now, path: RippleDust.sample, rank: 0.24)
        let side = min(context.displaySize.width, context.displaySize.height)
        entry.sampleTitle = renderTitle(entry.title, side: side)
        #if DEBUG
        let hasBold = GuiguiType.isInstalled(GuiguiType.bold)
        Logger().notice("RippleWidget sample preview=\(context.isPreview) bold=\(hasBold) titleRendered=\(entry.sampleTitle != nil)")
        #endif
        return entry
    }

    // The gallery can substitute its own font. Draw only the sample title in the provider.
    private func renderTitle(_ title: String, side: CGFloat) -> UIImage? {
        guard side > 0, let font = UIFont(name: GuiguiType.bold, size: side * 0.165),
              font.fontName == GuiguiType.bold else { return nil }
        let characters = Array(title.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        guard CTFontGetGlyphsForCharacters(font as CTFont, characters, &glyphs, characters.count) else { return nil }

        let line = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: UIColor.white])
        let size = line.size()
        let box = CGSize(width: side, height: side * 0.24)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        return UIGraphicsImageRenderer(size: box, format: format).image { _ in
            line.draw(at: CGPoint(x: (box.width - size.width) / 2, y: (box.height - size.height) / 2))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RippleEntry>) -> Void) {
        let now = Date()
        let timeline = entries(at: now)
        let policy: TimelineReloadPolicy = timeline.count > 1 ? .after(now.addingTimeInterval(4 * 3600)) : .never
        completion(Timeline(entries: timeline, policy: policy))
    }

    private func entries(at now: Date) -> [RippleEntry] {
        guard let schedule = RippleSchedule.load(), schedule.slot(at: now) != nil else {
            return [RippleEntry(date: now, path: nil)]
        }
        // The next four hours include intermediate viewpoints. Also schedule
        // each remaining hour boundary in case the system defers a reload.
        var dates = [now] + schedule.slots.map(\.date).filter { $0 > now }
        let step: TimeInterval = 20 * 60
        var angleDate = Date(timeIntervalSince1970: (floor(now.timeIntervalSince1970 / step) + 1) * step)
        while angleDate < min(schedule.expires, now.addingTimeInterval(4 * 3600)) {
            if !dates.contains(where: { abs($0.timeIntervalSince(angleDate)) < 300 }) {
                dates.append(angleDate)
            }
            angleDate.addTimeInterval(step)
        }
        let offset = TurnRippleIntent.phase
        var entries = dates.sorted().compactMap { date -> RippleEntry? in
            guard let slot = schedule.slot(at: date) else { return nil }
            let phase = (Int(date.timeIntervalSince1970 / step) + offset) % 12
            return RippleEntry(date: date, path: schedule.paths[slot.path], rank: slot.rank,
                               settle: slot.settle, phase: phase)
        }
        entries.append(RippleEntry(date: schedule.expires, path: nil))
        return entries
    }
}

private struct RippleTile: View {
    let entry: RippleEntry
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { bounds in
            let side = min(bounds.size.width, bounds.size.height)
            if let points = entry.path {
                VStack(spacing: 0) {
                    Button(intent: TurnRippleIntent()) {
                        Image(uiImage: RippleDust.render(points: points, rank: entry.rank, phase: entry.phase))
                            .resizable().scaledToFit()
                            .rotationEffect(.degrees(reduceMotion ? 0 : Double(entry.phase % 4) * 9 - 13.5))
                            .contentTransition(.opacity)
                            .animation(reduceMotion ? nil : .easeInOut(duration: 1.8), value: entry.phase)
                            .frame(width: side, height: side * 0.70)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("转动生辰核")
                    Group {
                        if let image = entry.sampleTitle {
                            Image(uiImage: image).resizable().scaledToFit()
                                .accessibilityLabel(Text(entry.title))
                        } else {
                            Text(entry.title)
                                .font(GuiguiType.fixed(side * 0.165, emphasis: true))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(height: side * 0.24)
                    .accessibilityHint("打开连续动画")
                }
                .frame(width: bounds.size.width, height: bounds.size.height)
                .privacySensitive()
            } else {
                Text("打开癸癸").font(GuiguiType.text(.subheadline)).foregroundStyle(.white)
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
        .description("随流时查看宜动、宜静，轻点星砂转动视角。")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}
