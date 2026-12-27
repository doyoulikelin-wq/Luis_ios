import SwiftUI

struct GuiguiPairEditor: View {
    @EnvironmentObject private var store: GuiguiStore
    @Environment(\.dismiss) private var dismiss
    private let person: GuiguiPairPerson?
    private let fixedName: Bool
    private let onSaved: (GuiguiPairPerson) -> Void
    @State private var name: String
    @State private var form: GuiguiProfile
    @State private var locating = false
    @State private var confirmPartial = false
    @State private var issue: String?
    @State private var account: GuiguiPairAccount?

    init(person: GuiguiPairPerson?, suggestedName: String, onSaved: @escaping (GuiguiPairPerson) -> Void) {
        self.person = person
        self.onSaved = onSaved
        let proposed = suggestedName.trimmingCharacters(in: .whitespacesAndNewlines)
        fixedName = person != nil || !proposed.isEmpty
        _name = State(initialValue: person?.name ?? proposed)
        _form = State(initialValue: person?.profile ?? GuiguiProfile(birth_timezone: nil, date_known: false))
    }

    private var timeOnly: Bool {
        person?.profile.missingBirthFields == ["出生时分"]
    }

    private var notice: String {
        "还缺" + form.missingBirthFields.joined(separator: "、") + "。可以先保存在本机，补齐后再合盘。"
    }

    private func save() {
        guard !locating, let account, account == store.pairAccount else { return }
        do {
            let saved = try store.pairLibrary.save(person, name: name, profile: form)
            onSaved(saved)
            dismiss()
        } catch {
            issue = error.localizedDescription
        }
    }

    var body: some View {
        Group {
            if person?.isSelf == true {
                if store.profileLoaded {
                    GuiguiProfileEditor(initial: store.profile) {
                        guard let account, account == store.pairAccount, store.profileLoaded else { return }
                        onSaved(store.pairLibrary.people[0])
                    }
                } else {
                    ContentUnavailableView {
                        Text("正在读取本人的生辰资料").font(GuiguiType.text(.headline))
                    } actions: {
                        Button("重新读取") { Task { await store.loadProfile() } }
                            .font(GuiguiType.text(.body))
                    }
                }
            } else {
                otherEditor
            }
        }
        .toolbar {
            if person?.isSelf != true || !store.profileLoaded {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .font(GuiguiType.text(.body)).accessibilityIdentifier("pair.editor.cancel")
                }
            }
        }
        .onAppear { if account == nil { account = store.pairAccount } }
        .onChange(of: store.pairAccount) { _, _ in dismiss() }
        .onChange(of: store.session?.token) { _, _ in dismiss() }
    }

    private var otherEditor: some View {
        Form {
            Section {
                if fixedName {
                    LabeledContent("姓名") {
                        Text(person?.label ?? name).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(GuiguiType.text(.body)).accessibilityIdentifier("pair.editor.name")
                } else {
                    TextField(guiguiPrompt: "姓名或称呼", text: $name)
                        .font(GuiguiType.text(.body)).autocorrectionDisabled()
                        .accessibilityIdentifier("pair.editor.name")
                }
                if timeOnly {
                    Text(BirthPickerDate(form).label(calendar: form.calendar) + " · " + form.birthplace)
                        .font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
                }
            } footer: {
                Text("仅保存在本机当前账号下。").font(GuiguiType.text(.footnote))
            }
            GuiguiBirthFields(form: $form, locating: $locating, timeOnly: timeOnly, confirmDefaultTime: true)
            if !form.isComplete {
                Section {
                    Text(notice).font(GuiguiType.text(.footnote)).foregroundStyle(GuiguiStyle.secondary)
                        .accessibilityIdentifier("pair.editor.missing")
                }
            }
        }
        .guiguiListBackground()
        .guiguiInlineTitle(person == nil ? "添加资料" : timeOnly ? "补填时辰" : "补充资料")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        issue = "请填写姓名或称呼。"
                    } else if form.isComplete {
                        save()
                    } else {
                        confirmPartial = true
                    }
                }
                .disabled(locating || account == nil).font(GuiguiType.text(.body, emphasis: true))
                .accessibilityIdentifier("pair.editor.save")
            }
        }
        .alert("先保存已有资料？", isPresented: $confirmPartial) {
            Button("继续填写", role: .cancel) {}
            Button("先保存") { save() }.accessibilityIdentifier("pair.editor.savePartial")
        } message: {
            Text(notice)
        }
        .alert("未能保存资料", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(issue ?? "") }
    }
}
