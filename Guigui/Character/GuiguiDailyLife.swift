import SwiftUI

/// Only the objects belong to this overlay. The character beneath it owns clip 15.
struct GuiguiDailyLife: View {
    @ObservedObject var controller: GuiguiCharacterController
    let account: String
    let active: Bool
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme
    @Namespace private var desk
    @GestureState private var draggingLeaf = false
    @State private var finger: CGPoint?
    @State private var owner: String?
    @State private var book = LeafBook()
    @State private var opened = false
    @State private var fanned = false
    @State private var wind: Date?

    private var visible: Bool { active && scene == .active }
    private var key: String { "guigui.dailyLife.v1." + account }
    private var movement: Animation? { reduced ? nil : .easeInOut(duration: 0.32) }

    var body: some View {
        ZStack {
            if visible, owner == account {
                GeometryReader { proxy in
                    let reading = book.reading(on: .now)
                    // Home scales its 352 × 384 character after this overlay. Keep the
                    // tap targets and the opened page legible even on the small layout.
                    let scale = max(0.1, proxy.frame(in: .global).width / 352)
                    let width = max(196, 352 * scale)
                    let height = 384 * scale
                    ZStack {
                        if opened {
                            spread(reading)
                                .offset(y: max(0, height / 2 - 70))
                                .transition(.opacity)
                        } else {
                            objects(width: width, height: height, reading: reading)
                                .transition(.opacity)
                        }
                    }
                    .frame(width: width, height: height)
                    .coordinateSpace(name: desk)
                    .scaleEffect(1 / scale)
                    .position(x: 176, y: 192)
                }
                .accessibilityElement(children: .contain)
                .transition(.identity)
            }
        }
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
        .task(id: visible ? account : nil) {
            guard visible else { return }
            if owner != account {
                finger = nil
                opened = false
                fanned = false
                wind = nil
                controller.stopDailyFan()
                if !account.isEmpty, let data = UserDefaults.standard.data(forKey: key),
                   let saved = try? JSONDecoder().decode(LeafBook.self, from: data) {
                    book = saved
                } else {
                    book = LeafBook()
                    save()
                }
                owner = account
            }
            // Returning from the keyboard must not restart the same scene.
            guard !reduced, !fanned else { return }
            await Task.yield()
            guard !Task.isCancelled, !opened, !fanned else { return }
            fanned = controller.startDailyFan()
        }
        .onChange(of: controller.isDailyFanning) { _, playing in
            if playing && visible && !opened && !reduced {
                fanned = true
                wind = .now
            }
            else { withAnimation(movement) { wind = nil } }
        }
        .onChange(of: visible) { _, showing in if !showing { finish() } }
        .onChange(of: draggingLeaf) { _, dragging in
            // A cancelled drag resets GestureState but never calls onEnded.
            if !dragging { returnLooseLeaf() }
        }
        .onChange(of: reduced) { _, enabled in if enabled { finishWind() } }
        .onDisappear { finish() }
    }

    private func finishWind() {
        wind = nil
        controller.stopDailyFan()
    }

    private func finish() {
        finger = nil
        opened = false
        finishWind()
    }

    private func change(_ update: (inout LeafBook) -> Void) {
        guard visible, owner == account else { return }
        withAnimation(movement) { update(&book) }
        save()
    }

    private func save() {
        if !account.isEmpty {
            UserDefaults.standard.set(try? JSONEncoder().encode(book), forKey: key)
        }
    }

    private func tuckLeaf() {
        // Keep the last displayed point until the destination and release are
        // committed in one animation. GestureState alone resets to the left first.
        change { page in
            page.leaf = true
            finger = nil
        }
    }

    private func returnLooseLeaf() {
        guard finger != nil else { return }
        withAnimation(movement) { finger = nil }
    }

    private func objects(width: CGFloat, height: CGFloat, reading: LeafReading) -> some View {
        let edge = width / 2 - 25
        let foot = height / 2 - 26
        let tucked = book.leaf
        let pinned = reading.pinned
        let pageX = 5 + 16 * reading.bookmark
        let pageY = 16 * reading.bookmark - 9
        let start = reduced ? nil : wind
        return ZStack {
            Button {
                // Opening the book also cancels a fan queued behind another clip.
                fanned = true
                finishWind()
                withAnimation(movement) { opened = true }
            } label: {
                ThreadBook(reading: reading, leaf: tucked)
                    .frame(width: 62, height: 52)
                    .rotationEffect(.degrees(-7))
                    .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.2), radius: 3, y: 3)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("daily.book")
            .accessibilityLabel("打开癸癸的册子")
            .accessibilityValue(reading.description(leaf: tucked))
            .offset(x: edge, y: foot)

            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: start == nil)) { tick in
                let time = start.map { max(0, tick.date.timeIntervalSince($0)) } ?? 10
                let fall = min(1, time / 2.7)
                let gust = max(0, sin((time - 2.7) * 2.7)) * min(1, max(0, (8 - time) / 5))
                let lift = (1 - fall) * height * 0.63 + (fall == 1 ? gust * 26 : 0)
                let drift = (1 - fall) * (8 + 16 * sin(9 * fall)) + gust * 5
                let x = tucked ? edge + (pinned ? -30 : pageX) : -edge + drift
                let y = tucked ? foot + (pinned ? pageY : -25) : foot - lift
                let angle = tucked ? (pinned ? -78.0 : 3.0) + 5 * gust : 58 - 185 * (1 - fall) + 38 * gust
                ZStack {
                    if start != nil && finger == nil {
                        FanBreeze(time: time, dark: scheme == .dark)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                    ZStack {
                        // The drawing travels with the leaf. Only a loose leaf has a
                        // control, so the closed book never shares its target or label.
                        NotchedLeaf()
                            .frame(width: 33, height: 42)
                            .scaleEffect(tucked ? 0.70 : 1)
                            .rotationEffect(.degrees(finger == nil ? angle : 18))
                            .shadow(color: .black.opacity(0.17), radius: 2, y: 2)
                            .allowsHitTesting(false)
                        if !tucked {
                            leafButton(target: CGPoint(x: width / 2 + edge, y: height / 2 + foot))
                                .transition(.identity)
                        }
                    }
                    .frame(width: 48, height: 48)
                    .offset(x: finger.map { $0.x - width / 2 } ?? x,
                            y: finger.map { $0.y - height / 2 } ?? y)
                }
                .frame(width: width, height: height)
            }
            .zIndex(tucked ? -1 : 1)
            .allowsHitTesting(!tucked)
        }
        .frame(width: width, height: height)
        .buttonStyle(.plain)
    }

    private func leafButton(target: CGPoint) -> some View {
        Button(action: tuckLeaf) {
            Color.clear.frame(width: 48, height: 48).contentShape(Circle())
        }
        .accessibilityIdentifier("daily.leaf")
        .accessibilityLabel("把落叶夹进册子")
        .accessibilityHint("也可以把叶子拖到右边的册子上")
        .highPriorityGesture(DragGesture(minimumDistance: 8, coordinateSpace: .named(desk))
            .updating($draggingLeaf) { _, dragging, _ in dragging = true }
            .onChanged { value in finger = value.location }
            .onEnded { value in
                if hypot(value.location.x - target.x, value.location.y - target.y) <= 45 {
                    tuckLeaf()
                } else {
                    returnLooseLeaf()
                }
            })
    }

    private func togglePin() {
        change { $0.mark = $0.mark == nil ? .now : nil }
    }

    private func spread(_ reading: LeafReading) -> some View {
        let tucked = book.leaf
        let marked = reading.pinned
        let ink = Color(red: 0.23, green: 0.19, blue: 0.15)
        return ZStack(alignment: .topTrailing) {
            HStack(spacing: 0) {
                VStack(spacing: 3) {
                    Text("今日无风。")
                        .font(.custom("GuiguiInkSong-Regular", size: 19))
                    if reading.annotated {
                        Text("我扇的那阵除外。")
                            .font(.custom("GuiguiInkSong-Regular", size: 15))
                            .foregroundStyle(Color(red: 0.53, green: 0.22, blue: 0.12))
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.68)
                .frame(width: 114, height: 72)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("daily.note")
                .offset(x: 8)
                Spacer()
                Button(action: togglePin) {
                    Group {
                        if tucked {
                            NotchedLeaf().frame(width: 42, height: 55)
                        } else {
                            Capsule().fill(Color(red: 0.78, green: 0.60, blue: 0.41))
                                .frame(width: 12, height: 46)
                        }
                    }
                    .rotationEffect(.degrees(marked ? -65 : 12))
                    .frame(width: 64, height: 68)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("daily.marker")
                .accessibilityLabel(tucked ? "黄叶书签" : "纸签")
                .accessibilityValue(marked ? "已留在这页" : "跟着癸癸读")
                .accessibilityHint(marked ? "松开这页" : "留在这页")
                .padding(.trailing, 46)
                .offset(x: reading.spreadBookmarkX - 170)
            }
            .padding(.top, 9)

            Button { withAnimation(movement) { opened = false } } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .medium))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier("daily.close").accessibilityLabel("合上册子")

            HStack(spacing: 0) {
                Button(action: togglePin) {
                    Text(marked ? "松开这页" : "留在这页")
                        .frame(width: 124, height: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("daily.pin")
                .accessibilityHint(marked ? "书签跟着癸癸往后读" : "下次打开仍能翻回这一页")
                Button {
                    change { $0.leaf.toggle() }
                } label: {
                    Text(tucked ? "收回叶签" : "夹入落叶")
                        .frame(width: 124, height: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("daily.bookmark")
                .accessibilityValue(tucked ? "黄叶已夹入" : "纸签")
            }
            .font(.custom("GuiguiInkSong-Regular", size: 17))
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.top, 81)
        }
        .frame(width: 248, height: 130)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .foregroundStyle(ink)
        .buttonStyle(.plain)
        .background {
            OpenPages(threadX: reading.spreadThreadX, dark: scheme == .dark)
                .shadow(color: .black.opacity(0.20), radius: 5, y: 4)
                // Only the paper intercepts empty taps, leaving the rest of the sprite live.
                .contentShape(RoundedRectangle(cornerRadius: 7))
                .onTapGesture {}
                .accessibilityHidden(true)
        }
    }
}

private struct LeafBook: Codable {
    // Her margin note appears even when nobody picked up the leaf. Removing the
    // leaf must not undo her note or the page held by the paper slip.
    var firstVisit = Date()
    var leaf = false
    var mark: Date?

    func reading(on date: Date, calendar: Calendar = .autoupdatingCurrent) -> LeafReading {
        let first = calendar.startOfDay(for: firstVisit)
        func page(_ day: Date) -> Int {
            let elapsed = calendar.dateComponents([.day], from: first, to: calendar.startOfDay(for: day))
            return max(0, elapsed.day ?? 0)
        }
        return LeafReading(current: page(date), held: mark.map(page), annotated: calendar.startOfDay(for: date) > first)
    }
}

/// The thread follows her reading. A loose slip follows the same page until pinned.
private struct LeafReading {
    let current: Int
    let held: Int?
    let annotated: Bool

    // Leave room for later pages without wrapping the thread back to the start.
    private func position(_ page: Int) -> CGFloat { CGFloat(page) / (CGFloat(page) + 2) }
    var pinned: Bool { held != nil }
    var thread: CGFloat { position(current) }
    var bookmark: CGFloat { position(held ?? current) }
    // A 64 pt target stays between the note's right edge (122) and close button (204).
    var spreadThreadX: CGFloat { 154 + 16 * thread }
    var spreadBookmarkX: CGFloat { 154 + 16 * bookmark }

    func description(leaf: Bool) -> String {
        let material = leaf ? "黄叶书签" : "纸签"
        if let held, held < current { return material + "留在原页，癸癸已读到后面" }
        return material + (pinned ? "已留在这页" : "跟着癸癸读")
    }
}

/// The cleft in the fan-shaped blade stays visible when only the tip peeks out.
private struct NotchedLeaf: View {
    var body: some View {
        Canvas { c, size in
            c.scaleBy(x: size.width / 36, y: size.height / 46)
            let root = CGPoint(x: 18, y: 31)
            let ochre = Color(red: 0.61, green: 0.31, blue: 0.09)
            var stem = Path()
            stem.move(to: root)
            stem.addQuadCurve(to: CGPoint(x: 23, y: 45), control: CGPoint(x: 17, y: 39))
            c.stroke(stem, with: .color(ochre), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            var blade = Path()
            blade.move(to: root)
            blade.addCurve(to: CGPoint(x: 1, y: 8), control1: CGPoint(x: 13, y: 23), control2: CGPoint(x: -2, y: 20))
            blade.addQuadCurve(to: CGPoint(x: 8, y: 4), control: CGPoint(x: 3, y: 4))
            blade.addQuadCurve(to: CGPoint(x: 15, y: 2), control: CGPoint(x: 10, y: 1))
            blade.addLine(to: CGPoint(x: 18, y: 12))
            blade.addLine(to: CGPoint(x: 22, y: 1))
            blade.addQuadCurve(to: CGPoint(x: 30, y: 5), control: CGPoint(x: 28, y: 1))
            blade.addQuadCurve(to: CGPoint(x: 35, y: 10), control: CGPoint(x: 35, y: 6))
            blade.addCurve(to: root, control1: CGPoint(x: 36, y: 21), control2: CGPoint(x: 22, y: 24))
            let colors = Gradient(colors: [Color(red: 1, green: 0.86, blue: 0.48),
                                           Color(red: 0.91, green: 0.57, blue: 0.15), ochre])
            c.fill(blade, with: .linearGradient(colors, startPoint: CGPoint(x: 12, y: 0), endPoint: root))
            c.stroke(blade, with: .color(ochre.opacity(0.7)), lineWidth: 0.9)
            c.clip(to: blade)
            for x in stride(from: 0, through: 36, by: 3) {
                var vein = Path()
                vein.move(to: root)
                vein.addQuadCurve(to: CGPoint(x: x, y: 0), control: CGPoint(x: x, y: 15))
                c.stroke(vein, with: .color(.white.opacity(0.42)), lineWidth: 0.6)
            }
        }.accessibilityHidden(true)
    }
}

private struct ThreadBook: View {
    let reading: LeafReading
    let leaf: Bool

    var body: some View {
        Canvas { c, _ in
            let ink = Color(red: 0.15, green: 0.20, blue: 0.27)
            let silk = Color(red: 0.32, green: 0.41, blue: 0.47)
            let ivory = Color(red: 0.99, green: 0.91, blue: 0.73)
            let back = Path(roundedRect: CGRect(x: 2, y: 9, width: 58, height: 39), cornerRadius: 2.5)
            c.fill(back, with: .color(ink))
            c.stroke(back, with: .color(ivory.opacity(0.65)), lineWidth: 0.8)
            c.fill(Path(CGRect(x: 5, y: 37, width: 54, height: 9)), with: .color(ivory))
            c.fill(Path(CGRect(x: 7, y: 44, width: 52, height: 1)), with: .color(ink.opacity(0.25)))
            let threadX = 34 + 16 * reading.thread
            c.fill(Path(CGRect(x: threadX, y: 42, width: 4, height: 10)), with: .color(.teal))
            let cover = Path(roundedRect: CGRect(x: 1, y: 5, width: 59, height: 37), cornerRadius: 2)
            c.fill(cover, with: .linearGradient(Gradient(colors: [silk, ink]), startPoint: .zero,
                                                 endPoint: CGPoint(x: 28, y: 42)))
            c.stroke(cover, with: .color(ivory.opacity(0.68)), lineWidth: 0.8)
            var stitches = Path()
            stitches.move(to: CGPoint(x: 8, y: 6))
            stitches.addLine(to: CGPoint(x: 8, y: 41))
            for y in [10, 19, 28, 37] {
                stitches.move(to: CGPoint(x: 1, y: y))
                stitches.addLine(to: CGPoint(x: 9, y: y))
            }
            c.stroke(stitches, with: .color(ivory.opacity(0.82)), lineWidth: 1)
            if !leaf {
                let slip = reading.pinned ? CGRect(x: 0, y: 13 + 16 * reading.bookmark, width: 16, height: 8)
                                          : CGRect(x: threadX - 2, y: 0, width: 8, height: 13)
                c.fill(Path(slip), with: .color(ivory))
                c.stroke(Path(slip), with: .color(.brown), lineWidth: 0.7)
            }
            c.fill(Path(CGRect(x: 42, y: 10, width: 11, height: 24)), with: .color(ivory))
            c.draw(Text("風").font(.custom("GuiguiInkSong-Regular", size: 10)).foregroundStyle(ink),
                   at: CGPoint(x: 47.5, y: 18))
            c.fill(Path(CGRect(x: 45.5, y: 26, width: 4, height: 4)), with: .color(.red.opacity(0.72)))
        }
    }
}

private struct OpenPages: View {
    let threadX: CGFloat
    let dark: Bool

    var body: some View {
        Canvas { c, size in
            let binding = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 7)
            c.fill(binding, with: .color(Color(red: 0.21, green: 0.28, blue: 0.32)))
            let edge = Color(red: 0.82, green: 0.74, blue: 0.60)
            let paper = dark ? Color(red: 0.87, green: 0.83, blue: 0.75) : Color(red: 1, green: 0.97, blue: 0.89)
            for _ in 0..<2 {
                var page = Path()
                page.move(to: CGPoint(x: 4, y: 3))
                page.addQuadCurve(to: CGPoint(x: 124, y: 7), control: CGPoint(x: 104, y: -4))
                page.addLine(to: CGPoint(x: 124, y: 126))
                page.addQuadCurve(to: CGPoint(x: 4, y: 122), control: CGPoint(x: 103, y: 117))
                page.closeSubpath()
                c.fill(page.offsetBy(dx: 0, dy: 2), with: .color(edge))
                let wash = Gradient(stops: [.init(color: edge.opacity(0.9), location: 0),
                                            .init(color: paper, location: 0.05),
                                            .init(color: paper, location: 0.85),
                                            .init(color: edge, location: 1)])
                c.fill(page, with: .linearGradient(wash, startPoint: CGPoint(x: 4, y: 0),
                                                   endPoint: CGPoint(x: 124, y: 0)))
                c.fill(Path(CGRect(x: 15, y: 81, width: 97, height: 0.65)), with: .color(edge))
                c.translateBy(x: size.width, y: 0)
                c.scaleBy(x: -1, y: 1)
            }
            var silk = Path()
            silk.move(to: CGPoint(x: 124, y: 7))
            silk.addQuadCurve(to: CGPoint(x: threadX, y: 79), control: CGPoint(x: threadX - 8, y: 23))
            c.stroke(silk, with: .color(Color(red: 0.13, green: 0.44, blue: 0.42)), lineWidth: 2.6)
        }
    }
}

private struct FanBreeze: View {
    let time: TimeInterval
    let dark: Bool

    var body: some View {
        Canvas { c, size in
            let t = time.truncatingRemainder(dividingBy: 2.35) / 2.35
            let ink = dark ? Color.white : Color(red: 0.30, green: 0.39, blue: 0.40)
            for i in 0..<2 {
                let y = size.height * 0.68 + CGFloat(i) * 9
                var line = Path()
                line.move(to: CGPoint(x: size.width * 0.31, y: y))
                line.addCurve(to: CGPoint(x: 7, y: y + 12), control1: CGPoint(x: 48, y: y + 20),
                              control2: CGPoint(x: 18, y: y - 18))
                let trail = line.trimmedPath(from: max(0, t * 1.6 - 0.6), to: min(1, t * 1.6))
                c.stroke(trail, with: .color(ink.opacity(0.34 * sin(.pi * t))), lineWidth: i == 0 ? 1.2 : 0.6)
            }
        }
    }
}
