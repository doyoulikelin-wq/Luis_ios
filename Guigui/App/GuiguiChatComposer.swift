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
    @State private var photoItem: PhotosPickerItem?
    @State private var showLibrary = false
    @State private var showCamera = false
    @State private var photoIssue: String?

    private var prompt: String {
        starChat ? "天机 · 问命理、看风水" : "人理 · 聊日常和心事"
    }

    private var hint: String {
        guard typeSize.isAccessibilitySize else { return prompt }
        if expanded { return "人理 · 日常" }
        return starChat ? "天机" : "人理"
    }

    private var canSend: Bool {
        !store.sending && !store.loadingMessages &&
            !dictation.isActive && photoTask == nil &&
            (store.draftImage != nil || !store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func attach(_ source: ChatPhotoSource) {
        let selection = store.selection
        photoTask = Task {
            let jpeg = await source.jpeg()
            guard !Task.isCancelled, store.selection == selection else { return }
            photoTask = nil
            if let jpeg {
                store.draftImage = jpeg
            } else {
                photoIssue = store.draftImage == nil
                    ? "无法读取或压缩这张图片，请重新选择。"
                    : "无法读取或压缩这张图片，已保留之前的图片。"
            }
        }
    }

    private var photoMenu: some View {
        Menu {
            Button("从相册选择", systemImage: "photo") { focused = false; showLibrary = true }
                .accessibilityIdentifier("chat.image.library")
            Button("拍照", systemImage: "camera") {
                focused = false
                guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                    photoIssue = "此设备的相机不可用，请从相册选择。"
                    return
                }
                Task {
                    if await AVCaptureDevice.requestAccess(for: .video) { showCamera = true }
                    else { photoIssue = "请在系统设置中允许癸癸访问相机，或从相册选择。" }
                }
            }.accessibilityIdentifier("chat.image.camera")
            PasteButton(supportedContentTypes: [.image]) { providers in
                if let first = providers.first { attach(.paste(first)) }
            }.accessibilityIdentifier("chat.image.paste")
        } label: {
            Image(systemName: "photo.badge.plus")
                .frame(width: 44, height: 44).contentShape(Rectangle())
                .accessibilityLabel(store.draftImage == nil ? "添加图片" : "更换图片")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityIdentifier("chat.image.add")
        .disabled(store.sending || store.loadingMessages || photoTask != nil || dictation.isActive)
        .photosPicker(isPresented: $showLibrary, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            if let item { attach(.library(item)); photoItem = nil }
        }
        .fullScreenCover(isPresented: $showCamera) {
            ChatCamera { image in
                showCamera = false
                if let image { attach(.pixels(image)) }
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
        .buttonStyle(.plain)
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
                .foregroundStyle(canSend || store.sending ? GuiguiStyle.stage : GuiguiStyle.secondary)
                .frame(width: 34, height: 34)
                .background(canSend || store.sending ? GuiguiStyle.ivory : GuiguiStyle.bubble, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!canSend && !store.sending)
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
        if photoTask != nil || store.draftImage != nil {
            let replacing = store.draftImage != nil
            HStack {
                if photoTask != nil {
                    ProgressView().frame(width: 56, height: 56)
                } else if let data = store.draftImage {
                    ChatPhoto(data: data, draft: true).accessibilityIdentifier("chat.image.preview")
                }
                Text(photoTask == nil ? "发送后，图片将交给模型识别" : (replacing ? "正在更换图片…" : "正在处理图片…"))
                    .font(.footnote).foregroundStyle(GuiguiStyle.secondary)
                Spacer()
                Button {
                    if let task = photoTask {
                        task.cancel()
                        photoTask = nil
                    } else {
                        store.draftImage = nil
                    }
                } label: {
                    Image(systemName: "xmark.circle").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(photoTask == nil ? "移除图片" : (replacing ? "取消更换图片" : "取消添加图片"))
                .accessibilityIdentifier("chat.image.remove")
            }.padding(.horizontal, 20).padding(.vertical, 4)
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
                            Text("重试会沿用原引用").font(.caption).foregroundStyle(GuiguiStyle.secondary)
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
            let outline = RoundedRectangle(cornerRadius: expanded ? 22 : 24)
            HStack(spacing: 0) {
                if !expanded { photoMenu }
                TextField(prompt, text: $store.draft,
                          prompt: Text(hint).foregroundColor(GuiguiStyle.secondary), axis: .vertical)
                    .dynamicTypeSize(typeSize)
                    .focused($focused).lineLimit(1...(typeSize.isAccessibilitySize ? 2 : 3)).disabled(dictation.isActive)
                    .foregroundStyle(GuiguiStyle.ivory)
                    .padding(.horizontal, expanded ? 12 : 4)
                    .padding(.top, expanded ? 11 : 6)
                    .padding(.bottom, expanded ? 44 : 6)
                    .accessibilityIdentifier("chat.input")
                if starChat && focused {
                    Button { focused = false } label: {
                        Image(systemName: "chevron.down").font(.footnote)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .foregroundStyle(Color.white.opacity(0.7))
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
                outline.fill(starChat ? Color.white.opacity(0.035) : GuiguiStyle.field)
                    .contentShape(Rectangle())
                    .onTapGesture { if !dictation.isActive { focused = true } }
                    .accessibilityHidden(true)
            }
            .overlay {
                outline.strokeBorder(starChat ? Color.white.opacity(0.22) : GuiguiStyle.line,
                                     lineWidth: starChat ? 0.65 : 0.75).allowsHitTesting(false)
            }
            .guideTarget(.chat)
            .padding(.horizontal, 16).padding(.top, expanded ? 8 : 7).padding(.bottom, expanded ? 16 : 4)
        }
        .background((starChat ? Color(red: 0.027, green: 0.031, blue: 0.047) : GuiguiStyle.surface)
            .ignoresSafeArea(edges: .bottom))
        // Keep controls inside their 44 pt targets. The draft above uses the user's text size.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        // The microphone button moves between two rows. Its lifetime is shorter than a dictation.
        .alert("使用 Apple 联网听写？", isPresented: $dictation.needsNetworkConsent) {
            Button("取消", role: .cancel) { dictation.cancel() }
            Button("继续") { dictation.confirmNetwork() }
        } message: { Text("此设备暂不支持本机中文识别。继续后，语音会发给 Apple 转成文字。") }
        .onChange(of: store.selection) { _, _ in
            dictation.discard()
            photoTask?.cancel()
            photoTask = nil
        }
        .onDisappear { dictation.discard() }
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
            let light = GraphicsContext.Shading.color(GuiguiStyle.ivory)
            let dark = GraphicsContext.Shading.color(GuiguiStyle.surface)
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
            context.stroke(outline, with: .color(GuiguiStyle.secondary.opacity(0.65)), lineWidth: 0.7)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
