import CoreText
import Observation
import SwiftUI
import XCTest
@testable import Guigui

final class GuiguiTypeTests: XCTestCase {
    @MainActor
    func testSystemFallbackResolvesInTheLocalTypeSize() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("Font.resolve requires iOS 26") }
        var environment = EnvironmentValues()
        let title = GuiguiType.systemFont(22, emphasis: true, relativeTo: .body)
        let mode = GuiguiType.systemFont(17, emphasis: false, relativeTo: .body)
        environment.dynamicTypeSize = .large
        XCTAssertEqual(title.resolve(in: environment.fontResolutionContext).pointSize, 22, accuracy: 0.1)
        XCTAssertEqual(mode.resolve(in: environment.fontResolutionContext).pointSize, 17, accuracy: 0.1)
        environment.dynamicTypeSize = .xxxLarge
        let capped = title.resolve(in: environment.fontResolutionContext).pointSize
        XCTAssertGreaterThan(capped, 22)
        environment.dynamicTypeSize = .accessibility5
        XCTAssertGreaterThan(title.resolve(in: environment.fontResolutionContext).pointSize, capped)
    }

    @MainActor
    func testSegmentTitlesGrowWithinTheNativeTrackInBothStates() {
        let standardSizes: [UIContentSizeCategory] = [
            .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge
        ]
        let metrics = UIFontMetrics(forTextStyle: .subheadline)
        for emphasis in [false, true] {
            func title(_ category: UIContentSizeCategory) -> UIFont {
                GuiguiAppFonts.segmentFont(emphasis: emphasis,
                                           compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
            }
            let base = GuiguiType.unscaledFont(15, emphasis: emphasis)
            for size in standardSizes {
                let traits = UITraitCollection(preferredContentSizeCategory: size)
                let uncapped = metrics.scaledFont(for: base, compatibleWith: traits)
                XCTAssertEqual(title(size).pointSize, uncapped.pointSize, "\(size.rawValue), emphasis=\(emphasis)")
            }
            let normal = title(.large)
            XCTAssertEqual(normal.pointSize, 15, accuracy: 0.1)
            XCTAssertEqual(normal.fontName, base.fontName)
            let enlarged = title(.extraExtraExtraLarge)
            XCTAssertGreaterThan(enlarged.pointSize, normal.pointSize)
            for size in [UIContentSizeCategory.accessibilityExtraLarge, .accessibilityExtraExtraExtraLarge] {
                let font = title(size)
                XCTAssertGreaterThanOrEqual(font.pointSize, enlarged.pointSize)
                XCTAssertLessThanOrEqual(font.pointSize, 21)
                // On the 375 pt SE the 32 pt track has a 2 pt inset on each edge.
                // Test visible outlines, including fallback runs, not the font's leading.
                let selectedHeight: CGFloat = 32 - 2 * 2
                for label in ["登录", "注册", "公历", "农历", "全部", "使用中", "已停用", "待处理", "已处理"] {
                    let text = NSAttributedString(string: label, attributes: [.font: font])
                    let line = CTLineCreateWithAttributedString(text)
                    let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                    XCTAssertFalse(ink.isEmpty, label)
                    XCTAssertLessThan(ink.height, selectedHeight, label)
                }
            }
        }
    }

    @MainActor
    func testNavigationFontsPreserveThePageAndItsScrollEdgeBackground() {
        let bar = UINavigationBar()
        let item = UINavigationItem(title: "设置")
        let edge = UINavigationBarAppearance()
        edge.backgroundColor = .systemIndigo
        edge.largeTitleTextAttributes = [.foregroundColor: UIColor.systemTeal]
        item.scrollEdgeAppearance = edge
        bar.setItems([item], animated: false)
        GuiguiAppFonts.updateTitles(in: bar)
        XCTAssertTrue(bar.topItem === item)
        XCTAssertEqual(item.scrollEdgeAppearance?.backgroundColor, .systemIndigo)
        let large = item.scrollEdgeAppearance?.largeTitleTextAttributes
        XCTAssertEqual(large?[.foregroundColor] as? UIColor, .systemTeal)
        XCTAssertEqual(large?[.font] as? UIFont, GuiguiType.uiFont(34, emphasis: true, relativeTo: .largeTitle))
        XCTAssertEqual(bar.standardAppearance.titleTextAttributes[.font] as? UIFont,
                       GuiguiType.uiFont(17, emphasis: true, relativeTo: .headline))
    }

    @MainActor
    func testForegroundAfterTwoOfflineFailuresRetriesOnlyMissingFaces() {
        let light = GuiguiType.light, bold = GuiguiType.bold
        let fonts = GuiguiType.Availability()
        fonts.update([])
        for _ in 1...2 {
            XCTAssertEqual(GuiguiAppFonts.facesToMatch(installed: fonts.installed, matching: false), [light, bold])
            XCTAssertTrue(GuiguiAppFonts.facesToMatch(installed: fonts.installed, matching: true).isEmpty)
            fonts.update([]) // The batch ended offline without installing either face.
        }
        XCTAssertEqual(GuiguiAppFonts.facesToMatch(installed: fonts.installed, matching: false), [light, bold])
        XCTAssertEqual(GuiguiAppFonts.facesToMatch(installed: [light], matching: false), [bold])
        XCTAssertEqual(GuiguiAppFonts.facesToMatch(installed: [bold], matching: false), [light])
        XCTAssertTrue(GuiguiAppFonts.facesToMatch(installed: [light, bold], matching: false).isEmpty)
    }

    func testMatchingOneFaceInvalidatesReadersButRepeatedNotificationsDoNot() {
        let fonts = GuiguiType.Availability()
        fonts.update([])
        let initial = fonts.revision
        let changed = expectation(description: "invalidate a view reading installed faces")
        withObservationTracking {
            _ = fonts.installed
        } onChange: { changed.fulfill() }
        XCTAssertTrue(fonts.update([GuiguiType.light]))
        wait(for: [changed], timeout: 1)
        XCTAssertFalse(fonts.update([GuiguiType.light]))
        XCTAssertEqual(fonts.revision, initial + 1)
        XCTAssertTrue(fonts.update([GuiguiType.light, GuiguiType.bold]))
        XCTAssertEqual(fonts.revision, initial + 2)
        XCTAssertTrue(fonts.update([]))
        XCTAssertTrue(fonts.installed?.isEmpty == true)
    }

    @MainActor
    func testExactFacesOrSystemFallbackAndTianjiSize() {
        for (emphasis, face) in [(false, "STXingkaiSC-Light"), (true, "STXingkaiSC-Bold")] {
            let resolved = GuiguiType.name(emphasis: emphasis)
            let font = GuiguiType.uiFont(17, emphasis: emphasis)
            if GuiguiType.availability.installed?.contains(face) == true {
                XCTAssertEqual(resolved, face)
                XCTAssertEqual(font.fontName, face)
                XCTAssertEqual(GuiguiType.fixed(17, emphasis: emphasis), .custom(face, fixedSize: 17))
            } else {
                XCTAssertNil(resolved)
                XCTAssertEqual(font.fontName, UIFont.systemFont(ofSize: 17, weight: emphasis ? .bold : .regular).fontName)
            }
            let size: CGFloat = emphasis ? 18 : 17
            XCTAssertEqual(GuiguiKai.font(17, emphasis: emphasis), GuiguiType.font(size, emphasis: emphasis))
            XCTAssertEqual(GuiguiKai.uiFont(17, emphasis: emphasis).pointSize,
                           GuiguiType.uiFont(size, emphasis: emphasis).pointSize)
        }
    }
}
