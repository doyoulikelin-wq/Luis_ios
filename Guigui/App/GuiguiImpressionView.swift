import SwiftUI

struct GuiguiImpressionView: View {
    @ObservedObject var model: GuiguiImpressions
    @EnvironmentObject private var store: GuiguiStore
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var character: GuiguiCharacterController
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @FocusState private var writing: Field?
    @State private var activeQuestion: String?
    @State private var draft = ""
    @State private var unsent: [String] = []
    @State private var feedback: String?
    @State private var sourceShown = false
    @State private var editor: Editor?
    @State private var revision = ""
    @State private var removingNote = false
    @State private var forgettingAnswer = false
    @State private var discarding = false

    private enum Field: Hashable { case draft, revision }

    private enum Editor: Hashable {
        case note(String)
        case answer(String)

        func original(in page: ImpressionPage?) -> String? {
            switch self {
            case .note(let id):
                guard let note = page?.impression, note.id == id else { return nil }
                return note.confirmed ? note.text : note.source
            case .answer(let id):
                return page?.answers.first { $0.id == id }?.answer
            }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let page = model.page {
                    letter(page)
                } else if let issue = model.error {
                    ScrollView {
                        retainedDrafts.padding(.horizontal, 20)
                        ContentUnavailableView {
                            Label {
                                Text("暂时没能打开").font(GuiguiType.text(.title2, emphasis: true))
                            } icon: { Image(systemName: "envelope") }
                        } description: {
                            Text(issue).font(GuiguiType.text(.body))
                        }
                    }
                } else {
                    ProgressView { Text("正在打开…").font(GuiguiType.text(.body)) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { scenery }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Ink.paper, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        writing = nil
                        if unsent.isEmpty && draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            dismiss()
                        } else {
                            discarding = true
                        }
                    }
                    .font(GuiguiType.text(.body))
                    .disabled(model.busy && model.page != nil)
                    .accessibilityIdentifier("impression.close")
                }
                editingTools
            }
            .alert("还有内容没发出去", isPresented: $discarding) {
                Button(unsent.isEmpty ? "继续写" : "留在这里", role: .cancel) {}
                Button("放弃并关闭", role: .destructive) { dismiss() }
            }
            .navigationDestination(item: $editor) { target in
                editorPage(target)
            }
        }
        .interactiveDismissDisabled((model.busy && model.page != nil) || editor != nil || !draft.isEmpty || !unsent.isEmpty)
        .safeAreaPadding(.bottom, writing == nil ? 0 : 16)
        .tint(Ink.action)
        .onChange(of: model.page, initial: true) { previous, current in
            if previous?.impression?.id != current?.impression?.id { sourceShown = false }
            guard let current else {
                feedback = nil
                return
            }
            if activeQuestion != current.question?.id {
                draft = ""
                activeQuestion = nil
            }
            if current.ask { activeQuestion = current.question?.id }
        }
    }

    @ToolbarContentBuilder private var editingTools: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if model.busy && model.page != nil {
                ProgressView()
            } else if writing != nil {
                Button("收起键盘") { writing = nil }
                    .font(GuiguiType.text(.body))
                    .accessibilityIdentifier("impression.keyboard.dismiss")
            }
        }
    }

    private var scenery: some View {
        ZStack(alignment: .top) {
            Ink.paper.ignoresSafeArea()
            GeometryReader { size in
                let ridge = Image(decorative: "RippleNight").resizable().scaledToFill()
                    .frame(width: size.size.width, height: size.size.height, alignment: .top)
                    .clipped()
                if scheme == .dark { ridge } else { ridge.colorInvert() }
            }
            .frame(height: 225)
            .opacity(0.16)
            .mask(LinearGradient(colors: [.clear, .black, .clear], startPoint: .top, endPoint: .bottom))
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private var letterhead: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(store.spiritName).font(GuiguiType.font(14)).fixedSize()
                        .padding(3).overlay(RoundedRectangle(cornerRadius: 4).stroke())
                        .foregroundStyle(Ink.mark).accessibilityHidden(true)
                    Text("写给你").font(GuiguiType.text(.footnote)).tracking(2).foregroundStyle(Ink.secondary)
                }
                Text("\(store.spiritName)眼中的我").font(GuiguiType.font(25, emphasis: true, relativeTo: .title2))
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            GuiguiCharacterView(controller: character).frame(width: 68, height: 74)
        }
    }

    private func letter(_ page: ImpressionPage) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    letterhead.id("letterhead")
                    retainedDrafts
                    if let note = page.impression {
                        impression(note)
                    } else if page.answers.isEmpty && feedback == nil {
                        Text("我们慢慢认识。你愿意说多少，我就从那儿开始了解你。")
                            .font(Ink.letter).lineSpacing(6)
                    }
                    if let question = page.question, activeQuestion == question.id || (page.ask && draft.isEmpty) {
                        questionCard(question).id("question")
                    } else {
                        failure
                        afterAnswer(page).id("reply")
                    }
                    if !page.answers.isEmpty { pastAnswers(page.answers) }
                }
                .frame(maxWidth: 540, alignment: .leading)
                .padding(.horizontal, 20).padding(.bottom, 24)
                .frame(maxWidth: .infinity)
                .disabled(model.busy)
            }
            .scrollDismissesKeyboard(.interactively)
            .foregroundStyle(Ink.text)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                // Scrolling only the caret into view leaves the send button under the Chinese candidate row.
                guard writing == .draft else { return }
                withAnimation(reducedMotion ? nil : .easeOut(duration: 0.16)) {
                    proxy.scrollTo("answerField", anchor: .bottom)
                }
            }
            .onChange(of: model.error) { _, issue in
                guard issue != nil, editor == nil, activeQuestion != nil else { return }
                proxy.scrollTo("question", anchor: .bottom)
            }
            .onChange(of: activeQuestion) { _, newValue in
                guard !page.ask else { return }
                withAnimation(reducedMotion ? nil : .easeInOut(duration: 0.22)) {
                    proxy.scrollTo(newValue == nil ? "reply" : "question", anchor: .top)
                }
            }
            .onChange(of: unsent.count) { old, new in
                if new > old { proxy.scrollTo("letterhead", anchor: .top) }
            }
        }
    }

    private var retainedDrafts: some View {
        ForEach(unsent, id: \.self) { text in
            VStack(alignment: .leading, spacing: 8) {
                Text("问题已更新，这段话没有发出").font(GuiguiType.text(.subheadline, emphasis: true))
                    .foregroundStyle(Ink.mark)
                Text(verbatim: text).font(GuiguiType.text(.body)).textSelection(.enabled)
                    .accessibilityIdentifier("impression.unsent")
                HStack {
                    Text("长按文字可复制").font(GuiguiType.text(.footnote)).foregroundStyle(Ink.secondary)
                    Spacer()
                    Button("清除") { unsent.removeAll { $0 == text } }
                        .font(GuiguiType.text(.body))
                        .buttonStyle(LetterLink()).accessibilityIdentifier("impression.unsent.clear")
                }
            }
            .padding(.horizontal, 16).padding(.top, 14)
            .background(Ink.wash, in: RoundedRectangle(cornerRadius: 15))
        }
    }

    @ViewBuilder private var failure: some View {
        if let issue = model.error {
            Text(issue).font(GuiguiType.text(.callout)).foregroundStyle(GuiguiStyle.errorText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding().background(Ink.paper)
                .accessibilityIdentifier("impression.error")
        }
    }

    private func impression(_ note: ImpressionNote) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(note.confirmed ? "你确认过的" : "我的一个猜想")
                .font(GuiguiType.text(.subheadline, emphasis: true)).foregroundStyle(Ink.mark)
            Text(verbatim: note.text).font(Ink.letter).lineSpacing(6)
                .textSelection(.enabled).accessibilityIdentifier("impression.note")
            let layout = typeSize >= .xLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                                              : AnyLayout(HStackLayout(spacing: 12))
            layout {
                HStack(spacing: 14) {
                    Button(sourceShown ? "收起原话" : (note.confirmed ? "看聊天原话" : "为什么这么想？")) {
                        writing = nil
                        sourceShown.toggle()
                    }
                    .accessibilityIdentifier("impression.source")
                    if !note.confirmed {
                        Button("猜对了") { submit("confirm", id: note.id) }
                            .foregroundStyle(Ink.mark).accessibilityIdentifier("impression.confirm")
                    }
                }
                HStack(spacing: 14) {
                    Button("改一改") { beginEditing(.note(note.id)) }
                        .accessibilityIdentifier("impression.edit")
                    Button("不留这条") {
                        writing = nil
                        removingNote = true
                    }
                    .foregroundStyle(Ink.secondary).accessibilityIdentifier("impression.dismiss")
                }
            }
            .font(GuiguiType.text(.footnote, emphasis: true)).buttonStyle(LetterLink())
            if sourceShown {
                Text(verbatim: "「" + note.source + "」")
                    .font(GuiguiType.text(.callout)).lineSpacing(4).textSelection(.enabled)
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) { Rectangle().fill(Ink.mark).frame(width: 2) }
                    .accessibilityIdentifier("impression.quote")
            }
        }
        .alert("不再保留这条印象？", isPresented: $removingNote) {
            Button("保留", role: .cancel) {}
            Button("不留这条", role: .destructive) { submit("dismiss", id: note.id) }
        } message: {
            Text("原来的聊天还在。以后我不会再用这条印象和你打招呼。")
        }
    }

    private func questionCard(_ question: ImpressionQuestion) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text("今天想多了解你一点").font(GuiguiType.text(.subheadline, emphasis: true))
            } icon: {
                Image(systemName: "sparkle").font(.subheadline.weight(.medium))
            }
            .foregroundStyle(Ink.mark)
            .opacity(writing == .draft ? 0 : 1)
            Text(verbatim: question.text).font(GuiguiType.text(.body, emphasis: true)).lineSpacing(4)
                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("impression.question")
            choices(question.choices, id: question.id)
            if let issue = model.error {
                Text(issue).font(GuiguiType.text(.callout)).foregroundStyle(GuiguiStyle.errorText)
                    .accessibilityIdentifier("impression.error")
            }
            input($draft, field: .draft) { submit("answer", id: question.id, value: $0) }
                .padding(.bottom, writing == .draft ? 16 : 0)
                .id("answerField")
            HStack {
                Button("跳过这题") { submit("skip", id: question.id) }
                    .accessibilityIdentifier("impression.skip")
                Spacer(minLength: 10)
                stop
            }
            .font(GuiguiType.text(.subheadline)).buttonStyle(LetterLink())
        }
        .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 5)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(GuiguiStyle.line.opacity(0.5)) }
        .shadow(color: Color.black.opacity(0.06), radius: 9, y: 3)
        .padding(.horizontal, -6)
    }

    private func choices(_ options: [String], id: String, current: String? = nil) -> some View {
        VStack(spacing: 7) {
            ForEach(options.indices, id: \.self) { i in
                let choice = options[i]
                let selected = current == choice
                Button {
                    submit("answer", id: id, value: choice)
                } label: {
                    HStack(spacing: 10) {
                        Text(verbatim: choice).font(GuiguiType.text(.callout)).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: selected ? "checkmark" : "chevron.right").font(.footnote.weight(.medium))
                    }
                    .padding(.horizontal, 13).padding(.vertical, 9)
                    .frame(minHeight: 46).foregroundStyle(selected ? Ink.paper : Ink.action)
                    .background(selected ? Ink.action : Ink.wash, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityLabel(Text(verbatim: choice))
                .accessibilityIdentifier("impression.choice.\(i)")
            }
        }
    }

    private func input(_ text: Binding<String>, field: Field, save: @escaping (String) -> Void) -> some View {
        let value = text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let length = value.unicodeScalars.count
        let valid = (1...160).contains(length)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 6) {
                TextField(guiguiPrompt: "用自己的话说", text: text, axis: .vertical)
                    .font(GuiguiType.text(.body)).lineLimit(1...5).focused($writing, equals: field)
                    .padding(.vertical, 12).padding(.leading, 13)
                    .accessibilityIdentifier("impression.input")
                Button { save(value) } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 31))
                        .foregroundStyle(valid ? Ink.action : GuiguiStyle.line)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(!valid)
                .accessibilityLabel(field == .draft ? "发送" : "保存修改")
                .accessibilityIdentifier("impression.send")
            }
            .padding(.horizontal, 2).padding(.vertical, 2)
            .background(Ink.paper, in: RoundedRectangle(cornerRadius: 13))
            .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(writing == field ? Ink.action : GuiguiStyle.line.opacity(0.65)) }
            if length > 160 {
                Text("最多写 160 个字，还要精简 \(length - 160) 个字。")
                    .font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.errorText)
            }
        }
    }

    private var stop: some View {
        Button("今天先到这") { submit("stop") }
            .foregroundStyle(Ink.secondary).accessibilityIdentifier("impression.stop")
    }

    @ViewBuilder private func afterAnswer(_ page: ImpressionPage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let feedback {
                Text(verbatim: feedback).font(Ink.letter).lineSpacing(6)
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Ink.wash, in: RoundedRectangle(cornerRadius: 15))
                    .accessibilityIdentifier("impression.feedback")
            }
            if let question = page.question {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                                                          : AnyLayout(HStackLayout(spacing: 14))
                layout {
                    Button {
                        feedback = nil
                        activeQuestion = question.id
                    } label: {
                        Label {
                            Text(feedback == nil ? "继续今天的小问题" : "再聊一题")
                                .font(GuiguiType.text(.callout, emphasis: true))
                        } icon: {
                            Image(systemName: "arrow.right").font(.callout.weight(.medium))
                        }
                        .padding(.horizontal, 17)
                        .frame(minHeight: 46).foregroundStyle(Ink.paper).background(Ink.action, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(feedback == nil ? "impression.resume" : "impression.next")
                    stop.font(GuiguiType.text(.subheadline)).buttonStyle(LetterLink())
                }
            } else if feedback == nil {
                Text("今天就聊到这里。").font(GuiguiType.text(.callout)).foregroundStyle(Ink.secondary)
            }
        }
    }

    private func pastAnswers(_ answers: [ImpressionAnswer]) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            Text("你告诉我的").font(GuiguiType.text(.subheadline, emphasis: true))
                .foregroundStyle(Ink.mark).accessibilityAddTraits(.isHeader).padding(.bottom, 8)
            ForEach(answers, id: \.id) { answer in
                Divider()
                Button {
                    beginEditing(.answer(answer.id))
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: answer.text).font(GuiguiType.text(.footnote)).foregroundStyle(Ink.secondary)
                            Text(verbatim: answer.answer).font(GuiguiType.text(.body)).foregroundStyle(Ink.text)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "pencil").font(.body).foregroundStyle(Ink.action)
                    }
                    .multilineTextAlignment(.leading).padding(.vertical, 14)
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityHint("修改或忘掉这条回答")
                .accessibilityLabel(Text(verbatim: answer.text + " " + answer.answer))
                .accessibilityIdentifier("impression.answer." + answer.id)
            }
        }
    }

    private func beginEditing(_ target: Editor) {
        guard let text = target.original(in: model.page) else { return }
        writing = nil
        revision = text
        editor = target
    }

    private func editorPage(_ target: Editor) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                switch target {
                case .note(let id):
                    Text("你希望我怎么理解这件事？").font(Ink.letter)
                    input($revision, field: .revision) { submit("edit", id: id, value: $0) }
                case .answer(let id):
                    if let answer = model.page?.answers.first(where: { $0.id == id }) {
                        Text(verbatim: answer.text).font(Ink.letter).lineSpacing(5)
                        choices(answer.choices, id: id, current: answer.answer)
                        input($revision, field: .revision) { submit("answer", id: id, value: $0) }
                        Button("忘掉这条", role: .destructive) {
                            writing = nil
                            forgettingAnswer = true
                        }
                        .font(GuiguiType.text(.body))
                        .frame(minHeight: 44).accessibilityIdentifier("impression.forget")
                        .alert("忘掉这条回答？", isPresented: $forgettingAnswer) {
                            Button("保留", role: .cancel) {}
                            Button("忘掉这条", role: .destructive) { submit("forget", id: id) }
                        } message: {
                            Text("我会忘掉这个回答，也不会再问你这道题。")
                        }
                    }
                }
            }
            .frame(maxWidth: 540, alignment: .leading).padding(20)
            .frame(maxWidth: .infinity).disabled(model.busy)
        }
        .background { scenery }
        .scrollDismissesKeyboard(.interactively)
        .guiguiInlineTitle("改一改")
        .toolbarBackground(Ink.paper, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .navigationBarBackButtonHidden(model.busy)
        .toolbar { editingTools }
        .safeAreaInset(edge: .bottom) { failure }
    }

    private func submit(_ action: String, id: String? = nil, value: String? = nil) {
        guard let previous = model.page else { return }
        writing = nil
        // A 409 reopens the page, so SwiftUI may have reset the fields before perform returns.
        Task { [draftBefore = draft, target = editor, editBefore = revision] in
            let saved = await model.perform(action, id: id, value: value)
            if saved && target == nil && ["answer", "stop", "skip"].contains(action) {
                sourceShown = false
                activeQuestion = nil
                draft = ""
                feedback = action == "answer" ? model.page?.feedback ?? "谢谢你告诉我，我记下了。" : nil
                return
            }
            let dayChanged = previous.day != model.page?.day
            if dayChanged || previous.question?.id != model.page?.question?.id {
                retain(draftBefore)
                draft = ""
            }
            guard saved else {
                if let target, dayChanged || target.original(in: model.page) == nil {
                    if editBefore != target.original(in: previous) { retain(editBefore) }
                    editor = nil
                }
                return
            }
            sourceShown = false
            if target != nil {
                editor = nil
                if action == "forget" { feedback = nil }
                if action == "answer" && feedback != nil { feedback = model.page?.feedback }
            }
        }
    }

    private func retain(_ text: String) {
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !unsent.contains(text) {
            unsent.append(text)
        }
    }
}

private enum Ink {
    private static let day = InkChatPalette(star: false, dark: false)
    private static let night = InkChatPalette(star: false, dark: true)
    static let paper = GuiguiStyle.adaptive(day.wash, Color(white: 0.08))
    static let card = GuiguiStyle.adaptive(day.paper, night.wash)
    static let wash = GuiguiStyle.adaptive(Color(white: 0.94), Color(white: 0.19))
    static let text = GuiguiStyle.adaptive(day.ink, night.ink)
    static let secondary = GuiguiStyle.adaptive(day.secondary, night.secondary)
    static let action = GuiguiStyle.adaptive(day.send, night.send)
    static let mark = GuiguiStyle.adaptive(day.tint, night.tint)
    static var letter: Font { GuiguiType.font(19) }
}

private struct LetterLink: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minHeight: 44).contentShape(Rectangle())
            .foregroundStyle(Ink.action).opacity(configuration.isPressed ? 0.55 : 1)
    }
}
