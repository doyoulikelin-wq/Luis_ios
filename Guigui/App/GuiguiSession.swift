import Foundation
import Security

struct GuiguiSession: Codable {
    let token: String
    let expires_at: String
    let username: String

    // Optional only so pre-registration Keychain records can be decoded and retired.
    var phone: String?
    var role: String?

    var isRegistered: Bool { phone?.isEmpty == false && ["user", "admin"].contains(role ?? "") }

    var deadline: Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: expires_at) ?? ISO8601DateFormatter().date(from: expires_at)
    }
}

enum GuiguiVault {
    private static var query: [String: Any] {
        #if GUIGUI_STREAM_TEST && targetEnvironment(simulator)
        let service = "guigui.stream-test.session"
        #else
        let service = "guigui.session.v1"
        #endif
        return [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "current"]
    }

    static func load() throws -> GuiguiSession? {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw GuiguiFailure.local("请解锁设备后再读取登录状态。")
        }
        return try JSONDecoder().decode(GuiguiSession.self, from: data)
    }

    static func save(_ session: GuiguiSession) throws {
        let data = try JSONEncoder().encode(session)
        let updated = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw GuiguiFailure.local("无法保存登录状态。") }
        var record = query
        record[kSecValueData as String] = data
        record[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(record as CFDictionary, nil) == errSecSuccess else {
            throw GuiguiFailure.local("无法保存登录状态。")
        }
    }

    static func remove() {
        SecItemDelete(query as CFDictionary)
    }
}
