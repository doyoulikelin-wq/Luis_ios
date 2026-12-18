import Foundation

/// Only quantized paths and time ranges cross the app/extension boundary.
struct RippleSchedule: Codable, Sendable {
    struct Slot: Codable, Sendable {
        let date: Date
        let path: Int
        let rank: Double
        let settle: Bool
    }

    static let kind = "GuiguiRipple"
    static let group = "group.com.guoxue.guigui"
    let zone: String
    let expires: Date
    let paths: [Data]
    let slots: [Slot]

    func slot(at now: Date, zone current: TimeZone = .current) -> Slot? {
        guard zone == current.identifier, now < expires,
              let slot = slots.last(where: { $0.date <= now }), paths.indices.contains(slot.path)
        else { return nil }
        return slot
    }

    private static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("ripple-schedule.plist")
    }

    static func load() -> Self? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? PropertyListDecoder().decode(Self.self, from: data)
    }

    func save() throws {
        guard let url = Self.url else { throw CocoaError(.fileWriteNoPermission) }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(self).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func clear() {
        if let url { try? FileManager.default.removeItem(at: url) }
    }
}
