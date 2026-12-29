import SwiftUI

enum PairSeat: Int, Identifiable {
    case upper, lower

    var id: Int { rawValue }
    var title: String { self == .upper ? "上盘" : "下盘" }
    var other: Self { self == .upper ? .lower : .upper }
}

// Only IDs survive a visit to the home page. Names and pillars always come from the current library.
struct GuiguiPairSeats {
    private(set) var upper: String? = "self"
    private(set) var lower: String?
    var active: PairSeat = .lower

    subscript(_ seat: PairSeat) -> String? { seat == .upper ? upper : lower }

    @discardableResult
    mutating func place(_ id: String?, at seat: PairSeat) -> Bool {
        guard id == nil || id != self[seat.other] else { return false }
        if seat == .upper { upper = id } else { lower = id }
        active = id != nil && self[seat.other] == nil ? seat.other : seat
        return true
    }

    mutating func exchange() {
        (upper, lower) = (lower, upper)
        active = active.other
    }

    mutating func reconcile(_ people: [GuiguiPairPerson]) {
        for seat in [PairSeat.upper, .lower] {
            if let id = self[seat], !people.contains(where: { $0.id == id }) {
                place(nil, at: seat)
            }
        }
    }
}

private enum PairPanel: Identifiable {
    case picker(PairSeat)
    case editor(PairSeat, GuiguiPairPerson?)

    var id: String {
        switch self {
        case .picker(let seat): "picker.\(seat.rawValue)"
        case .editor(let seat, let person): "editor.\(seat.rawValue).\(person?.id ?? "add")"
        }
    }
}

private struct PairReading: Identifiable {
    let id = UUID()
    let match: GuiguiPairMatch
    let total: Int
    var flight: PairFusionScene?
    var merging: Bool { flight != nil }
}

struct GuiguiPairPage: View {
    @ObservedObject var library: GuiguiPairLibrary
    @Binding var opening: GuiguiPairMatch?
    @Binding var isBusy: Bool
    let onHome: () -> Void
    let active: Bool

    @EnvironmentObject private var store: GuiguiStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var seats = GuiguiPairSeats()
    @State private var panel: PairPanel?
    @State private var reading: PairReading?
    @State private var issue: String?

    private var colors: PairColors { PairColors(dark: scheme == .dark) }

    var body: some View {
        VStack(spacing: 0) {
            navigation
                .guiguiPageControls(active: active)
                .animation(nil, value: reading?.merging)
            if let reading {
                GuiguiPairResult(match: reading.match, total: reading.total, flight: reading.flight, active: active)
                    .id(reading.id)
                    .allowsHitTesting(!reading.merging)
                    .accessibilityHidden(reading.merging)
            } else {
                selection
            }
        }
        .foregroundStyle(ChatInk.ivory)
        .background {
            ZStack {
                InkChatBackdrop(star: false, landing: true)
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: ChatInk.surface.opacity(0.72), location: 0.18),
                    .init(color: ChatInk.surface.opacity(0.72), location: 0.77),
                    .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom)
                if let reading, let flight = reading.flight {
                    GuiguiPairFusion(first: reading.match.first, second: reading.match.second, flight: flight) {
                        finish(reading.id)
                    }
                    .id(reading.id)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .ignoresSafeArea(.container)
        }
        .onAppear { GuiguiPairInkRing.prewarm() }
        .sheet(item: $panel) { item in
            NavigationStack { panelContent(item) }
        }
        .alert("合盘", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(issue ?? "")
        }
        .onChange(of: opening, initial: true) { _, value in
            guard let value else { return }
            opening = nil
            panel = nil
            issue = nil
            present(value, merging: false)
        }
        .onChange(of: library.people) { _, people in
            seats.reconcile(people)
            if let match = reading?.match, currentMatch(match) != match { reading = nil }
        }
        .onChange(of: store.session?.username) { _, _ in
            reading = nil
            panel = nil
            issue = nil
            opening = nil
            seats = GuiguiPairSeats()
        }
        .onChange(of: reading != nil || panel != nil, initial: true) { _, busy in
            isBusy = busy
        }
    }

    private var navigation: some View {
        ZStack {
            Text("合盘")
                .font(GuiguiType.font(21, emphasis: true))
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 0) {
                Button {
                    reading = nil
                    panel = nil
                    opening = nil
                    isBusy = false
                    onHome()
                } label: {
                    Image(systemName: "chevron.backward").font(.system(size: 18))
                        .frame(width: 44, height: 44).contentShape(Circle())
                }
                .chatToolbarGlass()
                .accessibilityLabel("返回人理首页")
                .accessibilityIdentifier("pair.home")
                Spacer()
                if let reading {
                    if reading.merging {
                        Button { finish(reading.id) } label: {
                            Text("跳过").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("pair.skip")
                    } else {
                        Button { self.reading = nil } label: {
                            Text("更换人选").frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("pair.change")
                    }
                } else {
                    Button { panel = .editor(seats.active, nil) } label: {
                        Image(systemName: "plus").font(.system(size: 19))
                            .frame(width: 44, height: 44).contentShape(Circle())
                    }
                    .chatToolbarGlass()
                    .foregroundStyle(ChatInk.ivory)
                    .accessibilityLabel("添加资料")
                    .accessibilityHint("保存后放入\(seats.active.title)")
                    .accessibilityIdentifier("pair.add")
                }
            }
            .font(GuiguiType.font(15, emphasis: true))
            .foregroundStyle(colors.pine)
            .buttonStyle(.plain)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, 14)
        .padding(.vertical, 2)
    }

    private func person(_ seat: PairSeat) -> GuiguiPairPerson? {
        library.people.first { $0.id == seats[seat] }
    }

    private var selection: some View {
        let first = person(.upper)
        let second = person(.lower)
        let ready = first?.isComplete == true && second?.isComplete == true
        return VStack(spacing: 0) {
            GuiguiPairRail(people: library.people, seats: seats) { id in
                if !seats.place(id, at: seats.active) {
                    issue = "这位已在\(seats.active.other.title)，请另选一人。"
                }
            }
            Divider().padding(.horizontal, 22)
            GeometryReader { space in
                let compact = space.size.height < 490
                let height = max(0, (space.size.height - 44) / 2)
                ScrollView {
                    VStack(spacing: 0) {
                        slot(.upper, person: first, compact: compact)
                            .frame(minHeight: height)
                        ZStack {
                            Divider()
                            if first != nil && second != nil {
                                Button { seats.exchange() } label: {
                                    Image(systemName: "arrow.up.arrow.down")
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(ChatInk.secondary)
                                        .frame(width: 32, height: 32)
                                        .background(ChatInk.surface, in: Circle())
                                        .overlay { Circle().strokeBorder(ChatInk.line.opacity(0.45)) }
                                        .frame(width: 44, height: 44).contentShape(Circle())
                                }
                                .accessibilityLabel("交换上下两人")
                                .accessibilityIdentifier("pair.swap")
                            }
                        }
                        .frame(height: 44)
                        slot(.lower, person: second, compact: compact)
                            .frame(minHeight: height)
                    }
                    .padding(.horizontal, min(26, space.size.width * 0.055))
                }
                .scrollBounceBehavior(.basedOnSize)
                .accessibilityIdentifier("pair.board")
            }
            VStack(spacing: 6) {
                if !ready {
                    Text(first == nil || second == nil ? "请选择\(first == nil ? "上盘" : "下盘")人选" : "请先补齐出生资料")
                        .font(GuiguiType.font(14))
                        .foregroundStyle(ChatInk.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    guard let first, let second, reading == nil else { return }
                    present(GuiguiPairMatch(first: first, second: second), merging: true)
                } label: {
                    Text("开始合盘")
                        .font(GuiguiType.font(18, emphasis: true))
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Capsule())
                }
                .buttonStyle(GuiguiPairStartStyle())
                .disabled(!ready)
                .accessibilityIdentifier("pair.start")
            }
            .padding(.horizontal, 26)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
        .buttonStyle(.plain)
    }

    private func slot(_ seat: PairSeat, person: GuiguiPairPerson?, compact: Bool) -> some View {
        GuiguiPairSlot(seat: seat, person: person, active: seats.active == seat,
                       compact: compact, onSelect: { seats.active = seat }, onPick: {
            seats.active = seat
            panel = .picker(seat)
        }, onEdit: {
            seats.active = seat
            panel = .editor(seat, person)
        }, onClear: {
            seats.place(nil, at: seat)
        })
    }

    @ViewBuilder
    private func panelContent(_ item: PairPanel) -> some View {
        switch item {
        case .picker(let seat):
            GuiguiPairPicker(library: library, seat: seat, seats: seats, onSelect: { id in
                if seats.place(id, at: seat) { panel = nil }
            }, onAdd: { panel = .editor(seat, nil) })
        case .editor(let seat, let person):
            GuiguiPairEditor(person: person, suggestedName: person?.name ?? "") { saved in
                seats.place(saved.id, at: seat)
            }
        }
    }

    private func currentMatch(_ match: GuiguiPairMatch) -> GuiguiPairMatch? {
        func current(_ person: GuiguiPairPerson) -> GuiguiPairPerson? {
            library.people.first { $0.id == person.id && $0.isComplete && $0.pillars == person.pillars }
        }
        guard match.first.id != match.second.id, match.first.isComplete, match.second.isComplete,
              let first = current(match.first), let second = current(match.second) else { return nil }
        return GuiguiPairMatch(first: first, second: second)
    }

    private func present(_ requested: GuiguiPairMatch, merging: Bool) {
        guard let match = currentMatch(requested),
              let total = GuiguiPairScore.total(match.first.pillars, match.second.pillars) else {
            reading = nil
            issue = "两人的资料需要重新核对，请选好两位并补齐生辰。"
            return
        }
        seats = GuiguiPairSeats()
        seats.place(match.first.id, at: .upper)
        seats.place(match.second.id, at: .lower)
        reading = PairReading(match: match, total: total, flight: merging ? PairFusionScene() : nil)
    }

    private func finish(_ id: UUID) {
        guard reading?.id == id, reading?.merging == true else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            reading?.flight = nil
        }
    }
}
