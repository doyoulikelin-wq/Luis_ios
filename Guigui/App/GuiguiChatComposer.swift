import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import AVFoundation

struct GuiguiChatComposer: View {
    @EnvironmentObject private var store: GuiguiStore
    let expanded: Bool
    let homeHeight: CGFloat
    @FocusState.Binding var focused: Bool
    @ObservedObject var dictation: GuiguiDictation
    @Binding var photoTask: Task<Void, Never>?
    let starPosition: GuiguiStarPosition?
    private var starChat: Bool { starPosition != nil }
    @Environment(\.dynamicTypeSize) private var typeSize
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
        if expanded { return typeSize.isAccessibilitySize ? "人理 · 日常" : prompt }
        if typeSize.isAccessibilitySize { return starChat ? "天机" : "人理" }
        if typeSize > .large || (starChat && focused) { return starChat ? "天机 · 命理" : "人理 · 日常" }
        return prompt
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
            let icon = Image(systemName: expanded ? "photo.badge.plus" : "plus")
                .font(.system(size: expanded ? 19 : 22, weight: .medium))
                .frame(width: 44, height: 44).contentShape(Circle())
                .accessibilityLabel(available == 0 ? "更换图片" : "添加图片")
            if expanded { icon }
            else { icon.modifier(ComposerGlass(radius: 22, isBar: false)) }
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
                .font(.title3).frame(width: 44, height: 44).contentShape(Rectangle())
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
            Image(systemName: store.sending ? "stop.fill" : "arrow.up").font(.system(size: 16, weight: .semibold))
                .foregroundStyle(canSend || store.sending ? ChatInk.stage : ChatInk.secondary)
                .frame(width: 38, height: 38)
                .background(canSend || store.sending ? ChatInk.ivory : ChatInk.bubble, in: Circle())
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
                if dictation.isRecording { Image(systemName: "waveform") }
                Text(status).font(.footnote).accessibilityIdentifier("chat.mic.status")
                Spacer()
                Button(dictation.isActive ? "取消" : "关闭") {
                    if dictation.isActive { dictation.cancel() } else { dictation.dismissStatus() }
                }.font(.footnote).frame(minWidth: 44, minHeight: 44)
            }.padding(.horizontal, 20)
        }
        if let task = photoTask {
            HStack(spacing: 10) {
                ProgressView().frame(width: 48)
                Text("正在处理图片…").font(.footnote)
                Spacer()
                Button {
                    task.cancel()
                    photoTask = nil
                } label: {
                    Image(systemName: "xmark.circle").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("取消处理图片").accessibilityIdentifier("chat.image.cancel")
            }
            .padding(.horizontal, 16).frame(height: 64)
        } else if !store.draftImages.isEmpty {
            HStack(spacing: 4) {
                ForEach(Array(store.draftImages.enumerated()), id: \.offset) { index, data in
                    let suffix = index == 0 ? "" : ".\(index + 1)"
                    ZStack(alignment: .topTrailing) {
                        ChatPhoto(data: data, size: CGSize(width: 48, height: 48),
                                  label: "预览第 \(index + 1) 张图片", draft: true)
                            .accessibilityIdentifier("chat.image.preview" + suffix)
                            .padding(.trailing, 24).padding(.top, 8)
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
                if store.draftImages.count < 3 { photoNotice }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(height: 64)
            if store.draftImages.count >= 3 {
                photoNotice.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).frame(height: 24)
            }
        }
    }

    private var photoNotice: some View {
        Text("发送后，图片将交给模型识别")
            .font(.footnote).foregroundStyle(ChatInk.secondary)
    }

    private var inputBar: some View {
        HStack(spacing: 0) {
            TextField(prompt, text: $store.draft,
                      prompt: Text(hint).foregroundColor(ChatInk.secondary), axis: .vertical)
                .dynamicTypeSize(typeSize)
                .focused($focused).lineLimit(1...(typeSize.isAccessibilitySize ? 2 : 3)).disabled(dictation.isActive)
                .foregroundStyle(ChatInk.ivory)
                .padding(.horizontal, expanded ? 12 : 8)
                .padding(.top, expanded ? 11 : 6)
                .padding(.bottom, expanded ? 44 : 6)
                .accessibilityIdentifier("chat.input")
            if starChat && focused {
                Button { focused = false } label: {
                    Image(systemName: "chevron.down").font(.footnote)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .foregroundStyle(ChatInk.secondary)
                .accessibilityLabel("收起键盘").accessibilityIdentifier("chat.keyboard.dismiss")
            }
            if !expanded { sendControls }
        }
        .frame(minHeight: expanded ? homeHeight : 48, maxHeight: expanded ? homeHeight : nil,
               alignment: expanded ? .top : .center)
        .overlay(alignment: .bottom) {
            if expanded {
                HStack(spacing: 0) {
                    GuiguiTaiji().frame(width: 24, height: 24).padding(.horizontal, 12)
                    photoMenu
                    Spacer(minLength: 0)
                    sendControls
                }.padding(.bottom, 2)
            }
        }
        .padding(.horizontal, 6)
        .background {
            Color.clear.contentShape(Rectangle())
                .onTapGesture { if !dictation.isActive { focused = true } }
                .accessibilityHidden(true)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            mediaRows
            if !store.sending, let ref = store.shapeCandidate, ref.mode == "explicit" {
                HStack {
                    Label(ref.label, systemImage: "sparkles").font(.footnote)
                        .accessibilityIdentifier("chat.shape.attachment")
                    Spacer()
                    Button { store.removeShape() } label: {
                        Image(systemName: "xmark.circle").frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel(ref.isRipple ? "移除时辰引用" : "移除星图引用").accessibilityIdentifier("chat.shape.remove")
                }
                .padding(.horizontal, 20)
            }
            if let _ = store.failedDraft {
                HStack {
                    let issue = store.turnIssue ?? "上一条消息未完成"
                    VStack(alignment: .leading, spacing: 2) {
                        Text(starPosition?.past == nil ? issue : "最新一轮 · \(issue)").font(.footnote)
                            .accessibilityIdentifier("chat.issue")
                        if store.chat.pendingReference?.mode == "explicit" {
                            Text("重试会沿用原引用").font(.caption).foregroundStyle(ChatInk.secondary)
                        }
                    }
                    Spacer()
                    Button { Task { await store.send(retrying: true) } } label: {
                        Text("重试").font(.footnote.weight(.medium))
                            .frame(minWidth: starChat ? 44 : nil, minHeight: starChat ? 44 : nil)
                            .contentShape(Rectangle())
                    }
                    Button { store.editFailed(); focused = true } label: {
                        Text("重新编辑").font(.footnote)
                            .frame(minHeight: starChat ? 44 : nil).contentShape(Rectangle())
                    }
                        .disabled(!store.canEditFailed)
                }.padding(.horizontal, 20).padding(.vertical, starChat ? 0 : 7)
                .disabled(dictation.isActive || photoTask != nil)
            }
            HStack(alignment: .bottom, spacing: 8) {
                if !expanded {
                    photoMenu.padding(.bottom, 2)
                }
                inputBar.modifier(ComposerGlass(radius: expanded ? 22 : 24, isBar: true))
            }
            .guideTarget(.chat)
            .padding(.horizontal, 16).padding(.top, expanded ? 8 : 7).padding(.bottom, expanded ? 16 : 4)
        }
        .background(LinearGradient(colors: [ChatInk.surface.opacity(starChat ? 0.12 : 1), ChatInk.bubble.opacity(0.82)],
                                   startPoint: .top, endPoint: .bottom).ignoresSafeArea(edges: .bottom))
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

private struct ComposerGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let radius: CGFloat
    let isBar: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let base = ChatInk.field
        content
            .background {
                if reduceTransparency {
                    shape.fill(base)
                } else if #available(iOS 26.0, *) {
                    shape.fill(base.opacity(0.13))
                        .glassEffect(.clear.tint(base.opacity(isBar ? 0.14 : 0.06)).interactive(), in: shape)
                } else {
                    shape.fill(.ultraThinMaterial).overlay(shape.fill(base.opacity(0.13)))
                }
            }
            .overlay {
                shape.strokeBorder(LinearGradient(
                    colors: [.white.opacity(0.97), .white.opacity(0.08), Color(red: 0.72, green: 0.80, blue: 0.95).opacity(0.22),
                             .white.opacity(0.46), .white.opacity(0.10), .white.opacity(0.97)],
                    startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.1)
                    .allowsHitTesting(false)
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .clear, .clear, .white.opacity(0.19)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 2.6)
                    .blur(radius: 1.4).allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.16), radius: 10, y: 5)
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
            let light = GraphicsContext.Shading.color(ChatInk.ivory)
            let dark = GraphicsContext.Shading.color(ChatInk.surface)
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
            context.stroke(outline, with: .color(ChatInk.secondary.opacity(0.65)), lineWidth: 0.7)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
