import Foundation

struct GuiguiCitation: Codable, Hashable {
    let book: String
    let chapter: String
    let source_kind: String?
    let quote: String?

    // Historical layout answers predate the source_kind field.
    var isRule: Bool { source_kind == "rule" || book == "癸癸风水规则" }

    var title: String { isRule ? book : "《\(book)》" }
}

enum GuiguiAnswerMode: String, Decodable {
    case renli, tianji

    // Only old professional records need a fallback. No inference from ordinary
    // reply text, the user's keywords or the current viewing surface.
    static func stored(_ mode: Self?, detail: String?, citations: [GuiguiCitation]) -> Self? {
        if let mode { return mode }
        if detail?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ||
            citations.contains(where: \.isRule) { return .tianji }
        return nil
    }
}

enum GuiguiRenliSummary {
    // Match feng_shui.SHORT_LIMIT and Python len. A checked short answer can
    // have several sentences and no detail. Deltas carry this same content.
    private static let limit = 100
    private static let noVision = "这次我看不到图片。\n\n"
    private static let together = "点「展开」查看完整判断和适用条件。"

    static func extract(_ content: String, detail: String? = nil) -> String {
        // Keep the stored answer intact and update only the old service's navigation notice.
        if content == "这段判断的条件不能省，请点「详细推演」看原文。" ||
            content == "这段判断的条件不能省，请点『详细推演』看原文。" { return together }
        let short = content.unicodeScalars.prefix(limit + 1).count <= limit
        let placeholder = short && content.contains("适用条件请一起看") && content.contains("详细分析")
        if short && !placeholder && !content.isEmpty { return content }

        // Old full-text records and the two server fallback notices. Keep the
        // decision with its qualifications, leaving subsequent analysis in place.
        let source = placeholder || content.isEmpty ? detail ?? "" : content
        // The old caption fallback put its notice in a separate paragraph.
        // Reserve space for it before excerpting the answer to the written question.
        let notice = source.hasPrefix(noVision) ? noVision : ""
        let budget = limit - notice.unicodeScalars.count
        var opening = ""
        var paragraphBreak = false
        for row in source.dropFirst(notice.count).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = row.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { paragraphBreak = true; continue }
            // A single line break can wrap the decision. Keep adjacent lines
            // together while they fit. Cross paragraphs only for qualifications.
            let fits = opening.unicodeScalars.count + line.unicodeScalars.count <= budget
            if !opening.isEmpty && (paragraphBreak || !fits) && !continues(line) { break }
            opening += line
            paragraphBreak = false
        }
        if opening.isEmpty { return placeholder ? together : notice }
        if opening.unicodeScalars.count <= budget { return notice + opening }
        guard let summary = excerpt(opening, budget: budget) else {
            return notice.isEmpty ? together : notice.trimmingCharacters(in: .newlines)
        }
        return notice + summary
    }

    private static func excerpt(_ opening: String, budget: Int) -> String? {
        var remaining = budget
        var start = opening.startIndex
        var sentences: [Substring] = []
        var lateCondition: Int?
        var quoted = false
        var end: String.Index?
        var pause: String.Index?
        for index in opening.indices {
            let ch = opening[index]
            remaining -= ch.unicodeScalars.count
            if "“「".contains(ch) { quoted = true }
            if "”」".contains(ch) { quoted = false }
            if quoted { continue }
            if remaining >= 0 && "，,；;".contains(ch) { pause = index }
            let next = opening.index(after: index)
            guard "。！？!?".contains(ch) || next == opening.endIndex else { continue }
            let sentence = opening[start..<next]
            if remaining < 0 && !sentences.isEmpty && continues(sentence) {
                lateCondition = sentences.count
            }
            sentences.append(sentence)
            if remaining >= 0 { end = next; pause = nil }
            start = next
        }
        if let last = lateCondition {
            // Keep the condition with its own lead-in, even when the text changes subject.
            var first = last
            var space = budget - sentences[last].unicodeScalars.count
            while first > 0 && sentences[first - 1].unicodeScalars.count <= space {
                first -= 1
                space -= sentences[first].unicodeScalars.count
            }
            if first < last {
                return String(opening[sentences[first].startIndex..<sentences[last].endIndex])
            }

            // Only elide one long explanation when it repeats the opening phrase
            // of the decision and the exception does not refer back by pronoun.
            guard last == 2, sentences[0].unicodeScalars.count <= space,
                  let clause = sentences[0].split(whereSeparator: { "，,".contains($0) }).last,
                  clause.count >= 2, sentences[1].hasPrefix(clause.prefix(2)),
                  !sentences[last].contains(where: { "它他她其这那".contains($0) }) else { return nil }
            return String(sentences[0]) + sentences[last]
        }
        if let end { return String(opening[..<end]) }
        if let pause, pause != opening.startIndex, !continues(opening[opening.index(after: pause)...]) {
            return String(opening[..<pause]) + "…"
        }
        return nil
    }

    private static func continues(_ text: some StringProtocol) -> Bool {
        let first = text.prefix(28).prefix { !"。！？!?".contains($0) }
        // A standalone prohibition matters. A word containing 别 need not be one.
        if let i = first.firstIndex(of: "别"), i == first.startIndex || "，,先就时".contains(first[first.index(before: i)]) {
            return true
        }
        return ["但", "不过", "否则", "前提", "例外", "如果", "若", "除非", "只有", "仅当",
                "不建议", "不宜", "不能", "不要", "就不", "就留在"].contains { first.contains($0) }
    }
}

struct GuiguiThinkingProgress: Decodable, Equatable {
    enum Phase: String, Decodable { case understanding, chart, reading, composing, reconnecting }
    let phase: Phase
    var sources: [GuiguiCitation]? = nil
    var answer_mode: String? = nil

    var stage: String {
        switch phase {
        case .understanding: return "理解问题"
        case .chart: return "查看命盘"
        case .reading: return "核对资料"
        case .composing: return "整理回答"
        case .reconnecting: return "正在接回回答"
        }
    }

    func captions(spiritName: String) -> [String] {
        switch phase {
        case .reading:
            let books = (sources ?? []).compactMap { source -> String? in
                let book = source.book.trimmingCharacters(in: .whitespacesAndNewlines)
                let chapter = source.chapter.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !book.isEmpty, !chapter.isEmpty else { return nil }
                return source.isRule ? "\(spiritName)正在核对\(chapter)" : "\(spiritName)正在查看《\(book)》·\(chapter)"
            }
            if !books.isEmpty { return books + ["\(spiritName)正在梳理这段文字和你问题的关系"] }
            return ["\(spiritName)正在核对与你的问题有关的内容", "等待时可以先写下一条"]
        case .understanding: return ["\(spiritName)正在梳理思路", "等待时可以先写下一条"]
        case .chart: return ["\(spiritName)正在梳理盘中的关系", "可以先切到后台，回来后继续看回答"]
        case .composing: return ["\(spiritName)正在斟酌措辞", "可以先切到后台，回来后继续看回答"]
        case .reconnecting: return ["正在查看上次提问的进度，无需重新发送"]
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
    var answerMode: GuiguiAnswerMode?
    let clientID: String?
    let detail: String?
    let citations: [GuiguiCitation]
    let created_at: String
    let shape_context: GuiguiShapeContext?
    let hasShapeField: Bool
    static let maxImages = 4
    static let maxImageBytes = 2 * 1024 * 1024
    let imageIDs: [String]
    let localImages: [Data]
    var image_id: String? { imageIDs.first }
    var imageCount: Int { localImages.isEmpty ? imageIDs.count : localImages.count }

    var renliSummary: String {
        guard answerMode == .tianji else { return content }
        return GuiguiRenliSummary.extract(content, detail: detail)
    }

    private enum CodingKeys: String, CodingKey { case id, role, content, client_id, answer_mode, detail, citations, created_at, shape_context, image_id, image_ids }

    init(pending id: String, content: String, localImages: [Data] = []) {
        self.localImages = localImages; imageIDs = []
        self.id = id; self.content = content
        role = "user"; clientID = nil; answerMode = nil; detail = nil; citations = []; created_at = ""
        shape_context = nil; hasShapeField = false
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(String.self, forKey: .id)
        role = try fields.decode(String.self, forKey: .role)
        content = try fields.decode(String.self, forKey: .content)
        clientID = try fields.decodeIfPresent(String.self, forKey: .client_id)
        detail = try fields.decodeIfPresent(String.self, forKey: .detail)?.trimmingCharacters(in: .whitespacesAndNewlines)
        citations = try fields.decode([GuiguiCitation].self, forKey: .citations)
        let mode = try? fields.decode(GuiguiAnswerMode.self, forKey: .answer_mode)
        answerMode = role == "assistant" ? GuiguiAnswerMode.stored(mode, detail: detail, citations: citations) : nil
        created_at = try fields.decode(String.self, forKey: .created_at)
        // The legacy image_id repeats the first entry in image_ids.
        if let ids = try fields.decodeIfPresent([String].self, forKey: .image_ids), !ids.isEmpty {
            imageIDs = ids
        } else {
            imageIDs = try fields.decodeIfPresent(String.self, forKey: .image_id).map { [$0] } ?? []
        }
        localImages = []
        // An explicit null cuts off earlier references. Legacy turns omit the field.
        hasShapeField = fields.contains(.shape_context)
        shape_context = try? fields.decode(GuiguiShapeContext.self, forKey: .shape_context)
    }
}

struct GuiguiMemoryItem: Decodable, Identifiable {
    let id: String
    let role: String
    let content: String
    let conversation_id: String
    let client_id: String?
    var answer_mode: String?
    private let detail: String?
    private let citations: [GuiguiCitation]?

    var renliSummary: String {
        guard answerMode == .tianji else { return content }
        return GuiguiRenliSummary.extract(content, detail: detail)
    }

    var answerMode: GuiguiAnswerMode? {
        guard role == "assistant" else { return nil }
        return GuiguiAnswerMode.stored(answer_mode.flatMap(GuiguiAnswerMode.init),
                                       detail: detail, citations: citations ?? [])
    }
}

struct GuiguiConversation: Decodable, Identifiable {
    let id: String
    let title: String
    let created_at: String
    let updated_at: String
}
