import Foundation
import Network
import SwiftUI

/// Serves the unmodified ES modules, JSON and WebP pages on a private loopback origin.
final class LocalSite: ObservableObject {
    @Published private(set) var home: URL?
    @Published private(set) var failure: String?
    private let queue = DispatchQueue(label: "Luis.OfflineSite")
    private var listener: NWListener?

    func start() {
        guard listener == nil else { return }
        failure = nil
        guard let assets = Bundle.main.resourceURL?.appendingPathComponent("Site"),
              FileManager.default.fileExists(atPath: assets.appendingPathComponent("index.html").path) else {
            failure = "安装包里缺少问答资源，请重新构建应用。"
            return
        }
        let site = assets.resolvingSymlinksInPath()
        let token = UUID().uuidString.lowercased()
        do {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            let service = try NWListener(using: parameters)
            listener = service
            service.newConnectionHandler = { [weak service, queue = self.queue] connection in
                guard let port = service?.port else { connection.cancel(); return }
                connection.start(queue: queue)
                LocalRequest(connection: connection, site: site, token: token, port: port.rawValue).receive()
            }
            service.stateUpdateHandler = { [weak self, weak service] state in
                switch state {
                case .ready:
                    guard let port = service?.port else { return }
                    let url = URL(string: "http://127.0.0.1:\(port.rawValue)/\(token)/index.html")
                    DispatchQueue.main.async { self?.home = url }
                case .failed(let error):
                    service?.cancel()
                    DispatchQueue.main.async {
                        self?.listener = nil
                        self?.home = nil
                        self?.failure = "本机页面未能启动。\(error.localizedDescription)"
                    }
                default: break
                }
            }
            service.start(queue: queue)
        } catch {
            failure = "本机页面未能启动。\(error.localizedDescription)"
        }
    }

    deinit { listener?.cancel() }
}

private final class LocalRequest {
    private let connection: NWConnection
    private let site: URL
    private let token: String
    private let authority: String
    private var input = Data()
    private var file: FileHandle?
    private static let mime = [
        "html": "text/html; charset=utf-8", "css": "text/css; charset=utf-8",
        "js": "text/javascript; charset=utf-8", "json": "application/json",
        "png": "image/png", "webp": "image/webp", "webm": "video/webm", "mp4": "video/mp4"
    ]

    init(connection: NWConnection, site: URL, token: String, port: UInt16) {
        self.connection = connection
        self.site = site
        self.token = token
        authority = "127.0.0.1:\(port)"
    }

    func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, end, error in
            if let data = data { self.input.append(data) }
            guard error == nil, self.input.count <= 16_384 else { self.status("400 Bad Request"); return }
            if let separator = self.input.range(of: Data([13, 10, 13, 10])),
               let header = String(data: self.input[..<separator.lowerBound], encoding: .utf8) {
                self.serve(header)
            } else if end { self.connection.cancel() }
            else { self.receive() }
        }
    }

    private func serve(_ request: String) {
        let lines = request.components(separatedBy: "\r\n")
        let parts = (lines.first ?? "").split(separator: " ")
        guard parts.count == 3 else { status("400 Bad Request"); return }
        let method = String(parts[0])
        guard method == "GET" || method == "HEAD" else { status("405 Method Not Allowed"); return }
        var fields: [String: String] = [:]
        for line in lines.dropFirst() {
            let pair = line.split(separator: ":", maxSplits: 1)
            if pair.count == 2 {
                fields[pair[0].lowercased()] = pair[1].trimmingCharacters(in: .whitespaces)
            }
        }
        let target = String(parts[1])
        guard fields["host"] == authority, target.hasPrefix("/" + token + "/"),
              let path = URLComponents(string: target)?.percentEncodedPath.removingPercentEncoding,
              !path.contains("\\"), !path.utf8.contains(0) else { status("404 Not Found"); return }
        let segments = path.split(separator: "/")
        guard segments.count > 1, segments.first == Substring(token),
              !segments.dropFirst().contains(where: { $0.hasPrefix(".") }) else { status("404 Not Found"); return }
        let url = segments.dropFirst().reduce(site) { $0.appendingPathComponent(String($1)) }.resolvingSymlinksInPath()
        guard url.path.hasPrefix(site.path + "/"), let type = Self.mime[url.pathExtension.lowercased()],
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              let handle = try? FileHandle(forReadingFrom: url) else { status("404 Not Found"); return }
        file = handle
        let count = Int64(size)
        var range = 0..<count
        var code = "200 OK"
        var extra = ""
        if let header = fields["range"] {
            guard let requested = Self.byteRange(header, size: count) else {
                status("416 Range Not Satisfiable", extra: "Content-Range: bytes */\(count)\r\n")
                return
            }
            range = requested
            code = "206 Partial Content"
            extra = "Content-Range: bytes \(range.lowerBound)-\(range.upperBound - 1)/\(count)\r\n"
        }
        let csp = "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' blob:; media-src 'self'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
        let head = [
            "HTTP/1.1 \(code)",
            "Content-Type: \(type)",
            "Content-Length: \(range.upperBound - range.lowerBound)",
            extra + "Accept-Ranges: bytes",
            "Cache-Control: private, max-age=3600",
            "X-Content-Type-Options: nosniff",
            "Referrer-Policy: no-referrer",
            "Content-Security-Policy: \(csp)",
            "Connection: close", "", ""
        ].joined(separator: "\r\n")
        let selection = range
        connection.send(content: Data(head.utf8), completion: .contentProcessed { error in
            guard error == nil, method == "GET", !selection.isEmpty else { self.finish(); return }
            do {
                try handle.seek(toOffset: UInt64(selection.lowerBound))
                self.sendContent(selection.upperBound - selection.lowerBound)
            } catch { self.finish() }
        })
    }

    private static func byteRange(_ value: String, size: Int64) -> Range<Int64>? {
        guard value.hasPrefix("bytes="), size > 0 else { return nil }
        let bounds = value.dropFirst(6).split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard bounds.count == 2 else { return nil }
        if bounds[0].isEmpty {
            guard let length = Int64(bounds[1]), length > 0 else { return nil }
            return (size - min(size, length))..<size
        }
        guard let start = Int64(bounds[0]), start >= 0, start < size else { return nil }
        if bounds[1].isEmpty { return start..<size }
        guard let last = Int64(bounds[1]), last >= start else { return nil }
        return start..<(min(last, size - 1) + 1)
    }

    private func sendContent(_ remaining: Int64) {
        guard remaining > 0, let handle = file else { finish(); return }
        do {
            guard let block = try handle.read(upToCount: Int(min(remaining, 128 * 1024))), !block.isEmpty else { finish(); return }
            connection.send(content: block, completion: .contentProcessed { error in
                if error == nil { self.sendContent(remaining - Int64(block.count)) }
                else { self.finish() }
            })
        } catch { finish() }
    }

    private func status(_ code: String, extra: String = "") {
        let header = "HTTP/1.1 \(code)\r\n\(extra)Content-Length: 0\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(header.utf8), completion: .contentProcessed { _ in self.finish() })
    }

    private func finish() {
        try? file?.close()
        file = nil
        connection.cancel()
    }
}
