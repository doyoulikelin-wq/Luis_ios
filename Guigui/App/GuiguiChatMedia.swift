import SwiftUI
import PhotosUI
import ImageIO

enum ChatPhotoSource {
    case library(PhotosPickerItem)
    case paste(NSItemProvider)
    case pixels(UIImage)

    func jpeg() async -> Data? {
        let image: UIImage
        switch self {
        case .library(let item):
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2048
                  ] as CFDictionary) else { return nil }
            image = UIImage(cgImage: thumbnail)
        case .paste(let provider):
            let pasted: UIImage? = await withCheckedContinuation { continuation in
                provider.loadObject(ofClass: UIImage.self) { value, _ in
                    continuation.resume(returning: value as? UIImage)
                }
            }
            guard let pasted else { return nil }
            image = pasted
        case .pixels(let original):
            image = original
        }
        return Self.encode(image)
    }

    // Draw upright pixels on white, without copying EXIF or location data.
    static func encode(_ image: UIImage) -> Data? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 1
        format.preferredRange = .standard
        let scale = min(image.scale, 2048 / max(size.width, size.height))
        let rect = CGRect(x: 0, y: 0, width: max(1, floor(size.width * scale)), height: max(1, floor(size.height * scale)))
        let output = UIGraphicsImageRenderer(bounds: rect, format: format).image { context in
            UIColor.white.setFill()
            context.fill(rect)
            image.draw(in: rect)
        }
        for quality: CGFloat in [0.91, 0.80, 0.64, 0.46, 0.30] {
            if let jpeg = output.jpegData(compressionQuality: quality), jpeg.count <= GuiguiMessage.maxImageBytes { return jpeg }
        }
        return nil
    }
}

struct ChatCamera: UIViewControllerRepresentable {
    let complete: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(complete) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        camera.sourceType = .camera
        camera.delegate = context.coordinator
        return camera
    }
    func updateUIViewController(_ camera: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let complete: (UIImage?) -> Void
        init(_ complete: @escaping (UIImage?) -> Void) { self.complete = complete }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { complete(nil) }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            complete(info[.originalImage] as? UIImage)
        }
    }
}

// Keep the same geometry while a local turn becomes a server-backed message.
struct ChatMessagePhotos: View {
    let message: GuiguiMessage
    let token: String?
    let viewportHeight: CGFloat

    var body: some View {
        let count = message.imageCount
        let columns = count == 3 ? 3 : 2
        let size: CGSize = switch count {
        case 1: CGSize(width: 172, height: 146)
        case 3: CGSize(width: 82, height: 82)
        default: CGSize(width: 104, height: 96)
        }
        if count > 0 {
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(0..<(count + columns - 1) / columns, id: \.self) { row in
                    GridRow {
                        ForEach((row * columns)..<min((row + 1) * columns, count), id: \.self) { index in
                            let label = count == 1 ? "查看大图" : "查看大图，第 \(index + 1) 张"
                            if !message.localImages.isEmpty {
                                ChatPhoto(data: message.localImages[index], size: size, label: label)
                            } else if let token {
                                let id = message.imageIDs[index]
                                HistoryPhoto(id: id, token: token, viewportHeight: viewportHeight, size: size, label: label)
                                    .id(id)
                                    .accessibilityIdentifier("chat.image." + message.id + (index == 0 ? "" : ".\(index + 1)"))
                            }
                        }
                    }
                }
            }
        }
    }
}

struct ChatPhoto: View {
    let data: Data
    let size: CGSize
    let label: String
    var draft = false
    @State private var preview = false

    var body: some View {
        if let image = UIImage(data: data) {
            Button { preview = true } label: {
                Image(uiImage: image).resizable().aspectRatio(contentMode: draft ? .fill : .fit)
                    .frame(width: size.width, height: size.height)
                    .background(GuiguiStyle.bubble).clipShape(RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle())
            }
            .accessibilityLabel(label)
            .fullScreenCover(isPresented: $preview) {
                ZStack(alignment: .topTrailing) {
                    Color.black.ignoresSafeArea()
                    ChatPhotoZoom(image: image)
                    Button { preview = false } label: {
                        Image(systemName: "xmark.circle.fill").font(.title).foregroundStyle(.white, .black.opacity(0.6))
                            .frame(width: 52, height: 52)
                    }.accessibilityLabel("关闭大图").accessibilityIdentifier("chat.image.close")
                }
            }
        }
    }
}

private struct ChatPhotoZoom: UIViewRepresentable {
    let image: UIImage
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.maximumZoomScale = 6
        scroll.delegate = context.coordinator
        let picture = UIImageView(image: image)
        picture.contentMode = .scaleAspectFit
        picture.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        picture.frame = scroll.bounds
        scroll.addSubview(picture)
        return scroll
    }
    func updateUIView(_ scroll: UIScrollView, context: Context) {}
    final class Coordinator: NSObject, UIScrollViewDelegate {
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { scrollView.subviews.first { $0 is UIImageView } }
    }
}

private struct HistoryPhoto: View {
    let id: String
    let token: String
    let viewportHeight: CGFloat
    let size: CGSize
    let label: String
    @State private var data: Data?
    @State private var failed = false

    var body: some View {
        GeometryReader { frame in
            let bounds = frame.frame(in: .named("transcript"))
            let visible = bounds.maxY > 0 && bounds.minY < viewportHeight
            ZStack {
                if !visible {
                    Color.clear
                } else if let data {
                    ChatPhoto(data: data, size: size, label: label)
                } else if failed {
                    Button("点按重新加载图片") { failed = false }.font(GuiguiType.text(.footnote))
                } else {
                    ProgressView()
                }
            }
            .frame(width: size.width, height: size.height)
            .task(id: visible && !failed) {
                guard visible, !failed, data == nil else { return }
                do {
                    let bytes = try await GuiguiAPI.image(id: id, token: token)
                    guard !Task.isCancelled else { return }
                    if UIImage(data: bytes) != nil { data = bytes } else { failed = true }
                } catch {
                    if !Task.isCancelled { failed = true }
                }
            }
        }
        .frame(width: size.width, height: size.height)
    }
}
