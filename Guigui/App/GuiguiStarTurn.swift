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

    private static let periodFollowup = try! NSRegularExpression(
        pattern: #"^(那|那么)?(今天|明天|明日|这个?月|下个?月|本月|今年|明年|后年|下周|后天|之后|现在|然后)呢[?？。]?$"#
    )

    static func pair(_ messages: [GuiguiMessage], pendingReference: GuiguiShapeContext?,
                     startedAt: Date?) -> [GuiguiStarTurn] {
        // History is in insertion order. Never cross a gap to find an answer.
        var turns: [GuiguiStarTurn] = []
        var index = 0
        while index < messages.count {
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
            // A chain of time-only questions keeps its original subject until the topic changes.
            var previousQuestion: String?
            if let prior = turns.last, let reply = prior.answer, reply.answerMode != .renli,
               let text = question?.content,
               periodFollowup.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil {
                previousQuestion = prior.previousQuestion ?? prior.question?.content
            }
            turns.append(GuiguiStarTurn(id: first.id, question: question,
                                        previousQuestion: previousQuestion, answer: answer,
                                        reference: pending ? pendingReference : question?.shape_context,
                                        pendingDate: pending ? startedAt : nil))
        }
        return turns
    }
}
