import SwiftUI
import UIKit

/// Tianji reading text. Pass the same unscaled size for prose and emphasis.
enum GuiguiKai {
    private static func face(_ size: CGFloat, emphasis: Bool) -> (name: String, size: CGFloat) {
        emphasis ? ("LXGWWenKaiGB-Medium", size + 1) : ("LXGWWenKaiGB-Regular", size)
    }

    // Leave Core Text's default cascade intact for missing characters and emoji clusters.
    static func font(_ size: CGFloat, emphasis: Bool = false) -> Font {
        let style = face(size, emphasis: emphasis)
        return .custom(style.name, size: style.size, relativeTo: .body)
    }

    static func uiFont(_ size: CGFloat, emphasis: Bool = false) -> UIFont {
        let style = face(size, emphasis: emphasis)
        let base = UIFont(name: style.name, size: style.size)
            ?? .systemFont(ofSize: style.size, weight: emphasis ? .medium : .regular)
        return UIFontMetrics(forTextStyle: .body).scaledFont(for: base)
    }
}
