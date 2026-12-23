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

    var captions: [String] {
        switch phase {
        case .reading:
            let books = (sources ?? []).compactMap { source -> String? in
                let book = source.book.trimmingCharacters(in: .whitespacesAndNewlines)
                let chapter = source.chapter.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !book.isEmpty, !chapter.isEmpty else { return nil }
                return source.isRule ? "癸癸正在核对\(chapter)" : "癸癸正在查看《\(book)》·\(chapter)"
            }
            if !books.isEmpty { return books + ["癸癸正在梳理这段文字和你问题的关系"] }
            return ["癸癸正在核对与你的问题有关的内容", "等待时可以先写下一条"]
        case .understanding: return ["癸癸正在梳理思路", "等待时可以先写下一条"]
        case .chart: return ["癸癸正在梳理盘中的关系", "可以先切到后台，回来后继续看回答"]
        case .composing: return ["癸癸正在斟酌措辞", "可以先切到后台，回来后继续看回答"]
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
