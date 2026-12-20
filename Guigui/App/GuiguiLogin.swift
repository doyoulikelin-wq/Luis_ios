import SwiftUI

struct GuiguiLogin: View {
    @EnvironmentObject var character: GuiguiCharacterController
    @EnvironmentObject var store: GuiguiStore
    private enum Mode { case login, register, recover }
    private enum Field { case phone, name, password, message }
    @State private var mode = Mode.login
    @State private var phone = ""
    @State private var username = ""
    @State private var password = ""
    @State private var message = ""
    @State private var receipt = false
    @State private var submitting = false
    @State private var issue: String?
    @FocusState private var field: Field?

    private var cleanPhone: String { phone.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var cleanName: String { username.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var title: String {
        switch mode {
        case .login: "登录"
        case .register: "注册账号"
        case .recover: "找回密码"
        }
    }
    private var canSubmit: Bool {
        guard !submitting, !cleanPhone.isEmpty, !cleanName.isEmpty else { return false }
        switch mode {
        case .login: return !password.isEmpty
        case .register: return !password.isEmpty
        case .recover: return !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && message.count <= 500 && !receipt
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            form
            // Keep these controls in the login screen. A system keyboard toolbar can
            // leave its accessory height in the first chat keyboard's safe area.
            if field != nil {
                HStack(spacing: 12) {
                    submitButton
                    Button { field = nil } label: {
                        Text("收起键盘").font(.subheadline)
                            .padding(.horizontal, 14).frame(minHeight: 48)
                            .background(GuiguiStyle.field, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityIdentifier("login.hideKeyboard")
                }
                .padding(.horizontal, 25).padding(.vertical, 4).frame(maxWidth: 500)
            }
        }
        .background(GuiguiStyle.stage.ignoresSafeArea())
        .onAppear { GuiguiIslandController().stop() }
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                HStack(spacing: 14) {
                    GuiguiCharacterView(controller: character).frame(width: 64, height: 75)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("癸癸").font(.subheadline.weight(.semibold)).foregroundStyle(GuiguiStyle.secondary)
                        Text(title).font(.title.bold())
                    }
                }.padding(.bottom, 4)
                if mode == .login || mode == .register {
                    Picker("账号操作", selection: Binding(get: { mode }, set: { switchMode($0) })) {
                        Text("登录").tag(Mode.login)
                        Text("注册").tag(Mode.register)
                    }.pickerStyle(.segmented).disabled(submitting)
                } else {
                    Button("返回登录", systemImage: "chevron.left") { switchMode(.login) }.disabled(submitting)
                }
                if mode == .recover {
                    Text("填写手机号和用户名，给管理员留个言。管理员会核实账号，并与你联系设置新密码。")
                        .font(.footnote).foregroundStyle(GuiguiStyle.secondary)
                }
                VStack(alignment: .leading, spacing: 0) {
                    TextField("手机号（国际号码请加区号）", text: $phone)
                        .textContentType(.telephoneNumber).keyboardType(.phonePad)
                        .focused($field, equals: .phone).accessibilityIdentifier("login.phone")
                    entryDivider
                    TextField("用户名", text: $username)
                        .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($field, equals: .name).submitLabel(.next)
                        .onSubmit { field = mode == .recover ? .message : .password }
                        .accessibilityIdentifier("login.username")
                    if mode != .recover {
                        entryDivider
                        SecureField(mode == .register ? "设置密码（至少 8 位）" : "密码", text: $password)
                            .textContentType(mode == .register ? .newPassword : .password)
                            .focused($field, equals: .password).submitLabel(.done).onSubmit { field = nil }
                            .accessibilityIdentifier("login.password")
                    } else {
                        entryDivider
                        Text("给管理员留言").font(.subheadline.weight(.semibold))
                        TextField("简述遇到的问题和方便联系的方式，请勿填写密码", text: $message, axis: .vertical)
                            .lineLimit(3...6).focused($field, equals: .message)
                            .accessibilityIdentifier("recovery.message")
                            .padding(.top, 6)
                        if message.count > 500 {
                            Text("留言最多 500 字").font(.caption).foregroundStyle(.red)
                        }
                    }
                }
                .padding(18).background(GuiguiStyle.field, in: RoundedRectangle(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(GuiguiStyle.line, lineWidth: 0.7).allowsHitTesting(false) }
                .disabled(submitting || receipt)
                if receipt {
                    Label("留言已收到。管理员会核实你的申请，你可以返回登录页。", systemImage: "checkmark.circle")
                        .font(.subheadline).accessibilityIdentifier("recovery.receipt")
                }
                if let issue { Text(issue).font(.footnote).foregroundStyle(.red).accessibilityIdentifier("login.error") }
                if field == nil { submitButton }
                if mode == .login {
                    Button("忘记密码？") { switchMode(.recover) }
                        .font(.subheadline).foregroundStyle(GuiguiStyle.secondary)
                        .disabled(submitting).accessibilityIdentifier("login.recover")
                }
            }.padding(.horizontal, 25).padding(.vertical, 26).frame(maxWidth: 500)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var submitButton: some View {
        Button(action: submit) {
            Group {
                if submitting { ProgressView() }
                else { Text(mode == .recover ? (receipt ? "已提交" : "提交留言") : title).fontWeight(.semibold) }
            }
            .foregroundStyle(canSubmit ? GuiguiStyle.stage : GuiguiStyle.secondary)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(canSubmit ? GuiguiStyle.ivory : GuiguiStyle.bubble, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain).disabled(!canSubmit).accessibilityIdentifier("login.submit")
    }

    private var entryDivider: some View { Divider().padding(.vertical, 14) }

    private func switchMode(_ next: Mode) {
        guard !submitting, next != mode else { return }
        field = nil; issue = nil; password = ""; message = ""; receipt = false
        mode = next
    }

    private func submit() {
        guard canSubmit else { return }
        field = nil; issue = nil
        var body: [String: Any] = ["phone": cleanPhone, "username": cleanName]
        let path: [String]
        switch mode {
        case .login:
            path = ["login"]; body["password"] = password
        case .register:
            path = ["register"]; body["password"] = password
        case .recover:
            path = ["account", "recovery-requests"]; body["message"] = message.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        submitting = true
        Task {
            defer { submitting = false }
            do {
                if mode == .recover {
                    _ = try await GuiguiAPI.request(GuiguiAPI.OK.self, "POST", path, body: body)
                    receipt = true
                } else {
                    try await store.authenticate(path, body: body)
                }
            }
            catch { issue = error.localizedDescription }
        }
    }
}
