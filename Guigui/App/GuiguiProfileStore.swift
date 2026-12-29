import Foundation
import Combine

extension GuiguiStore {
    var profile: GuiguiProfile? { birth.profile }
    var profileRevision: String? { birth.profileRevision }
    var profileLoadIssue: String? { birth.profileLoadIssue }
    var chart: GuiguiChart? { birth.chart }
    var birthDetails: GuiguiBirthDetails? { birth.birthDetails }
    var birthDetailsIssue: String? { birth.birthDetailsIssue }
    var analysis: GuiguiAnalysis? { birth.analysis }
    var analysisBusy: Bool { birth.analysisBusy }
    var analysisError: String? { birth.analysisError }
    var dailyFortune: GuiguiDailyFortune? { birth.dailyFortune }
    var guideCompleted: Bool? { birth.guideCompleted }
    var canReadBirth: Bool { profileLoaded && profile?.isComplete == true }
    var canDisplayChart: Bool { profileLoaded && profile?.canDisplayChart == true }
    var needsBirthInfo: String {
        guard let profile else { return "填写生辰资料后可查看个人命盘、命的形状和喜用。" }
        return profile.incompleteNotice
    }

    func loadProfile() async { await birth.loadProfile(store: self) }
    func saveProfile(_ profile: GuiguiProfile) async throws { try await birth.saveProfile(profile, store: self) }
    func loadBirthDetails() async { await birth.loadBirthDetails(store: self) }
    func finishGuide() async throws { try await birth.finishGuide(store: self) }
    func refreshAnalysis(using prepared: GuiguiChart? = nil) async {
        await birth.refreshAnalysis(store: self, using: prepared)
    }
}

@MainActor
final class GuiguiProfileStore: ObservableObject {
    private let rippleSchedule = RippleScheduleSync()
    private let calendarQueue = DispatchQueue(label: "guigui.compute.calendar", qos: .userInitiated)
    @Published private(set) var profile: GuiguiProfile?
    @Published private(set) var spirit = GuiguiSpiritIdentity()
    @Published private(set) var chart: GuiguiChart?
    @Published private(set) var dailyFortune: GuiguiDailyFortune?
    private var fortuneTask: Task<Void, Never>?
    private var fortuneUntil = Date.distantPast
    private var fortuneNatalDay: String?
    @Published private(set) var birthDetails: GuiguiBirthDetails?
    @Published private(set) var birthDetailsIssue: String?
    @Published private(set) var analysis: GuiguiAnalysis?
    @Published private(set) var analysisBusy = false
    @Published private(set) var profileLoadIssue: String?
    @Published private(set) var guideCompleted: Bool?
    @Published private(set) var analysisError: String?
    private var refreshTask: Task<Void, Never>?
    private var analysisID = UUID()
    private var profileOperation: (id: UUID, task: Task<GuiguiAPI.ProfileResponse, Error>)?
    @Published private(set) var profileRevision: String?

    func clearSchedule() { rippleSchedule.clear() }

    func clear() {
        rippleSchedule.clear()
        refreshTask?.cancel(); profileOperation?.task.cancel()
        fortuneTask?.cancel(); dailyFortune = nil; fortuneNatalDay = nil
        profileOperation = nil; profileRevision = nil; guideCompleted = nil
        analysisID = UUID()
        birthDetails = nil; birthDetailsIssue = nil
        profile = nil; chart = nil; analysis = nil; profileLoadIssue = nil
        spirit = GuiguiSpiritIdentity()
        analysisBusy = false; analysisError = nil
    }

    func onForeground(loaded: Bool) {
        if loaded { refreshDailyFortune(natalDay: fortuneNatalDay) }
        if let chart, chart.validUntil <= Date() || chart.observationZone != TimeZone.current.identifier {
            refreshTask?.cancel(); analysisID = UUID()
            self.chart = nil; analysis = nil; analysisBusy = false
        }
    }

    func finishGuide(store: GuiguiStore) async throws {
        guard guideCompleted != true, let token = store.session?.token else { return }
        do {
            let reply = try await GuiguiAPI.request(GuiguiAPI.GuideResponse.self, "PUT", ["guide"],
                                                    token: token, body: ["guide_completed": true])
            guard store.session?.token == token else { return }
            guard reply.guide_completed else { throw GuiguiFailure.local("指引进度尚未保存。") }
            guideCompleted = true
        } catch {
            _ = store.scoped(error, token: token)
            throw error
        }
    }

    func loadProfile(store: GuiguiStore) async {
        guard let token = store.session?.token else { return }
        do { _ = try await syncProfile(store: store, token: token) }
        catch {
            if let message = store.scoped(error, token: token) {
                if store.profileLoaded { store.error = message }
                else {
                    profileLoadIssue = message
                    refreshDailyFortune(natalDay: nil)
                }
            }
        }
    }

    /// A pair of saved people can be ready before the signed-in user's own profile.
    /// Wait only for work already started by this session, without issuing a read.
    func waitForPendingProfile() async {
        _ = await profileOperation?.task.result
    }

    /// A read joins an in-flight read/save for this session. Saves queue in caller order,
    /// so an earlier GET cannot overwrite a later authenticated PUT.
    func syncProfile(store: GuiguiStore, token: String, saving draft: GuiguiProfile? = nil) async throws -> GuiguiAPI.ProfileResponse {
        guard store.session?.token == token else { throw CancellationError() }
        let previous = profileOperation?.task
        if draft == nil, let previous { return try await previous.value }
        let id = UUID()
        let task = Task { @MainActor () throws -> GuiguiAPI.ProfileResponse in
            defer { if profileOperation?.id == id { profileOperation = nil } }
            if let previous { _ = await previous.result }
            try Task.checkCancellation()
            guard store.session?.token == token else { throw CancellationError() }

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
                guard store.session?.token == token else { throw CancellationError() }
                var fields = try GuiguiAPI.json(p)
                if p.birth_longitude == nil { fields["birth_longitude"] = NSNull() }
                response = try await GuiguiAPI.request(GuiguiAPI.ProfileResponse.self, "PUT", ["profile"], token: token,
                                                       body: ["profile": fields])
                guard response.profile != nil else { throw GuiguiFailure.local("服务器未确认保存出生资料。") }
                if response.profile != p { prepared = nil }
            } else {
                response = try await GuiguiAPI.request(GuiguiAPI.ProfileResponse.self, "GET", ["profile"], token: token)
            }
            if prepared == nil, profile != response.profile || spirit.natalDay == nil {
                prepared = await spiritChart(for: response.profile)
            }
            try Task.checkCancellation()
            guard store.session?.token == token else { throw CancellationError() }
            apply(response, prepared: prepared, store: store, token: token)
            return response
        }
        profileOperation = (id, task)
        return try await task.value
    }

    private func apply(_ response: GuiguiAPI.ProfileResponse, prepared: GuiguiChart?, store: GuiguiStore, token: String) {
        let changed = !store.profileLoaded || profile != response.profile
        if changed || profileRevision != response.profile_revision { store.chat.resetShapes() }
        if changed { birthDetails = nil; birthDetailsIssue = nil }
        if changed || prepared != nil { spirit.natalDay = prepared?.day }
        profile = response.profile
        profileRevision = response.profile_revision
        store.profileDidLoad()
        rippleSchedule.update(profile: profile, deadline: store.session?.deadline)
        profileLoadIssue = nil
        if let completed = response.guide_completed, guideCompleted != true { guideCompleted = completed }
        if changed {
            fortuneTask?.cancel()
            dailyFortune = nil
            fortuneNatalDay = nil
        }
        let expired = chart.map { $0.validUntil <= Date() || $0.observationZone != TimeZone.current.identifier } ?? !analysisBusy
        if changed || (store.canDisplayChart && expired) {
            // Invalidate the old display before handing the synchronized profile to a sender.
            refreshTask?.cancel(); analysisID = UUID()
            chart = nil; analysis = nil; analysisError = nil; analysisBusy = store.canDisplayChart
            guard store.canDisplayChart else {
                refreshDailyFortune(natalDay: nil)
                return
            }
            let current = analysisID
            Task {
                guard store.session?.token == token, analysisID == current else { return }
                await refreshAnalysis(store: store, using: prepared)
            }
        }
    }

    func loadBirthDetails(store: GuiguiStore) async {
        if !store.profileLoaded { await loadProfile(store: store) }
        guard store.canDisplayChart, let snapshot = profile, let token = store.session?.token, !Task.isCancelled else { return }
        birthDetailsIssue = nil
        do {
            let computed: GuiguiBirthDetails = try await withCheckedThrowingContinuation { continuation in
                calendarQueue.async {
                    continuation.resume(with: Result { try CalendarEngine.birthDetails(snapshot) })
                }
            }
            guard !Task.isCancelled, store.session?.token == token, profile == snapshot else { return }
            birthDetails = computed
        } catch {
            guard !Task.isCancelled, store.session?.token == token, profile == snapshot else { return }
            birthDetails = nil
            birthDetailsIssue = error.localizedDescription
        }
    }

    // Use only the authenticated birthday. Stored pillars can predate an edit.
    // The day follows the local civil clock, even when place or hour is missing.
    func spiritChart(for profile: GuiguiProfile?) async -> GuiguiChart? {
        guard var p = profile, p.date_known != false else { return nil }
        if p.birth_timezone?.isEmpty != false { p.birth_timezone = "Asia/Shanghai" }
        return try? await calculate(p)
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

    func saveProfile(_ profile: GuiguiProfile, store: GuiguiStore) async throws {
        guard let token = store.session?.token else { throw GuiguiFailure.local("请先登录。") }
        do {
            _ = try await syncProfile(store: store, token: token, saving: profile)
        } catch {
            if store.session?.token == token, let calendar = error as? BirthCalendarError { throw calendar }
            if let text = store.scoped(error, token: token) { throw GuiguiFailure.local(text) }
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

    func refreshAnalysis(store: GuiguiStore, using prepared: GuiguiChart? = nil) async {
        refreshTask?.cancel()
        let id = UUID(); analysisID = id
        chart = nil; analysis = nil; analysisError = nil; analysisBusy = false
        guard store.canDisplayChart, let token = store.session?.token, let profile else { return }
        analysisBusy = true
        do {
            let updated: GuiguiChart
            if let prepared, prepared.validUntil > Date(), prepared.observationZone == TimeZone.current.identifier {
                updated = prepared
            } else { updated = try await calculate(profile) }
            guard analysisID == id, store.session?.token == token else { return }
            chart = updated
            refreshDailyFortune(natalDay: updated.day)
            let delay = updated.validUntil.timeIntervalSinceNow
            if delay > 0 {
                refreshTask = Task { [weak self, weak store] in
                    try? await Task.sleep(for: .seconds(max(1, delay)))
                    guard !Task.isCancelled, let store else { return }
                    self?.refreshTask = nil
                    await self?.refreshAnalysis(store: store)
                }
            }
            guard store.canReadBirth, let input = updated.analysisInput else { analysisBusy = false; return }
            var body: [String: Any] = ["analysis_input": input, "hour_known": profile.hour_known]
            body["observation_context"] = Self.observationContext(for: updated)
            let r = try await GuiguiAPI.request(GuiguiAnalysis.self, "POST", ["analysis"], token: token, body: body)
            guard store.session?.token == token, analysisID == id else { return }
            analysis = r
        } catch {
            if analysisID == id, let text = store.scoped(error, token: token) {
                if chart == nil { refreshDailyFortune(natalDay: nil) }
                analysisError = text
            }
        }
        if analysisID == id { analysisBusy = false }
    }

    private static func observationContext(for chart: GuiguiChart) -> [String: String] {
        ["timezone": chart.observationZone, "valid_until": ISO8601DateFormatter().string(from: chart.validUntil)]
    }

    /// Return nil if a newer read or save took precedence while computing the chart.
    func messageContext(_ snapshot: GuiguiAPI.ProfileResponse) async throws -> [String: Any]? {
        var body: [String: Any] = [:]
        if let revision = snapshot.profile_revision { body["profile_revision"] = revision }
        if let profile = snapshot.profile, profile.isComplete,
           let fresh = try? await calculate(profile), fresh.validUntil > Date(),
           fresh.observationZone == TimeZone.current.identifier {
            body["observation_context"] = Self.observationContext(for: fresh)
            if let input = fresh.analysisInput { body["analysis_input"] = input }
        }
        try Task.checkCancellation()
        guard profileOperation == nil, profile == snapshot.profile, profileRevision == snapshot.profile_revision else { return nil }
        if profile?.isComplete == true, fortuneNatalDay != nil, snapshot.profile_revision != nil,
           let dailyFortune, fortuneUntil > Date(), dailyFortune.timezone == TimeZone.current.identifier {
            body["daily_fortune"] = try GuiguiAPI.json(dailyFortune)
        }
        return body
    }
}
