import Foundation

enum GuiguiFailure: LocalizedError {
    case local(String)
    case interrupted(String)
    case http(Int, String, String)

    var invalidatesSession: Bool {
        guard case let .http(401, code, _) = self else { return false }
        return code == "session_expired" || code == "session_required" || code == "invalid_session"
    }

    var errorDescription: String? {
        switch self {
        case let .local(text), let .interrupted(text), let .http(_, _, text): return text
        }
    }
}

@MainActor
struct GuiguiAPI {
    #if GUIGUI_STREAM_TEST && targetEnvironment(simulator)
    static var base: URL {
        let port = ProcessInfo.processInfo.environment["GUIGUI_STREAM_TEST_PORT"].flatMap(UInt16.init) ?? 0
        return URL(string: "http://127.0.0.1:\(port)/guigui/api/v1")!
    }
    #else
    static let base = URL(string: "https://8.160.185.134/guigui/api/v1")!
    #endif
    #if GUIGUI_STREAM_TEST && targetEnvironment(simulator)
    static var session = makeSession()
    #else
    static let session = makeSession()
    #endif

    private static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 210
        config.timeoutIntervalForResource = 230
        config.urlCache = nil
        config.httpCookieStorage = nil
        return URLSession(configuration: config)
    }

    struct Me: Decodable { let username: String; let expires_at: String; let phone: String; let role: String }
    struct Consent: Decodable { let enabled: Bool }
    struct ProfileResponse: Decodable {
        let profile: GuiguiProfile?
        let profile_revision: String?
        let guide_completed: Bool?
    }
    struct GuideResponse: Decodable { let guide_completed: Bool }
    struct SearchResults: Decodable { let messages: [GuiguiMemoryItem] }
    struct History: Decodable { let conversations: [GuiguiConversation] }
    struct NewChat: Decodable { let conversation: GuiguiConversation }
    struct Messages: Decodable { let messages: [GuiguiMessage] }
    struct Answer: Decodable { let message: GuiguiMessage; let user_message: GuiguiMessage }
    struct OK: Decodable { let ok: Bool? }
    private struct APIError: Decodable {
        struct Detail: Decodable { let code: String; let message: String }
        let error: Detail
    }

    static func json(_ value: some Encodable) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        guard let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GuiguiFailure.local("资料格式有误。")
        }
        return payload
    }

    static func request<T: Decodable>(_ response: T.Type, _ method: String, _ path: [String],
                                      token: String? = nil, body: [String: Any]? = nil,
                                      queryItems: [URLQueryItem] = []) async throws -> T {
        let req = try makeRequest(method, path, token: token, body: body, queryItems: queryItems)
        let (data, _) = try await fetch(req)
        return try await Task.detached(priority: .userInitiated) {
            do { return try JSONDecoder().decode(T.self, from: data) }
            catch { throw GuiguiFailure.local("服务器返回了无法读取的数据。") }
        }.value
    }

    static func image(id: String, token: String, asAdmin: Bool = false) async throws -> Data {
        let path = asAdmin ? ["admin", "chat", "images", id] : ["images", id]
        let req = try makeRequest("GET", path, token: token, body: nil, accept: "image/jpeg")
        let (data, response) = try await fetch(req)
        guard response.mimeType == "image/jpeg" else { throw GuiguiFailure.local("图片格式有误。") }
        return data
    }

    private static func fetch(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let raw: URLResponse
        do { (data, raw) = try await session.data(for: req) }
        catch let e as URLError {
            throw transportError(e)
        }
        guard let http = raw as? HTTPURLResponse else { throw GuiguiFailure.local("服务响应无效。") }
        guard 200..<300 ~= http.statusCode else {
            throw httpError(http.statusCode, data: data)
        }
        return (data, http)
    }

    private static func makeRequest(_ method: String, _ path: [String], token: String?, body: [String: Any]?,
                                    queryItems: [URLQueryItem] = [], accept: String = "application/json") throws -> URLRequest {
        let url = path.reduce(base) { $0.appendingPathComponent($1) }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        if !queryItems.isEmpty {
            components?.queryItems = queryItems
            // The server parses form queries, where a literal "+" otherwise becomes a space.
            if let encoded = components?.percentEncodedQuery, encoded.contains("+") {
                components?.percentEncodedQuery = encoded.replacingOccurrences(of: "+", with: "%2B")
            }
        }
        guard let endpoint = components?.url else { throw GuiguiFailure.local("接口地址无效。") }
        var req = URLRequest(url: endpoint)
        req.httpMethod = method
        if path == ["me"] { req.timeoutInterval = 12 }
        if path.starts(with: ["admin", "models"]) { req.timeoutInterval = 8 }
        if path == ["analytics", "consent"], let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String {
            req.setValue(build, forHTTPHeaderField: "X-Guigui-Build")
        }
        req.setValue(accept, forHTTPHeaderField: "Accept")
        if let token { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body, options: .withoutEscapingSlashes)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    private nonisolated static func transportError(_ error: URLError) -> Error {
        if error.code == .cancelled && Task.isCancelled { return CancellationError() }
        let message = error.code == .timedOut ? "服务响应超时，请重试。" : "连接已中断，请检查网络后重试。"
        return GuiguiFailure.interrupted(message)
    }

    nonisolated static func httpError(_ status: Int, data: Data) -> GuiguiFailure {
        let detail = try? JSONDecoder().decode(APIError.self, from: data).error
        return .http(status, detail?.code ?? "", detail?.message ?? "服务器暂时无法处理请求（\(status)）。")
    }

    static func cancelAnswer(conversation: String, client: String, token: String) async throws -> Bool {
        struct Cancellation: Decodable { let ok: Bool; let cancelled: Bool }
        var request = try makeRequest("POST", ["conversations", conversation, "messages", client, "cancel"],
                                      token: token, body: [:])
        request.timeoutInterval = 5
        let (data, _) = try await fetch(request)
        let result = try JSONDecoder().decode(Cancellation.self, from: data)
        guard result.ok else { throw GuiguiFailure.local("无法确认取消结果。") }
        return result.cancelled
    }

    static func streamAnswer(conversation: String, token: String, body: [String: Any],
                             onProgress: @escaping @MainActor (GuiguiThinkingProgress) -> Void,
                             onText: @escaping @MainActor (String, GuiguiAnswerMode?) -> Void) async throws -> Answer {
        let req = try makeRequest("POST", ["conversations", conversation, "messages"], token: token,
                                  body: body, accept: "text/event-stream")
        do {
            let (bytes, response) = try await session.bytes(for: req)
            defer { bytes.task.cancel() }
            return try await withTaskCancellationHandler {
                try Task.checkCancellation()
                return try await readAnswer(bytes, response: response, onProgress: onProgress, onText: onText)
            } onCancel: { bytes.task.cancel() }
        } catch let e as URLError { throw transportError(e) }
    }
}
