import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import AVFoundation

struct GuiguiChatComposer: View {
    @EnvironmentObject private var store: GuiguiStore
    let expanded: Bool
    let homeHeight: CGFloat
    let compactHeight: Bool
    @FocusState.Binding var focused: Bool
    @ObservedObject var dictation: GuiguiDictation
    @Binding var photoTask: Task<Void, Never>?
    let starPosition: GuiguiStarPosition?
    private var starChat: Bool { starPosition != nil }
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque
    private var palette: InkChatPalette { InkChatPalette(star: starChat, dark: scheme == .dark) }
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var replacing: Int?
    private var available: Int { GuiguiMessage.maxImages - store.draftImages.count }
    @State private var showLibrary = false
    @State private var showCamera = false
    @State private var photoIssue: String?

    private var prompt: String {
        starChat ? "天机 · 问命理、看风水" : "人理 · 聊日常和心事"
    }

    private var hint: String {
        if typeSize.isAccessibilitySize { return starChat ? "天机" : "人理" }
        if !expanded && (typeSize > .large || (starChat && focused)) {
            return starChat ? "问命理" : "聊日常"
        }
        return starChat ? "问命理、看风水" : "聊日常和心事"
    }

    private var canSend: Bool {
        !store.sending && !store.loadingMessages &&
            !dictation.isActive && photoTask == nil &&
            (!store.draftImages.isEmpty || !store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func attach(_ sources: [ChatPhotoSource], replacing index: Int? = nil) {
        guard !sources.isEmpty, photoTask == nil else { return }
        if let index, !store.draftImages.indices.contains(index) { return }
        guard sources.count <= (index == nil ? available : 1) else {
            photoIssue = index != nil ? "更换时请只选择一张图片。" : "每次最多发送 \(GuiguiMessage.maxImages) 张图片，请减少选择的图片。"
            return
        }
        let selection = store.selection
        photoTask = Task {
            // Work in selection order. A failed or cancelled batch leaves the entire draft intact.
            var images = store.draftImages
            for source in sources {
                let jpeg = await source.jpeg()
                guard !Task.isCancelled, store.selection == selection else { return }
                guard let jpeg else {
                    photoTask = nil
                    photoIssue = store.draftImages.isEmpty
                        ? "无法读取或压缩这次选择的图片，请重新选择。"
                        : "无法读取或压缩这次选择的图片，已保留之前的图片。"
                    return
                }
                if let index { images[index] = jpeg }
                else { images.append(jpeg) }
            }
            store.draftImages = images
            photoTask = nil
        }
    }

    private func library(replacing index: Int? = nil) {
        focused = false
        replacing = index
        showLibrary = true
    }

    @ViewBuilder
    private func photoSources(replacing index: Int? = nil) -> some View {
        let suffix = index.map { ".replace.\($0 + 1)" } ?? ""
        Button("从相册选择", systemImage: "photo") { library(replacing: index) }
            .accessibilityIdentifier("chat.image.library" + suffix)
        Button("拍照", systemImage: "camera") {
            focused = false
            guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                photoIssue = "此设备的相机不可用，请从相册选择。"
                return
            }
            let selection = store.selection
            Task {
                let allowed = await AVCaptureDevice.requestAccess(for: .video)
                guard selection == store.selection else { return }
                if allowed {
                    replacing = index
                    showCamera = true
                } else { photoIssue = "请在系统设置中允许癸癸访问相机，或从相册选择。" }
            }
        }
        .accessibilityIdentifier("chat.image.camera" + suffix)
        PasteButton(supportedContentTypes: [.image]) { providers in
            attach(providers.map(ChatPhotoSource.paste), replacing: index)
        }
        .accessibilityIdentifier("chat.image.paste" + suffix)
    }

    private var photoMenu: some View {
        Menu {
            photoSources().disabled(available == 0)
            if !store.draftImages.isEmpty {
                Section {
                    ForEach(store.draftImages.indices, id: \.self) { index in
                        Menu("更换第 \(index + 1) 张") { photoSources(replacing: index) }
                            .accessibilityIdentifier("chat.image.replace.\(index + 1)")
                    }
                }
            }
        } label: {
            Image(systemName: expanded ? "photo.badge.plus" : "plus")
                .font(.system(size: expanded ? 19 : 22, weight: .medium))
                .frame(width: 44, height: 44).contentShape(Circle())
                .accessibilityLabel(available == 0 ? "更换图片" : "添加图片")
        }
        .menuStyle(.button)
        .buttonStyle(ComposerPress())
        .menuIndicator(.hidden)
        .accessibilityIdentifier("chat.image.add")
        .disabled(store.sending || store.loadingMessages || photoTask != nil || dictation.isActive)
        .photosPicker(isPresented: $showLibrary, selection: $photoItems,
                      maxSelectionCount: replacing == nil ? max(1, available) : 1,
                      selectionBehavior: .ordered, matching: .images)
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            attach(items.map(ChatPhotoSource.library), replacing: replacing)
            photoItems = []
        }
        .fullScreenCover(isPresented: $showCamera) {
            ChatCamera { image in
                showCamera = false
                if let image { attach([.pixels(image)], replacing: replacing) }
            }.ignoresSafeArea()
        }
        .alert("添加图片", isPresented: Binding(get: { photoIssue != nil }, set: { if !$0 { photoIssue = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(photoIssue ?? "") }
    }

    private var microphone: some View {
        Button {
            focused = false
            dictation.toggle(draft: $store.draft)
        } label: {
            Image(systemName: dictation.isActive ? "stop.circle.fill" : "mic")
                .font(.system(size: 20)).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .disabled(store.sending || store.loadingMessages)
        .accessibilityLabel(dictation.isActive ? "停止听写" : "语音输入")
        .accessibilityIdentifier("chat.mic")
    }

    @ViewBuilder private var sendControls: some View {
        microphone
        Button {
            if store.sending { store.stopAnswer() }
            else { focused = false; Task { await store.send() } }
        } label: {
            let active = canSend || store.sending
            Image(systemName: store.sending ? "stop.fill" : "arrow.up")
                .font(.system(size: 17, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? palette.paper : palette.secondary)
                .frame(width: 38, height: 38)
                .background(active ? palette.send : palette.rule,
                            in: RoundedRectangle(cornerRadius: starChat ? 11 : 19, style: .continuous))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .disabled(!canSend && !store.sending)
        .accessibilityLabel(store.sending ? "停止生成" : "发送")
        .accessibilityIdentifier(store.sending ? "chat.stop" : "chat.send")
    }

    @ViewBuilder private var mediaRows: some View {
        if let status = dictation.status {
            HStack {
                if dictation.isRecording { Image(systemName: "waveform").font(.body) }
                Text(status).font(GuiguiType.text(.footnote)).accessibilityIdentifier("chat.mic.status")
                Spacer()
                Button(dictation.isActive ? "取消" : "关闭") {
                    if dictation.isActive { dictation.cancel() } else { dictation.dismissStatus() }
                }.font(GuiguiType.text(.footnote)).frame(minWidth: 44, minHeight: 44)
            }.padding(.horizontal, 20)
        }
        if let task = photoTask {
            HStack(spacing: 10) {
                ProgressView().frame(width: 48)
                Text("正在处理图片…").font(GuiguiType.text(.footnote))
                Spacer()
                Button {
                    task.cancel()
                    photoTask = nil
                } label: {
                    Image(systemName: "xmark.circle").font(.body).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("取消处理图片").accessibilityIdentifier("chat.image.cancel")
            }
            .padding(.horizontal, 16).frame(height: 64)
        } else if !store.draftImages.isEmpty {
            // Keep the centre of each preview outside its 44 pt remove target, even with four images.
            let fullRow = store.draftImages.count == 4
            HStack(spacing: fullRow ? 0 : 4) {
                ForEach(Array(store.draftImages.enumerated()), id: \.offset) { index, data in
                    let suffix = index == 0 ? "" : ".\(index + 1)"
                    ZStack(alignment: .topTrailing) {
                        ChatPhoto(data: data, size: CGSize(width: 48, height: 48),
                                  label: "预览第 \(index + 1) 张图片", draft: true)
                            .accessibilityIdentifier("chat.image.preview" + suffix)
                            .padding(.trailing, fullRow ? 22 : 24).padding(.top, 8)
                        Button {
                            store.draftImages.remove(at: index)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 21)).foregroundStyle(.white, Color.black.opacity(0.85))
                                .frame(width: 44, height: 44).contentShape(Circle())
                        }
                        .accessibilityLabel(store.draftImages.count == 1 ? "移除图片" : "移除第 \(index + 1) 张图片")
                        .accessibilityIdentifier("chat.image.remove" + suffix)
                    }
                }
                if !separateNotice { photoNotice }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, fullRow ? 5 : 10)
            .frame(height: compactPhotoDraft ? nil : 64)
            if separateNotice {
                photoNotice.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).frame(minHeight: 24)
            }
        }
    }

    // Make room for the character above the keyboard without shrinking the editor or photo controls.
    private var compactPhotoDraft: Bool {
        expanded && focused && compactHeight && typeSize.isAccessibilitySize && !store.draftImages.isEmpty
    }

    private var separateNotice: Bool {
        store.draftImages.count >= 3 || (typeSize > .xLarge && !compactPhotoDraft)
    }

    private var photoNotice: some View {
        Text("发送后，图片将交给模型识别")
            .font(GuiguiType.text(.footnote)).foregroundStyle(palette.secondary)
            .fixedSize(horizontal: false, vertical: compactPhotoDraft)
    }

    private var modeSign: some View {
        HStack(spacing: 5) {
            if starChat {
                Image(systemName: "sparkle")
                    .font(.system(size: 15, weight: .regular))
                    .frame(width: 17, height: 17)
                    .overlay { Circle().strokeBorder(lineWidth: 0.85) }
                    .foregroundStyle(palette.tint)
            }
            if !starChat || (!focused && store.draft.isEmpty) {
                Text(starChat ? "天机" : "人理")
                    .font(GuiguiType.font(17, emphasis: true))
                    .tracking(0.8)
                    .foregroundStyle(palette.title)
            }
            Rectangle().fill(palette.rule).frame(width: 1, height: 16).padding(.leading, 5)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .fixedSize()
        .frame(minHeight: 22)
        .padding(.leading, expanded ? 13 : 3)
        .padding(.trailing, 10)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var draftLineLimit: Int {
        guard typeSize.isAccessibilitySize else { return 3 }
        // Three or four photos need a separate notice row, so reserve room for the character at AX4 too.
        if compactPhotoDraft, store.shapeCandidate?.mode == "explicit",
           typeSize >= (separateNotice ? .accessibility4 : .accessibility5) { return 1 }
        return 2
    }

    private var editor: some View {
        let editingStarDraft = starChat && focused
        let inputFont = GuiguiType.text(.body)
        let lines = draftLineLimit
        // Measure invisible newlines as one idle line, keeping the landing minimum and the original draft.
        let restingBlank = expanded && !focused && !store.draft.isEmpty && store.chat.allowsQuickQuestions &&
            photoTask == nil && !dictation.isActive && dictation.status == nil
        return HStack(alignment: .top, spacing: 0) {
            if !typeSize.isAccessibilitySize && !editingStarDraft { modeSign }
            TextField(prompt, text: $store.draft,
                      prompt: Text(hint).font(inputFont).foregroundColor(palette.secondary), axis: .vertical)
                .font(inputFont)
                .dynamicTypeSize(typeSize)
                .focused($focused)
                .lineLimit(1...(restingBlank ? 1 : lines))
                .disabled(dictation.isActive)
                .foregroundStyle(palette.ink)
                .tint(palette.tint)
                .padding(.leading, typeSize.isAccessibilitySize ? 10 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("chat.input")
        }
        .padding(.vertical, expanded ? 4 : 10)
        // In the tight one-line layout, let the font set the height without extra landing-page space.
        .frame(minHeight: expanded && lines > 1 ? max(1, homeHeight - 44) : 44)
    }

    private var inputBar: some View {
        let shape = RoundedRectangle(cornerRadius: starChat ? 14 : (expanded ? 22 : 28), style: .continuous)
        return VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 0) {
                if !expanded { photoMenu }
                editor
                if starChat && focused {
                    Button { focused = false } label: {
                        Image(systemName: "chevron.down").font(.footnote)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .foregroundStyle(palette.secondary)
                    .accessibilityLabel("收起键盘").accessibilityIdentifier("chat.keyboard.dismiss")
                }
                if !expanded { sendControls }
            }
            if expanded {
                HStack(spacing: 0) {
                    GuiguiTaiji().frame(width: 22, height: 22).padding(.horizontal, 12)
                    photoMenu
                    Spacer(minLength: 0)
                    sendControls
                }
            }
        }
        .padding(.leading, 4).padding(.trailing, 6)
        .padding(.vertical, expanded ? 0 : 6)
        .fixedSize(horizontal: false, vertical: expanded)
        .background {
            shape.fill(LinearGradient(colors: [palette.wash, palette.paper, starChat ? palette.wash : palette.paper],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                .opacity(opaque || contrast == .increased ? 1 : 0.95)
                .overlay {
                    shape.strokeBorder(focused || contrast == .increased ? palette.tint : palette.rule, lineWidth: 1)
                }
                .shadow(color: .black.opacity(scheme == .dark ? 0.18 : 0.09), radius: 9, y: 4)
                .contentShape(shape)
                .onTapGesture { if !dictation.isActive { focused = true } }
                .accessibilityHidden(true)
        }
    }

    private var attachments: some View {
        VStack(spacing: 0) {
            if store.chat.pairInquiry != nil && !store.chat.pairPresented,
               store.draftImages.isEmpty, store.shapeCandidate?.mode != "explicit", store.failedDraft == nil {
                GuiguiPairResumeBar(library: store.pairLibrary)
            }
            mediaRows
            if !store.sending, let ref = store.shapeCandidate, ref.mode == "explicit" {
                HStack {
                    Label {
                        Text(ref.label).font(GuiguiType.text(.footnote))
                    } icon: {
                        Image(systemName: "sparkles").font(.footnote)
                    }
                    .accessibilityIdentifier("chat.shape.attachment")
                    Spacer()
                    Button { store.removeShape() } label: {
                        Image(systemName: "xmark.circle").font(.body).frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel(ref.isRipple ? "移除时辰引用" : "移除星图引用").accessibilityIdentifier("chat.shape.remove")
                }
                .padding(.horizontal, 20)
            }
            if store.failedDraft != nil {
                HStack {
                    let issue = store.turnIssue ?? "上一条消息未完成"
                    VStack(alignment: .leading, spacing: 2) {
                        Text(starPosition?.past == nil ? issue : "最新一轮 · \(issue)").font(GuiguiType.text(.footnote))
                            .accessibilityIdentifier("chat.issue")
                        if store.chat.pendingReference?.mode == "explicit" {
                            Text("重试会沿用原引用").font(GuiguiType.text(.caption)).foregroundStyle(palette.secondary)
                        }
                    }
                    Spacer()
                    Button { Task { await store.send(retrying: true) } } label: {
                        Text("重试").font(GuiguiType.text(.footnote, emphasis: true))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    Button { store.editFailed(); focused = true } label: {
                        Text("重新编辑").font(GuiguiType.text(.footnote))
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .disabled(!store.canEditFailed)
                }.padding(.horizontal, 14).padding(.vertical, 3)
                .disabled(dictation.isActive || photoTask != nil)
            }
        }
        .background(palette.paper.opacity(opaque || contrast == .increased ? 1 : 0.96),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    var body: some View {
        VStack(spacing: 0) {
            attachments
            inputBar.guideTarget(.chat)
                .padding(.top, compactPhotoDraft ? 2 : (expanded ? 8 : 7))
                .padding(.bottom, expanded && !compactPhotoDraft ? 16 : 4)
        }
        .padding(.horizontal, 15)
        .foregroundStyle(palette.ink)
        .tint(palette.tint)
        // Keep controls inside their 44 pt targets. The draft above uses the user's text size.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .buttonStyle(ComposerPress())
        // The microphone button moves between two rows. Its lifetime is shorter than a dictation.
        .alert("使用 Apple 联网听写？", isPresented: $dictation.needsNetworkConsent) {
            Button("取消", role: .cancel) { dictation.cancel() }
            Button("继续") { dictation.confirmNetwork() }
        } message: { Text("此设备暂不支持本机中文识别。继续后，语音会发给 Apple 转成文字。") }
        .onChange(of: store.selection) { _, _ in
            dictation.discard()
            photoTask?.cancel()
            photoTask = nil
            photoItems = []
            replacing = nil
            showLibrary = false
            showCamera = false
            photoIssue = nil
        }
        .onDisappear { dictation.discard() }
    }
}

private struct ComposerPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.94 : 1)
            .opacity(!enabled ? 0.62 : configuration.isPressed ? 0.85 : 1)
            .animation(reduceMotion ? nil : .spring(duration: 0.24, bounce: 0.24), value: configuration.isPressed)
    }
}

private struct GuiguiTaiji: View {
    var body: some View {
        Canvas { context, size in
            let diameter = min(size.width, size.height) - 1.5
            let disc = CGRect(x: (size.width - diameter) / 2, y: (size.height - diameter) / 2,
                              width: diameter, height: diameter)
            let outline = Path(ellipseIn: disc)
            let radius = diameter / 2
            let light = GraphicsContext.Shading.color(Color(white: 0.96))
            let dark = GraphicsContext.Shading.color(Color(white: 0.12))
            context.fill(outline, with: light)
            var half = context
            half.clip(to: outline)
            half.fill(Path(CGRect(x: disc.minX, y: disc.minY, width: radius, height: diameter)), with: dark)
            for (centerY, lobe, eye) in [(disc.minY + radius / 2, light, dark), (disc.maxY - radius / 2, dark, light)] {
                let circle = CGRect(x: disc.midX - radius / 2, y: centerY - radius / 2, width: radius, height: radius)
                context.fill(Path(ellipseIn: circle), with: lobe)
                let dot = radius * 0.32
                context.fill(Path(ellipseIn: CGRect(x: disc.midX - dot / 2, y: centerY - dot / 2,
                                                     width: dot, height: dot)), with: eye)
            }
            context.stroke(outline, with: .color(.gray.opacity(0.65)), lineWidth: 0.7)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
