import SwiftUI
import UIKit

struct GuiguiShapeWindow: View {
    let onChat: () -> Void
    let onEdit: () -> Void
    var restoring: GuiguiShapeContext? = nil
    var onAsk: (() -> Void)? = nil
    @EnvironmentObject private var store: GuiguiStore
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
        guard natal || reading.epochMs == frame.epochMs else { return nil }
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
            HStack {
                Button {
                    rememberVisit(asking: false)
                    onChat()
                } label: {
                    Label("返回", systemImage: "chevron.backward")
                        .font(.subheadline.weight(.medium))
                        .frame(minHeight: 44)
                }
                .accessibilityLabel("返回聊天")
                .accessibilityIdentifier("shape.back")
                Spacer()
                Button("问癸癸") {
                    guard reference != nil else { return }
                    GuiguiUsage.shared.record("shape.ask")
                    rememberVisit(asking: true)
                    (onAsk ?? onChat)()
                }
                .font(.subheadline.weight(.medium))
                .frame(minHeight: 44)
                .disabled(reference == nil || store.sending || store.loadingMessages)
                .accessibilityIdentifier("shape.ask")
            }
            .overlay {
                if orbit.frame != nil {
                    Button { setSkyCollapsed(!skyCollapsed) } label: {
                        HStack(spacing: 6) {
                            Text("命的形状").font(.headline)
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
                    Text("命的形状").font(.headline).accessibilityAddTraits(.isHeader)
                }
            }
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
            .simultaneousGesture(foldGesture(canExpand: true))

            if !store.profileLoaded {
                if let error = store.error {
                    emptyState(error, action: "重新读取") { Task { await store.loadProfile() } }
                } else { loading("正在读取生辰资料") }
            } else if store.profile == nil {
                emptyState("填写生辰资料后，即可查看你的生辰核与流盘。", action: "填写生辰资料", perform: onEdit)
            } else if orbit.frame != nil {
                workspace
            } else if let message = orbit.errorMessage {
                if let profile = store.profile, profile.hour_known, ["male", "female"].contains(profile.gender) {
                    emptyState(message, action: "重新计算") { loadOrbit(profile) }
                } else { emptyState(message, action: "编辑生辰资料", perform: onEdit) }
            } else { loading("正在生成生辰核与流盘") }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(GuiguiStyle.ivory)
        .buttonStyle(.plain)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $locating) {
            if let frame = orbit.frame {
                ShapeTimePicker(frame: frame, zone: orbit.observationZone,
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
            if let saved = store.profile {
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
            let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let displayHeight = windowScene?.screen.bounds.height ?? space.size.height
            let skyHeight = min(displayHeight * 2 / 3, max(0, space.size.height - 44))
            VStack(spacing: 0) {
                NatalElementStage(orbit: orbit, isActive: scene == .active && !locating, collapsed: skyCollapsed,
                                  onLayer: selectPeriod, onNow: { orbit.seekNow() },
                                  onReading: { hasReading = true; if reading != $0 { reading = $0 } },
                                  linkSelection: linkSelection, restoring: restoration)
                    .frame(height: skyHeight)
                    // Preserve the camera viewport. Clip at #layers (3 top + 2 + 44 + 2).
                    .frame(height: skyCollapsed ? 51 : skyHeight, alignment: .top)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .contentShape(Rectangle())
                    .padding(.horizontal, 10)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if showingPeriod {
                            periodDetail
                            ShapeTimeline(orbit: orbit, updating: reading.loading) {
                                orbit.pause()
                                locating = true
                            }
                            if let note = springBoundaryNote {
                                Text(note).font(.footnote).foregroundStyle(ShapeInk.secondary)
                                    .accessibilityIdentifier("shape.year.boundary")
                            }
                            if reading.screen != "map", !reading.loading, !reading.error,
                               !orbit.isLoading, reading.epochMs == orbit.frame?.epochMs, !reading.caption.isEmpty {
                                Text(reading.caption).font(.subheadline).foregroundStyle(ShapeInk.secondary)
                                    .accessibilityIdentifier("shape.reading.detail")
                            }
                            if let issue = orbit.errorMessage { Text(issue).font(.footnote).foregroundStyle(.secondary) }
                        } else if NatalElement(rawValue: reading.screen) != nil {
                            Text(reading.caption)
                                .font(.subheadline).foregroundStyle(ShapeInk.secondary)
                                .accessibilityIdentifier("shape.reading.detail")
                        } else {
                            if reading.screen != "map" && !reading.title.isEmpty {
                                Text(reading.title).font(.headline).accessibilityIdentifier("shape.reading.title")
                                Text(reading.caption).font(.subheadline).foregroundStyle(ShapeInk.secondary)
                            }
                            ShapeNatalChartPanel()
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 14)
                    .padding(.bottom, 22)
                    .frame(maxWidth: 640, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .onGeometryChange(for: Bool.self) {
                        $0.frame(in: .scrollView(axis: .vertical)).minY >= -1
                    } action: { inspectorAtTop = $0 }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .scrollDisabled(!skyCollapsed)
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
                HStack(spacing: 8) { periodTitle; Spacer(minLength: 3); channelButtons(channels) }
                periodRelation
            }
            VStack(alignment: .leading, spacing: 3) {
                periodTitle
                periodRelation
                channelButtons(channels)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var periodTitle: some View {
        Text(reading.selected == "natal" || reading.title.isEmpty ? "干支作用" : reading.title)
            .font(.headline).accessibilityIdentifier("shape.reading.title")
            .fixedSize(horizontal: true, vertical: false)
    }

    private func channelButtons(_ channels: [String]) -> some View {
        HStack(spacing: 8) {
            ForEach(channels.indices, id: \.self) { i in
                let selected = reading.linkIndex == i
                Button {
                    linkSelection = ShapeSkyChannelCommand(id: UUID(), index: i)
                } label: {
                    Text(channels[i])
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(selected ? ShapeInk.selectionText : GuiguiStyle.ivory)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(selected ? ShapeInk.accent : ShapeInk.surface, in: Capsule())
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
        let pending = reading.loading || orbit.isLoading || reading.epochMs != orbit.frame?.epochMs
        let detail = reading.relation.isEmpty || reading.error ? reading.caption : reading.relation
        return Text(pending ? "正在计算所选时刻的干支作用…" : detail)
            .font(.subheadline)
            .foregroundStyle(ShapeInk.secondary)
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
            .font(.subheadline).tint(GuiguiStyle.ivory)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func emptyState(_ text: String, action: String, perform: @escaping () -> Void) -> some View {
        VStack(spacing: 15) {
            Text(text).font(.body).foregroundStyle(GuiguiStyle.secondary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("shape.empty")
            Button(action, action: perform)
                .font(.body.weight(.medium)).padding(.horizontal, 20)
                .frame(minHeight: 44)
                .background(GuiguiStyle.field, in: Capsule()).accessibilityIdentifier("shape.edit")
        }
        .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private enum ShapeInk {
    static let surface = Color(red: 0.085, green: 0.125, blue: 0.145)
    static let accent = Color(red: 0.81, green: 0.89, blue: 0.81)
    static let selectionText = Color(red: 0.095, green: 0.15, blue: 0.13)
    static let secondary = Color(red: 0.72, green: 0.78, blue: 0.78)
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
                HStack(spacing: 7) {
                    Text("观测时间")
                        .font(.subheadline.weight(.semibold))
                    ProgressView()
                        .controlSize(.small)
                        .opacity(orbit.isSeeking || updating ? 1 : 0)
                        .accessibilityHidden(true)
                    Spacer()
                    Button { previewYear = nil; orbit.seekNow() } label: {
                        Text("到此刻").font(.footnote.weight(.medium))
                            .padding(.horizontal, 11).padding(.vertical, 5)
                            .background(ShapeInk.surface, in: Capsule())
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("shape.present")
                    Button(action: locate) {
                        Image(systemName: "calendar")
                            .font(.body.weight(.medium))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("定位时间")
                    .accessibilityIdentifier("shape.locate")
                }
                Text(verbatim: clock)
                    .font(.title3.monospacedDigit().weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("shape.time")
                HStack(spacing: 12) {
                    Text("年份").font(.footnote).foregroundStyle(ShapeInk.secondary)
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
                    Text(verbatim: String(year)).font(.footnote.monospacedDigit().weight(.medium))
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
        slider.minimumTrackTintColor = UIColor(ShapeInk.accent)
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

    init(frame: OrbitFrame, zone: TimeZone, select: @escaping (Date) -> Void, cancel: @escaping () -> Void) {
        self.frame = frame
        self.zone = zone
        self.select = select
        self.cancel = cancel
        _draft = State(initialValue: frame.date)
    }

    var body: some View {
        let range = Date(timeIntervalSince1970: frame.birthMs / 1000)...max(frame.date, Date())
        NavigationStack {
            Form {
                Section {
                    DatePicker("日期", selection: $draft, in: range, displayedComponents: .date)
                        .accessibilityIdentifier("shape.datePicker")
                    DatePicker("时间", selection: $draft, in: range, displayedComponents: .hourAndMinute)
                        .accessibilityIdentifier("shape.hourPicker")
                    LabeledContent("时区", value: zone.identifier)
                }
                Section {
                    if !frame.dayunPeriods.isEmpty {
                        Menu {
                            ForEach(frame.dayunPeriods) { period in
                                Button(periodName(period)) {
                                    draft = range.clampedDate(Date(timeIntervalSince1970: period.startMs / 1000))
                                }
                            }
                        } label: {
                            let current = frame.dayunPeriods.last { $0.startMs <= draft.timeIntervalSince1970 * 1000 }
                            LabeledContent("大运起点", value: current.map(periodName) ?? "未起运")
                        }
                        .accessibilityIdentifier("shape.dayun")
                    }
                    HStack {
                        Button("出生") { draft = range.lowerBound }
                            .accessibilityIdentifier("shape.birthTime")
                        Spacer()
                        Button("此刻") { draft = range.upperBound }
                            .accessibilityIdentifier("shape.now")
                    }.buttonStyle(.borderless)
                }
            }
            .scrollContentBackground(.hidden).background(Color.black)
            .navigationTitle("定位时间").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", action: cancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确定") { select(range.clampedDate(draft)) }
                        .accessibilityIdentifier("shape.apply")
                }
            }
        }
        .environment(\.calendar, ShapeClock.calendar(zone))
        .environment(\.timeZone, zone)
        .environment(\.locale, Locale(identifier: "zh_CN"))
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
    }

    private func periodName(_ period: DayunPeriod) -> String {
        period.step == 0 ? "未起运" : period.pillar + "运"
    }
}

private extension ClosedRange where Bound == Date {
    func clampedDate(_ date: Date) -> Date { Swift.min(upperBound, Swift.max(lowerBound, date)) }
}
