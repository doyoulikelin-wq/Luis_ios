import Foundation
import Combine

struct ImpressionPage: Decodable, Equatable {
    let day: String
    let ask: Bool
    let answers: [ImpressionAnswer]
    let question: ImpressionQuestion?
    let impression: ImpressionNote?
    let greeting: String?
    let resume_id: String?
    let feedback: String?
    let invite_id: String?
}

struct ImpressionQuestion: Decodable, Equatable, Identifiable {
    let id: String
    let text: String
    let choices: [String]
}

struct ImpressionAnswer: Decodable, Equatable, Identifiable {
    let id: String
    let day: String
    let text: String
    let choices: [String]
    let answer: String
}

struct ImpressionNote: Decodable, Equatable, Identifiable {
    let id: String
    let text: String
    let source: String
    let confirmed: Bool
}

@MainActor
final class GuiguiImpressions: ObservableObject {
    struct Welcome: Equatable {
        let day: String
        let noteID: String
    }

    // Keep the question, answers and original words out of the home screen's state.
    struct Preview: Equatable {
        let inviteID: String?
        let greeting: String?
        let resumeID: String?
        let welcome: Welcome?
        let hasEntry: Bool

        init(_ page: ImpressionPage) {
            inviteID = page.invite_id
            greeting = page.greeting.flatMap { $0.isEmpty ? nil : $0 }
            resumeID = page.resume_id.flatMap { $0.isEmpty ? nil : $0 }
            if let id = page.impression?.id, !id.isEmpty, greeting != nil || resumeID != nil {
                welcome = Welcome(day: page.day, noteID: id)
            } else {
                welcome = nil
            }
            hasEntry = page.impression != nil || !page.answers.isEmpty || greeting != nil || resumeID != nil
        }
    }

    @Published private(set) var page: ImpressionPage?
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published private(set) var preview: Preview?

    private weak var store: GuiguiStore?
    private var revision = UUID()
    private var visiting = false
    private var lastSeen: Welcome?

    init(store: GuiguiStore) { self.store = store }

    func prepare() {
        close()
        visiting = true
    }

    func close() {
        revision = UUID()
        visiting = false
        busy = false
        page = nil
        error = nil
    }

    func clear() {
        close()
        preview = nil
        lastSeen = nil
    }

    func markSeen(_ welcome: Welcome) async {
        guard !visiting, preview?.welcome == welcome, lastSeen != welcome,
              let store, let token = store.session?.token, store.chat.displayMode == .renli,
              !store.chatStarted, !store.loadingMessages else { return }
        lastSeen = welcome
        // Acknowledge only. A late or failed receipt must never replace the visible continuation
        // or turn a stale welcome into an "open" that issues a question.
        _ = try? await GuiguiAPI.impressions(token: token, action: "seen", day: welcome.day, id: welcome.noteID)
    }

    func refresh() async {
        guard !visiting, !Task.isCancelled, let store, let token = store.session?.token else { return }
        let request = UUID()
        revision = request
        do {
            let reply = try await GuiguiAPI.impressions(token: token)
            guard revision == request, store.session?.token == token, !Task.isCancelled else { return }
            preview = Preview(reply)
        } catch {
            // Discovery is optional on older servers. Never display a chat error for it.
            guard revision == request, store.session?.token == token, !Task.isCancelled else { return }
            preview = nil
            _ = store.scoped(error, token: token)
        }
    }

    @discardableResult
    func perform(_ action: String, id: String? = nil, value: String? = nil) async -> Bool {
        guard !busy, !Task.isCancelled, let store, let token = store.session?.token else { return false }
        if action == "open" { prepare() }
        guard visiting else { return false }
        let request = UUID()
        revision = request
        busy = true
        error = nil
        defer { if revision == request { busy = false } }
        do {
            let reply = try await GuiguiAPI.impressions(token: token, action: action, day: page?.day, id: id, value: value)
            guard revision == request, store.session?.token == token else { return false }
            preview = Preview(reply)
            page = reply
            return true
        } catch {
            guard revision == request, store.session?.token == token else { return false }
            if case GuiguiFailure.http(409, _, _) = error, action != "open" {
                // The day or question changed. Fetch the current page without replaying a stale write.
                busy = false
                await perform("open")
            } else if case GuiguiFailure.http(404, _, _) = error {
                self.error = "暂时打不开，稍后再来看看吧。"
            } else {
                self.error = store.scoped(error, token: token)
            }
            return false
        }
    }
}

extension GuiguiAPI {
    static func impressions(token: String, action: String? = nil, day: String? = nil,
                            id: String? = nil, value: String? = nil) async throws -> ImpressionPage {
        let offset = TimeZone.current.secondsFromGMT() / 60
        guard let action else {
            return try await request(ImpressionPage.self, "GET", ["impressions"], token: token,
                                     queryItems: [URLQueryItem(name: "offset", value: String(offset))])
        }
        var body: [String: Any] = ["action": action, "offset": offset]
        if action != "open" {
            guard let day else { throw GuiguiFailure.local("请重新打开这一页。") }
            body["day"] = day
            if action != "stop" {
                guard let id, !id.isEmpty else { throw GuiguiFailure.local("请选择要修改的内容。") }
                body["id"] = id
            }
            if action == "answer" || action == "edit" {
                let text = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard (1...160).contains(text.unicodeScalars.count) else { throw GuiguiFailure.local("请写下 1 到 160 个字。") }
                body[action == "edit" ? "text" : "answer"] = text
            }
        }
        return try await request(ImpressionPage.self, "POST", ["impressions"], token: token, body: body)
    }
}
