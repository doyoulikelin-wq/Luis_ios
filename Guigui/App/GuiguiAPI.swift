import Foundation
import Security

struct GuiguiSession: Codable {
    let token: String
    let expires_at: String
    let username: String

    // Optional only so pre-registration Keychain records can be decoded and retired.
    var phone: String?
    var role: String?

    var isRegistered: Bool { phone?.isEmpty == false && ["user", "admin"].contains(role ?? "") }

    var deadline: Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: expires_at) ?? ISO8601DateFormatter().date(from: expires_at)
    }
}

enum GuiguiVault {
    private static var query: [String: Any] {
        #if GUIGUI_STREAM_TEST && targetEnvironment(simulator)
        let service = "guigui.stream-test.session"
        #else
        let service = "guigui.session.v1"
        #endif
        return [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "current"]
    }

    static func load() throws -> GuiguiSession? {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw GuiguiFailure.local("请解锁设备后再读取登录状态。")
        }
        return try JSONDecoder().decode(GuiguiSession.self, from: data)
    }

    static func save(_ session: GuiguiSession) throws {
        let data = try JSONEncoder().encode(session)
        let updated = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw GuiguiFailure.local("无法保存登录状态。") }
        var record = query
        record[kSecValueData as String] = data
        record[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(record as CFDictionary, nil) == errSecSuccess else {
            throw GuiguiFailure.local("无法保存登录状态。")
        }
    }

    static func remove() {
        SecItemDelete(query as CFDictionary)
    }
}

struct GuiguiProfile: Codable, Equatable {
    var calendar = "solar"
    var year = 2000
    var month = 1
    var day = 1
    var leap_month = false
    var hour_known = false
    var hour: Int?
    var minute: Int?
    var birthplace = ""
    var birth_longitude: Double?
    var gender = ""
    var birth_timezone: String? = "Asia/Shanghai"
    var pillars: [String: String]?
    // Older profiles always required a birthday. New drafts must explicitly confirm it.
    var date_known: Bool?
    var birth_country: String?
    var birth_province: String?
    var birth_city: String?
    var birth_district: String?
    var birth_address: String?

    private func missingFields(requireLongitude: Bool) -> [String] {
        var fields: [String] = []
        if date_known == false { fields.append("出生日期") }
        if !hour_known || !(0...23).contains(hour ?? -1) || !(0...59).contains(minute ?? -1) {
            fields.append("出生时分")
        }
        if !["male", "female"].contains(gender) { fields.append("性别") }
        func empty(_ value: String?) -> Bool { (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if empty(birthplace) {
            fields.append("出生地")
        } else if !empty(birth_country) && (empty(birth_province) || empty(birth_city) || (birth_country == "CN" && empty(birth_district))) {
            fields.append("出生地区")
        } else {
            if birth_timezone.flatMap(TimeZone.init(identifier:)) == nil { fields.append("时区") }
            if requireLongitude && !(-180...180).contains(birth_longitude ?? .infinity) { fields.append("经度") }
        }
        return fields
    }

    var missingBirthFields: [String] { missingFields(requireLongitude: true) }
    var isComplete: Bool { missingBirthFields.isEmpty }

    // Before the region editor, longitude was optional. Civil-time pillars and
    // the orbit use the recorded time zone. Never infer a coordinate for saving.
    var canDisplayChart: Bool {
        let legacy = birth_country == nil && birth_longitude == nil
        return missingFields(requireLongitude: !legacy).isEmpty
    }

    var incompleteNotice: String {
        if canDisplayChart {
            return "可按出生地钟表时间查看命盘和命的形状。补全经度后可带图提问、查看喜用并使用灵动岛。"
        }
        return "还缺" + missingBirthFields.joined(separator: "、") + "。可以继续聊天，首页显示通用运势。补全后可查看个人命盘、命的形状和喜用，并使用灵动岛。"
    }

    mutating func prepareForSave() {
        date_known = date_known ?? true
        if date_known == false {
            year = 2000; month = 1; day = 1; leap_month = false
        }
        if !hour_known { hour = nil; minute = nil }
        if calendar == "solar" { leap_month = false }
        birth_timezone = birth_timezone ?? ""
        pillars = nil
    }
}

struct GuiguiCitation: Codable, Hashable {
    let book: String
    let chapter: String
}

struct GuiguiThinkingProgress: Decodable, Equatable {
    enum Phase: String, Decodable { case understanding, chart, reading, composing }
    let phase: Phase
    var sources: [GuiguiCitation]? = nil

    var captions: [String] {
        switch phase {
        case .reading:
            let books = (sources ?? []).compactMap { source -> String? in
                let book = source.book.trimmingCharacters(in: .whitespacesAndNewlines)
                let chapter = source.chapter.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !book.isEmpty, !chapter.isEmpty else { return nil }
                return "癸癸正在查看《\(book)》·\(chapter)"
            }
            if !books.isEmpty { return books + ["癸癸正在梳理这段文字和你问题的关系"] }
            return ["癸癸正在整理回答", "癸癸正在斟酌措辞"]
        case .understanding: return ["癸癸正在想你的问题", "癸癸正在梳理思路"]
        case .chart: return ["癸癸正在查看命盘", "癸癸正在梳理盘中的关系"]
        case .composing: return ["癸癸正在整理回答", "癸癸正在斟酌措辞"]
        }
    }
}

struct GuiguiShapeContext: Codable, Equatable {
    // Version 2 includes hidden stems in natal particle ownership.
    var version = 2
    var mode = "implicit"
    let profile_revision: String
    let layer: String
    let observed_at: String
    let timezone: String
    let screen: String
    var element: String?
    var pillar: String?
    var channel: String?
    var target_slot: Int?
    var split: Bool?
    // A ripple reading refers to a captured day/hour, never the selected orbit layer.
    var day: String?
    var clarity: String?
    var settle: Bool?

    var isRipple: Bool { layer == "ripple" && screen == "ripple" }

    var prefill: String {
        if isRipple, let settle, let clarity {
            return "为什么这个时辰\(settle ? "宜静" : "宜动")？\(clarity)是什么意思？"
        }
        return "为我解答这个信息。"
    }

    var observedDate: Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return iso.date(from: observed_at) ?? ISO8601DateFormatter().date(from: observed_at)
    }

    var label: String {
        if isRipple, let day, let pillar, let settle, let clarity {
            return "\(day)日 · \(pillar)时 · \(settle ? "宜静" : "宜动") · \(clarity)"
        }
        let name = ["natal":"生辰核","dayun":"大运","year":"流年","month":"流月","day":"流日","hour":"流时"][layer] ?? "星图"
        if layer == "natal" { return element.map { name + " · " + $0 + "行" } ?? name }
        let date = DateFormatter()
        date.locale = Locale(identifier: "zh_CN")
        date.calendar = Calendar(identifier: .gregorian)
        date.timeZone = TimeZone(identifier: timezone)
        date.dateFormat = layer == "hour" ? "yyyy-MM-dd HH:mm" : "yyyy-MM-dd"
        let selected = name + (pillar ?? "")
        let branch = channel.flatMap { field -> String? in
            guard let pillar, let symbol = field == "stem" ? pillar.first : pillar.last else { return nil }
            return (field == "stem" ? "天干" : "地支") + String(symbol) + (NatalElement(symbol: symbol)?.rawValue ?? "")
        }
        return [observedDate.map { date.string(from: $0) }, selected, branch].compactMap { $0 }.joined(separator: " · ")
    }
}

struct GuiguiMessage: Decodable, Identifiable {
    let id: String
    let role: String
    let content: String
    let detail: String?
    let citations: [GuiguiCitation]
    let created_at: String
    let shape_context: GuiguiShapeContext?
    let hasShapeField: Bool
    let image_id: String?
    let localImage: Data?

    private enum CodingKeys: String, CodingKey { case id, role, content, detail, citations, created_at, shape_context, image_id }

    init(pending id: String, content: String, localImage: Data? = nil) {
        self.localImage = localImage; image_id = nil
        self.id = id; self.content = content
        role = "user"; detail = nil; citations = []; created_at = ""
        shape_context = nil; hasShapeField = false
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(String.self, forKey: .id)
        role = try fields.decode(String.self, forKey: .role)
        content = try fields.decode(String.self, forKey: .content)
        detail = try fields.decodeIfPresent(String.self, forKey: .detail)?.trimmingCharacters(in: .whitespacesAndNewlines)
        citations = try fields.decode([GuiguiCitation].self, forKey: .citations)
        created_at = try fields.decode(String.self, forKey: .created_at)
        // An explicit null cuts off earlier references. Legacy turns omit the field.
        image_id = try fields.decodeIfPresent(String.self, forKey: .image_id)
        localImage = nil
        hasShapeField = fields.contains(.shape_context)
        shape_context = try? fields.decode(GuiguiShapeContext.self, forKey: .shape_context)
    }
}

struct GuiguiMemoryItem: Decodable, Identifiable {
    let id: String
    let role: String
    let content: String
    let conversation_id: String
}

struct GuiguiConversation: Decodable, Identifiable {
    let id: String
    let title: String
    let created_at: String
    let updated_at: String
}

struct GuiguiAlternative: Decodable {
    let elements: [String]
    let primary: [String]
    let secondary: [String]
}

struct GuiguiReading: Decodable {
    struct Baseline: Decodable {
        let primary_god: String
        let secondary_god: String
    }
    struct Action: Decodable {
        let rank: Int
        let name: String
        let delta_J: String
    }
    struct Direction: Decodable {
        let rank: Int
        let elements: [String]
        let V: String
        let pure: Bool

        var displayName: String {
            elements.isEmpty ? "不另加五行" : elements.joined(separator: "、")
        }
    }

    let status: String
    let explanation: String
    let alternatives: [GuiguiAlternative]
    let citations: [GuiguiCitation]
    let at: String?
    let algorithm_version: String?
    let baseline: Baseline?
    let actions: [Action]?
    let directions: [Direction]?
}

struct GuiguiAnalysis: Decodable {
    let status: String
    let message: String?
    let natal: GuiguiReading?
    let current: GuiguiReading?
    let citations: [GuiguiCitation]
}

enum GuiguiFailure: LocalizedError {
    case local(String)
    case http(Int, String, String)

    var invalidatesSession: Bool {
        guard case let .http(401, code, _) = self else { return false }
        return code == "session_expired" || code == "session_required" || code == "invalid_session"
    }

    var errorDescription: String? {
        switch self {
        case let .local(text), let .http(_, _, text): return text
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

    static func image(id: String, token: String) async throws -> Data {
        let req = try makeRequest("GET", ["images", id], token: token, body: nil, accept: "image/jpeg")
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
        if !queryItems.isEmpty { components?.queryItems = queryItems }
        guard let endpoint = components?.url else { throw GuiguiFailure.local("接口地址无效。") }
        var req = URLRequest(url: endpoint)
        req.httpMethod = method
        if path == ["me"] { req.timeoutInterval = 12 }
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
        if error.code == .cancelled { return CancellationError() }
        let message = error.code == .timedOut ? "服务响应超时，请重试。" : "连接已中断，请检查网络后重试。"
        return GuiguiFailure.local(message)
    }

    private nonisolated static func httpError(_ status: Int, data: Data) -> GuiguiFailure {
        let detail = try? JSONDecoder().decode(APIError.self, from: data).error
        return .http(status, detail?.code ?? "", detail?.message ?? "服务器暂时无法处理请求（\(status)）。")
    }

    static func streamAnswer(conversation: String, token: String, body: [String: Any],
                             onProgress: @escaping @MainActor (GuiguiThinkingProgress) -> Void,
                             onText: @escaping @MainActor (String) -> Void) async throws -> Answer {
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

    private nonisolated static func readAnswer(_ bytes: URLSession.AsyncBytes, response: URLResponse,
                                               onProgress: @MainActor (GuiguiThinkingProgress) -> Void,
                                               onText: @MainActor (String) -> Void) async throws -> Answer {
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
        struct Delta: Decodable { let text: String }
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
                await onText(delta.text)
            case "done":
                guard let answer = try? decoder.decode(Answer.self, from: event.data) else { throw parser.invalid }
                return answer
            case "error":
                let status = (try? decoder.decode(Failure.self, from: event.data).status) ?? 500
                throw httpError(status, data: event.data)
            default: continue
            }
        }
        throw GuiguiFailure.local("回答传输中断，请重试。")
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

#if os(iOS)
import AVFoundation
import Combine
@preconcurrency import Speech
import SwiftUI

@MainActor
final class GuiguiDictation: ObservableObject {
    @Published private(set) var status: String?
    @Published private(set) var isRecording = false
    @Published var needsNetworkConsent = false
    @Published private var session: UUID?
    var isActive: Bool { session != nil }

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var draft: Binding<String>?
    private var original = ""
    private var transcript = ""
    private var observers = Set<AnyCancellable>()

    init() {
        let center = NotificationCenter.default
        center.publisher(for: UIApplication.didEnterBackgroundNotification)
            .merge(with: center.publisher(for: AVAudioSession.interruptionNotification).filter {
                ($0.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
            })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.stop() }
            .store(in: &observers)
    }

    func toggle(draft: Binding<String>) {
        guard !isActive else { stop(); return }
        guard let recognizer else { status = "暂不支持中文听写"; return }
        session = UUID()
        self.draft = draft
        original = draft.wrappedValue
        status = nil
        if recognizer.supportsOnDeviceRecognition {
            authorize(onDevice: true)
        } else {
            needsNetworkConsent = true
        }
    }

    func confirmNetwork() {
        authorize(onDevice: false)
    }

    private func authorize(onDevice: Bool) {
        guard let id = session else { return }
        status = "正在准备听写…"
        Task {
            let permission = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            guard session == id else { return }
            guard permission == .authorized else {
                finish("请在系统设置中允许癸癸使用语音识别")
                return
            }
            let granted = await AVAudioApplication.requestRecordPermission()
            guard session == id else { return }
            guard granted else {
                finish("请在系统设置中允许癸癸使用麦克风")
                return
            }
            guard let recognizer, recognizer.isAvailable else {
                finish("中文听写暂时不可用，请稍后再试")
                return
            }
            start(recognizer, id: id, onDevice: onDevice || recognizer.supportsOnDeviceRecognition)
        }
    }

    private func start(_ recognizer: SFSpeechRecognizer, id: UUID, onDevice: Bool) {
        let audio = AVAudioSession.sharedInstance()
        let engine = AVAudioEngine()
        self.engine = engine
        do {
            try audio.setCategory(.record, mode: .measurement)
            try audio.setActive(true)
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                finish("未检测到可用的麦克风")
                return
            }
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = onDevice
            request.shouldReportPartialResults = true
            request.addsPunctuation = true
            self.request = request
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in
                request.append(buffer)
            }
            engine.prepare()
            try engine.start()
            isRecording = true
            status = onDevice ? "正在本机听写" : "正在使用 Apple 联网听写"
            recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString
                let final = result?.isFinal == true
                let failed = error != nil
                Task { @MainActor in
                    guard let self, self.session == id else { return }
                    if let text, !text.isEmpty, let draft = self.draft {
                        guard draft.wrappedValue == self.original + self.transcript else {
                            self.finish(nil)
                            return
                        }
                        self.transcript = text
                        draft.wrappedValue = self.original + text
                    }
                    if failed || final {
                        self.finish(self.transcript.isEmpty ? "未识别到语音，请重试" : nil)
                    }
                }
            }
        } catch {
            finish("无法启动麦克风，请检查设备后重试")
        }
    }

    func stop() {
        guard let id = session else { return }
        guard isRecording else {
            if recognition == nil { cancel() }
            return
        }
        endAudio()
        status = "正在整理文字…"
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, self.session == id else { return }
            self.finish(self.transcript.isEmpty ? "未识别到语音，请重试" : nil)
        }
    }

    func cancel() {
        if let draft, !transcript.isEmpty, draft.wrappedValue == original + transcript {
            draft.wrappedValue = original
        }
        finish(nil)
    }

    func discard() { finish(nil) }

    func dismissStatus() {
        if !isActive { status = nil }
    }

    private func endAudio() {
        guard let engine else { return }
        engine.stop()
        if let request {
            engine.inputNode.removeTap(onBus: 0)
            request.endAudio()
        }
        request = nil
        self.engine = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func finish(_ message: String?) {
        session = nil
        endAudio()
        recognition?.cancel()
        recognition = nil
        needsNetworkConsent = false
        draft = nil
        original = ""
        transcript = ""
        status = message
    }
}
#endif
