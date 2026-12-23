import Foundation
import Combine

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

extension GuiguiStore {
    var history: [GuiguiConversation] { chat.history }
    var thread: GuiguiConversation? { chat.thread }
    var messages: [GuiguiMessage] { chat.messages }
    var chatStarted: Bool { chat.chatStarted }
    var sending: Bool { chat.sending }
    var thinkingProgress: GuiguiThinkingProgress? { chat.thinkingProgress }
    var loadingMessages: Bool { chat.loadingMessages }
    var failedDraft: String? { chat.failedDraft }
    var turnIssue: String? { chat.turnIssue }
    var streaming: GuiguiStreamingText { chat.streaming }
    var selection: UUID { chat.selection }
    var shapeCandidate: GuiguiShapeContext? { chat.shapeCandidate }
    var canEditFailed: Bool { chat.canEditFailed }

    var draft: String {
        get { chat.draft }
        set { chat.draft = newValue }
    }

    var draftImages: [Data] {
        get { chat.draftImages }
        set { chat.draftImages = newValue }
    }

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
        chat.rememberShape(context, explicit: explicit)
    }

    func removeShape() { chat.removeShape() }
    func loadHistory() async { await chat.loadHistory(store: self) }
    func searchMemory(_ query: String) async throws -> [GuiguiMemoryItem] {
        try await chat.searchMemory(query, store: self)
    }
    func deleteMemory(_ conversation: GuiguiConversation) async throws {
        try await chat.deleteMemory(conversation, store: self)
    }
    func startNew() { chat.startNew() }
    func open(_ conversation: GuiguiConversation) async { await chat.open(conversation, store: self) }
    func editFailed() { chat.editFailed(store: self) }
    func send(retrying: Bool = false, question: String? = nil, reference: GuiguiShapeContext? = nil) async {
        await chat.send(store: self, retrying: retrying, question: question, reference: reference)
    }
    func stopAnswer() { chat.stopAnswer(token: session?.token) }
}

@MainActor
final class GuiguiChatStore: ObservableObject {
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
    private(set) var startedAt = Date()
    @Published private var inBackground = false
    private var crossedBackground = false
    // Accept the first mode from this send only. A reader's choice wins over later chunks and replays.
    @Published private(set) var displayMode = GuiguiAnswerMode.renli
    private var followsAnswerMode = false

    func show(_ mode: GuiguiAnswerMode) {
        followsAnswerMode = false
        if displayMode != mode { displayMode = mode }
    }

    func keepReading() { followsAnswerMode = false }

    private func follow(_ mode: GuiguiAnswerMode?) {
        if followsAnswerMode, let mode { show(mode) }
    }

    private var activeTurn: UUID?
    private var sendTask: Task<Void, Never>?
    private var conversationCreation: (selection: UUID, task: Task<GuiguiConversation, Error>)?
    @Published var draft = "" {
        didSet { if draft != oldValue { isShapePrefill = false } }
    }
    @Published var draftImages: [Data] = []
    private var isShapePrefill = false
    private(set) var selection = UUID()

    @MainActor
    private final class Turn {
        let id = UUID().uuidString
        let text: String
        let images: [Data]
        let shape: GuiguiShapeContext?
        let suppressShape: Bool
        let wasPrefilled: Bool
        let city: GuiguiCurrentCity?
        private(set) var sent = false
        var cancellation: Task<Void, Never>?
        // Reselecting even an identical chart is a new choice for the next draft.
        var referenceChanged = false
        private(set) var attached: GuiguiShapeContext?

        init(text: String, images: [Data], shape: GuiguiShapeContext?, suppressShape: Bool, wasPrefilled: Bool, city: GuiguiCurrentCity?) {
            self.text = text
            self.images = images
            self.shape = shape
            self.suppressShape = suppressShape
            self.wasPrefilled = wasPrefilled
            self.city = city
        }

        var content: String {
            if !text.isEmpty { return text }
            return images.count > 1 ? "请帮我看看这些图片。" : "请帮我看看这张图片。"
        }

        // The server checks the original content, ordered images and reference for every client_id.
        // Freeze the actual wire fields only once the request is ready to send.
        func addMessage(to body: inout [String: Any], verifiedShape: GuiguiShapeContext?) throws {
            body["client_id"] = id
            body["continue_in_background"] = true
            body["content"] = content
            if let city { body["current_city"] = try GuiguiAPI.json(city) }
            if images.count == 1 {
                body["image_jpeg"] = images[0].base64EncodedString()
            } else if !images.isEmpty {
                body["image_jpegs"] = images.map { $0.base64EncodedString() }
            }
            if !sent { attached = verifiedShape }
            if let attached { body["shape_context"] = try GuiguiAPI.json(attached) }
            else if suppressShape { body["shape_context"] = NSNull() }
            sent = true
        }

        var needsVerifiedShape: Bool { shape?.mode == "explicit" || attached != nil }
    }

    private var attempt: Turn?
    var pendingReference: GuiguiShapeContext? {
        guard sending || failedDraft != nil, let attempt, messages.last?.id == attempt.id else { return nil }
        // Once posted, even a missing attachment is frozen for retries.
        return attempt.sent ? attempt.attached : attempt.shape
    }

    @Published private(set) var shapeCandidate: GuiguiShapeContext?
    private var shapeRemoved = false
    private var rememberedShapes: [String: (value: GuiguiShapeContext?, removed: Bool, lastMessage: String?)] = [:]

    func clear() {
        show(.renli)
        sendTask?.cancel(); sendTask = nil; activeTurn = nil
        conversationCreation?.task.cancel(); conversationCreation = nil
        turnIssue = nil; thinkingProgress = nil; streaming.reset()
        selection = UUID()
        resetShapes()
        history = []; thread = nil; messages = []; chatStarted = false; sending = false; loadingMessages = false
        draft = ""; draftImages = []; attempt = nil; failedDraft = nil
    }

    fileprivate func rememberShape(_ context: GuiguiShapeContext, explicit: Bool) {
        attempt?.referenceChanged = true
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
        attempt?.referenceChanged = true
        if isShapePrefill { draft = "" }
        shapeCandidate = nil; shapeRemoved = true
    }

    private func leaveShapeThread() {
        if let thread { rememberedShapes[thread.id] = (shapeCandidate?.isRipple == true ? nil : shapeCandidate, shapeRemoved, messages.last?.id) }
        shapeCandidate = nil; shapeRemoved = false
    }

    func resetShapes() {
        rememberedShapes.removeAll()
        if isShapePrefill { draft = "" }
        shapeCandidate = nil; shapeRemoved = false
    }

    func loadHistory(store: GuiguiStore) async {
        guard let token = store.session?.token else { return }
        do {
            let reply = try await GuiguiAPI.request(GuiguiAPI.History.self, "GET", ["conversations"], token: token)
            if store.session?.token == token { history = reply.conversations }
        } catch {
            if let text = store.scoped(error, token: token) { store.error = text }
        }
    }

    func searchMemory(_ query: String, store: GuiguiStore) async throws -> [GuiguiMemoryItem] {
        guard let token = store.session?.token else { throw CancellationError() }
        do {
            let r = try await GuiguiAPI.request(GuiguiAPI.SearchResults.self, "GET", ["memory", "search"], token: token,
                                                queryItems: [URLQueryItem(name: "q", value: query)])
            try Task.checkCancellation()
            guard store.session?.token == token else { throw CancellationError() }
            return r.messages
        } catch {
            if let text = store.scoped(error, token: token) { throw GuiguiFailure.local(text) }
            throw CancellationError()
        }
    }

    func deleteMemory(_ conversation: GuiguiConversation, store: GuiguiStore) async throws {
        guard let token = store.session?.token else { throw CancellationError() }
        guard !(sending && thread?.id == conversation.id) else { throw GuiguiFailure.local("请等本次回答完成。") }
        do {
            _ = try await GuiguiAPI.request(GuiguiAPI.OK.self, "DELETE", ["conversations", conversation.id], token: token)
            guard store.session?.token == token else { throw CancellationError() }
            history.removeAll { $0.id == conversation.id }
            if thread?.id == conversation.id { startNew() }
            rememberedShapes.removeValue(forKey: conversation.id)
            // The source of the invitation or greeting may have been deleted.
            store.impressions.clear()
        } catch {
            if let text = store.scoped(error, token: token) { throw GuiguiFailure.local(text) }
            throw CancellationError()
        }
    }

    func startNew() {
        guard !sending else { return }
        leaveShapeThread()
        selection = UUID(); thread = nil; messages = []; chatStarted = false; draft = ""; draftImages = []
        failedDraft = nil; attempt = nil; loadingMessages = false; turnIssue = nil; streaming.reset()
    }

    private func historyReference(store: GuiguiStore) -> GuiguiShapeContext? {
        guard let last = messages.last(where: { $0.role == "user" && $0.hasShapeField }),
              var reference = last.shape_context, !reference.isRipple, store.accepts(reference) else { return nil }
        reference.mode = "implicit"
        return reference
    }

    private var canResume: Bool {
        displayMode == .renli && !chatStarted && draft.isEmpty && draftImages.isEmpty && shapeCandidate?.mode != "explicit"
    }

    func resume(_ id: String, store: GuiguiStore) async {
        guard canResume, !loadingMessages, store.impressions.preview?.resumeID == id else { return }
        let conversation = history.first { $0.id == id }
            ?? GuiguiConversation(id: id, title: "", created_at: "", updated_at: "")
        await open(conversation, store: store, resuming: true)
    }

    func open(_ conversation: GuiguiConversation, store: GuiguiStore, resuming: Bool = false) async {
        guard let token = store.session?.token, !sending else { return }
        let current = thread?.id == conversation.id
        if current && attempt == nil && thread?.updated_at == conversation.updated_at { return }
        // Selecting the same conversation refreshes history in place, preserving both reading positions.
        let target = current ? selection : UUID()
        if !current { selection = target }
        loadingMessages = true
        defer { if selection == target { loadingMessages = false } }
        do {
            let result = try await GuiguiAPI.request(GuiguiAPI.Messages.self, "GET", ["conversations", conversation.id, "messages"], token: token)
            guard selection == target, store.session?.token == token else { return }
            // A user can start typing or switch modes during a slow read from the home screen.
            if resuming && !canResume { return }
            if current {
                let changed = attempt?.referenceChanged == true
                if let attempt {
                    // A matched answer is durable. A partial or unrelated turn must leave retry intact.
                    guard result.messages.contains(where: { $0.role == "assistant" && $0.clientID == attempt.id }) else { return }
                    finish(attempt)
                }
                thread = conversation
                if messages.last?.id != result.messages.last?.id {
                    messages = result.messages
                    // An unsent manual selection or removal belongs to the next draft.
                    if !changed && shapeCandidate?.mode != "explicit" && !shapeRemoved {
                        shapeCandidate = historyReference(store: store)
                    }
                }
                return
            }
            leaveShapeThread()
            thread = conversation; messages = result.messages; chatStarted = true
            if let prior = rememberedShapes[conversation.id], prior.lastMessage == result.messages.last?.id {
                shapeCandidate = prior.value; shapeRemoved = prior.removed
            } else {
                shapeCandidate = historyReference(store: store)
            }
            draft = ""; draftImages = []; failedDraft = nil; attempt = nil; turnIssue = nil; streaming.reset()
        } catch {
            if selection == target, let text = store.scoped(error, token: token) {
                if resuming, case GuiguiFailure.http(404, _, _) = error { store.impressions.clear() }
                store.error = text
            }
        }
    }

    var canEditFailed: Bool {
        failedDraft != nil && attempt != nil && !sending && !loadingMessages && draft.isEmpty && draftImages.isEmpty
    }

    func editFailed(store: GuiguiStore) {
        guard canEditFailed, let attempt else { return }
        messages.removeAll { $0.id == attempt.id }
        draft = attempt.text; draftImages = attempt.images; failedDraft = nil
        shapeCandidate = attempt.shape.flatMap { store.accepts($0) ? $0 : nil }
        isShapePrefill = attempt.wasPrefilled && shapeCandidate != nil
        shapeRemoved = attempt.suppressShape
        self.attempt = nil; turnIssue = nil; streaming.reset()
    }

    func setBackground(_ background: Bool) {
        if background && sending { crossedBackground = true }
        inBackground = background
    }

    func send(store: GuiguiStore, retrying: Bool = false, question: String? = nil,
              reference: GuiguiShapeContext? = nil) async {
        guard let token = store.session?.token, !sending, !loadingMessages else { return }
        if retrying {
            guard failedDraft != nil else { return }
        } else {
            let text = (question ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
            let images = question == nil ? draftImages : []
            guard !text.isEmpty || !images.isEmpty else { return }
            guard images.count <= GuiguiMessage.maxImages else {
                store.error = "每次最多发送 \(GuiguiMessage.maxImages) 张图片。"
                return
            }
            if images.contains(where: { $0.count > GuiguiMessage.maxImageBytes }) {
                store.error = "图片过大，请选择 2 MB 以内的图片。"
                return
            }
            let shape = question == nil ? shapeCandidate.flatMap { store.accepts($0) ? $0 : nil } : reference
            // An explicit question about an older card supersedes the last implicit chart.
            if reference != nil && shapeCandidate?.mode == "implicit" { shapeCandidate = nil }
            let skipShape = !images.isEmpty && shape?.mode != "explicit"
            if failedDraft != nil, let previous = attempt {
                messages.removeAll { $0.id == previous.id }
            }
            attempt = Turn(text: text, images: images, shape: skipShape ? nil : shape,
                           suppressShape: skipShape || (question == nil && shapeRemoved),
                           wasPrefilled: question == nil && isShapePrefill,
                           city: store.session.flatMap { GuiguiCurrentCity.saved(for: $0.username) })
            GuiguiUsage.shared.record("chat.send")
        }
        guard let attempt else { return }
        let content = attempt.content
        let target = selection
        let run = UUID()
        startedAt = Date()
        crossedBackground = inBackground
        thinkingProgress = GuiguiThinkingProgress(phase: .understanding)
        followsAnswerMode = true
        activeTurn = run; sending = true; chatStarted = true; failedDraft = nil; turnIssue = nil
        streaming.reset()
        if !retrying && question == nil { draft = ""; draftImages = [] }
        messages.removeAll { $0.id == attempt.id }
        messages.append(GuiguiMessage(pending: attempt.id, content: content, localImages: attempt.images))
        let task = Task {
            defer {
                if activeTurn == run { thinkingProgress = nil; sending = false; activeTurn = nil; sendTask = nil }
            }
            do {
                // An immediate manual retry must not race the cancel for the same client_id.
                await attempt.cancellation?.value
                try Task.checkCancellation()
                let updateProgress: @MainActor (GuiguiThinkingProgress) -> Void = { [weak self] next in
                    guard let self, self.activeTurn == run, let current = self.thinkingProgress, current != next else { return }
                    self.follow(next.answer_mode.flatMap(GuiguiAnswerMode.init))
                    self.thinkingProgress = next
                }
                var replacePartial = false
                let append: @MainActor (String, GuiguiAnswerMode?) -> Void = { [weak self] text, mode in
                    guard let self, self.activeTurn == run else { return }
                    self.follow(mode)
                    if replacePartial {
                        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                        self.streaming.reset()
                        replacePartial = false
                    }
                    self.streaming.append(text)
                    if self.thinkingProgress != nil, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.streaming.flush()
                        self.thinkingProgress = nil
                    }
                }
                let reply: GuiguiAPI.Answer
                var refreshed = false
                var replaying = retrying
                var busyUntil = ContinuousClock.now + .seconds(210)
                var delay = 1
                while true {
                    if inBackground, replaying {
                        for await background in $inBackground.values where !background { break }
                        busyUntil = .now + .seconds(210)
                    }
                    try Task.checkCancellation()
                    guard activeTurn == run, store.session?.token == token else { return }
                    do {
                        let conversation = try await conversationForTurn(store: store, content: content, target: target, token: token)
                        reply = try await postTurn(attempt, store: store, conversation: conversation.id, token: token,
                                                   onProgress: updateProgress, onText: append)
                        break
                    } catch GuiguiFailure.http(409, "profile_changed", _) where activeTurn == run && !refreshed {
                        refreshed = true
                        streaming.reset()
                        thinkingProgress = GuiguiThinkingProgress(phase: .understanding)
                    } catch GuiguiFailure.interrupted where activeTurn == run && crossedBackground {
                        // EOF may arrive before suspension or only after iOS resumes the app.
                        streaming.flush()
                        replacePartial = true
                        thinkingProgress = GuiguiThinkingProgress(phase: .reconnecting)
                        crossedBackground = false
                        replaying = true
                        busyUntil = .now + .seconds(210)
                        delay = 1
                    } catch GuiguiFailure.http(409, "conversation_busy", _) where replaying && .now < busyUntil {
                        guard activeTurn == run else { return }
                        thinkingProgress = GuiguiThinkingProgress(phase: .reconnecting)
                        try await Task.sleep(for: .seconds(delay))
                        delay = min(delay * 2, 5)
                    }
                }
                guard activeTurn == run, store.session?.token == token else { return }
                follow(reply.message.answerMode)
                messages.removeAll { $0.id == attempt.id || $0.id == reply.user_message.id || $0.id == reply.message.id }
                messages.append(reply.user_message); messages.append(reply.message)
                finish(attempt)
            } catch {
                guard activeTurn == run, let text = store.scoped(error, token: token) else { return }
                streaming.flush()
                failedDraft = content; turnIssue = text
            }
        }
        sendTask = task
        await task.value
    }

    private func finish(_ turn: Turn) {
        if !turn.referenceChanged {
            if shapeCandidate == turn.shape, let shape = turn.shape, shape.mode == "explicit" {
                // The server resolves follow-ups from the prior answer, even after a clock change.
                if shape.isRipple { shapeCandidate = nil }
                else { shapeCandidate?.mode = "implicit" }
            }
            if turn.suppressShape { shapeRemoved = false }
        }
        streaming.reset()
        attempt = nil; failedDraft = nil; turnIssue = nil
    }

    func stopAnswer(token: String?) {
        guard sending, let attempt else { return }
        activeTurn = nil
        sendTask?.cancel(); sendTask = nil
        streaming.flush()
        thinkingProgress = nil; sending = false; failedDraft = attempt.content
        guard attempt.sent, let conversation = thread?.id, let token else {
            turnIssue = "已停止生成"
            return
        }
        turnIssue = "已停止接收，正在确认取消结果。"
        let client = attempt.id
        let target = selection
        attempt.cancellation = Task { [weak self] in
            let cancelled = try? await GuiguiAPI.cancelAnswer(conversation: conversation, client: client, token: token)
            guard let self, self.selection == target, self.attempt?.id == client, !self.sending else { return }
            // A missed cancellation can race with completion. Only a manual retry may regenerate.
            switch cancelled {
            case true?: self.turnIssue = "已停止生成"
            case false?: self.turnIssue = "已停止接收，回答可能已完成，可在历史中查看"
            case nil: self.turnIssue = "已停止接收，未能确认服务端已停止。"
            }
        }
    }

    private func conversationForTurn(store: GuiguiStore, content: String, target: UUID, token: String) async throws -> GuiguiConversation {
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
        guard selection == target, store.session?.token == token else { throw CancellationError() }
        thread = created
        return created
    }

    private func postTurn(_ turn: Turn, store: GuiguiStore, conversation: String, token: String,
                          onProgress: @escaping @MainActor (GuiguiThinkingProgress) -> Void,
                          onText: @escaping @MainActor (String, GuiguiAnswerMode?) -> Void) async throws -> GuiguiAPI.Answer {
        while true {
            // Refresh even previously empty profiles: the account can be edited on another device.
            try Task.checkCancellation()
            var body: [String: Any] = [:]
            var verifiedShape: GuiguiShapeContext?
            let snapshot: GuiguiAPI.ProfileResponse?
            do { snapshot = try await store.birth.syncProfile(store: store, token: token) }
            catch is CancellationError { throw CancellationError() }
            catch let GuiguiFailure.http(status, code, message) where status == 401 || status == 403 {
                throw GuiguiFailure.http(status, code, message)
            } catch {
                // Without a fresh profile an implicit retry may reuse its original attachment.
                // Explicit references must always be checked before posting.
                if turn.shape?.mode == "explicit" {
                    if case GuiguiFailure.interrupted = error { throw error }
                    throw GuiguiFailure.local("暂时无法核对引用的生辰资料，请重试。")
                }
                snapshot = nil
            }
            if let snapshot {
                guard let context = try await store.birth.messageContext(snapshot) else { continue }
                body = context
            }
            try Task.checkCancellation()
            guard store.session?.token == token else { throw CancellationError() }
            if let shape = turn.shape {
                if store.accepts(shape) {
                    if snapshot?.profile_revision == shape.profile_revision { verifiedShape = shape }
                } else if turn.needsVerifiedShape {
                    throw GuiguiFailure.local("生辰资料已更改，请重新查看后再提问。")
                }
            }
            try turn.addMessage(to: &body, verifiedShape: verifiedShape)
            return try await GuiguiAPI.streamAnswer(conversation: conversation, token: token, body: body, onProgress: onProgress, onText: onText)
        }
    }

}
