import Combine
import SwiftUI

// The window supplies the system status-bar style. Keep the actual local
// period independent so the chat below the moving mask never changes palette.
extension EnvironmentValues {
    @Entry var guiguiPageScheme: ColorScheme = .light
}

struct TianjiLightStatusBar: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

struct GuiguiLocalAppearance: ViewModifier {
    struct Period {
        let scheme: ColorScheme
        let nextChange: Date?

        init(at now: Date, timeZone: TimeZone = .autoupdatingCurrent) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let daylight = 7..<19
            let isDay = daylight.contains(calendar.component(.hour, from: now))
            scheme = isDay ? .light : .dark
            // Match the next local hour even on nights when the UTC offset changes.
            let hour = isDay ? daylight.upperBound : daylight.lowerBound
            nextChange = calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: 0, second: 0),
                                           matchingPolicy: .nextTime)
        }
    }

    @Environment(\.scenePhase) private var scene
    @State private var scheme = Period(at: .now).scheme
    @State private var clockRevision = 0
    @State private var lightStatusBar = false

    func body(content: Content) -> some View {
        let center = NotificationCenter.default
        content
            .environment(\.guiguiPageScheme, scheme)
            .preferredColorScheme(lightStatusBar ? .dark : scheme)
            .onPreferenceChange(TianjiLightStatusBar.self) { lightStatusBar = $0 }
            .onReceive(center.publisher(for: .NSSystemTimeZoneDidChange)
                .merge(with: center.publisher(for: .NSSystemClockDidChange),
                       center.publisher(for: UIApplication.significantTimeChangeNotification))
                .receive(on: DispatchQueue.main)) { _ in
                    // A clock adjustment can change the remaining delay even for the same deadline.
                    clockRevision += 1
                }
            .task(id: scene == .active ? clockRevision : nil) {
                guard scene == .active else { return }
                while !Task.isCancelled {
                    let now = Date.now
                    let period = Period(at: now)
                    scheme = period.scheme
                    guard let next = period.nextChange else { return }
                    try? await Task.sleep(for: .seconds(next.timeIntervalSince(now)), tolerance: .zero)
                }
            }
    }
}
