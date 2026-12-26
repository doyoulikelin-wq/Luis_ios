import Observation
import SwiftUI
import UIKit

private enum GuiguiFontRevisionKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    /// Invalidate cached text in native views and canvases without replacing the view.
    var guiguiFontRevision: Int {
        get { self[GuiguiFontRevisionKey.self] }
        set { self[GuiguiFontRevisionKey.self] = newValue }
    }
}

enum GuiguiType {
    static let light = "STXingkaiSC-Light"
    static let bold = "STXingkaiSC-Bold"

    // Only the app publishes snapshots. The extension looks up both faces afresh
    // on each render, even if its process predates the app's download.
    @Observable final class Availability {
        private(set) var installed: Set<String>?
        private(set) var revision = 0

        @discardableResult
        func update(_ names: Set<String>) -> Bool {
            guard installed != names else { return false }
            installed = names
            revision += 1
            return true
        }
    }

    static let availability = Availability()

    static func isInstalled(_ name: String) -> Bool {
        UIFont(name: name, size: 17)?.fontName == name
    }

    static func name(emphasis: Bool = false) -> String? {
        let face = emphasis ? bold : light
        let present = availability.installed?.contains(face) ?? isInstalled(face)
        return present ? face : nil
    }

    static func text(_ style: Font.TextStyle, emphasis: Bool = false) -> Font {
        guard let face = name(emphasis: emphasis) else {
            return .system(style, weight: emphasis ? .bold : nil)
        }
        // Scale from the default content size exactly once, in the view's environment.
        let size = UIFont.preferredFont(forTextStyle: style.uiStyle, compatibleWith: standardSize).pointSize
        return .custom(face, size: size, relativeTo: style)
    }

    static func font(_ size: CGFloat, emphasis: Bool = false, relativeTo style: Font.TextStyle = .body) -> Font {
        if let face = name(emphasis: emphasis) {
            return .custom(face, size: size, relativeTo: style)
        }
        return systemFont(size, emphasis: emphasis, relativeTo: style)
    }

    static func systemFont(_ size: CGFloat, emphasis: Bool, relativeTo style: Font.TextStyle) -> Font {
        // SwiftUI resolves the style inside the local Dynamic Type range.
        if #available(iOS 26, *) {
            let base = UIFont.preferredFont(forTextStyle: style.uiStyle, compatibleWith: standardSize).pointSize
            return Font.system(style, weight: emphasis ? .bold : .regular).scaled(by: size / base)
        }
        // On earlier releases custom(relativeTo:) uses the system font while
        // the requested face is unavailable, preserving the same local scaling.
        return Font.custom(emphasis ? bold : light, size: size, relativeTo: style)
            .weight(emphasis ? .bold : .regular)
    }

    static func fixed(_ size: CGFloat, emphasis: Bool = false) -> Font {
        if let face = name(emphasis: emphasis) { return .custom(face, fixedSize: size) }
        return .system(size: size, weight: emphasis ? .bold : .regular)
    }

    static func unscaledFont(_ size: CGFloat, emphasis: Bool) -> UIFont {
        name(emphasis: emphasis).flatMap { UIFont(name: $0, size: size) }
            ?? .systemFont(ofSize: size, weight: emphasis ? .bold : .regular)
    }

    static func uiFont(_ size: CGFloat, emphasis: Bool = false, relativeTo style: UIFont.TextStyle = .body) -> UIFont {
        UIFontMetrics(forTextStyle: style).scaledFont(for: unscaledFont(size, emphasis: emphasis))
    }

    private static let standardSize = UITraitCollection(preferredContentSizeCategory: .large)
}

private extension Font.TextStyle {
    var uiStyle: UIFont.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .body: .body
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        @unknown default: .body
        }
    }
}
