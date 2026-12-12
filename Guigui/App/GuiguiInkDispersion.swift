import SwiftUI

extension AnyTransition {
    static var guiguiInkDispersion: AnyTransition {
        .asymmetric(insertion: .opacity, removal: .modifier(
            active: GuiguiInkDispersion(progress: 1), identity: GuiguiInkDispersion(progress: 0)
        ))
    }
}

private struct GuiguiInkDispersion: ViewModifier, Animatable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let amount = min(max(progress, 0), 1)
        // Space for the wisps outside the lettering, without moving surrounding views.
        let margin: CGFloat = 28
        content
            .padding(margin)
            .layerEffect(
                ShaderLibrary.guiguiInkDispersion(.float(Float(amount))),
                maxSampleOffset: CGSize(width: margin, height: margin),
                // Keep the identity pass ready at rest. Compiling a shader on the first
                // tap can consume most of the short transition on a cold launch.
                isEnabled: !reduceMotion
            )
            .padding(-margin)
            .opacity(reduceMotion ? 1 - Double(amount) : (amount < 1 ? 1 : 0))
    }
}
