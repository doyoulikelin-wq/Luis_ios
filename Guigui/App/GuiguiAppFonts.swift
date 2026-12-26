import CoreText
import SwiftUI
import WidgetKit

/// Only the app asks Core Text to match the two system fonts. The first render
/// and the rest of startup never wait for a download.
@MainActor
enum GuiguiAppFonts {
    private static let faces = [GuiguiType.light, GuiguiType.bold]
    private static var matching = false

    static func facesToMatch(installed: Set<String>?, matching: Bool) -> [String] {
        guard !matching, let installed else { return [] }
        return faces.filter { !installed.contains($0) }
    }

    static func activate() {
        refresh()
        // Only a new foreground activation can retry a finished offline request.
        let missing = facesToMatch(installed: GuiguiType.availability.installed, matching: matching)
        guard !missing.isEmpty else { return }
        let descriptors = missing.map {
            CTFontDescriptorCreateWithAttributes([kCTFontNameAttribute: $0] as CFDictionary)
        }
        matching = CTFontDescriptorMatchFontDescriptorsWithProgressHandler(descriptors as CFArray, nil) {
            @Sendable state, _ in
            // Stalls are normal. Only didFinish ends the whole batch.
            if state == .didMatch || state == .didFinish {
                Task { @MainActor in
                    if state == .didFinish { matching = false }
                    refresh()
                }
            }
            return true
        }
    }

    static func refresh() {
        let fonts = GuiguiType.availability
        let first = fonts.installed == nil
        guard fonts.update(Set(faces.filter(GuiguiType.isInstalled))) else { return }
        nativeControls(updateVisible: !first)
        if !first {
            WidgetCenter.shared.reloadAllTimelines()
            GuiguiIslandController.refreshTypography()
        }
    }

    static func titled(_ source: UINavigationBarAppearance) -> UINavigationBarAppearance {
        let appearance = source.copy()
        appearance.titleTextAttributes[.font] = GuiguiType.uiFont(17, emphasis: true, relativeTo: .headline)
        appearance.largeTitleTextAttributes[.font] = GuiguiType.uiFont(34, emphasis: true, relativeTo: .largeTitle)
        return appearance
    }

    // An item's own toolbar background takes priority over the bar. Only edit
    // existing overrides, so nil still inherits UIKit's scroll-edge treatment.
    static func updateTitles(in bar: UINavigationBar) {
        bar.standardAppearance = titled(bar.standardAppearance)
        if let edge = bar.scrollEdgeAppearance { bar.scrollEdgeAppearance = titled(edge) }
        if let compact = bar.compactAppearance { bar.compactAppearance = titled(compact) }
        if let edge = bar.compactScrollEdgeAppearance { bar.compactScrollEdgeAppearance = titled(edge) }
        for item in bar.items ?? [] {
            if let standard = item.standardAppearance { item.standardAppearance = titled(standard) }
            if let edge = item.scrollEdgeAppearance { item.scrollEdgeAppearance = titled(edge) }
            if let compact = item.compactAppearance { item.compactAppearance = titled(compact) }
            if let edge = item.compactScrollEdgeAppearance { item.compactScrollEdgeAppearance = titled(edge) }
        }
    }

    // The native segmented track stays 32 pt tall even at accessibility sizes.
    // Keep the full standard subheadline range and leave room for the selected pill.
    static func segmentFont(emphasis: Bool, compatibleWith traits: UITraitCollection? = nil) -> UIFont {
        UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: GuiguiType.unscaledFont(15, emphasis: emphasis), maximumPointSize: 21, compatibleWith: traits)
    }

    static func nativeControls(updateVisible: Bool) {
        let button: [NSAttributedString.Key: Any] = [.font: GuiguiType.uiFont(17)]
        UINavigationBar.appearance().standardAppearance = titled(UINavigationBarAppearance())
        UIBarButtonItem.appearance(whenContainedInInstancesOf: [UINavigationBar.self])
            .setTitleTextAttributes(button, for: .normal)

        let segmentFonts: [(UIControl.State, UIFont)] = [
            (.normal, segmentFont(emphasis: false)),
            (.selected, segmentFont(emphasis: true))
        ]
        for (state, font) in segmentFonts {
            UISegmentedControl.appearance().setTitleTextAttributes([.font: font], for: state)
        }

        // UIAppearance only configures new controls. Update open sheets and stacks
        // in place without changing the navigation path or first responder.
        guard updateVisible else { return }
        func updateSegments(in view: UIView) {
            if let picker = view as? UISegmentedControl {
                for (state, font) in segmentFonts {
                    var attributes = picker.titleTextAttributes(for: state) ?? [:]
                    attributes[.font] = font
                    picker.setTitleTextAttributes(attributes, for: state)
                }
                return
            }
            view.subviews.forEach(updateSegments)
        }
        func apply(_ controller: UIViewController) {
            if let nav = controller as? UINavigationController, nav.isViewLoaded {
                let bar = nav.navigationBar
                updateTitles(in: bar)
                for item in bar.items ?? [] {
                    for action in (item.leftBarButtonItems ?? []) + (item.rightBarButtonItems ?? []) {
                        action.setTitleTextAttributes(button, for: .normal)
                    }
                    item.backBarButtonItem?.setTitleTextAttributes(button, for: .normal)
                }
            }
            controller.children.forEach(apply)
            if let sheet = controller.presentedViewController { apply(sheet) }
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            guard let window = scene.keyWindow else { continue }
            updateSegments(in: window)
            if let root = window.rootViewController { apply(root) }
        }
    }
}

// SwiftUI creates per-page appearances for toolbarBackground after the initial
// UIAppearance pass. Apply the same fonts once that page joins its stack.
private struct GuiguiNavigationFonts: UIViewControllerRepresentable {
    final class Controller: UIViewController {
        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            if let bar = navigationController?.navigationBar { GuiguiAppFonts.updateTitles(in: bar) }
        }
    }

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}
}

extension View {
    func guiguiNavigationFonts() -> some View {
        background(GuiguiNavigationFonts().frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true))
    }

    func guiguiInlineTitle(_ title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .title) {
                    GuiguiInlineTitleLabel(title: title)
                }
            }
    }
}

// Read font availability inside the toolbar so an open page updates in place.
private struct GuiguiInlineTitleLabel: View {
    let title: String

    var body: some View {
        Text(verbatim: title)
            .font(GuiguiType.text(.headline, emphasis: true))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .accessibilityAddTraits(.isHeader)
    }
}

struct GuiguiTypography: ViewModifier {
    @Environment(\.scenePhase) private var scene
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        content
            .font(GuiguiType.text(.body))
            .environment(\.guiguiFontRevision, GuiguiType.availability.revision)
            .onChange(of: scene, initial: true) { _, phase in
                if phase == .active { GuiguiAppFonts.activate() }
            }
            .onChange(of: typeSize) { _, _ in GuiguiAppFonts.nativeControls(updateVisible: true) }
            .onReceive(NotificationCenter.default
                .publisher(for: Notification.Name(kCTFontManagerRegisteredFontsChangedNotification as String))
                .receive(on: RunLoop.main)) { _ in GuiguiAppFonts.refresh() }
    }
}
