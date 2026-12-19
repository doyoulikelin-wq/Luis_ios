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
    @State private var photoItem: PhotosPickerItem?
    @State private var showLibrary = false
    @State private var showCamera = false
    @State private var photoIssue: String?

    private var canSend: Bool {
        !store.sending && !store.loadingMessages &&
            !dictation.isActive && photoTask == nil &&
            (store.draftImage != nil || !store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func attach(_ source: ChatPhotoSource) {
        let selection = store.selection
        store.draftImage = nil
        photoTask = Task {
            let jpeg = await source.jpeg()
            guard !Task.isCancelled, store.selection == selection else { return }
            photoTask = nil
            if let jpeg { store.draftImage = jpeg }
            else { photoIssue = "无法读取或压缩这张图片，请重新选择。" }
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
            Image(systemName: "photo.badge.plus").frame(width: 44, height: 44)
        }
        .accessibilityLabel(store.draftImage == nil ? "添加图片" : "更换图片")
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
            HStack {
                if photoTask != nil { ProgressView().frame(width: 56, height: 56) }
                else if let data = store.draftImage {
                    ChatPhoto(data: data, draft: true).accessibilityIdentifier("chat.image.preview")
                }
                Text(photoTask != nil ? "正在处理图片…" : "发送后，图片将交给模型识别")
                    .font(.footnote).foregroundStyle(GuiguiStyle.secondary)
                Spacer()
                Button {
                    photoTask?.cancel()
                    photoTask = nil
                    store.draftImage = nil
                } label: {
                    Image(systemName: "xmark.circle").frame(width: 44, height: 44)
                }.accessibilityLabel("移除图片").accessibilityIdentifier("chat.image.remove")
            }.padding(.horizontal, 20).padding(.vertical, 4)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            mediaRows
            if !store.sending, let ref = store.shapeCandidate, ref.mode == "explicit" {
                HStack {
                    Label(ref.label, systemImage: "sparkles").font(.footnote)
                    Spacer()
                    Button { store.removeShape() } label: {
                        Image(systemName: "xmark.circle").frame(width: 44, height: 36)
                    }.accessibilityLabel(ref.isRipple ? "移除时辰引用" : "移除星图引用").accessibilityIdentifier("chat.shape.remove")
                }
                .padding(.horizontal, 20).accessibilityIdentifier("chat.shape.attachment")
            }
            if let _ = store.failedDraft {
                HStack {
                    Text(store.turnIssue ?? "上一条消息未完成").font(.footnote)
                        .accessibilityIdentifier("chat.issue")
                    Spacer()
                    Button("重试") { Task { await store.send(retrying: true) } }.font(.footnote.weight(.medium))
                    Button("重新编辑") { store.editFailed(); focused = true }.font(.footnote)
                        .disabled(!store.canEditFailed)
                }.padding(.horizontal, 20).padding(.vertical, 7)
                .disabled(dictation.isActive || photoTask != nil)
            }
            ZStack(alignment: expanded ? .topLeading : .leading) {
                RoundedRectangle(cornerRadius: expanded ? 22 : 24)
                    .fill(GuiguiStyle.field)
                    .overlay {
                        RoundedRectangle(cornerRadius: expanded ? 22 : 24)
                            .strokeBorder(GuiguiStyle.line, lineWidth: 0.75)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { if !dictation.isActive { focused = true } }
                    .accessibilityHidden(true)
                TextField("和癸癸聊聊…", text: $store.draft,
                          prompt: Text("和癸癸聊聊…").foregroundColor(GuiguiStyle.secondary), axis: .vertical)
                    .focused($focused).lineLimit(1...3).disabled(dictation.isActive)
                    .foregroundStyle(GuiguiStyle.ivory)
                    .padding(.leading, expanded ? 18 : 51).padding(.trailing, expanded ? 18 : 96)
                    .padding(.top, expanded ? 11 : 0).padding(.bottom, expanded ? 39 : 0)
                    .accessibilityIdentifier("chat.input")
            }
            .overlay(alignment: expanded ? .bottomLeading : .leading) {
                HStack(spacing: 0) {
                    if expanded { GuiguiTaiji().frame(width: 24, height: 24).padding(.horizontal, 12) }
                    photoMenu
                }.padding(.leading, 6).padding(.bottom, expanded ? 2 : 0)
            }
            .overlay(alignment: expanded ? .bottomTrailing : .trailing) {
                microphone.padding(.trailing, 50).padding(.bottom, expanded ? 2 : 0)
            }
            .overlay(alignment: expanded ? .bottomTrailing : .trailing) {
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
                .padding(.trailing, 6).padding(.bottom, expanded ? 2 : 0)
                .accessibilityLabel(store.sending ? "停止生成" : "发送")
                .accessibilityIdentifier(store.sending ? "chat.stop" : "chat.send")
            }
            .frame(minHeight: expanded ? homeHeight : 48, maxHeight: expanded ? homeHeight : (store.draft.count > 30 ? 80 : 50))
            .guideTarget(.chat)
            .padding(.horizontal, 16).padding(.top, expanded ? 8 : 7).padding(.bottom, expanded ? 16 : 4)
        }
        .background(GuiguiStyle.surface.ignoresSafeArea(edges: .bottom))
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
