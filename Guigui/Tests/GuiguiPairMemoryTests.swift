import XCTest
@testable import Guigui

final class GuiguiPairMemoryTests: XCTestCase {
    private func hit(_ text: String, role: String = "assistant", detail: String = "") throws -> GuiguiMemoryItem {
        let row = ["id": "row", "conversation_id": "pair", "role": role, "content": text,
                   "answer_mode": "tianji", "detail": detail]
        return try JSONDecoder().decode(GuiguiMemoryItem.self, from: JSONSerialization.data(withJSONObject: row))
    }

    func testBreakdownOpensConversationWithoutDetail() throws {
        let directions = "甲对乙 72 分，乙对甲 65 分。"
        for item in try [hit(directions), hit("", detail: directions),
                         hit(String(repeating: "先听对方说完。", count: 20) + directions)] {
            let preview = item.archivePreview(conversationTitle: "双人合盘")
            XCTAssertEqual(preview.summary, "查看合盘对话")
            XCTAssertNil(preview.tianjiID)
        }
    }

    func testUserTotalAndOtherConversationsKeepTheirSummaries() throws {
        let question = try hit("甲对乙 72 分是什么意思？", role: "user")
        let user = question.archivePreview(conversationTitle: "双人合盘")
        XCTAssertEqual(user.summary, question.content)
        XCTAssertNil(user.tianjiID)
        for (title, text) in [("双人合盘", "合盘总分 72 分。先听听对方的想法。"),
                              ("双人合盘", "约个时间一起散步吧。"),
                              ("普通对话", "甲对乙 72 分，乙对甲 65 分。")] {
            let item = try hit(text)
            let preview = item.archivePreview(conversationTitle: title)
            XCTAssertEqual(preview.summary, text)
            XCTAssertEqual(preview.tianjiID, item.id)
        }
    }
}
