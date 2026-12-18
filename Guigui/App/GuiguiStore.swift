import Foundation
import SwiftUI

/// Publish the first model fragment immediately, then coalesce bursts into readable UI updates.
@MainActor
final class GuiguiStreamingText: ObservableObject {
    @Published private(set) var text = ""
    private var pending = ""
    private var flushTask: Task<Void, Never>?

    func append(_ fragment: String) {
        guard !fragment.isEmpty else { return }
        if text.isEmpty { text = fragment; return }
        pending += fragment
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(70))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    func flush() {
        flushTask?.cancel()
        flushTask = nil
        if !pending.isEmpty { text += pending; pending = "" }
    }

    func reset() {
        flushTask?.cancel()
        flushTask = nil
        pending = ""
        text = ""
    }
}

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
    private let rippleSchedule = RippleScheduleSync()
    private let calendarQueue = DispatchQueue(label: "guigui.compute.calendar", qos: .userInitiated)
    @Published private(set) var profile: GuiguiProfile?
    @Published private(set) var chart: GuiguiChart?
    @Published private(set) var dailyFortune: GuiguiDailyFortune?
    private var fortuneTask: Task<Void, Never>?
    private var fortuneUntil = Date.distantPast
    private var fortuneNatalDay: String?
    @Published private(set) var birthDetails: GuiguiBirthDetails?
    @Published private(set) var birthDetailsIssue: String?
    @Published private(set) var analysis: GuiguiAnalysis?
    @Published private(set) var analysisBusy = false
    @Published private(set) var profileLoaded = false
    @Published private(set) var profileLoadIssue: String?
    @Published private(set) var guideCompleted: Bool?
    var canReadBirth: Bool { profileLoaded && profile?.isComplete == true }
    var canDisplayChart: Bool { profileLoaded && profile?.canDisplayChart == true }
    var needsBirthInfo: String {
        guard let profile else { return "填写生辰资料后可查看个人命盘、命的形状和喜用。" }
        return profile.incompleteNotice
    }

    func finishGuide() async throws {
        guard guideCompleted != true, let token = session?.token else { return }
        do {
            let reply = try await GuiguiAPI.request(GuiguiAPI.GuideResponse.self, "PUT", ["guide"],
                                                    token: token, body: ["guide_completed": true])
            guard session?.token == token else { return }
            guard reply.guide_completed else { throw GuiguiFailure.local("指引进度尚未保存。") }
            guideCompleted = true
        } catch {
            _ = scoped(error, token: token)
            throw error
        }
    }
    @Published private(set) var analysisError: String?
    @Published private(set) var history: [GuiguiConversation] = []
    @Published private(set) var thread: GuiguiConversation?
    @Published private(set) var messages: [GuiguiMessage] = []
    @Published private(set) var chatStarted = false
    @Published private(set) var sending = false
    @Published private(set) var thinkingProgress: GuiguiThinkingProgress?
    @Published private(set) var loadingMessages = false
    @Published private(set) var failedDraft: String?
    @Published private(set) var turnIssue: String?
    let streaming = GuiguiStreamingText()
    private var activeTurn: UUID?
    private var sendTask: Task<Void, Never>?
    private var conversationCreation: (selection: UUID, task: Task<GuiguiConversation, Error>)?
    @Published var draft = "" {
        didSet { if draft != oldValue { isShapePrefill = false } }
    }
    @Published var draftImage: Data?
    private var isShapePrefill = false
    @Published var error: String?
    @Published var islandEnabled = false
    @Published private(set) var hapticsEnabled = true

    private struct Turn {
        let id = UUID().uuidString
        let text: String
        let image: Data?
        let shape: GuiguiShapeContext?
        let suppressShape: Bool

        var content: String { text.isEmpty ? "请帮我看看这张图片。" : text }
    }
    private var attempt: Turn?
    @Published private(set) var shapeCandidate: GuiguiShapeContext?
    private var shapeRemoved = false
    private var rememberedShapes: [String: (value: GuiguiShapeContext?, removed: Bool, lastMessage: String?)] = [:]
    private var sessionCheck: UUID?
    private var refreshTask: Task<Void, Never>?
    private(set) var selection = UUID()
    private var analysisID = UUID()
    private var initialized = false
    private var profileOperation: (id: UUID, task: Task<GuiguiAPI.ProfileResponse, Error>)?
    @Published private(set) var profileRevision: String?

    struct ShapeScope: Equatable {
        let username: String
        let revision: String
        let selection: UUID
    }

    var shapeScope: ShapeScope? {
        guard let username = session?.username, let revision = profileRevision, canReadBirth else { return nil }
        return ShapeScope(username: username, revision: revision, selection: selection)
    }

    func accepts(_ context: GuiguiShapeContext) -> Bool {
        shapeScope?.revision == context.profile_revision && (1...2).contains(context.version) && context.observedDate != nil
    }

    func rememberShape(_ context: GuiguiShapeContext, scope: ShapeScope, explicit: Bool) {
        guard !loadingMessages, shapeScope == scope, accepts(context) else { return }
        var reference = context
        reference.mode = explicit ? "explicit" : "implicit"
        shapeCandidate = reference
        shapeRemoved = false
        if explicit && (isShapePrefill || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
            draft = context.prefill
            isShapePrefill = true
        }
    }

    func removeShape() {
        if isShapePrefill { draft = "" }
        shapeCandidate = nil; shapeRemoved = true
    }

    private func leaveShapeThread() {
        if let thread { rememberedShapes[thread.id] = (shapeCandidate?.isRipple == true ? nil : shapeCandidate, shapeRemoved, messages.last?.id) }
        shapeCandidate = nil; shapeRemoved = false
    }

    private func resetShapes() {
        rememberedShapes.removeAll()
        if isShapePrefill { draft = "" }
        shapeCandidate = nil; shapeRemoved = false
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
            if session == nil, !canRetryRestore { rippleSchedule.clear() }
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
        guard let token = session?.token else { throw GuiguiFailure.local("请先登录。") }
        _ = try await GuiguiAPI.request(GuiguiAPI.OK.self, "POST", ["account", "delete"],
                                        token: token, body: ["password": password])
        if session?.token == token {
            if let name = session?.username {
                UserDefaults.standard.removeObject(forKey: islandKey(name))
                UserDefaults.standard.removeObject(forKey: "guigui.haptics." + name)
            }
            clear()
        }
    }

    private func install(_ valid: GuiguiSession) throws {
        guard valid.isRegistered else { throw GuiguiFailure.local("请使用手机号注册的新账号登录。") }
        guard valid.deadline != nil else {
            throw GuiguiFailure.local("登录信息无效。")
        }
        if let previous = session, previous.token != valid.token { clear() }
        try GuiguiVault.save(valid)
        session = valid; restoreIssue = nil; initialized = true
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
        if profileLoaded { refreshDailyFortune(natalDay: fortuneNatalDay) }
        if let chart, chart.validUntil <= Date() || chart.observationZone != TimeZone.current.identifier {
            refreshTask?.cancel(); analysisID = UUID()
            self.chart = nil; analysis = nil; analysisBusy = false
        }
        do {
            let updated = try await validate(session)
            guard sessionCheck == check, self.session?.token == session.token else { return }
            try GuiguiVault.save(updated)
            self.session = updated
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
        rippleSchedule.clear()
        sendTask?.cancel(); sendTask = nil; activeTurn = nil
        conversationCreation?.task.cancel(); conversationCreation = nil
        turnIssue = nil; thinkingProgress = nil; streaming.reset()
        sessionCheck = nil; refreshTask?.cancel(); profileOperation?.task.cancel()
        fortuneTask?.cancel(); dailyFortune = nil; fortuneNatalDay = nil
        profileOperation = nil; profileRevision = nil; guideCompleted = nil; resetShapes()
        GuiguiVault.remove()
        consentRevision = UUID(); pendingConsentWrite = nil; consentLoaded = false; usageConsent = false
        GuiguiUsage.shared.setConsent(false, token: nil)
        selection = UUID(); analysisID = UUID()
        birthDetails = nil; birthDetailsIssue = nil
        session = nil; profile = nil; chart = nil; analysis = nil; profileLoaded = false; profileLoadIssue = nil
        history = []; thread = nil; messages = []; chatStarted = false; sending = false; loadingMessages = false
        draft = ""; draftImage = nil; attempt = nil; failedDraft = nil; islandEnabled = false; hapticsEnabled = true
        analysisBusy = false; analysisError = nil; error = nil
    }

    private func scoped(_ issue: Error, token: String) -> String? {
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

    func loadProfile() async {
        guard let token = session?.token else { return }
        do { _ = try await syncProfile(token: token) }
        catch {
            if let message = scoped(error, token: token) {
                if profileLoaded { self.error = message }
                else {
                    profileLoadIssue = message
                    refreshDailyFortune(natalDay: nil)
                }
            }
        }
    }

    /// A read joins an in-flight read/save for this session. Saves queue in caller order,
    /// so an earlier GET cannot overwrite a later authenticated PUT.
    private func syncProfile(token: String, saving draft: GuiguiProfile? = nil) async throws -> GuiguiAPI.ProfileResponse {
        guard session?.token == token else { throw CancellationError() }
        let previous = profileOperation?.task
        if draft == nil, let previous { return try await previous.value }
        let id = UUID()
        let task = Task { @MainActor () throws -> GuiguiAPI.ProfileResponse in
            defer { if profileOperation?.id == id { profileOperation = nil } }
            if let previous { _ = await previous.result }
            try Task.checkCancellation()
            guard session?.token == token else { throw CancellationError() }

            let response: GuiguiAPI.ProfileResponse
            var prepared: GuiguiChart?
            if var p = draft {
                p.prepareForSave()
                if p.isComplete {
                    let chart = try await calculate(p)
                    prepared = chart
                    p.pillars = ["year": chart.year, "month": chart.month, "day": chart.day, "hour": chart.hour]
                        .compactMapValues { $0 }
                }
                guard session?.token == token else { throw CancellationError() }
                var fields = try GuiguiAPI.json(p)
                if p.birth_longitude == nil { fields["birth_longitude"] = NSNull() }
                response = try await GuiguiAPI.request(GuiguiAPI.ProfileResponse.self, "PUT", ["profile"], token: token,
                                                       body: ["profile": fields])
                guard response.profile != nil else { throw GuiguiFailure.local("服务器未确认保存出生资料。") }
                if response.profile != p { prepared = nil }
            } else {
                response = try await GuiguiAPI.request(GuiguiAPI.ProfileResponse.self, "GET", ["profile"], token: token)
            }
            try Task.checkCancellation()
            guard session?.token == token else { throw CancellationError() }
            let changed = !profileLoaded || profile != response.profile
            if changed || profileRevision != response.profile_revision { resetShapes() }
            if changed { birthDetails = nil; birthDetailsIssue = nil }
            profile = response.profile; profileRevision = response.profile_revision; profileLoaded = true
            rippleSchedule.update(profile: profile, deadline: session?.deadline)
            profileLoadIssue = nil
            if let completed = response.guide_completed, guideCompleted != true { guideCompleted = completed }
            if changed {
                fortuneTask?.cancel()
                dailyFortune = nil
                fortuneNatalDay = nil
            }
            let expired = chart.map { $0.validUntil <= Date() || $0.observationZone != TimeZone.current.identifier } ?? !analysisBusy
            if changed || (canDisplayChart && expired) {
                // Invalidate the old display before handing the synchronized profile to a sender.
                refreshTask?.cancel(); analysisID = UUID()
                chart = nil; analysis = nil; analysisError = nil; analysisBusy = canDisplayChart
                guard canDisplayChart else {
                    refreshDailyFortune(natalDay: nil)
                    return response
                }
                let current = analysisID
                Task {
                    guard session?.token == token, analysisID == current else { return }
                    await refreshAnalysis(using: prepared)
                }
            }
            return response
        }
        profileOperation = (id, task)
        return try await task.value
    }

    func loadBirthDetails() async {
        if !profileLoaded { await loadProfile() }
        guard canDisplayChart, let snapshot = profile, let token = session?.token, !Task.isCancelled else { return }
        birthDetailsIssue = nil
        do {
            let computed: GuiguiBirthDetails = try await withCheckedThrowingContinuation { continuation in
                calendarQueue.async {
                    continuation.resume(with: Result { try CalendarEngine.birthDetails(snapshot) })
                }
            }
            guard !Task.isCancelled, session?.token == token, profile == snapshot else { return }
            birthDetails = computed
        } catch {
            guard !Task.isCancelled, session?.token == token, profile == snapshot else { return }
            birthDetails = nil
            birthDetailsIssue = error.localizedDescription
        }
    }

    private func calculate(_ p: GuiguiProfile) async throws -> GuiguiChart {
        try await withCheckedThrowingContinuation { continuation in
            calendarQueue.async {
                continuation.resume(with: Result {
                    try CalendarEngine.calculate(calendar: p.calendar, year: p.year, month: p.month, day: p.day,
                                                 leapMonth: p.leap_month, hour: p.hour_known ? p.hour : nil,
                                                 minute: p.hour_known ? p.minute : nil, birthZone: p.birth_timezone ?? "Asia/Shanghai",
                                                 gender: p.gender)
                })
            }
        }
    }

    func saveProfile(_ profile: GuiguiProfile) async throws {
        guard let token = session?.token else { throw GuiguiFailure.local("请先登录。") }
        do {
            _ = try await syncProfile(token: token, saving: profile)
        } catch {
            if session?.token == token, let calendar = error as? BirthCalendarError { throw calendar }
            if let text = scoped(error, token: token) { throw GuiguiFailure.local(text) }
            throw CancellationError()
        }
    }

    // The home reading has its own boundary. Hourly chart refreshes, questions and
    // opening a new conversation must not roll another score.
    private func refreshDailyFortune(natalDay: String?) {
        let zone = TimeZone.current
        if dailyFortune?.timezone == zone.identifier, fortuneNatalDay == natalDay, fortuneUntil > Date() { return }
        fortuneTask?.cancel()
        fortuneNatalDay = natalDay
        dailyFortune = nil
        fortuneTask = Task { [weak self, calendarQueue] in
            let result = await withCheckedContinuation { continuation in
                calendarQueue.async {
                    continuation.resume(returning: try? CalendarEngine.dailyFortune(at: Date(), zone: zone, natalDay: natalDay))
                }
            }
            guard !Task.isCancelled, let result else { return }
            self?.fortuneUntil = result.until
            self?.dailyFortune = result.reading
            try? await Task.sleep(for: .seconds(max(0, result.until.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            self?.refreshDailyFortune(natalDay: natalDay)
        }
    }

    func refreshAnalysis(using prepared: GuiguiChart? = nil) async {
        refreshTask?.cancel()
        let id = UUID(); analysisID = id
        chart = nil; analysis = nil; analysisError = nil; analysisBusy = false
        guard canDisplayChart, let token = session?.token, let profile else { return }
        analysisBusy = true
        do {
            let updated: GuiguiChart
            if let prepared, prepared.validUntil > Date(), prepared.observationZone == TimeZone.current.identifier {
                updated = prepared
            } else { updated = try await calculate(profile) }
            guard analysisID == id, session?.token == token else { return }
            chart = updated
            refreshDailyFortune(natalDay: updated.day)
            let delay = updated.validUntil.timeIntervalSinceNow
            if delay > 0 {
                refreshTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(max(1, delay)))
                    guard !Task.isCancelled else { return }
                    self?.refreshTask = nil
                    await self?.refreshAnalysis()
                }
            }
            guard canReadBirth, let input = updated.analysisInput else { analysisBusy = false; return }
            var body: [String: Any] = ["analysis_input": input, "hour_known": profile.hour_known]
            body["observation_context"] = Self.observationContext(for: updated)
            let r = try await GuiguiAPI.request(GuiguiAnalysis.self, "POST", ["analysis"], token: token, body: body)
            guard session?.token == token, analysisID == id else { return }
            analysis = r
        } catch {
            if analysisID == id, let text = scoped(error, token: token) {
                if chart == nil { refreshDailyFortune(natalDay: nil) }
                analysisError = text
            }
        }
        if analysisID == id { analysisBusy = false }
    }

    func loadHistory() async {
        guard let token = session?.token else { return }
        do {
            let reply = try await GuiguiAPI.request(GuiguiAPI.History.self, "GET", ["conversations"], token: token)
            if session?.token == token { history = reply.conversations }
        } catch {
            if let text = scoped(error, token: token) { self.error = text }
        }
    }

    func searchMemory(_ query: String) async throws -> [GuiguiMemoryItem] {
        guard let token = session?.token else { throw CancellationError() }
        do {
            let r = try await GuiguiAPI.request(GuiguiAPI.SearchResults.self, "GET", ["memory", "search"], token: token,
                                                queryItems: [URLQueryItem(name: "q", value: query)])
            try Task.checkCancellation()
            guard session?.token == token else { throw CancellationError() }
            return r.messages
        } catch {
            if let text = scoped(error, token: token) { throw GuiguiFailure.local(text) }
            throw CancellationError()
        }
    }

    func deleteMemory(_ conversation: GuiguiConversation) async throws {
        guard let token = session?.token else { throw CancellationError() }
        guard !(sending && thread?.id == conversation.id) else { throw GuiguiFailure.local("请等本次回答完成。") }
        do {
            _ = try await GuiguiAPI.request(GuiguiAPI.OK.self, "DELETE", ["conversations", conversation.id], token: token)
            guard session?.token == token else { throw CancellationError() }
            history.removeAll { $0.id == conversation.id }
            if thread?.id == conversation.id { startNew() }
            rememberedShapes.removeValue(forKey: conversation.id)
        } catch {
            if let text = scoped(error, token: token) { throw GuiguiFailure.local(text) }
            throw CancellationError()
        }
    }

    func startNew() {
        guard !sending else { return }
        leaveShapeThread()
        selection = UUID(); thread = nil; messages = []; chatStarted = false; draft = ""; draftImage = nil
        failedDraft = nil; attempt = nil; loadingMessages = false; turnIssue = nil; streaming.reset()
    }

    func open(_ conversation: GuiguiConversation) async {
        guard let token = session?.token, !sending else { return }
        let target = UUID(); selection = target; loadingMessages = true
        defer { if selection == target { loadingMessages = false } }
        do {
            let result = try await GuiguiAPI.request(GuiguiAPI.Messages.self, "GET", ["conversations", conversation.id, "messages"], token: token)
            guard selection == target, session?.token == token else { return }
            leaveShapeThread()
            thread = conversation; messages = result.messages; chatStarted = true
            if let prior = rememberedShapes[conversation.id], prior.lastMessage == result.messages.last?.id {
                shapeCandidate = prior.value; shapeRemoved = prior.removed
            } else if let last = result.messages.last(where: { $0.role == "user" && $0.hasShapeField }),
                      var reference = last.shape_context, !reference.isRipple, accepts(reference) {
                reference.mode = "implicit"
                shapeCandidate = reference
            }
            draft = ""; draftImage = nil; failedDraft = nil; attempt = nil; turnIssue = nil; streaming.reset()
        } catch {
            if selection == target, let text = scoped(error, token: token) { self.error = text }
        }
    }

    func editFailed() {
        guard failedDraft != nil, let attempt, !sending else { return }
        messages.removeAll { $0.id == attempt.id }
        draft = attempt.text; draftImage = attempt.image; failedDraft = nil
        shapeCandidate = attempt.shape.flatMap { accepts($0) ? $0 : nil }
        shapeRemoved = attempt.suppressShape
        self.attempt = nil; turnIssue = nil; streaming.reset()
    }

    func send(retrying: Bool = false, question: String? = nil) async {
        guard let token = session?.token, !sending, !loadingMessages else { return }
        if retrying {
            guard failedDraft != nil else { return }
        } else {
            let text = (question ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
            let image = question == nil ? draftImage : nil
            guard !text.isEmpty || image != nil else { return }
            if let image, image.count > 2 * 1024 * 1024 {
                error = "图片过大，请选择 2 MB 以内的图片。"
                return
            }
            let shape = question == nil ? shapeCandidate.flatMap { accepts($0) ? $0 : nil } : nil
            let skipShape = image != nil && shape?.mode != "explicit"
            if failedDraft != nil, let previous = attempt {
                messages.removeAll { $0.id == previous.id }
            }
            attempt = Turn(text: text, image: image, shape: skipShape ? nil : shape,
                           suppressShape: skipShape || (question == nil && shapeRemoved))
            GuiguiUsage.shared.record("chat.send")
        }
        guard let attempt else { return }
        let content = attempt.content
        let target = selection
        let run = UUID()
        thinkingProgress = GuiguiThinkingProgress(phase: .understanding)
        activeTurn = run; sending = true; chatStarted = true; failedDraft = nil; turnIssue = nil
        streaming.reset()
        if !retrying && question == nil { draft = ""; draftImage = nil }
        messages.removeAll { $0.id == attempt.id }
        messages.append(GuiguiMessage(pending: attempt.id, content: content, localImage: attempt.image))
        let task = Task {
            defer {
                if activeTurn == run { thinkingProgress = nil; sending = false; activeTurn = nil; sendTask = nil }
            }
            do {
                let conversation = try await conversationForTurn(content: content, target: target, token: token)
                try Task.checkCancellation()
                let updateProgress: @MainActor (GuiguiThinkingProgress) -> Void = { [weak self] next in
                    guard let self, self.activeTurn == run, let current = self.thinkingProgress, current != next else { return }
                    self.thinkingProgress = next
                }
                let append: @MainActor (String) -> Void = { [weak self] text in
                    guard let self, self.activeTurn == run else { return }
                    self.streaming.append(text)
                    if self.thinkingProgress != nil, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.streaming.flush()
                        self.thinkingProgress = nil
                    }
                }
                let reply: GuiguiAPI.Answer
                do {
                    reply = try await postTurn(attempt, conversation: conversation.id, token: token, onProgress: updateProgress, onText: append)
                } catch GuiguiFailure.http(409, "profile_changed", _) {
                    try Task.checkCancellation()
                    guard activeTurn == run else { return }
                    streaming.reset()
                    thinkingProgress = GuiguiThinkingProgress(phase: .understanding)
                    reply = try await postTurn(attempt, conversation: conversation.id, token: token, onProgress: updateProgress, onText: append)
                }
                guard activeTurn == run, session?.token == token else { return }
                messages.removeAll { $0.id == attempt.id || $0.id == reply.user_message.id || $0.id == reply.message.id }
                messages.append(reply.user_message); messages.append(reply.message)
                if shapeCandidate == attempt.shape, let shape = attempt.shape, shape.mode == "explicit" {
                    // The server resolves follow-ups from the prior answer, even after a clock change.
                    if shape.isRipple { shapeCandidate = nil }
                    else { shapeCandidate?.mode = "implicit" }
                }
                if attempt.suppressShape { shapeRemoved = false }
                streaming.reset()
                self.attempt = nil
            } catch {
                guard activeTurn == run, let text = scoped(error, token: token) else { return }
                streaming.flush()
                failedDraft = content; turnIssue = text
            }
        }
        sendTask = task
        await task.value
    }

    func stopAnswer() {
        guard sending, let attempt else { return }
        activeTurn = nil
        sendTask?.cancel(); sendTask = nil
        streaming.flush()
        thinkingProgress = nil; sending = false; failedDraft = attempt.content; turnIssue = "已停止生成"
    }

    private func conversationForTurn(content: String, target: UUID, token: String) async throws -> GuiguiConversation {
        if let thread { return thread }
        let creation: Task<GuiguiConversation, Error>
        if let pending = conversationCreation, pending.selection == target {
            creation = pending.task
        } else {
            creation = Task {
                try await GuiguiAPI.request(GuiguiAPI.NewChat.self, "POST", ["conversations"], token: token,
                                           body: ["title": String(content.prefix(36))]).conversation
            }
            conversationCreation = (target, creation)
        }
        defer { if conversationCreation?.selection == target { conversationCreation = nil } }
        let created = try await creation.value
        guard selection == target, session?.token == token else { throw CancellationError() }
        thread = created
        return created
    }

    private static func observationContext(for chart: GuiguiChart) -> [String: String] {
        ["timezone": chart.observationZone, "valid_until": ISO8601DateFormatter().string(from: chart.validUntil)]
    }

    private func postTurn(_ turn: Turn, conversation: String, token: String,
                          onProgress: @escaping @MainActor (GuiguiThinkingProgress) -> Void,
                          onText: @escaping @MainActor (String) -> Void) async throws -> GuiguiAPI.Answer {
        while true {
            // Refresh even previously empty profiles: the account can be edited on another device.
            try Task.checkCancellation()
            let shape = turn.shape
            var body: [String: Any] = ["content": turn.content, "client_id": turn.id]
            if let image = turn.image { body["image_jpeg"] = image.base64EncodedString() }
            if turn.suppressShape { body["shape_context"] = NSNull() }
            let snapshot: GuiguiAPI.ProfileResponse
            do { snapshot = try await syncProfile(token: token) }
            catch is CancellationError { throw CancellationError() }
            catch let GuiguiFailure.http(status, code, message) where status == 401 || status == 403 {
                throw GuiguiFailure.http(status, code, message)
            } catch {
                // Send without derived data if an auxiliary profile read failed. The server
                // still checks authentication and reads the current account profile itself.
                try Task.checkCancellation()
                guard session?.token == token else { throw CancellationError() }
                if shape?.mode == "explicit" { throw GuiguiFailure.local("暂时无法核对引用的生辰资料，请重试。") }
                return try await GuiguiAPI.streamAnswer(conversation: conversation, token: token,
                                                        body: body, onProgress: onProgress, onText: onText)
            }
            if let revision = snapshot.profile_revision { body["profile_revision"] = revision }
            if let shape, shape.profile_revision == snapshot.profile_revision, accepts(shape) {
                body["shape_context"] = try GuiguiAPI.json(shape)
            } else if shape?.mode == "explicit" {
                throw GuiguiFailure.local("生辰资料已更改，请重新查看后再提问。")
            }
            if let profile = snapshot.profile, profile.isComplete,
               let fresh = try? await calculate(profile), fresh.validUntil > Date(),
               fresh.observationZone == TimeZone.current.identifier {
                // A missing derived chart still allows ordinary conversation. The server owns
                // personalized routing and can explain precisely what information is available.
                body["observation_context"] = Self.observationContext(for: fresh)
                if let input = fresh.analysisInput { body["analysis_input"] = input }
            }
            try Task.checkCancellation()
            guard session?.token == token else { throw CancellationError() }
            if profileOperation != nil || profile != snapshot.profile || profileRevision != snapshot.profile_revision { continue }
            if canReadBirth, fortuneNatalDay != nil, snapshot.profile_revision != nil, let dailyFortune, fortuneUntil > Date(),
               dailyFortune.timezone == TimeZone.current.identifier {
                body["daily_fortune"] = try GuiguiAPI.json(dailyFortune)
            }
            return try await GuiguiAPI.streamAnswer(conversation: conversation, token: token, body: body, onProgress: onProgress, onText: onText)
        }
    }

}
