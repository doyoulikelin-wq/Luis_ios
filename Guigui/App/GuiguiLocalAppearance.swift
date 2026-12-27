import Combine
import SwiftUI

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

    func body(content: Content) -> some View {
        let center = NotificationCenter.default
        content
            .preferredColorScheme(scheme)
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
