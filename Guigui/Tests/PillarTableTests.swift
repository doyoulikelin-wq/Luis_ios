import JavaScriptCore
import XCTest

final class PillarTableTests: XCTestCase {
    private func context() throws -> JSContext {
        let ctx = try XCTUnwrap(JSContext())
        for name in ["lunar-1.7.7", "guigui-pillar-table"] {
            let file = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "js"))
            ctx.evaluateScript(try String(contentsOf: file, encoding: .utf8))
            XCTAssertNil(ctx.exception)
        }
        return ctx
    }

    func testReferenceColumnsAndMissingHour() throws {
        let ctx = try context()
        let sample = "({year:'庚辰',month:'戊子',day:'甲寅',hour:'己巳'})"
        ctx.evaluateScript("const natal = \(sample); const columns = GuiguiPillarTable.calculate(natal, 'male')")
        func values(_ expr: String) -> [String]? { ctx.evaluateScript(expr)?.toArray() as? [String] }
        XCTAssertEqual(values("columns.map(c=>c.mainStar)"), ["七杀","偏财","元男","正财"])
        XCTAssertEqual(values("columns.map(c=>c.stage)"), ["衰","沐浴","临官","病"])
        XCTAssertEqual(values("columns.map(c=>c.selfStage)"), ["养","胎","临官","帝旺"])
        XCTAssertEqual(values("columns.map(c=>c.voidBranches)"), ["申酉","午未","子丑","戌亥"])
        XCTAssertEqual(values("columns.map(c=>c.naYin)"), ["白蜡金","霹雳火","大溪水","大林木"])
        XCTAssertEqual(values("columns.map(c=>c.hiddenStems.map(h=>h.stem+h.element+h.star).join(' '))"),
                       ["戊土偏财 乙木劫财 癸水正印","癸水正印","甲木比肩 丙火食神 戊土偏财","丙火食神 庚金七杀 戊土偏财"])
        let expected = [
            ["国印贵人","金舆"], ["太极贵人","福星贵人","德秀贵人","空亡","将星"],
            ["太极贵人","福星贵人","德秀贵人","八专日","孤鸾煞","禄神"],
            ["文昌贵人","天厨贵人","天罗地网","德秀贵人","天德贵人","金神"]
        ]
        for (i, marks) in expected.enumerated() {
            XCTAssertTrue(Set(marks).isSubset(of: Set(values("columns[\(i)].spirits") ?? [])))
        }
        ctx.evaluateScript("const partial = GuiguiPillarTable.calculate({...natal,hour:null}, '')")
        XCTAssertTrue(try XCTUnwrap(ctx.evaluateScript("partial[3] === null")).toBool())
        XCTAssertEqual(ctx.evaluateScript("partial[2].mainStar")?.toString(), "日主")
        XCTAssertFalse(try XCTUnwrap(ctx.evaluateScript("partial[2].spirits.includes('德秀贵人')")).toBool(),
                       "缺时后己干不可推断，甲己秀干不成对")
        XCTAssertNil(ctx.exception)
    }
}
