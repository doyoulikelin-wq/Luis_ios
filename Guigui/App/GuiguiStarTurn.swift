import Foundation

struct GuiguiStarTurn: Identifiable {
    let id: String
    let question: GuiguiMessage?
    let previousQuestion: String?
    let answer: GuiguiMessage?
    let reference: GuiguiShapeContext?
    private let pendingDate: Date?

    // Format only the turns that reach the screen, even with a long history.
    var dateLabel: String {
        guard let date = Self.date(question) ?? Self.date(answer) ?? pendingDate else { return "" }
        return Self.labelFormatter.string(from: date)
    }

    private static let labelFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "MM月dd日 HH:mm"
        return formatter
    }()

    private static func date(_ message: GuiguiMessage?) -> Date? {
        guard let stamp = message?.created_at, !stamp.isEmpty else { return nil }
        return try? Date(stamp, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: stamp.contains(".")))
    }

    // Match once per question. Only a pair comparison or a short reversal
    // needs to look up the preceding topic. 偏财运 alone keeps its own topic.
    private static let followup: NSRegularExpression = {
        let period = #"(?:那|那么)?(?:今天|明天|明日|这个?月|下个?月|本月|今年|明年|后年|下周|后天|之后|现在|然后)呢[?？。]?"#
        let person = #"(?:甲方?|乙方?|我|他|她|谁|对方)"#
        let view = #"从?\#(person)(?:看|对)\#(person)"#
        let reverse = #"(?:反过来|换(?:一?个)?方向)"#
        let direction = #"(?:\#(reverse)|哪[个一]方向|哪一方|谁是|\#(person)是\#(person)的|\#(view)(?:[和与、，,]\#(view))?)"#
        let relation = #"(?:比肩|劫财|食神|伤官|正财|偏财|正官|七杀|正印|偏印)"#
            + #"(?=$|[？?吗呢]|还是|[，,、](?:哪|谁|还是|那|反过来|\#(view)))"#
        let reference = #"(?:(?:刚才|前面|上面|\#(reverse))[，,\s]*)?"#
            + #"(?:(?:[这那]?两(?:个?人|位)|[我他她]们?俩|双方)里?[，,\s]*)?"#
        let link = #"(?:来说)?[，,\s]*(?:分别|为什么|为何)?(?:是|为|算|对应)?(?:什么|哪个)?"#
        let comparison = #"\#(reference)(?:为什么|为何)?\#(direction)\#(link)(?:十神|\#(relation))"#
        let reversal = #"\#(reverse)(?:呢|怎么[算看])?[？?。]?\s*$"#
        return try! NSRegularExpression(pattern: #"^(?:(?<period>\#(period))$|\s*那?(?:\#(reversal)|\#(comparison)))"#)
    }()

    // “只看乙方” narrows the comparison. “只看我的工作” introduces a subject of its own.
    private static let topicChange = try! NSRegularExpression(
        pattern: #"不[问聊谈看说算]了|换个(?:话题|问题)|(?:[另改先只]想?|想)[问看聊](?<request>[^，,。？！?!；;\n]+)"#
    )

    private static func leavesPair(_ text: String, after comparison: NSRange) -> Bool {
        let start = NSMaxRange(comparison)
        let tail = NSRange(location: start, length: text.utf16.count - start)
        for change in topicChange.matches(in: text, range: tail) {
            guard let request = Range(change.range(withName: "request"), in: text) else { return true }
            let topic = GuiguiTopicClassifier.title(for: String(text[request]))
            if topic != "随问随解" && topic != "双人合盘" { return true }
        }
        return false
    }

    static func pair(_ messages: [GuiguiMessage], pendingReference: GuiguiShapeContext?,
                     startedAt: Date?) -> [GuiguiStarTurn] {
        // History is in insertion order. Never cross a gap to find an answer.
        var turns: [GuiguiStarTurn] = []
        var index = 0
        while index < messages.count {
            let firstIndex = index
            let first = messages[index]
            index += 1
            let question: GuiguiMessage?
            let answer: GuiguiMessage?
            switch first.role {
            case "user":
                question = first
                if index < messages.count, messages[index].role == "assistant" {
                    answer = messages[index]
                    index += 1
                } else {
                    answer = nil
                }
            case "assistant":
                question = nil
                answer = first
            default:
                continue
            }
            // An undated history row can look identical to a local question. Only the caller knows it is pending.
            let pending = startedAt != nil && index == messages.count && answer == nil
                && first.created_at.isEmpty && first.image_id == nil && !first.hasShapeField
            // Carry the original question through successive comparisons and time-only follow-ups.
            var previousQuestion: String?
            if let prior = turns.last, let reply = prior.answer, reply.answerMode != .renli,
               let text = question?.content,
               let match = followup.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) {
                if match.range(withName: "period").location != NSNotFound ||
                    (reply.answerMode == .tianji && firstIndex > 0 && messages[firstIndex - 1].role == "assistant"
                        && prior.topic == "双人合盘" && !leavesPair(text, after: match.range)) {
                    previousQuestion = prior.previousQuestion ?? prior.question?.content
                }
            }
            turns.append(GuiguiStarTurn(id: first.id, question: question,
                                        previousQuestion: previousQuestion, answer: answer,
                                        reference: pending ? pendingReference : question?.shape_context,
                                        pendingDate: pending ? startedAt : nil))
        }
        return turns
    }
}

extension GuiguiStarTurn {
    var topic: String {
        if answer?.answerMode == .renli { return "日常闲叙" }
        return GuiguiTopicClassifier.title(for: question?.content ?? "", continuing: previousQuestion)
    }
    var visibleReference: GuiguiShapeContext? {
        guard let reference, !reference.isRipple || reference.mode == "explicit" else { return nil }
        return reference
    }

    // The chat card's anchor uses the answer ID, or the local question while streaming.
    var starID: String { answer?.id ?? id }

    static func readings(_ turns: [Self], pending: Bool, mode: GuiguiAnswerMode?) -> [Self] {
        let liveID = pending && mode != .renli ? turns.last?.id : nil
        return turns.filter { $0.answer?.answerMode == .tianji || ($0.answer == nil && $0.id == liveID) }
    }

    // Only put whole short phrases on the rail. The article contains the unabridged question.
    func orbitLabel(number: Int) -> String {
        let words = question?.content ?? ""
        let parts = words.split { $0.isNewline || "。？！，,?!；;".contains($0) }
        for part in [parts.last, parts.first].compactMap({ $0 }) {
            let phrase = part.trimmingCharacters(in: .whitespaces)
            if (2...6).contains(phrase.count) { return phrase }
        }
        return "第\(number)问"
    }
}
