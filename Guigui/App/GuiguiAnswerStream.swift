import Foundation

extension GuiguiAPI {
    nonisolated static func readAnswer(_ bytes: URLSession.AsyncBytes, response: URLResponse,
                                       onProgress: @MainActor (GuiguiThinkingProgress) -> Void,
                                       onText: @MainActor (String, GuiguiAnswerMode?) -> Void) async throws -> Answer {
        guard let http = response as? HTTPURLResponse else { throw GuiguiFailure.local("服务响应无效。") }
        let ok = 200..<300 ~= http.statusCode
        let decoder = JSONDecoder()
        if !ok || http.mimeType?.lowercased() != "text/event-stream" {
            var data = Data()
            for try await byte in bytes {
                guard data.count < 1_048_576 else { throw GuiguiFailure.local("服务响应过长。") }
                data.append(byte)
            }
            guard ok else { throw httpError(http.statusCode, data: data) }
            guard let answer = try? decoder.decode(Answer.self, from: data) else {
                throw GuiguiFailure.local("服务器返回了无法读取的回答。")
            }
            return answer
        }
        struct Delta: Decodable {
            let text: String
            let answer_mode: String?
        }
        struct Failure: Decodable { let status: Int }
        var parser = GuiguiEventParser()
        for try await byte in bytes {
            guard let event = try parser.append(byte) else { continue }
            try Task.checkCancellation()
            switch event.name {
            case "progress":
                if let progress = try? decoder.decode(GuiguiThinkingProgress.self, from: event.data) {
                    await onProgress(progress)
                }
            case "delta":
                guard let delta = try? decoder.decode(Delta.self, from: event.data) else { throw parser.invalid }
                await onText(delta.text, delta.answer_mode.flatMap(GuiguiAnswerMode.init))
            case "done":
                guard let answer = try? decoder.decode(Answer.self, from: event.data) else { throw parser.invalid }
                return answer
            case "error":
                let status = (try? decoder.decode(Failure.self, from: event.data).status) ?? 500
                throw httpError(status, data: event.data)
            default: continue
            }
        }
        throw GuiguiFailure.interrupted("回答传输中断，请重试。")
    }
}

/// A server event ends at a blank line. UTF-8 may split anywhere across network reads.
private struct GuiguiEventParser {
    var invalid: GuiguiFailure { .local("回答格式异常，请重试。") }
    private var line = Data()
    private var name = ""
    private var data = Data()
    private var afterCR = false
    private var firstLine = true

    mutating func append(_ byte: UInt8) throws -> (name: String, data: Data)? {
        if afterCR { afterCR = false; if byte == 10 { return nil } }
        guard byte == 10 || byte == 13 else {
            guard line.count + data.count < 1_048_576 else { throw invalid }
            line.append(byte)
            return nil
        }
        afterCR = byte == 13
        if firstLine {
            firstLine = false
            if line.starts(with: [0xEF, 0xBB, 0xBF]) { line.removeFirst(3) }
        }
        if line.isEmpty {
            defer { name = ""; data.removeAll(keepingCapacity: true) }
            guard !data.isEmpty else { return nil }
            data.removeLast() // Each data line appends one SSE separator.
            return (name, data)
        }
        defer { line.removeAll(keepingCapacity: true) }
        guard let text = String(data: line, encoding: .utf8) else { throw invalid }
        let field = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard let key = field.first else { return nil }
        let raw = field.count > 1 ? field[1] : Substring()
        let value = raw.first == " " ? raw.dropFirst() : raw
        switch key {
        case "event": name = String(value)
        case "data": data.append(contentsOf: value.utf8); data.append(10)
        default: break
        }
        return nil
    }
}
