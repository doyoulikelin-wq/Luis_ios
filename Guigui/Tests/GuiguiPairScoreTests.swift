import XCTest
@testable import Guigui

final class GuiguiPairScoreTests: XCTestCase {
    // 虚构本命四柱。期望值独立取自离线 JS 与 Python 原核的交叉复核。
    private let first = ["丙子", "壬辰", "乙酉", "庚辰"]
    private let second = ["丁丑", "庚戌", "癸巳", "己未"]

    func testTotalsAreIndependentOfOrder() {
        let cases: [([String], [String], Int)] = [
            (first, second, 29),
            (first, first, 58), // 两位不同的人可以同盘
            (["辛酉", "庚子", "癸未", "辛酉"], ["丁丑", "丙午", "甲午", "丁卯"], 90),
            (["壬子", "辛亥", "癸丑", "己未"], ["丙子", "庚子", "壬午", "辛亥"], 7),
            (["壬午", "壬子", "丁巳", "庚戌"], ["癸丑", "甲子", "乙未", "己卯"], 28)
        ]
        for (a, b, expected) in cases {
            XCTAssertEqual(GuiguiPairScore.total(a, b), expected)
            XCTAssertEqual(GuiguiPairScore.total(b, a), expected)
        }
    }

    func testHalfPointAndRootThreshold() {
        // 延后取整会误得 25。根量恰为阈值时若漏掉等号，第二例会误得 84。
        XCTAssertEqual(GuiguiPairScore.total(first, ["壬申", "丁未", "乙未", "壬午"]), 26)
        XCTAssertEqual(GuiguiPairScore.total(["甲子", "丙寅", "壬寅", "壬寅"],
                                              ["乙丑", "庚辰", "辛巳", "丙申"]), 85)
    }

    func testSplitZiKeepsTheProvidedDay() {
        XCTAssertEqual(GuiguiPairScore.total(["丙子", "壬辰", "乙酉", "丙子"], second), 28)
        XCTAssertEqual(GuiguiPairScore.total(["丙子", "壬辰", "乙酉", "戊子"], second), 36)
        XCTAssertEqual(GuiguiPairScore.total(["丙子", "壬辰", "丙戌", "戊子"], second), 20)
    }

    func testMissingOrInconsistentPillarsHaveNoTotal() {
        let invalid: [[String]] = [
            [], Array(first.prefix(3)), first + ["甲子"],
            ["丙子", "壬辰", "乙酉", ""],
            ["丙子", "壬辰", "乙酉", "不详"],
            ["丙子", "壬辰", "乙酉", "戊子 "],
            ["丙子", "壬辰", "甲丑", "庚辰"],
            ["丙子", "甲辰", "乙酉", "庚辰"],
            ["丙子", "壬辰", "乙酉", "甲辰"],
            ["丙子", "壬辰", "乙酉", "庚子"]
        ]
        for columns in invalid {
            XCTAssertNil(GuiguiPairScore.total(columns, second))
            XCTAssertNil(GuiguiPairScore.total(second, columns))
        }
    }
}
