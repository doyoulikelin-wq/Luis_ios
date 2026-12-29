import XCTest
@testable import Guigui

final class GuiguiIslandSpiritTests: XCTestCase {
    func testSpiritOrderSurvivesActivityRestoration() throws {
        let names = ["蓁蓁", "依依", "夭夭", "烛红", "安如", "知春", "如霜", "小星", "潮生", "癸癸"]
        for (index, name) in names.enumerated() {
            let attributes = GuiguiActivityAttributes(spiritIndex: index)
            let data = try JSONEncoder().encode(attributes)
            let restored = try JSONDecoder().decode(GuiguiActivityAttributes.self, from: data)
            XCTAssertEqual(restored.spiritIndex, index)
            XCTAssertEqual(restored.portraitIndex, index)
            XCTAssertEqual(restored.nickname, name)
        }
    }

    func testLegacyActivityAndUnknownIndexUseGuigui() throws {
        let legacy = Data(#"{"nickname":"癸癸"}"#.utf8)
        let restored = try JSONDecoder().decode(GuiguiActivityAttributes.self, from: legacy)
        XCTAssertNil(restored.spiritIndex)
        XCTAssertEqual(restored.portraitIndex, 9)
        XCTAssertEqual(restored.nickname, "癸癸")
        for invalid in [-1, 10] {
            let fallback = GuiguiActivityAttributes(spiritIndex: invalid)
            XCTAssertEqual(fallback.portraitIndex, 9)
            XCTAssertEqual(fallback.nickname, "癸癸")
        }
    }

    func testPushContentKeepsItsExistingKeysAndExpiryAfterTouch() throws {
        let payload = Data(#"{"phase":"thinking","favorable":"木、火","validUntilEpoch":12345,"wave":0}"#.utf8)
        var state = try JSONDecoder().decode(GuiguiActivityAttributes.ContentState.self, from: payload)
        state.toggleWave()
        XCTAssertEqual(state.phase, .thinking)
        XCTAssertEqual(state.visibleFavorable(at: Date(timeIntervalSince1970: 12344), stale: false), "木、火")
        XCTAssertNil(state.visibleFavorable(at: Date(timeIntervalSince1970: 12345), stale: false))
        XCTAssertNil(state.visibleFavorable(at: Date(timeIntervalSince1970: 12344), stale: true))
        let data = try JSONEncoder().encode(state)
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(encoded.keys), ["phase", "favorable", "validUntilEpoch", "wave"])
        XCTAssertEqual(encoded["wave"] as? Int, 1)
        state.toggleWave()
        XCTAssertEqual(state.wave, 0)
    }
}
