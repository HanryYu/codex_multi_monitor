import Foundation

enum AntigravityQuotaPreferences {
    static let enabledKey = "CodexMonitor.antigravityQuotaEnabled"

    static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        guard isConfigured(defaults: defaults) else { return true }
        return defaults.bool(forKey: enabledKey)
    }

    static func isConfigured(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) != nil
    }

    static func enable(defaults: UserDefaults = .standard) {
        setEnabled(true, defaults: defaults)
    }

    static func setEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: enabledKey)
        NotificationCenter.default.post(name: .menuBarTextChanged, object: nil)
    }
}
