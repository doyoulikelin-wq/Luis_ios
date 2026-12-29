import Foundation
import Combine

/// Publish the first model fragment immediately, then coalesce bursts into readable UI updates.
@MainActor
final class GuiguiStreamingText: ObservableObject {
    @Published private(set) var text = ""
    var renliSummary: String { GuiguiRenliSummary.extract(text) }
    private var pending = ""
    private var flushTask: Task<Void, Never>?

    func append(_ fragment: String) {
        guard !fragment.isEmpty else { return }
        if text.isEmpty {
            // A thinking placeholder can precede the answer. Keep real deltas verbatim.
            guard !fragment.allSatisfy(\.isWhitespace) else { return }
            text = fragment
            return
        }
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
    @Published private var historyRequest: UUID?
    var loadingMessages: Bool { historyRequest != nil }
    @Published private(set) var failedDraft: String?
    @Published private(set) var turnIssue: String?
    let streaming = GuiguiStreamingText()
    private(set) var startedAt = Date()
    @Published private var inBackground = false
    private var crossedBackground = false
    @Published private(set) var displayMode = GuiguiAnswerMode.renli
    @Published private(set) var pendingMode: GuiguiAnswerMode?
    private var canReturnToRenli = false
    private(set) var starPosition = GuiguiStarPosition()
    // Browsing the orbit must not move the return target in the conversation.
    private(set) var tianjiCardID: String?

    // An older replay or search hit can omit the mode already confirmed on
    // the stream. Keep just the identifiers in this signed-in session.
    private var tianjiIDs: [String: Set<String>] = [:]

    func show(_ mode: GuiguiAnswerMode) {
        canReturnToRenli = false
        if displayMode != mode { displayMode = mode }
    }

    var renliProgress: GuiguiThinkingProgress? {
        if pendingMode == .renli { return thinkingProgress }
        if let progress = thinkingProgress {
            // Keep the stage, but reserve professional sources for the star reader.
            return GuiguiThinkingProgress(phase: progress.phase)
        }
        return sending && pendingMode == nil ? GuiguiThinkingProgress(phase: .composing) : nil
    }

    func keepReading() {
        if displayMode == .tianji { canReturnToRenli = false }
    }

    @discardableResult
    func openTianji(_ messageID: String) -> Bool {
        guard starPosition.locate(messageID, in: messages) else { return false }
        tianjiCardID = messageID
        starPosition.expanded = .answer
        show(.tianji)
        return true
    }

    private func follow(_ signal: GuiguiAnswerMode?) {
        // The confirmed classification survives a late fallback, replay or manual return.
        guard let mode = signal, pendingMode != .tianji, mode != pendingMode else { return }
        pendingMode = mode
        if mode == .tianji, let conversation = thread?.id, let attempt {
            tianjiIDs[conversation, default: []].insert(attempt.id)
        }
        // The orbit filters out ordinary answers. Stay only for a deliberate
        // historical selection that is still active when the mode arrives.
        if mode == .renli, displayMode == .tianji, canReturnToRenli || starPosition.past == nil {
            tianjiCardID = nil
            show(.renli)
        }
    }

    private func rememberedMode(_ mode: GuiguiAnswerMode?, conversation: String,
                                id: String, client: String?) -> GuiguiAnswerMode? {
        if mode == .tianji || tianjiIDs[conversation]?.contains(id) == true ||
            client.map({ tianjiIDs[conversation]?.contains($0) == true }) == true {
            tianjiIDs[conversation, default: []].insert(id)
            return .tianji
        }
        return mode
    }

    private func restored(_ message: GuiguiMessage, conversation: String) -> GuiguiMessage {
        guard message.role == "assistant" else { return message }
        var reply = message
        reply.answerMode = rememberedMode(message.answerMode, conversation: conversation,
                                          id: message.id, client: message.clientID)
        return reply
    }

    private var activeTurn: UUID?
    private var sendTask: Task<Void, Never>?
    private var conversationCreation: (selection: UUID, task: Task<GuiguiConversation, Error>)?
    @Published var draft = "" {
        didSet { if draft != oldValue { isShapePrefill = false } }
    }
    @Published var draftImages: [Data] = []
    // A local lookup never becomes a message, retry attempt or part of the server history.
    @Published var pairInquiry: GuiguiPairConversation?
    var pairPresented: Bool { pairInquiry?.presented == true }
    private var isShapePrefill = false
    private(set) var selection = UUID() {
        didSet {
            pairInquiry = nil
            tianjiCardID = nil
            starPosition = GuiguiStarPosition()
        }
    }

    @MainActor
    private final class Turn {
        let id = UUID().uuidString
        let text: String
        private var spiritIndex: Int?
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
        func addMessage(to body: inout [String: Any], verifiedShape: GuiguiShapeContext?, currentSpirit: Int) throws {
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
            if !sent { spiritIndex = currentSpirit }
            body["spirit_index"] = spiritIndex
            sent = true
        }

        var needsVerifiedShape: Bool { shape?.mode == "explicit" || attached != nil }
    }

    private var attempt: Turn? {
        didSet { pendingMode = nil }
    }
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
        tianjiIDs.removeAll()
        sendTask?.cancel(); sendTask = nil; activeTurn = nil
        conversationCreation?.task.cancel(); conversationCreation = nil
        turnIssue = nil; thinkingProgress = nil; streaming.reset()
        selection = UUID()
        resetShapes()
        history = []; thread = nil; messages = []; chatStarted = false; sending = false; historyRequest = nil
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
        if let thread {
            if shapeCandidate?.mode == "explicit" {
                // Discard the unsent attachment. Let history supply any saved context on return.
                rememberedShapes[thread.id] = nil
            } else {
                let context = shapeCandidate?.isRipple == true ? nil : shapeCandidate
                rememberedShapes[thread.id] = (context, shapeRemoved, messages.last?.id)
            }
        }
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

    func canOpenMemory(_ hit: GuiguiMemoryItem) -> Bool {
        guard !loadingMessages else { return false }
        guard sending else { return true }
        guard thread?.id == hit.conversation_id else { return false }
        // Search can see a committed answer before done. While sending, open()
        // cannot refresh the thread, so a jump needs the local assistant row.
        return hit.answerMode != .tianji || messages.contains { $0.role == "assistant" && $0.id == hit.id }
    }

    func searchMemory(_ query: String, store: GuiguiStore) async throws -> [GuiguiMemoryItem] {
        guard let token = store.session?.token else { throw CancellationError() }
        do {
            let r = try await GuiguiAPI.request(GuiguiAPI.SearchResults.self, "GET", ["memory", "search"], token: token,
                                                queryItems: [URLQueryItem(name: "q", value: query)])
            try Task.checkCancellation()
            guard store.session?.token == token else { throw CancellationError() }
            let hits = r.messages.map { hit in
                guard hit.role == "assistant" else { return hit }
                var item = hit
                item.answer_mode = rememberedMode(hit.answerMode, conversation: hit.conversation_id,
                                                  id: hit.id, client: hit.client_id)?.rawValue
                return item
            }
            // Search can supply a mode that an earlier history response omitted.
            if let conversation = thread?.id, let known = tianjiIDs[conversation] {
                for i in messages.indices where messages[i].role == "assistant" &&
                    messages[i].answerMode != .tianji && known.contains(messages[i].id) {
                    messages[i].answerMode = .tianji
                }
            }
            return hits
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
            tianjiIDs.removeValue(forKey: conversation.id)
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
        failedDraft = nil; attempt = nil; historyRequest = nil; turnIssue = nil; streaming.reset()
    }

    private func historyReference(store: GuiguiStore) -> GuiguiShapeContext? {
        guard let last = messages.last(where: { $0.role == "user" && $0.hasShapeField }),
              var reference = last.shape_context, !reference.isRipple, store.accepts(reference) else { return nil }
        reference.mode = "implicit"
        return reference
    }

    var allowsQuickQuestions: Bool {
        guard draftImages.isEmpty, shapeCandidate?.mode != "explicit" else { return false }
        return draft.isEmpty || (displayMode == .renli && !chatStarted &&
            draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var canResume: Bool {
        displayMode == .renli && !chatStarted && allowsQuickQuestions
    }

    func resume(_ id: String, store: GuiguiStore) async {
        guard canResume, !loadingMessages, store.impressions.preview?.resumeID == id else { return }
        let conversation = history.first { $0.id == id }
            ?? GuiguiConversation(id: id, title: "", created_at: "", updated_at: "")
        await open(conversation, store: store, resuming: true)
    }

    func open(_ conversation: GuiguiConversation, store: GuiguiStore, resuming: Bool = false,
              targetAnswer: String? = nil) async {
        guard let token = store.session?.token, !sending else { return }
        let current = thread?.id == conversation.id
        if current && attempt == nil && thread?.updated_at == conversation.updated_at,
           targetAnswer == nil || messages.contains(where: { $0.id == targetAnswer }) { return }
        // Keep the current reading mounted until the requested history can replace it.
        let initialDraft = draft
        let request = UUID()
        historyRequest = request
        defer { if historyRequest == request { historyRequest = nil } }
        do {
            let result = try await GuiguiAPI.request(GuiguiAPI.Messages.self, "GET", ["conversations", conversation.id, "messages"], token: token)
            guard historyRequest == request, store.session?.token == token else { return }
            // A user can start typing or switch modes during a slow read from the home screen.
            if resuming && (!canResume || draft != initialDraft) { return }
            let loaded = GuiguiPairConversation.displayHistory(result.messages).map {
                restored($0, conversation: conversation.id)
            }
            if current {
                let changed = attempt?.referenceChanged == true
                if let attempt {
                    // A matched answer is durable. A partial or unrelated turn must leave retry intact.
                    guard result.messages.contains(where: { $0.role == "assistant" && $0.clientID == attempt.id }) else { return }
                    finish(attempt)
                }
                thread = conversation
                if targetAnswer != nil || messages.last?.id != loaded.last?.id ||
                    !messages.elementsEqual(loaded, by: { $0.answerMode == $1.answerMode }) {
                    messages = loaded
                    // An unsent manual selection or removal belongs to the next draft.
                    if !changed && shapeCandidate?.mode != "explicit" && !shapeRemoved {
                        shapeCandidate = historyReference(store: store)
                    }
                }
                return
            }
            leaveShapeThread()
            selection = request
            thread = conversation; messages = loaded; chatStarted = true
            if let prior = rememberedShapes[conversation.id], prior.lastMessage == result.messages.last?.id {
                shapeCandidate = prior.value; shapeRemoved = prior.removed
            } else {
                shapeCandidate = historyReference(store: store)
            }
            if !resuming { draft = ""; draftImages = [] }
            failedDraft = nil; attempt = nil; turnIssue = nil; streaming.reset()
        } catch {
            if historyRequest == request, let text = store.scoped(error, token: token) {
                if resuming, case GuiguiFailure.http(404, _, _) = error { store.impressions.clear() }
                store.error = text
            }
        }
    }

    var canEditFailed: Bool {
        guard failedDraft != nil, let attempt, !sending, !loadingMessages, draftImages.isEmpty,
              draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        // A newly selected reference belongs to the next draft, even if its prefill was erased.
        return shapeCandidate?.mode != "explicit" || (!attempt.referenceChanged && shapeCandidate == attempt.shape)
    }

    func editFailed(store: GuiguiStore) {
        guard canEditFailed, let attempt else { return }
        pairInquiry = nil
        // Editing removes the failed turn. A retry or a streaming ID handoff does not.
        if tianjiCardID == attempt.id { tianjiCardID = nil }
        if displayMode == .tianji && starPosition.past == nil {
            starPosition.followLatest()
            show(.renli)
        }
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

    func handlePair(_ text: String, people: [GuiguiPairPerson]) -> Bool {
        let previous = pairInquiry.flatMap { $0.match(in: people) == nil ? nil : $0 }
        guard var request = GuiguiPairConversation.resolve(text, people: people.map { ($0.id, $0.name) },
                                                           previous: previous) else { return false }
        if !draftImages.isEmpty || shapeCandidate?.mode == "explicit" {
            if request.notice == nil { request.notice = "附件已保留。请先移除附件，再用两人的生辰合盘。" }
        } else {
            draft = ""
        }
        pairInquiry = request
        return true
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
            if question == nil, !text.isEmpty, handlePair(text, people: store.pairLibrary.people) { return }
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
        pairInquiry = nil
        let content = attempt.content
        let target = selection
        let run = UUID()
        startedAt = Date()
        crossedBackground = inBackground
        thinkingProgress = GuiguiThinkingProgress(phase: .understanding)
        canReturnToRenli = displayMode == .tianji
        let retryingOpenAnswer = retrying && displayMode == .tianji && starPosition.past == nil &&
            starPosition.expanded == .answer && starPosition.openedTurnID == attempt.id
        if !retryingOpenAnswer { starPosition.followLatest() }
        // Keep classification for a professional replay without moving the reader.
        if retrying && pendingMode != .tianji { pendingMode = nil }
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
                    guard let self, self.activeTurn == run else { return }
                    self.follow(next.answer_mode.flatMap(GuiguiAnswerMode.init))
                    guard let current = self.thinkingProgress, current != next else { return }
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
                if tianjiCardID == attempt.id { tianjiCardID = reply.message.id }
                messages.removeAll { $0.id == attempt.id || $0.id == reply.user_message.id || $0.id == reply.message.id }
                var answer = reply.message
                answer.answerMode = pendingMode
                messages.append(reply.user_message)
                if let conversation = thread?.id { answer = restored(answer, conversation: conversation) }
                messages.append(answer)
                finish(attempt)
            } catch {
                guard activeTurn == run, let text = store.scoped(error, token: token) else { return }
                streaming.flush()
                failedDraft = content
                if pendingMode == .tianji, case GuiguiFailure.http = error {
                    // Server error text can include the failed response. Use a local status.
                    turnIssue = "天机回答未完成，请重试。"
                } else {
                    turnIssue = text
                }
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
            try turn.addMessage(to: &body, verifiedShape: verifiedShape, currentSpirit: store.spiritIndex)
            return try await GuiguiAPI.streamAnswer(conversation: conversation, token: token, body: body, onProgress: onProgress, onText: onText)
        }
    }

}
