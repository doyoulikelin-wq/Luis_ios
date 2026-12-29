import SwiftUI
import UIKit

struct GuiguiShapeWindow: View {
    let onChat: () -> Void
    let onEdit: () -> Void
    var backLabel = "返回聊天"
    var restoring: GuiguiShapeContext? = nil
    var onAsk: (() -> Void)? = nil
    @EnvironmentObject private var store: GuiguiStore
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var orbit = FlowStore()
    @State private var locating = false
    @State private var openedFlow = false
    @State private var showingPeriod = false
    @State private var reading = ShapeSkyReading()
    @State private var linkSelection: ShapeSkyChannelCommand?
    @State private var scope: GuiguiStore.ShapeScope?
    @State private var recorded = false
    @State private var hasReading = false
    @State private var skyCollapsed = false
    @State private var inspectorAtTop = true
    @State private var beganAtTop: Bool?
    private struct Visit: Equatable {
        let profile: GuiguiProfile?
        let scope: GuiguiStore.ShapeScope?
    }

    private var restoration: GuiguiShapeContext? {
        restoring.flatMap { store.accepts($0) ? $0 : nil }
    }

    private var reference: GuiguiShapeContext? {
        guard hasReading, !reading.error, !reading.loading, !orbit.isLoading,
              let scope, scope == store.shapeScope, let frame = orbit.frame else { return nil }
        let natal = reading.selected == "natal"
        guard natal || (orbit.errorMessage == nil && reading.epochMs == frame.epochMs) else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = Date(timeIntervalSince1970: (natal ? frame.birthMs : frame.epochMs) / 1000)
        let element = ["木","火","土","金","水"].contains(reading.screen) ? reading.screen : nil
        return GuiguiShapeContext(profile_revision: scope.revision, layer: reading.selected,
            observed_at: iso.string(from: date), timezone: orbit.observationZone.identifier,
            screen: element != nil ? "element" : reading.screen, element: element,
            pillar: natal ? nil : reading.pillar, channel: natal ? nil : reading.channel,
            target_slot: natal ? nil : reading.targetSlot, split: reading.screen == "all" ? reading.split : nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button {
                    rememberVisit(asking: false)
                    onChat()
                } label: {
                    Label {
                        Text("返回").font(GuiguiType.font(16))
                    } icon: {
                        Image(systemName: "chevron.backward").font(.callout)
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityLabel(backLabel)
                .accessibilityIdentifier("shape.back")
                .fixedSize()
                .frame(maxWidth: .infinity, alignment: .leading)

                if orbit.frame != nil {
                    Button { setSkyCollapsed(!skyCollapsed) } label: {
                        HStack(spacing: 6) {
                            Text("命的形状").font(GuiguiType.font(20, emphasis: true)).tracking(1.5)
                            Image(systemName: skyCollapsed ? "chevron.down" : "chevron.up")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(ShapeInk.secondary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("shape.sky.toggle")
                    .accessibilityLabel(skyCollapsed ? "展开动力核" : "收起动力核")
                } else {
                    Text("命的形状").font(GuiguiType.font(20, emphasis: true)).tracking(1.5).accessibilityAddTraits(.isHeader)
                }

                let needsLongitude = store.canDisplayChart && !store.canReadBirth
                Button {
                    if needsLongitude { onEdit(); return }
                    guard reference != nil else { return }
                    GuiguiUsage.shared.record("shape.ask")
                    rememberVisit(asking: true)
                    (onAsk ?? onChat)()
                } label: {
                    Text(needsLongitude ? "补经度" : "问\(store.spiritName)")
                        .font(GuiguiType.font(16))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(Color(white: 0.84), in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(!needsLongitude && (reference == nil || store.sending || store.loadingMessages))
                .buttonStyle(.plain)
                .accessibilityIdentifier("shape.ask")
                .fixedSize()
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
            .simultaneousGesture(foldGesture(canExpand: true))

            if !store.profileLoaded {
                if let issue = store.profileLoadIssue {
                    emptyState(issue, action: "重新读取") { Task { await store.loadProfile() } }
                } else { loading("正在读取生辰资料") }
            } else if !store.canDisplayChart {
                emptyState(store.needsBirthInfo, action: "填写生辰资料", perform: onEdit)
            } else if orbit.frame != nil {
                workspace
            } else if let message = orbit.errorMessage {
                if let profile = store.profile {
                    emptyState(message, action: "重新计算") { loadOrbit(profile) }
                } else { emptyState(message, action: "编辑生辰资料", perform: onEdit) }
            } else { loading("正在生成生辰核与流盘") }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            Image(decorative: "shape-paper").resizable(resizingMode: .tile)
                .background(ShapeInk.background).ignoresSafeArea()
        }
        .foregroundStyle(ShapeInk.paper)
        .tint(ShapeInk.paper)
        .buttonStyle(ShapeInkPress())
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $locating) {
            if let frame = orbit.frame {
                ShapeTimePicker(frame: frame, selected: orbit.seekTargetMs ?? frame.epochMs, zone: orbit.observationZone,
                                select: { date in orbit.seek(to: date.timeIntervalSince1970 * 1000); locating = false },
                                cancel: { locating = false })
            }
        }
        .task(id: Visit(profile: store.profile, scope: store.shapeScope)) {
            scope = store.shapeScope
            let savedView = restoration
            openedFlow = savedView != nil && savedView?.layer != "natal"
            showingPeriod = false
            skyCollapsed = false
            hasReading = false
            linkSelection = nil
            reading = ShapeSkyReading()
            if store.canDisplayChart, let saved = store.profile {
                loadOrbit(saved)
            }
            else {
                orbit.stop()
                if !store.profileLoaded { await store.loadProfile() }
            }
        }
        .onChange(of: scene) { _, phase in if phase != .active { orbit.pause() } }
        .onDisappear {
            if !recorded { rememberVisit(asking: false) }
            orbit.stop()
        }
    }

    private func loadOrbit(_ profile: GuiguiProfile) {
        let saved = restoration
        let instant = saved?.layer == "natal" ? nil : saved?.observedDate.map { ($0.timeIntervalSince1970 * 1000).rounded() }
        orbit.load(profile, playWhenReady: false, at: instant,
                   zone: saved.flatMap { TimeZone(identifier: $0.timezone) } ?? .current)
    }

    private func rememberVisit(asking: Bool) {
        guard let scope, scope == store.shapeScope else { return }
        // Browsing another layer and going back must not silently replace a pending attachment.
        guard asking || store.shapeCandidate?.mode != "explicit" else { return }
        if let reference { store.rememberShape(reference, scope: scope, explicit: asking) }
        else { store.removeShape() }
        recorded = true
    }

    private func setSkyCollapsed(_ collapsed: Bool) {
        guard orbit.frame != nil, skyCollapsed != collapsed else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.26)) {
            skyCollapsed = collapsed
        }
    }

    // Attach only to siblings of the WebView. A drag starting on the plot always
    // belongs to its camera, even when the finger later crosses into the chart.
    private func foldGesture(canExpand: Bool) -> some Gesture {
        DragGesture(minimumDistance: 16, coordinateSpace: .global)
            .onChanged { _ in
                // Reaching the top while scrolling back through a long chart is not a pull-to-open.
                if beganAtTop == nil { beganAtTop = canExpand }
            }
            .onEnded { drag in
                defer { beganAtTop = nil }
                let movement = drag.translation
                guard abs(movement.height) > abs(movement.width) else { return }
                if movement.height < -32 {
                    setSkyCollapsed(true)
                } else if movement.height > 48 && beganAtTop == true {
                    setSkyCollapsed(false)
                }
            }
    }

    private var workspace: some View {
        GeometryReader { space in
            // Reserve the same reading area in every layer so switching retains the camera.
            let compact = space.size.height < 650
            let baseHeight: CGFloat = compact ? 176 : space.size.height < 740 ? 190 : 204
            let panelHeight = typeSize > .large ? max(196, baseHeight) : baseHeight
            let skyHeight = max(51, space.size.height - panelHeight)
            VStack(spacing: 0) {
                NatalElementStage(orbit: orbit, isActive: scene == .active && !locating, collapsed: skyCollapsed,
                                  onLayer: selectPeriod, onNow: { orbit.seekNow() },
                                  onReading: { hasReading = true; if reading != $0 { reading = $0 } },
                                  linkSelection: linkSelection, restoring: restoration)
                    .frame(height: skyHeight)
                    .background {
                        if !hasReading { loading("正在绘制星图") }
                    }
                    .overlay(alignment: .top) {
                        // A driven orbit can contain an element absent from the natal chart.
                        if showingPeriod, reading.empty, !skyCollapsed {
                            Text("本命四柱及藏干均未见" + reading.screen)
                                .font(GuiguiType.text(.footnote))
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .background(ShapeInk.background.opacity(0.85), in: Capsule())
                                .padding(.top, 90)
                                .allowsHitTesting(false)
                                .accessibilityIdentifier("shape.reading.detail")
                        }
                    }
                    // Preserve the camera viewport. Keep the 51 pt #layers row visible.
                    .frame(height: skyCollapsed ? 51 : skyHeight, alignment: .top)
                    .clipped()
                    .contentShape(Rectangle())
                ScrollView {
                    VStack(alignment: .leading, spacing: skyCollapsed ? 14 : 8) {
                        if showingPeriod {
                            periodDetail
                            ShapeTimeline(orbit: orbit, updating: reading.loading) {
                                orbit.pause()
                                locating = true
                            }
                            if skyCollapsed, let note = springBoundaryNote {
                                Text(note).font(GuiguiType.text(.footnote)).foregroundStyle(ShapeInk.secondary)
                                    .accessibilityIdentifier("shape.year.boundary")
                            }
                            if skyCollapsed, reading.screen != "map", !reading.loading, !reading.error,
                               !orbit.isLoading, reading.epochMs == orbit.frame?.epochMs, !reading.caption.isEmpty {
                                Text(reading.caption).font(GuiguiType.text(.subheadline)).foregroundStyle(ShapeInk.secondary)
                                    .accessibilityIdentifier("shape.reading.detail")
                            }
                        } else if NatalElement(rawValue: reading.screen) != nil {
                            Text(reading.caption)
                                .font(GuiguiType.text(.subheadline)).foregroundStyle(ShapeInk.secondary)
                                .accessibilityIdentifier("shape.reading.detail")
                        } else {
                            if reading.screen != "map" && !reading.title.isEmpty {
                                Text(reading.title).font(GuiguiType.font(18, emphasis: true)).accessibilityIdentifier("shape.reading.title")
                                Text(reading.caption).font(GuiguiType.text(.subheadline)).foregroundStyle(ShapeInk.secondary)
                            }
                            if skyCollapsed || reading.screen == "map" {
                                ShapeNatalChartPanel(summary: !skyCollapsed)
                            }
                        }
                    }
                    .padding(.horizontal, space.size.width < 390 ? 16 : 21)
                    .padding(.top, skyCollapsed ? 17 : (compact ? 6 : 12))
                    .padding(.bottom, skyCollapsed ? 22 : 0)
                    .frame(maxWidth: 640, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .onGeometryChange(for: Bool.self) {
                        $0.frame(in: .scrollView(axis: .vertical)).minY >= -1
                    } action: { inspectorAtTop = $0 }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                // Keep the chart summary and time controls in view. The full reading follows Dynamic Type.
                .dynamicTypeSize(...(skyCollapsed ? DynamicTypeSize.accessibility5 : .xLarge))
                .simultaneousGesture(foldGesture(canExpand: inspectorAtTop))
                .id(showingPeriod)
                .accessibilityIdentifier("shape.inspector")
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private var periodDetail: some View {
        let channels = reading.channelLabels
        return ViewThatFits(in: .horizontal) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) { periodTitle; Spacer(minLength: 0); channelButtons(channels) }
                periodRelation
            }
            if skyCollapsed {
                VStack(alignment: .leading, spacing: 3) {
                    periodTitle
                    periodRelation
                    channelButtons(channels)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var periodTitle: some View {
        let name = reading.selected == "natal" || reading.title.isEmpty ? "干支作用" : reading.title
        let compact = !skyCollapsed && reading.screen != "map"
        var label = compact ? name.replacingOccurrences(of: " · ", with: "·") : name
        if skyCollapsed && typeSize.isAccessibilitySize, let separator = label.range(of: " · "),
           label[..<separator.lowerBound].count > 2 {
            label.replaceSubrange(separator, with: "\n")
        }
        return Text(verbatim: label)
            .font(GuiguiType.font(compact ? 16 : 18, emphasis: true))
            .lineLimit(skyCollapsed ? nil : 1)
            .minimumScaleFactor(0.78)
            .accessibilityIdentifier("shape.reading.title")
    }

    private func channelButtons(_ channels: [String]) -> some View {
        let layout = skyCollapsed && typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            ForEach(channels.indices, id: \.self) { i in
                let selected = reading.linkIndex == i
                Button {
                    linkSelection = ShapeSkyChannelCommand(id: UUID(), index: i)
                } label: {
                    Text(channels[i])
                        .font(GuiguiType.font(14, emphasis: selected))
                        .foregroundStyle(selected ? ShapeInk.paper : ShapeInk.secondary)
                        .padding(.vertical, 7)
                        .overlay(alignment: .bottom) {
                            if selected { Rectangle().fill(ShapeInk.paper).frame(height: 1) }
                        }
                        .padding(.horizontal, 5)
                        .frame(minHeight: 44)
                        .fixedSize(horizontal: true, vertical: false)
                        .contentShape(Rectangle())
                }
                .disabled(reading.loading || orbit.isLoading)
                .accessibilityIdentifier("shape.sky.link" + String(i))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .frame(minHeight: 44)
        .overlay(alignment: .leading) {
            if channels.isEmpty && reading.loading {
                ProgressView().controlSize(.small).accessibilityLabel("正在计算干支作用")
            }
        }
    }

    private var periodRelation: some View {
        let pending = !reading.error && (reading.loading || orbit.isLoading || reading.epochMs != orbit.frame?.epochMs)
        let detail = orbit.errorMessage ?? (reading.relation.isEmpty || reading.error ? reading.caption : reading.relation)
        return Text(pending ? "正在计算所选时刻的干支作用…" : detail)
            .font(GuiguiType.font(15))
            .foregroundStyle(ShapeInk.paper)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: 23, alignment: .topLeading)
            .accessibilityIdentifier("shape.reading.caption")
    }

    private func selectPeriod(_ selected: Bool) {
        showingPeriod = selected
        if selected && !openedFlow && orbit.input != nil {
            openedFlow = true
            orbit.seekNow()
        } else if !selected {
            orbit.pause()
        }
    }

    private var springBoundaryNote: String? {
        guard reading.selected == "year", !reading.loading, !reading.error,
              let frame = orbit.frame, reading.epochMs == frame.epochMs,
              let pillar = frame.flowPillars.first else { return nil }
        let calendar = ShapeClock.calendar(orbit.observationZone)
        let year = calendar.component(.year, from: frame.date)
        guard calendar.component(.month, from: frame.date) <= 2 else { return nil }
        let previous = ((year - 1 - 1984) % 60 + 60) % 60
        let pair = String(Array("甲乙丙丁戊己庚辛壬癸")[previous % 10]) +
                   String(Array("子丑寅卯辰巳午未申酉戌亥")[previous % 12])
        return pillar == pair ? "此日尚未立春，流年仍按" + pillar + "年计算。" : nil
    }

    private func loading(_ text: String) -> some View {
        ProgressView(text)
            .font(GuiguiType.text(.subheadline)).tint(ShapeInk.paper)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func emptyState(_ text: String, action: String, perform: @escaping () -> Void) -> some View {
        VStack(spacing: 15) {
            Text(text).font(GuiguiType.text(.body)).foregroundStyle(ShapeInk.secondary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("shape.empty")
            Button(action, action: perform)
                .font(GuiguiType.text(.body, emphasis: true)).padding(.horizontal, 20)
                .frame(minHeight: 44)
                .background(ShapeInk.line, in: Capsule()).accessibilityIdentifier("shape.edit")
        }
        .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ShapeInkPress: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? 0.28 : 0)
            .opacity(enabled ? 1 : 0.55)
    }
}

enum ShapeInk {
    static let background = Color(white: 0.051)
    static let paper = Color(white: 0.91)
    static let secondary = Color(white: 0.68)
    static let line = Color.white.opacity(0.16)
}

@MainActor private enum ShapeClock {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd  HH:mm:ss"
        return f
    }()

    static func text(_ ms: Double, zone: TimeZone) -> String {
        if formatter.timeZone != zone { formatter.timeZone = zone }
        return formatter.string(from: Date(timeIntervalSince1970: ms / 1000))
    }

    static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }
}

private struct ShapeTimeline: View {
    let orbit: FlowStore
    let updating: Bool
    let locate: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var previewYear: Int?
    @State private var dragStartMs: Double?

    var body: some View {
        if let frame = orbit.frame {
            let zone = orbit.observationZone
            let calendar = ShapeClock.calendar(zone)
            let first = calendar.component(.year, from: Date(timeIntervalSince1970: frame.birthMs / 1000))
            let last = calendar.component(.year, from: Date(timeIntervalSince1970: frame.nowMs / 1000))
            let selected = orbit.seekTargetMs ?? frame.epochMs
            let observedYear = calendar.component(.year, from: Date(timeIntervalSince1970: selected / 1000))
            let year = previewYear ?? observedYear
            let clock = ShapeClock.text(selected, zone: zone)
            let canPreview = previewYear.map { $0 != observedYear } == true && !orbit.isLoading && !updating
            VStack(alignment: .leading, spacing: 2) {
                Rectangle().fill(ShapeInk.line).frame(height: 0.5)
                let row = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                    : AnyLayout(HStackLayout(spacing: 3))
                row {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text("观测时间").font(GuiguiType.font(13)).foregroundStyle(ShapeInk.secondary)
                            if orbit.isSeeking || updating {
                                ProgressView().controlSize(.mini).accessibilityHidden(true)
                            }
                        }
                        Text(verbatim: clock)
                            .font(GuiguiType.font(17).monospacedDigit())
                            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1).minimumScaleFactor(0.8)
                            .accessibilityIdentifier("shape.time")
                    }
                    HStack(spacing: 3) {
                        if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                        Button { previewYear = nil; orbit.seekNow() } label: {
                            Text("到此刻").font(GuiguiType.font(14))
                                .foregroundStyle(ShapeInk.paper)
                                .frame(minWidth: 50, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("shape.present")
                        Button(action: locate) {
                            Image(systemName: "calendar")
                                .font(.body).foregroundStyle(ShapeInk.paper)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("定位时间")
                        .accessibilityIdentifier("shape.locate")
                    }
                }
                .padding(.top, 4)
                HStack(spacing: 12) {
                    Text("年份").font(GuiguiType.font(13)).foregroundStyle(ShapeInk.secondary)
                    ShapeYearSlider(first: first, last: last, observed: observedYear,
                                    onBegin: {
                                        orbit.pause()
                                        dragStartMs = selected
                                    },
                                    onPreview: { previewYear = $0 },
                                    onCommit: { value in
                                        if dragStartMs != nil || value != observedYear {
                                            jump(value, calendar: calendar, frame: frame)
                                        }
                                        previewYear = nil
                                        dragStartMs = nil
                                    },
                                    onCancel: {
                                        if let origin = dragStartMs, origin != (orbit.seekTargetMs ?? orbit.frame?.epochMs) {
                                            orbit.seek(to: origin)
                                        }
                                        previewYear = nil
                                        dragStartMs = nil
                                    })
                        .frame(maxWidth: .infinity, minHeight: 40)
                    Text(verbatim: String(year)).font(GuiguiType.font(14).monospacedDigit())
                        .accessibilityIdentifier("shape.year.value")
                }
            }
            // Sample the latest thumb position after the previous plot is ready.
            // Releasing the slider commits its final value immediately.
            .task(id: canPreview) {
                guard canPreview else { return }
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                guard let year = previewYear, !orbit.isLoading else { return }
                jump(year, calendar: calendar, frame: frame)
            }
        }
    }

    private func jump(_ year: Int, calendar: Calendar, frame: OrbitFrame) {
        let target: Double
        if let origin = dragStartMs,
           calendar.component(.year, from: Date(timeIntervalSince1970: origin / 1000)) == year {
            target = origin
        } else {
            guard let january = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) else { return }
            target = min(frame.nowMs, max(frame.birthMs, january.timeIntervalSince1970 * 1000))
        }
        if target != (orbit.seekTargetMs ?? orbit.frame?.epochMs) { orbit.seek(to: target) }
    }
}

/// The thumb owns its position while touched. Outside a gesture the orbit's date owns it,
/// including seeks performed by the calendar, the "now" button, or playback.
private struct ShapeYearSlider: UIViewRepresentable {
    let first: Int
    let last: Int
    let observed: Int
    let onBegin: () -> Void
    let onPreview: (Int) -> Void
    let onCommit: (Int) -> Void
    let onCancel: () -> Void

    final class Control: UISlider {
        var accessibilityStep: ((Int) -> Void)?
        override func trackRect(forBounds bounds: CGRect) -> CGRect {
            let track = super.trackRect(forBounds: bounds)
            return CGRect(x: track.minX, y: track.midY - 1, width: track.width, height: 2)
        }

        override var accessibilityValue: String? {
            get { "\(Int(value.rounded()))年" }
            set { super.accessibilityValue = newValue }
        }
        override func accessibilityIncrement() { accessibilityStep?(1) }
        override func accessibilityDecrement() { accessibilityStep?(-1) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> Control {
        let slider = Control()
        let coordinator = context.coordinator
        slider.minimumTrackTintColor = UIColor(white: 0.58, alpha: 1)
        slider.maximumTrackTintColor = UIColor(white: 0.26, alpha: 1)
        // Retain the original thumb's touch area while drawing a small paper-white dot.
        let thumb = UIGraphicsImageRenderer(size: CGSize(width: 36, height: 36)).image { context in
            UIColor(ShapeInk.paper).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 10, y: 10, width: 16, height: 16))
        }
        slider.setThumbImage(thumb, for: .normal)
        slider.accessibilityLabel = "定位年份"
        slider.accessibilityIdentifier = "shape.year"
        slider.addTarget(coordinator, action: #selector(Coordinator.began), for: .touchDown)
        slider.addTarget(coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        slider.addTarget(coordinator, action: #selector(Coordinator.ended(_:)), for: [.touchUpInside, .touchUpOutside])
        slider.addTarget(coordinator, action: #selector(Coordinator.cancelled(_:)), for: .touchCancel)
        slider.accessibilityStep = { [weak slider, weak coordinator] step in
            guard let slider, let coordinator else { return }
            slider.setValue(slider.value.rounded() + Float(step), animated: false)
            coordinator.ended(slider)
        }
        return slider
    }
    func updateUIView(_ slider: Control, context: Context) {
        context.coordinator.owner = self
        slider.minimumValue = Float(first)
        slider.maximumValue = Float(max(first + 1, last))
        slider.isEnabled = first < last
        if !context.coordinator.touching { slider.setValue(Float(observed), animated: false) }
    }

    final class Coordinator: NSObject {
        var owner: ShapeYearSlider
        var touching = false
        init(_ owner: ShapeYearSlider) { self.owner = owner }
        @objc func began() {
            touching = true
            owner.onBegin()
        }
        @objc func changed(_ slider: UISlider) {
            let year = Int(slider.value.rounded())
            if touching || slider.isTracking { owner.onPreview(year) }
            else { ended(slider) }
        }
        @objc func ended(_ slider: UISlider) {
            touching = false
            let year = Int(slider.value.rounded())
            slider.setValue(Float(year), animated: false)
            owner.onCommit(year)
        }
        @objc func cancelled(_ slider: UISlider) {
            touching = false
            slider.setValue(Float(owner.observed), animated: false)
            owner.onCancel()
        }
    }
}

private struct ShapeTimePicker: View {
    let frame: OrbitFrame
    let zone: TimeZone
    let select: (Date) -> Void
    let cancel: () -> Void
    @State private var draft: Date
    @State private var detent: PresentationDetent = .large

    init(frame: OrbitFrame, selected: Double, zone: TimeZone, select: @escaping (Date) -> Void, cancel: @escaping () -> Void) {
        self.frame = frame
        self.zone = zone
        self.select = select
        self.cancel = cancel
        _draft = State(initialValue: Date(timeIntervalSince1970: selected / 1000))
    }

    private var range: ClosedRange<Date> {
        Date(timeIntervalSince1970: frame.birthMs / 1000)...max(frame.date, Date())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker(selection: $draft, in: range, displayedComponents: .date) {
                        Text("日期").font(GuiguiType.text(.body))
                    }
                    .accessibilityIdentifier("shape.datePicker")
                    DatePicker(selection: $draft, in: range, displayedComponents: .hourAndMinute) {
                        Text("时间").font(GuiguiType.text(.body))
                    }
                    .accessibilityIdentifier("shape.hourPicker")
                    LabeledContent("时区", value: zone.identifier).font(GuiguiType.text(.body))
                }
                Section {
                    if !frame.dayunPeriods.isEmpty {
                        Menu {
                            ForEach(frame.dayunPeriods) { period in
                                Button(periodName(period)) {
                                    draft = range.clampedDate(Date(timeIntervalSince1970: period.startMs / 1000))
                                }
                                .font(GuiguiType.text(.body))
                            }
                        } label: {
                            let current = frame.dayunPeriods.last { $0.startMs <= draft.timeIntervalSince1970 * 1000 }
                            LabeledContent("大运起点", value: current.map(periodName) ?? "未起运")
                                .font(GuiguiType.text(.body))
                        }
                        .accessibilityIdentifier("shape.dayun")
                    }
                    HStack {
                        Button("出生") { draft = range.lowerBound }
                            .accessibilityIdentifier("shape.birthTime")
                        Spacer()
                        Button("此刻") { draft = range.upperBound }
                            .accessibilityIdentifier("shape.now")
                    }.buttonStyle(.borderless).font(GuiguiType.text(.body))
                }
            }
            .scrollContentBackground(.hidden).background(ShapeInk.background)
            .guiguiInlineTitle("定位时间")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: cancel).font(GuiguiType.text(.body))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确定") { select(range.clampedDate(draft)) }
                        .font(GuiguiType.text(.body, emphasis: true))
                        .accessibilityIdentifier("shape.apply")
                }
            }
        }
        .environment(\.calendar, ShapeClock.calendar(zone))
        .environment(\.timeZone, zone)
        .environment(\.locale, Locale(identifier: "zh_CN"))
        .tint(ShapeInk.paper)
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large], selection: $detent)
    }

    private func periodName(_ period: DayunPeriod) -> String {
        period.step == 0 ? "未起运" : period.pillar + "运"
    }
}

private extension ClosedRange where Bound == Date {
    func clampedDate(_ date: Date) -> Date { Swift.min(upperBound, Swift.max(lowerBound, date)) }
}
