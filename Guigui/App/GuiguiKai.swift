import SwiftUI
import UIKit

/// Tianji alone adds one point to the emphasized face before Dynamic Type scaling.
enum GuiguiKai {
    static func font(_ size: CGFloat, emphasis: Bool = false) -> Font {
        GuiguiType.font(emphasis ? size + 1 : size, emphasis: emphasis)
    }

    static func uiFont(_ size: CGFloat, emphasis: Bool = false) -> UIFont {
        GuiguiType.uiFont(emphasis ? size + 1 : size, emphasis: emphasis)
    }
}
