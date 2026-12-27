import CoreText
import SwiftUI

struct PairColors {
    let dark: Bool
    var pine: Color { dark ? Color(red: 0.70, green: 0.87, blue: 0.80) : Color(red: 0.19, green: 0.36, blue: 0.32) }
    var amber: Color { dark ? Color(red: 0.95, green: 0.78, blue: 0.57) : Color(red: 0.49, green: 0.28, blue: 0.12) }
    var onPine: Color { dark ? Color(red: 0.10, green: 0.19, blue: 0.16) : .white }

    func tint(_ seat: PairSeat) -> Color { seat == .upper ? pine : amber }

    func wash(_ seat: PairSeat) -> Color {
        if dark { return seat == .upper ? Color(red: 0.14, green: 0.22, blue: 0.20) : Color(red: 0.26, green: 0.20, blue: 0.15) }
        return seat == .upper ? Color(red: 0.89, green: 0.93, blue: 0.90) : Color(red: 0.97, green: 0.92, blue: 0.86)
    }
}

// 行楷的字面和字框并不同心。按实际笔画排布，让小字与数字共享墨迹中线。
struct PairInkText: View {
    let value: String
    let size: CGFloat
    let tone: Color
    var withUnit = false

    private func glyphs(_ text: String, size: CGFloat) -> (line: CTLine, ink: CGRect) {
        let text = NSAttributedString(string: text, attributes: [
            .font: GuiguiType.unscaledFont(size, emphasis: true),
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
        ])
        let line = CTLineCreateWithAttributedString(text)
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        return (line, ink.isEmpty ? CTLineGetBoundsWithOptions(line, []) : ink)
    }

    var body: some View {
        let main = glyphs(value, size: size)
        let unit = withUnit ? glyphs("分", size: size * 0.41) : nil
        let space = withUnit ? size * 0.10 : 0
        let width = main.ink.width + space + (unit?.ink.width ?? 0)
        let height = max(main.ink.height, unit?.ink.height ?? 0)
        Canvas { context, box in
            guard width > 0, height > 0 else { return }
            let fit = min(1, box.width * 0.67 / width, box.height * (withUnit ? 0.39 : 0.55) / height)
            let color = tone.resolve(in: context.environment).cgColor
            context.withCGContext { cg in
                cg.translateBy(x: box.width / 2, y: box.height / 2)
                cg.scaleBy(x: fit, y: -fit)
                cg.textMatrix = .identity
                cg.setFillColor(color)
                cg.textPosition = CGPoint(x: -width / 2 - main.ink.minX, y: -main.ink.midY)
                CTLineDraw(main.line, cg)
                if let unit {
                    cg.textPosition = CGPoint(x: width / 2 - unit.ink.maxX, y: -unit.ink.midY)
                    CTLineDraw(unit.line, cg)
                }
            }
        }
    }
}

struct GuiguiPairAvatar: View {
    let person: GuiguiPairPerson
    let seat: PairSeat
    let size: CGFloat
    var selected = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let ink = PairColors(dark: scheme == .dark).tint(seat)
        PairInkText(value: String(person.name.prefix(1)), size: size * 0.54, tone: ink)
            .frame(width: size, height: size)
            .background {
                GuiguiPairInkRing(tone: ink, style: selected ? .chosen : .portrait)
            }
            .accessibilityHidden(true)
    }
}

// Keep a disambiguating date or time together, even when the name needs several lines.
struct PairName: View {
    let person: GuiguiPairPerson
    var centered = false

    var body: some View {
        let hasPrefix = person.label.hasPrefix(person.name)
        let cue = hasPrefix ? String(person.label.dropFirst(person.name.count))
            .trimmingCharacters(in: CharacterSet(charactersIn: " ·・")) : ""
        VStack(alignment: centered ? .center : .leading, spacing: 3) {
            Text(verbatim: hasPrefix ? person.name : person.label)
            if !cue.isEmpty {
                Text(verbatim: cue)
                    .font(GuiguiType.font(14))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(ChatInk.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(person.label)
    }
}

struct GuiguiPairRail: View {
    let people: [GuiguiPairPerson]
    let seats: GuiguiPairSeats
    let onSelect: (String) -> Void

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(Array(people.enumerated()), id: \.element.id) { index, person in
                        let slot: PairSeat? = person.id == seats.upper ? .upper : person.id == seats.lower ? .lower : nil
                        Button { onSelect(person.id) } label: {
                            VStack(spacing: 6) {
                                GuiguiPairAvatar(person: person,
                                    seat: slot ?? (index.isMultiple(of: 2) ? .upper : .lower),
                                    size: 40, selected: slot != nil)
                                PairName(person: person, centered: true)
                                    .font(GuiguiType.font(14, emphasis: slot != nil))
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: 180)
                                    .foregroundStyle(slot == nil ? ChatInk.secondary : ChatInk.ivory)
                                    .shadow(color: ChatInk.surface, radius: 2)
                            }
                            .padding(.horizontal, 5)
                            .frame(minWidth: 60)
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .accessibilityLabel(person.label)
                        .accessibilityValue(slot?.title ?? "")
                        .accessibilityHint("选入\(seats.active.title)")
                        .accessibilityAddTraits(slot == nil ? [] : .isSelected)
                        .accessibilityIdentifier("pair.person.\(index)")
                        .id(person.id)
                    }
                }
                .padding(.horizontal, 14)
            }
            .scrollIndicators(.hidden)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("pair.rail")
            .guiguiPageSwipeExcluded()
            .onChange(of: seats.upper) { _, id in if let id { reader.scrollTo(id) } }
            .onChange(of: seats.lower) { _, id in if let id { reader.scrollTo(id) } }
        }
    }
}

struct GuiguiPairSlot: View {
    let seat: PairSeat
    let person: GuiguiPairPerson?
    let active: Bool
    let compact: Bool
    let onSelect: () -> Void
    let onPick: () -> Void
    let onEdit: () -> Void
    let onClear: () -> Void
    @Environment(\.colorScheme) private var scheme

    private var colors: PairColors { PairColors(dark: scheme == .dark) }
    private var tint: Color { colors.tint(seat) }

    var body: some View {
        VStack(spacing: compact ? 6 : 16) {
            if let person {
                heading(person)
                if person.isComplete || person.pillars.prefix(3).allSatisfy({ !$0.isEmpty }) {
                    pillars(person)
                } else {
                    let fields = person.profile.missingBirthFields
                    Button(action: onEdit) {
                        HStack {
                            Text(fields.isEmpty ? "请核对出生资料" : "还缺" + fields.joined(separator: "、"))
                                .font(GuiguiType.font(16))
                                .fixedSize(horizontal: false, vertical: true)
                            Image(systemName: "chevron.right").font(.system(size: 13))
                        }
                        .foregroundStyle(tint)
                        .frame(minHeight: 60)
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("pair.fill.\(seat.id)")
                }
            } else {
                Button(action: onPick) {
                    VStack(spacing: 9) {
                        Image(systemName: "plus")
                            .font(.system(size: 19))
                            .frame(width: 44, height: 44)
                            .background(colors.wash(seat), in: Circle())
                            .foregroundStyle(tint)
                        Text("选一位合盘的人").font(GuiguiType.font(18, emphasis: true))
                        Text("轻点上方头像，或添加新朋友")
                            .font(GuiguiType.font(14)).foregroundStyle(ChatInk.secondary)
                    }
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("选择\(seat.title)人选")
                .accessibilityIdentifier("pair.slot.\(seat.id)")
            }
        }
        .frame(maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func heading(_ person: GuiguiPairPerson) -> some View {
        HStack(spacing: 5) {
            Button(action: onPick) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 9) {
                        badge
                        Text(verbatim: person.label).font(GuiguiType.font(18, emphasis: true))
                        change
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 9) { badge; change }
                        PairName(person: person)
                            .font(GuiguiType.font(18, emphasis: true))
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("更换\(seat.title)人选，当前\(person.label)")
            .accessibilityIdentifier("pair.slot.\(seat.id)")
            if !person.isComplete {
                Button(action: onEdit) {
                    Text(person.profile.missingBirthFields == ["出生时分"] ? "补时辰" : "补资料")
                        .font(GuiguiType.font(15, emphasis: true))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(tint)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("补全\(person.label)的资料")
                .accessibilityIdentifier("pair.edit.\(seat.id)")
            }
            Button(action: onClear) {
                Image(systemName: "xmark").font(.system(size: 15))
                    .foregroundStyle(ChatInk.secondary)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("移出\(seat.title)的\(person.label)")
            .accessibilityHint("保留已保存的资料")
            .accessibilityIdentifier("pair.clear.\(seat.id)")
        }
    }

    private var badge: some View {
        Text(seat.title).font(GuiguiType.font(13))
            .foregroundStyle(active ? tint : ChatInk.secondary)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(active ? colors.wash(seat) : Color.clear, in: Capsule())
            .overlay { Capsule().strokeBorder(active ? tint : ChatInk.line.opacity(0.6)) }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var change: some View {
        Text("更换").font(GuiguiType.font(14))
            .foregroundStyle(tint)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func pillars(_ person: GuiguiPairPerson) -> some View {
        Button(action: onSelect) {
            HStack(spacing: 0) {
                ForEach(0..<4, id: \.self) { index in
                    let value = person.pillars[index]
                    VStack(spacing: compact ? 4 : 10) {
                        Text(["年柱", "月柱", "日柱", "时柱"][index])
                            .font(GuiguiType.font(14)).foregroundStyle(ChatInk.secondary)
                            .padding(.bottom, compact ? 0 : 4)
                        Text(verbatim: value.isEmpty ? "待" : String(value.prefix(1)))
                            .foregroundStyle(index == 2 ? tint : ChatInk.ivory)
                        Text(verbatim: value.isEmpty ? "补" : String(value.suffix(1)))
                    }
                    .font(GuiguiType.font(compact ? 26 : 34, emphasis: true))
                    .opacity(value.isEmpty ? 0.78 : 1)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .leading) {
                        if index > 0 {
                            LinearGradient(colors: [.clear, ChatInk.line.opacity(0.55), .clear],
                                           startPoint: .top, endPoint: .bottom).frame(width: 1)
                        }
                    }
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("\(seat.title)，\(person.label)，" + person.pillars.map { $0.isEmpty ? "待补" : $0 }.joined(separator: "，"))
        .accessibilityHint("点选后，可从上方头像更换这一盘")
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("pair.activate.\(seat.id)")
    }
}

struct GuiguiPairPicker: View {
    @ObservedObject var library: GuiguiPairLibrary
    let seat: PairSeat
    let seats: GuiguiPairSeats
    let onSelect: (String) -> Void
    let onAdd: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var removing: GuiguiPairPerson?
    @State private var error: String?

    var body: some View {
        List {
            ForEach(Array(library.people.enumerated()), id: \.element.id) { index, person in
                let unavailable = seats[seat.other] == person.id
                HStack(spacing: 6) {
                    Button { onSelect(person.id) } label: {
                        HStack(spacing: 10) {
                            GuiguiPairAvatar(person: person, seat: seat, size: 34)
                            VStack(alignment: .leading, spacing: 3) {
                                PairName(person: person)
                                    .font(GuiguiType.text(.body, emphasis: true))
                                if unavailable || !person.isComplete {
                                    Text(unavailable ? "已在\(seat.other.title)" : "待补资料")
                                        .font(GuiguiType.text(.footnote)).foregroundStyle(.secondary)
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            if seats[seat] == person.id { Image(systemName: "checkmark") }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .disabled(unavailable)
                    .accessibilityIdentifier("pair.pick.\(index)")
                    if !person.isSelf {
                        Button(role: .destructive) { removing = person } label: {
                            Image(systemName: "trash").font(.system(size: 17))
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("删除\(person.label)的资料")
                        .accessibilityIdentifier("pair.delete.\(index)")
                    }
                }
                .buttonStyle(.borderless)
                .multilineTextAlignment(.leading)
            }
            Button(action: onAdd) {
                Label("添加资料", systemImage: "plus")
                    .font(GuiguiType.text(.body, emphasis: true))
                    .frame(minHeight: 44)
            }
            .accessibilityIdentifier("pair.pick.add")
        }
        .scrollContentBackground(.hidden)
        .background(GuiguiStyle.stage.ignoresSafeArea())
        .toolbarBackground(GuiguiStyle.stage, for: .navigationBar)
        .guiguiNavigationFonts()
        .guiguiInlineTitle("选择\(seat.title)人选")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }.font(GuiguiType.text(.body))
                    .accessibilityIdentifier("pair.pick.cancel")
            }
        }
        .alert("删除这份资料？", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { person in
            Button("取消", role: .cancel) {}.accessibilityIdentifier("pair.delete.cancel")
            Button("删除", role: .destructive) {
                do { try library.remove(person.id) }
                catch { self.error = error.localizedDescription }
            }
            .accessibilityIdentifier("pair.delete.confirm")
        } message: { person in
            Text("将从名单和当前合盘中移除\(person.label)，删除后无法恢复。")
        }
        .alert("未能删除", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: { Text(error ?? "") }
    }
}
