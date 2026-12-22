import XCTest
@testable import Guigui

final class StarTurnTests: XCTestCase {
    private let reference = GuiguiShapeContext(mode: "explicit", profile_revision: "r1", layer: "hour",
        observed_at: "2026-01-01T00:00:00Z", timezone: "Asia/Shanghai", screen: "map")

    private func message(_ id: String, _ role: String, stamp: String = "",
                         shape: Any? = nil, image: String? = nil) throws -> GuiguiMessage {
        var fields: [String: Any] = ["id": id, "role": role, "content": "同样的文字", "citations": [], "created_at": stamp]
        fields["shape_context"] = shape
        fields["image_id"] = image
        return try JSONDecoder().decode(GuiguiMessage.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    func testOnlyAdjacentMessagesPairAndOrphansStayInOrder() throws {
        let history = try [
            message("a0", "assistant"), message("q1", "user"), message("q2", "user"), message("a2", "assistant"),
            message("a3", "assistant"), message("q4", "user"), message("gap", "system"), message("a5", "assistant")
        ]
        let turns = GuiguiStarTurn.pair(history, pendingReference: reference, startedAt: .now)
        XCTAssertEqual(turns.map(\.id), ["a0", "q1", "q2", "a3", "q4", "a5"])
        XCTAssertEqual(turns.map { $0.question?.id }, [nil, "q1", "q2", nil, "q4", nil])
        XCTAssertEqual(turns.map { $0.answer?.id }, ["a0", nil, "a2", "a3", nil, "a5"])
        XCTAssertTrue(turns.allSatisfy { $0.dateLabel.isEmpty && $0.reference == nil })
        XCTAssertTrue(GuiguiStarTurn.pair([], pendingReference: nil, startedAt: .now).isEmpty)
    }

    func testQuestionDateWinsAndDamagedHistoryFallsBackToAnswerInLocalTime() throws {
        let calendar = Calendar(identifier: .gregorian)
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 2, day: 3, hour: 0, minute: 7)))
        let iso = ISO8601DateFormatter()
        let question = try message("q1", "user", stamp: iso.string(from: date))
        let later = try message("a1", "assistant", stamp: iso.string(from: date.addingTimeInterval(3600)))
        iso.formatOptions.insert(.withFractionalSeconds)
        iso.timeZone = TimeZone(secondsFromGMT: -18000)
        let history = try [question, later, message("q2", "user", stamp: "invalid"),
                           message("a2", "assistant", stamp: iso.string(from: date)), message("q3", "user", stamp: "invalid")]
        let turns = GuiguiStarTurn.pair(history, pendingReference: reference, startedAt: .now)
        XCTAssertEqual(turns.map(\.dateLabel), ["02月03日 00:07", "02月03日 00:07", ""])
        XCTAssertNil(turns.last?.reference)
    }

    func testUndatedFinalQuestionUsesStartTimeOnlyForPendingTurn() throws {
        let question = try message("q", "user", stamp: "")
        let history = try XCTUnwrap(GuiguiStarTurn.pair([question], pendingReference: nil, startedAt: nil).last)
        XCTAssertEqual(history.question?.id, "q")
        XCTAssertTrue(history.dateLabel.isEmpty)
        XCTAssertNil(history.reference)

        let started = try XCTUnwrap(Calendar(identifier: .gregorian).date(from:
            DateComponents(year: 2026, month: 1, day: 2, hour: 3, minute: 4)))
        let pending = try XCTUnwrap(GuiguiStarTurn.pair([question], pendingReference: nil, startedAt: started).last)
        XCTAssertEqual(pending.dateLabel, "01月02日 03:04")
    }

    func testOnlyLocalTailUsesAttemptReferenceAndImageSurvivesRetry() throws {
        let shape = try JSONSerialization.jsonObject(with: JSONEncoder().encode(reference))
        let photo = try message("photo", "user", shape: shape, image: "remote")
        let reply = try message("answer", "assistant")
        let images = [Data([1, 2]), Data([3, 4])]
        let pending = GuiguiMessage(pending: "client", content: "", localImages: images)
        let ripple = GuiguiShapeContext(mode: "explicit", profile_revision: "r1", layer: "ripple",
            observed_at: reference.observed_at, timezone: reference.timezone, screen: "ripple")
        let started = try XCTUnwrap(Calendar(identifier: .gregorian).date(from:
            DateComponents(year: 2026, month: 9, day: 8, hour: 16, minute: 5)))
        let turns = GuiguiStarTurn.pair([photo, reply, pending], pendingReference: ripple, startedAt: started)
        XCTAssertEqual(turns.count, 2)
        XCTAssertEqual(turns.first?.reference, reference)
        XCTAssertEqual(turns.first?.question?.image_id, "remote")
        XCTAssertEqual(turns.last?.reference, ripple)
        XCTAssertEqual(turns.last?.question?.localImages, images)
        XCTAssertEqual(turns.last?.question?.imageCount, 2)
        XCTAssertEqual(turns.last?.dateLabel, "09月08日 16:05")
        let retry = GuiguiStarTurn.pair([pending], pendingReference: ripple, startedAt: .now)
        XCTAssertEqual(retry.first?.id, turns.last?.id)
        let done = GuiguiStarTurn.pair([pending, reply], pendingReference: ripple, startedAt: started)
        XCTAssertEqual(done.first?.id, turns.last?.id)
        XCTAssertNil(done.first?.reference)
    }

    func testClearedOrUndecodableHistoryReferenceNeverInheritsPendingReference() throws {
        for shape: Any in [NSNull(), ["mode": "explicit"]] {
            let old = try message("old", "user", shape: shape)
            let turn = try XCTUnwrap(GuiguiStarTurn.pair([old], pendingReference: reference, startedAt: .now).first)
            XCTAssertNil(turn.reference)
            XCTAssertTrue(turn.dateLabel.isEmpty)
        }
    }
}
