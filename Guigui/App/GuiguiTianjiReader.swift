import SwiftUI

struct TianjiAnswerAnchorKey: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]

    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

// The sky extends beneath the shared composer. Its reading area ends exactly at
// the editor's top edge, including when attachments or the keyboard change height.
struct TianjiReader<Stage: View>: View {
    let card: CGRect?
    let page: CGSize
    let insets: EdgeInsets
    let viewportHeight: CGFloat
    @FocusState.Binding var focused: Bool
    let onCollapse: () -> Void
    @ViewBuilder let stage: () -> Stage
    @EnvironmentObject private var store: GuiguiStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false
    @State private var transitionCard: CGRect?

    private var source: CGRect? {
        guard !reduceMotion, let card else { return nil }
        let visible = card.intersection(CGRect(x: 0, y: 0, width: page.width, height: viewportHeight))
        guard !visible.isEmpty else { return nil }
        return visible.offsetBy(dx: insets.leading, dy: insets.top)
    }

    private func close() {
        guard expanded else { return }
        // Freeze the clipping path for this leg. The keyboard and streaming row
        // can otherwise change the resolved anchor halfway through a collapse.
        transitionCard = source
        focused = false
        let selection = store.selection
        let animation: Animation = source == nil ? .easeOut(duration: 0.16)
            : .timingCurve(0.32, 0.02, 0.25, 1, duration: 0.44)
        withAnimation(animation, completionCriteria: .removed) {
            expanded = false
        } completion: {
            if store.selection == selection && !expanded { store.chat.show(.renli) }
        }
    }

    private var header: some View {
        Text("天机")
            .font(GuiguiType.font(22, emphasis: true, relativeTo: .title2))
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .foregroundStyle(Color(red: 1, green: 0.89, blue: 0.67))
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, minHeight: 48)
            .overlay(alignment: .leading) {
                Button(action: close) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 46).contentShape(Rectangle())
                }
                .padding(.leading, 10)
                .accessibilityLabel("收回天机，返回对话")
                .accessibilityIdentifier("chat.star.close")
            }
            .shadow(color: .black.opacity(0.8), radius: 4)
    }

    var body: some View {
        let size = CGSize(width: page.width + insets.leading + insets.trailing,
                          height: page.height + insets.top + insets.bottom)
        VStack(spacing: 0) {
            header
            stage().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: page.width, height: viewportHeight, alignment: .top)
        .padding(.top, insets.top)
        .padding(.leading, insets.leading)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .modifier(TianjiReveal(card: transitionCard, size: size, progress: expanded ? 1 : 0))
        .offset(x: -insets.leading, y: -insets.top)
        .environment(\.colorScheme, .dark)
        .accessibilityAction(.escape, close)
        // Keep the palette change out of the keyboard dismissal layout update.
        .onChange(of: expanded) { _, open in
            if !open { onCollapse() }
        }
        .onAppear {
            transitionCard = source
            let animation: Animation = source == nil ? .easeOut(duration: 0.16)
                : .timingCurve(0.22, 0.72, 0.12, 1, duration: 0.59)
            withAnimation(animation) { expanded = true }
        }
    }
}

// Animate only the window onto the landscape. The real scroll view and its
// selectable text are laid out at the final width even on the first frame.
private struct TianjiReveal: ViewModifier, Animatable {
    let card: CGRect?
    let size: CGSize
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let rect = card ?? CGRect(origin: .zero, size: size)
        let remaining = card == nil ? 0 : 1 - progress
        let dx = (rect.minX + rect.width * 0.62 - size.width * 0.5) * 0.12
        let dy = (rect.minY + rect.height * 0.48 - size.height * 0.6) * 0.14
        content
            .opacity(max(0, 1 - Double(remaining) / 0.24))
            .background {
                TianjiInkBackground()
                    .scaleEffect(1 + 0.14 * remaining, anchor: UnitPoint(x: 0.5, y: 0.6))
                    .offset(x: dx * remaining, y: dy * remaining)
                    // The touch surface stays in page coordinates, behind the text and its wash.
                    .frame(width: size.width, height: size.height)
                    .tianjiInkInteraction()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
            .mask(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 22 * remaining, style: .continuous)
                    .frame(width: size.width + (rect.width - size.width) * remaining,
                           height: size.height + (rect.height - size.height) * remaining)
                    .offset(x: rect.minX * remaining, y: rect.minY * remaining)
            }
            .opacity(Double(card == nil ? progress : min(1, progress * 8)))
    }
}
