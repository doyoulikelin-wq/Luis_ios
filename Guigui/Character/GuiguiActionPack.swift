import CryptoKit
import SwiftUI

/// A file is published only after its size and digest match the catalog signed with the app.
struct GuiguiActionCatalog: Decodable {
    let sourceRevision: String
    let actions: [Item]
    struct Item: Decodable {
        let id: String
        let size: Int?
        let sha256: String?

        func install(from base: URL, in directory: URL, session: URLSession) async throws {
            let name = id + ".webp"
            let (data, response) = try await session.data(from: base.appendingPathComponent(name))
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  data.count == size, SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == sha256
            else { throw URLError(.cannotDecodeContentData) }
            try Task.checkCancellation()
            try data.write(to: directory.appendingPathComponent(name), options: .atomic)
        }
    }

    static func bundled() -> Self {
        let url = Bundle.main.url(forResource: "animations", withExtension: "json",
                                  subdirectory: "GuiguiCharacterAssets")!
        return try! JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

@MainActor
final class GuiguiActionPack: ObservableObject {
    static let shared = GuiguiActionPack()
    @Published private(set) var isInstalled = false
    @Published private(set) var downloaded = 0
    @Published private(set) var isDownloading = false
    @Published private(set) var issue: String?

    private let core: [String]
    private let extras: [GuiguiActionCatalog.Item]
    private let directory: URL
    private let base: URL
    private let session: URLSession
    private var task: Task<Void, Never>?

    var availableIDs: [String] { isInstalled ? core + extras.map(\.id) : core }
    var totalCount: Int { core.count + extras.count }
    var totalSize: Int { extras.reduce(0) { $0 + ($1.size ?? 0) } }

    init(catalog: GuiguiActionCatalog = .bundled(), root: URL = .applicationSupportDirectory,
         server: URL? = nil, session: URLSession = URLSession(configuration: .ephemeral)) {
        core = catalog.actions.filter { $0.sha256 == nil }.map(\.id)
        extras = catalog.actions.filter { $0.sha256 != nil }
        let version = String(catalog.sourceRevision.prefix(8))
        directory = root.appendingPathComponent("GuiguiActions/" + version, isDirectory: true)
        let host = server ?? GuiguiAPI.base.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        base = host.appendingPathComponent("guigui-actions/" + version + "/clips", isDirectory: true)
        self.session = session
        refresh()
    }

    func clipURL(_ id: String) -> URL? {
        if core.contains(id) {
            return Bundle.main.url(forResource: id, withExtension: "webp", subdirectory: "GuiguiCharacterAssets/clips")
        }
        guard isInstalled, extras.contains(where: { $0.id == id }) else { return nil }
        let url = directory.appendingPathComponent(id + ".webp")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func saved(_ item: GuiguiActionCatalog.Item) -> Bool {
        let url = directory.appendingPathComponent(item.id + ".webp")
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return false }
        return size == item.size
    }

    private func refresh() {
        downloaded = extras.filter(saved).reduce(0) { $0 + ($1.size ?? 0) }
        isInstalled = downloaded > 0 && downloaded == totalSize
    }

    @discardableResult func start() -> Task<Void, Never>? {
        guard !isDownloading, !isInstalled else { return nil }
        issue = nil
        isDownloading = true
        task = Task {
            defer { refresh(); isDownloading = false; task = nil }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                var folder = directory
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try folder.setResourceValues(values)
                for item in extras where !saved(item) {
                    try Task.checkCancellation()
                    try await item.install(from: base, in: directory, session: session)
                    downloaded += item.size ?? 0
                }
            } catch {
                if !Task.isCancelled {
                    issue = (error as? CocoaError)?.code == .fileWriteOutOfSpace
                      ? "存储空间不足。腾出空间后可继续下载。"
                      : "下载中断或文件校验失败。已完成的动作会保留，请稍后继续。"
                }
            }
        }
        return task
    }

    func pause() { task?.cancel() }

    func remove() {
        guard !isDownloading else { return }
        issue = nil
        do { try FileManager.default.removeItem(at: directory) }
        catch { issue = "未能清除下载内容，请稍后重试。" }
        refresh()
    }
}
