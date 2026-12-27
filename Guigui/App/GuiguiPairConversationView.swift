import SwiftUI

extension View {
    func guiguiPairConversation(onOpen: @escaping (GuiguiPairMatch) -> Void) -> some View {
        modifier(PairPresentation(onOpen: onOpen))
    }
}

private struct PairPresentation: ViewModifier {
    @EnvironmentObject private var store: GuiguiStore
    let onOpen: (GuiguiPairMatch) -> Void

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(get: { store.chat.pairPresented }, set: { shown in
            if !shown { store.chat.pairInquiry?.presented = false }
        }), onDismiss: {
            // A cancelled lookup must not become the subject of a later question.
            if let query = store.chat.pairInquiry, !query.presented,
               query.match(in: store.pairLibrary.people) == nil {
                if query.notice == nil && store.draft.isEmpty { store.draft = query.question }
                store.chat.pairInquiry = nil
            }
        }) {
            PairAnswerSheet(library: store.pairLibrary, onOpen: onOpen)
        }
    }
}

/// Keeps the active two people visible when a local answer has been folded away.
struct GuiguiPairResumeBar: View {
    @EnvironmentObject private var store: GuiguiStore
    @ObservedObject var library: GuiguiPairLibrary

    var body: some View {
        if let pair = store.chat.pairInquiry?.match(in: library.people) {
            let names = pair.first.label + " 与 " + pair.second.label
            HStack(spacing: 8) {
                Button {
                    store.chat.pairInquiry?.presented = true
                } label: {
                    HStack {
                        Image(systemName: "person.2")
                        ViewThatFits(in: .horizontal) {
                            Text(verbatim: names).fixedSize()
                            Text("双人合盘")
                        }
                        .font(GuiguiType.text(.footnote))
                        Spacer()
                        Image(systemName: "chevron.up")
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(Text(verbatim: names))
                .accessibilityHint("查看两人的合盘答复")
                .accessibilityIdentifier("chat.pair.resume")
                Button { store.chat.pairInquiry = nil } label: {
                    Image(systemName: "xmark.circle").frame(width: 44, height: 44)
                }
                .accessibilityLabel("结束合盘追问").accessibilityIdentifier("chat.pair.end")
            }
            .padding(.leading, 16)
        }
    }
}

private struct PairAnswerSheet: View {
    @EnvironmentObject private var store: GuiguiStore
    @ObservedObject var library: GuiguiPairLibrary
    let onOpen: (GuiguiPairMatch) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var editing: Edit?

    private struct Edit: Identifiable {
        let id = UUID()
        let selection: UUID
        let person: GuiguiPairPerson?
        let name: String
        let forFirst: Bool
    }

    private var ink: InkChatPalette {
        InkChatPalette(star: store.chat.displayMode == .tianji, dark: scheme == .dark)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let inquiry = store.chat.pairInquiry {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(verbatim: inquiry.question)
                            .font(GuiguiType.text(.body))
                            .lineSpacing(4)
                            .padding(.horizontal, 16).padding(.vertical, 12)
                            .background(ink.wash, in: RoundedRectangle(cornerRadius: 16))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .accessibilityIdentifier("chat.pair.question")
                        if let notice = inquiry.notice {
                            Text(verbatim: notice).accessibilityIdentifier("chat.pair.declined")
                        } else {
                            response(inquiry)
                            Button {
                                store.chat.pairInquiry = GuiguiPairConversation(question: inquiry.question)
                            } label: {
                                Text("重新选人").font(GuiguiType.text(.callout)).frame(minHeight: 44)
                            }
                            .accessibilityIdentifier("chat.pair.change")
                        }
                    }
                    .font(GuiguiType.text(.body))
                    .foregroundStyle(ink.ink)
                    .padding(20)
                }
            }
            .background(ink.paper)
            .guiguiInlineTitle("双人合盘")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Text("关闭").font(GuiguiType.text(.body)) }
                        .accessibilityIdentifier("chat.pair.close")
                }
            }
        }
        .tint(ink.title)
        .presentationDragIndicator(.visible)
        .sheet(item: $editing) { item in
            NavigationStack {
                GuiguiPairEditor(person: item.person, suggestedName: item.name) { saved in
                    guard store.selection == item.selection else { return }
                    store.chat.pairInquiry?.choose(saved.id, forFirst: item.forFirst)
                }
            }
        }
    }

    @ViewBuilder private func response(_ inquiry: GuiguiPairConversation) -> some View {
        let people = library.people
        if let match = inquiry.match(in: people) {
            if let total = GuiguiPairScore.total(match.first.pillars, match.second.pillars) {
                Text(verbatim: match.first.label + " 与 " + match.second.label)
                    .font(GuiguiType.text(.title3, emphasis: true))
                    .foregroundStyle(ink.title)
                    .accessibilityIdentifier("chat.pair.people")
                Text("合盘 \(total) 分")
                    .font(GuiguiType.text(.title2, emphasis: true))
                    .accessibilityIdentifier("chat.pair.total")
                if !inquiry.totalOnly {
                    let advice = GuiguiPairAdvice.make(match.first, match.second)
                    Text(verbatim: advice.summary).lineSpacing(5)
                        .accessibilityIdentifier("chat.pair.answer")
                    if store.chat.displayMode == .tianji || inquiry.question.contains(#/怎么|建议|注意|避免|相处/#) {
                        Text(verbatim: "建议 · " + advice.suggestion).lineSpacing(5)
                        Text(verbatim: "避免 · " + advice.avoid).lineSpacing(5)
                    }
                }
                Divider()
                Button {
                    store.chat.pairInquiry?.presented = false
                    onOpen(match)
                } label: {
                    HStack {
                        Text("查看这份合盘").font(GuiguiType.text(.body, emphasis: true))
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("chat.pair.open")
            } else {
                Text("两份生辰还需核对，请重新选择。")
            }
        } else {
            let left = people.first { inquiry.first == .selected($0.id) }
            let right = people.first { inquiry.second == .selected($0.id) }
            let first = left?.isComplete != true
            let slot = first ? inquiry.first : inquiry.second
            let other = first ? right : left
            if let other {
                Text(verbatim: "已选 · " + other.label).foregroundStyle(ink.secondary)
            }
            switch slot {
            case .selected:
                if let person = first ? left : right, person.id != other?.id {
                    let fields = person.profile.missingBirthFields
                    let missing = fields.isEmpty ? "出生资料" : fields.joined(separator: "、")
                    let who = person.isSelf ? "你" : person.label
                    Text(verbatim: "请补充" + who + "的" + missing + "。")
                    edit(person, name: person.name, first: first,
                         title: fields == ["出生时分"] ? "补填时辰" : "补充资料")
                } else {
                    Text("请重新选择两位不同的人。")
                }
            case .named(let name):
                let options = people.filter { $0.name == name && $0.id != other?.id }
                if options.isEmpty {
                    Text(verbatim: "还没有" + name + "的生辰，先补充资料吧。")
                    edit(nil, name: name, first: first, title: "补充资料")
                } else {
                    Text("有同名的人，想选哪位？")
                    choices(options, first: first)
                }
            case .choose:
                Text(other == nil ? "想看哪两个人？请先选一位。" : "还想和谁一起看？")
                choices(people.filter { $0.id != other?.id }, first: first)
                edit(nil, name: "", first: first, title: "新增人物")
            }
        }
    }

    private func edit(_ person: GuiguiPairPerson?, name: String, first: Bool, title: String) -> some View {
        Button {
            editing = Edit(selection: store.selection, person: person, name: name, forFirst: first)
        } label: {
            Text(verbatim: title).font(GuiguiType.text(.body, emphasis: true)).frame(minHeight: 44)
        }
        .accessibilityIdentifier("chat.pair.edit")
    }

    private func choices(_ options: [GuiguiPairPerson], first: Bool) -> some View {
        ForEach(Array(options.enumerated()), id: \.element.id) { index, person in
            Divider()
            Button {
                store.chat.pairInquiry?.choose(person.id, forFirst: first)
            } label: {
                HStack {
                    Text(verbatim: person.label).font(GuiguiType.text(.body, emphasis: true))
                        .multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier("chat.pair.choose.\(index)")
        }
    }
}
