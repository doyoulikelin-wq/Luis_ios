import Foundation
import Combine

@MainActor
final class GuiguiStore: ObservableObject {
    @Published private(set) var session: GuiguiSession?
    @Published private(set) var usageConsent = false
    @Published private(set) var consentLoaded = false
    private var consentRevision = UUID()
    private var pendingConsentWrite: UUID?
    @Published private(set) var checking = true
    @Published private(set) var restoreIssue: String?
    var canRetryRestore: Bool { restoreIssue != nil }
    @Published private(set) var profileLoaded = false
    @Published var error: String?
    @Published var islandEnabled = false
    @Published private(set) var hapticsEnabled = true
    private var sessionCheck: UUID?
    private var initialized = false

    let chat = GuiguiChatStore()
    private(set) lazy var impressions = GuiguiImpressions(store: self)
    let birth = GuiguiProfileStore()
    let pairLibrary = GuiguiPairLibrary()
    private var changes: AnyCancellable?

    init() {
        let previewChanges = impressions.$preview.removeDuplicates().dropFirst().map { _ in () }
        changes = chat.objectWillChange.merge(with: birth.objectWillChange, previewChanges)
            .sink { [weak self] _ in self?.objectWillChange.send() }
    }

    var pairAccount: GuiguiPairAccount? { GuiguiPairAccount(session) }

    func syncPairLibrary() {
        pairLibrary.sync(account: pairAccount, profile: profileLoaded ? profile : nil)
    }

    func profileDidLoad() {
        profileLoaded = true
        syncPairLibrary()
    }

    // Other authenticated requests also renew the server session. Even an old
    // 72-hour Keychain deadline may now describe a valid, renewed token.
    private func validate(_ saved: GuiguiSession) async throws -> GuiguiSession {
        let me = try await GuiguiAPI.request(GuiguiAPI.Me.self, "GET", ["me"], token: saved.token)
        guard me.username == saved.username else {
            throw GuiguiFailure.http(401, "invalid_session", "登录账号不匹配，请重新登录。")
        }
        let updated = GuiguiSession(token: saved.token, expires_at: me.expires_at, username: me.username,
                                    phone: me.phone, role: me.role)
        guard updated.isRegistered, updated.deadline != nil else { throw GuiguiFailure.local("登录信息无效。") }
        return updated
    }

    func start() async {
        guard !initialized else { return }
        initialized = true; checking = true
        defer {
            checking = false
            if session == nil, !canRetryRestore { birth.clearSchedule() }
        }
        do {
            let cached: GuiguiSession?
            do { cached = try GuiguiVault.load() }
            catch is DecodingError {
                restoreIssue = nil
                self.error = "无法读取已保存的登录信息，请重新登录。"
                return
            }
            guard let saved = cached else { restoreIssue = nil; return }
            guard saved.isRegistered else { GuiguiVault.remove(); restoreIssue = nil; return }
            let valid = try await validate(saved)
            guard session == nil else { return }
            try install(valid)
            Task { await loadProfile() }
        } catch {
            guard session == nil else { return }
            if (error as? GuiguiFailure)?.invalidatesSession == true {
                GuiguiVault.remove(); restoreIssue = nil
            } else {
                initialized = false; restoreIssue = error.localizedDescription
            }
        }
    }

    func authenticate(_ path: [String], body: [String: Any]) async throws {
        let reply = try await GuiguiAPI.request(GuiguiSession.self, "POST", path, body: body)
        try install(reply)
        Task { await loadProfile() }
    }

    func refreshUsageConsent() async {
        guard pendingConsentWrite == nil, let token = session?.token else { return }
        let requestID = UUID()
        consentRevision = requestID
        do {
            let reply = try await GuiguiAPI.request(GuiguiAPI.Consent.self, "GET", ["analytics", "consent"], token: token)
            guard session?.token == token, consentRevision == requestID else { return }
            applyUsageConsent(reply.enabled, token: token)
        } catch {
            guard consentRevision == requestID else { return }
            _ = scoped(error, token: token)
        }
    }

    func setUsageConsent(_ enabled: Bool) async throws {
        guard let token = session?.token else { throw GuiguiFailure.local("请先登录。") }
        // Invalidate earlier reads and stop producing events the instant the user opts out.
        let requestID = UUID()
        consentRevision = requestID
        pendingConsentWrite = requestID
        defer { if pendingConsentWrite == requestID { pendingConsentWrite = nil } }
        if !enabled { GuiguiUsage.shared.setConsent(false, token: token) }
        do {
            let reply = try await GuiguiAPI.request(GuiguiAPI.Consent.self, "PUT", ["analytics", "consent"],
                                                    token: token, body: ["enabled": enabled])
            guard token == session?.token, requestID == consentRevision else { return }
            applyUsageConsent(reply.enabled, token: token)
        } catch {
            if session?.token == token && requestID == consentRevision {
                consentLoaded = false
                _ = scoped(error, token: token)
            }
            throw error
        }
    }

    private func applyUsageConsent(_ enabled: Bool, token: String) {
        usageConsent = enabled
        consentLoaded = true
        GuiguiUsage.shared.setConsent(enabled, token: token)
    }

    func deleteAccount(password: String) async throws {
        guard let account = session else { throw GuiguiFailure.local("请先登录。") }
        let token = account.token
        _ = try await GuiguiAPI.request(GuiguiAPI.OK.self, "POST", ["account", "delete"],
                                        token: token, body: ["password": password])
        if session?.token == token {
            if let name = session?.username {
                UserDefaults.standard.removeObject(forKey: islandKey(name))
                UserDefaults.standard.removeObject(forKey: "guigui.haptics." + name)
            }
            clear()
        }
        if let deleted = GuiguiPairAccount(account) { try pairLibrary.erase(for: deleted) }
    }

    private func install(_ valid: GuiguiSession) throws {
        guard valid.isRegistered else { throw GuiguiFailure.local("请使用手机号注册的新账号登录。") }
        guard valid.deadline != nil else {
            throw GuiguiFailure.local("登录信息无效。")
        }
        if let previous = session, previous.token != valid.token { clear() }
        try GuiguiVault.save(valid)
        session = valid; restoreIssue = nil; initialized = true
        syncPairLibrary()
        usageConsent = false; consentLoaded = false
        GuiguiUsage.shared.setConsent(false, token: valid.token)
        Task { await refreshUsageConsent() }
        islandEnabled = UserDefaults.standard.object(forKey: islandKey(valid.username)) as? Bool ?? false
        hapticsEnabled = UserDefaults.standard.object(forKey: "guigui.haptics." + valid.username) as? Bool ?? true
    }

    private func islandKey(_ username: String) -> String { "guigui.islandEnabled." + username }

    func chooseHaptics(_ enabled: Bool) {
        guard let session else { return }
        hapticsEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "guigui.haptics." + session.username)
    }

    func chooseIsland(_ enabled: Bool) {
        guard let session else { return }
        islandEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: islandKey(session.username))
    }

    func onForeground() async {
        if canRetryRestore { await start(); return }
        guard let session else { return }
        let check = UUID()
        sessionCheck = check
        birth.onForeground(loaded: profileLoaded)
        do {
            let updated = try await validate(session)
            guard sessionCheck == check, self.session?.token == session.token else { return }
            try GuiguiVault.save(updated)
            self.session = updated
            syncPairLibrary()
        } catch {
            guard sessionCheck == check else { return }
            _ = scoped(error, token: session.token)
            return
        }
        await refreshUsageConsent()
        guard self.session?.token == session.token else { return }
        await loadProfile()
    }

    private func clear() {
        impressions.clear()
        chat.clear()
        birth.clear()
        profileLoaded = false
        sessionCheck = nil
        GuiguiVault.remove()
        consentRevision = UUID(); pendingConsentWrite = nil; consentLoaded = false; usageConsent = false
        GuiguiUsage.shared.setConsent(false, token: nil)
        session = nil
        syncPairLibrary()
        islandEnabled = false; hapticsEnabled = true
        error = nil
    }

    func scoped(_ issue: Error, token: String) -> String? {
        guard token == session?.token, !(issue is CancellationError) else { return nil }
        if (issue as? GuiguiFailure)?.invalidatesSession == true {
            clear(); error = "登录已过期，请重新登录。"; return nil
        }
        return issue.localizedDescription
    }

    func logout() async throws {
        guard let token = session?.token else { return }
        do { _ = try await GuiguiAPI.request(GuiguiAPI.OK.self, "POST", ["logout"], token: token, body: [:]) }
        catch GuiguiFailure.http(401, _, _) { }
        if session?.token == token { clear() }
    }

    func changePassword(old: String, new: String) async throws {
        guard let token = session?.token else { return }
        _ = try await GuiguiAPI.request(GuiguiAPI.OK.self, "POST", ["password"], token: token,
                                        body: ["old_password": old, "new_password": new])
        if session?.token == token { clear() }
    }
}
