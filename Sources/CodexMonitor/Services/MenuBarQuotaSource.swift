import Foundation

enum AntigravityQuotaGroup: String, CaseIterable, Hashable {
    case gemini
    case thirdParty

    static let sources: [MenuBarQuotaSource] = allCases.map(MenuBarQuotaSource.antigravity)

    var title: String {
        switch self {
        case .gemini: return "Gemini"
        case .thirdParty: return "Claude / GPT"
        }
    }

    func bucketID(for window: MenuBarQuotaWindow) -> String {
        let prefix = self == .gemini ? "gemini" : "3p"
        let period = window == .fiveHour ? "5h" : "weekly"
        return "\(prefix)-\(period)"
    }
}

enum MenuBarQuotaSource: Hashable, Identifiable {
    case account(UUID)
    case antigravity(AntigravityQuotaGroup)

    var id: String {
        switch self {
        case .account(let accountID): return "account:\(accountID.uuidString)"
        case .antigravity(let group): return "antigravity:\(group.rawValue)"
        }
    }

    var accountID: UUID? {
        guard case .account(let accountID) = self else { return nil }
        return accountID
    }

    fileprivate init?(id: String) {
        let parts = id.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        switch parts[0] {
        case "account":
            guard let accountID = UUID(uuidString: String(parts[1])) else { return nil }
            self = .account(accountID)
        case "antigravity":
            guard let group = AntigravityQuotaGroup(rawValue: String(parts[1])) else { return nil }
            self = .antigravity(group)
        default:
            return nil
        }
    }
}

extension MenuBarQuotaPreferences {
    static let sourceIDsKey = "CodexMonitor.menuBarQuotaSourceIDs"
    private static let antigravityWindowsKey = "CodexMonitor.menuBarAntigravityQuotaWindows"

    static func selectedSources(availableAccountIDs: [UUID], defaults: UserDefaults = .standard) -> [MenuBarQuotaSource] {
        guard defaults.object(forKey: sourceIDsKey) != nil else {
            // Resolve the old account-only default before adding local sources.
            // Merely opening settings must not rewrite an existing preference.
            return selectedAccountIDs(available: availableAccountIDs, defaults: defaults).map(MenuBarQuotaSource.account)
        }
        guard let encoded = defaults.string(forKey: sourceIDsKey),
              let data = encoded.data(using: .utf8),
              let savedIDs = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        let accounts = Set(availableAccountIDs)
        let antigravityEnabled = AntigravityQuotaPreferences.isEnabled(defaults: defaults)
        var seen = Set<MenuBarQuotaSource>()
        return savedIDs.compactMap(MenuBarQuotaSource.init(id:)).filter { source in
            if let accountID = source.accountID, !accounts.contains(accountID) { return false }
            if case .antigravity = source, !antigravityEnabled { return false }
            return seen.insert(source).inserted
        }
    }

    static func saveSources(_ sources: [MenuBarQuotaSource], defaults: UserDefaults = .standard) {
        var seen = Set<MenuBarQuotaSource>()
        let ids = sources.filter { seen.insert($0).inserted }.map(\.id)
        let data = (try? JSONEncoder().encode(ids)) ?? Data("[]".utf8)
        defaults.set(String(decoding: data, as: UTF8.self), forKey: sourceIDsKey)
        if sources.contains(where: { if case .antigravity = $0 { return true }; return false }) {
            defaults.set(true, forKey: AntigravityQuotaPreferences.enabledKey)
        }
        NotificationCenter.default.post(name: .menuBarTextChanged, object: nil)
    }

    static func quotaWindow(for source: MenuBarQuotaSource, defaults: UserDefaults = .standard) -> MenuBarQuotaWindow {
        switch source {
        case .account(let accountID):
            return quotaWindow(for: accountID, defaults: defaults)
        case .antigravity(let group):
            let saved = defaults.dictionary(forKey: antigravityWindowsKey)?[group.rawValue] as? String
            return saved.flatMap(MenuBarQuotaWindow.init(rawValue:)) ?? .fiveHour
        }
    }

    static func setQuotaWindow(_ window: MenuBarQuotaWindow, for source: MenuBarQuotaSource, defaults: UserDefaults = .standard) {
        switch source {
        case .account(let accountID):
            setQuotaWindow(window, for: accountID, defaults: defaults)
        case .antigravity(let group):
            var windows = defaults.dictionary(forKey: antigravityWindowsKey) ?? [:]
            windows[group.rawValue] = window.rawValue
            defaults.set(windows, forKey: antigravityWindowsKey)
            NotificationCenter.default.post(name: .menuBarTextChanged, object: nil)
        }
    }
}

extension MenuBarQuotaSnapshot {
    init(
        antigravity: AntigravityQuotaSnapshot?,
        group: AntigravityQuotaGroup,
        preferredWindow: MenuBarQuotaWindow,
        now: Date = Date(),
        readFailed: Bool = false
    ) {
        guard !readFailed, let antigravity else {
            self.init(usedPercent: nil)
            return
        }
        let age = now.timeIntervalSince(antigravity.capturedAt)
        let matches = antigravity.buckets.filter { $0.id == group.bucketID(for: preferredWindow) }
        guard age.isFinite, age >= 0, age < 5 * 60,
              matches.count == 1, let bucket = matches.first, !bucket.disabled,
              let fraction = bucket.remainingFraction, fraction.isFinite, (0...1).contains(fraction),
              bucket.remainingAmount.map({ $0.isFinite && $0 >= 0 }) ?? true,
              bucket.resetAt.map({ $0.timeIntervalSince1970.isFinite }) ?? true else {
            self.init(usedPercent: nil)
            return
        }
        self.init(usedPercent: 100 - Int((fraction * 100).rounded()), actualWindow: preferredWindow)
    }
}
