import Foundation

extension Notification.Name {
    static let menuBarTextChanged = Notification.Name("CodexMonitor.menuBarTextChanged")
}

@main
enum AntigravityMenuBarTests {
    static let now = Date(timeIntervalSince1970: 1_796_030_400)

    static func main() throws {
        try preferences()
        snapshots()
        print("Antigravity menu bar tests passed: legacy selections, mixed sources, independent periods, exact bucket matching, percentages, stale and unavailable data, and unchanged account snapshots.")
    }

    static func preferences() throws {
        let suite = "CodexMonitor.AntigravityMenuBarTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = UUID(), second = UUID(), deleted = UUID()
        let gemini = MenuBarQuotaSource.antigravity(.gemini)
        let thirdParty = MenuBarQuotaSource.antigravity(.thirdParty)
        let firstSource = MenuBarQuotaSource.account(first)
        let secondSource = MenuBarQuotaSource.account(second)
        precondition(AntigravityQuotaGroup.sources == [gemini, thirdParty])
        precondition(AntigravityQuotaGroup.gemini.title == "Gemini")
        precondition(AntigravityQuotaGroup.thirdParty.title == "Claude / GPT")
        precondition(gemini.id == "antigravity:gemini" && thirdParty.id == "antigravity:thirdParty")
        precondition(firstSource.accountID == first && gemini.accountID == nil)

        // Local AG sources do not change the old implicit single-account choice.
        precondition(MenuBarQuotaPreferences.selectedSources(availableAccountIDs: [], defaults: defaults).isEmpty)
        precondition(MenuBarQuotaPreferences.selectedSources(availableAccountIDs: [first], defaults: defaults) == [firstSource])
        precondition(MenuBarQuotaPreferences.selectedSources(availableAccountIDs: [first, second], defaults: defaults).isEmpty)
        precondition(defaults.object(forKey: MenuBarQuotaPreferences.sourceIDsKey) == nil)
        precondition(defaults.object(forKey: MenuBarQuotaPreferences.accountIDsKey) == nil)
        precondition(AntigravityQuotaPreferences.isEnabled(defaults: defaults))
        precondition(!AntigravityQuotaPreferences.isConfigured(defaults: defaults))
        AntigravityQuotaPreferences.enable(defaults: defaults)
        precondition(MenuBarQuotaPreferences.selectedSources(availableAccountIDs: [first], defaults: defaults) == [firstSource])
        precondition(defaults.object(forKey: MenuBarQuotaPreferences.sourceIDsKey) == nil, "Adding the provider must not automatically select a ring")

        // Read the exact old wire format, including duplicates and a deleted account.
        let oldData = try JSONEncoder().encode([second, first, second, deleted])
        let oldValue = String(decoding: oldData, as: UTF8.self)
        defaults.set(oldValue, forKey: MenuBarQuotaPreferences.accountIDsKey)
        precondition(MenuBarQuotaPreferences.selectedSources(availableAccountIDs: [first, second], defaults: defaults) == [secondSource, firstSource])
        precondition(MenuBarQuotaPreferences.selectedSources(availableAccountIDs: [first], defaults: defaults) == [firstSource])
        precondition(defaults.string(forKey: MenuBarQuotaPreferences.accountIDsKey) == oldValue)
        precondition(defaults.object(forKey: MenuBarQuotaPreferences.sourceIDsKey) == nil)
        defaults.set("[]", forKey: MenuBarQuotaPreferences.accountIDsKey)
        precondition(MenuBarQuotaPreferences.selectedSources(availableAccountIDs: [first], defaults: defaults).isEmpty)
        defaults.set("invalid JSON", forKey: MenuBarQuotaPreferences.accountIDsKey)
        precondition(MenuBarQuotaPreferences.selectedSources(availableAccountIDs: [first], defaults: defaults).isEmpty)
        defaults.set(oldValue, forKey: MenuBarQuotaPreferences.accountIDsKey)

        MenuBarQuotaPreferences.saveSources([thirdParty, secondSource, gemini, thirdParty, firstSource], defaults: defaults)
        let expected = [thirdParty, secondSource, gemini, firstSource]
        precondition(MenuBarQuotaPreferences.selectedSources(availableAccountIDs: [first, second], defaults: defaults) == expected)
        precondition(defaults.string(forKey: MenuBarQuotaPreferences.accountIDsKey) == oldValue, "Saving sources must not rewrite the legacy account selection")
        let savedSourceValue = defaults.string(forKey: MenuBarQuotaPreferences.sourceIDsKey)
        precondition(MenuBarQuotaPreferences.selectedSources(availableAccountIDs: [], defaults: defaults) == [thirdParty, gemini], "Local sources stay selected without an account or cache")
        precondition(defaults.string(forKey: MenuBarQuotaPreferences.sourceIDsKey) == savedSourceValue)
        precondition(MenuBarQuotaPreferences.selectedSources(availableAccountIDs: [first, second], defaults: UserDefaults(suiteName: suite)!) == expected)

        AntigravityQuotaPreferences.setEnabled(false, defaults: defaults)
        precondition(MenuBarQuotaPreferences.selectedSources(availableAccountIDs: [first, second], defaults: defaults) == [secondSource, firstSource])
        precondition(MenuBarQuotaPreferences.selectedSources(availableAccountIDs: [], defaults: defaults).isEmpty)
        precondition(defaults.string(forKey: MenuBarQuotaPreferences.sourceIDsKey) == savedSourceValue, "Hiding must preserve the raw selection")
        precondition(defaults.string(forKey: MenuBarQuotaPreferences.accountIDsKey) == oldValue)
        AntigravityQuotaPreferences.enable(defaults: defaults)
        precondition(MenuBarQuotaPreferences.selectedSources(availableAccountIDs: [first, second], defaults: defaults) == expected, "Adding again must restore the previous rings in order")
        AntigravityQuotaPreferences.setEnabled(false, defaults: defaults)
        MenuBarQuotaPreferences.saveSources([secondSource], defaults: defaults)
        precondition(!AntigravityQuotaPreferences.isEnabled(defaults: defaults), "Saving account-only rings must not enable the local provider")
        precondition(defaults.string(forKey: MenuBarQuotaPreferences.accountIDsKey) == oldValue)
        MenuBarQuotaPreferences.saveSources(expected, defaults: defaults)
        precondition(AntigravityQuotaPreferences.isEnabled(defaults: defaults), "Selecting an AG ring explicitly must enable its provider")
        precondition(MenuBarQuotaPreferences.selectedSources(availableAccountIDs: [first, second], defaults: defaults) == expected)

        let mixedIDs = [gemini.id, MenuBarQuotaSource.account(deleted).id, "unknown:source", secondSource.id, gemini.id, thirdParty.id]
        defaults.set(String(decoding: try JSONEncoder().encode(mixedIDs), as: UTF8.self), forKey: MenuBarQuotaPreferences.sourceIDsKey)
        precondition(MenuBarQuotaPreferences.selectedSources(availableAccountIDs: [first, second], defaults: defaults) == [gemini, secondSource, thirdParty])
        MenuBarQuotaPreferences.saveSources([], defaults: defaults)
        precondition(MenuBarQuotaPreferences.selectedSources(availableAccountIDs: [first], defaults: defaults).isEmpty)
        for invalid in ["invalid JSON", "{}", "[1]", "null"] {
            defaults.set(invalid, forKey: MenuBarQuotaPreferences.sourceIDsKey)
            precondition(MenuBarQuotaPreferences.selectedSources(availableAccountIDs: [first], defaults: defaults).isEmpty, "An invalid new preference must not fall back to the old selection")
        }
        defaults.set(42, forKey: MenuBarQuotaPreferences.sourceIDsKey)
        precondition(MenuBarQuotaPreferences.selectedSources(availableAccountIDs: [first], defaults: defaults).isEmpty)

        // Existing UUID window settings remain shared with the account source API.
        MenuBarQuotaPreferences.setQuotaWindow(.weekly, for: first, defaults: defaults)
        precondition(MenuBarQuotaPreferences.quotaWindow(for: firstSource, defaults: defaults) == .weekly)
        MenuBarQuotaPreferences.setQuotaWindow(.fiveHour, for: firstSource, defaults: defaults)
        precondition(MenuBarQuotaPreferences.quotaWindow(for: first, defaults: defaults) == .fiveHour)
        defaults.set("weekly", forKey: "CodexMonitor.menuBarAppearance.quotaWindow")
        MenuBarQuotaPreferences.migrateLegacyQuotaWindow(for: [firstSource, gemini, secondSource, thirdParty].compactMap(\.accountID), defaults: defaults)
        precondition(MenuBarQuotaPreferences.quotaWindow(for: firstSource, defaults: defaults) == .fiveHour)
        precondition(MenuBarQuotaPreferences.quotaWindow(for: secondSource, defaults: defaults) == .weekly)
        precondition(MenuBarQuotaPreferences.quotaWindow(for: gemini, defaults: defaults) == .fiveHour)
        precondition(MenuBarQuotaPreferences.quotaWindow(for: thirdParty, defaults: defaults) == .fiveHour)

        MenuBarQuotaPreferences.setQuotaWindow(.weekly, for: gemini, defaults: defaults)
        precondition(MenuBarQuotaPreferences.quotaWindow(for: gemini, defaults: defaults) == .weekly)
        precondition(MenuBarQuotaPreferences.quotaWindow(for: thirdParty, defaults: defaults) == .fiveHour)
        MenuBarQuotaPreferences.setQuotaWindow(.weekly, for: thirdParty, defaults: defaults)
        MenuBarQuotaPreferences.setQuotaWindow(.fiveHour, for: gemini, defaults: defaults)
        let reopened = UserDefaults(suiteName: suite)!
        precondition(MenuBarQuotaPreferences.quotaWindow(for: gemini, defaults: reopened) == .fiveHour)
        precondition(MenuBarQuotaPreferences.quotaWindow(for: thirdParty, defaults: reopened) == .weekly)
        precondition(MenuBarQuotaPreferences.quotaWindow(for: firstSource, defaults: reopened) == .fiveHour)
        precondition(MenuBarQuotaPreferences.quotaWindow(for: secondSource, defaults: reopened) == .weekly)
    }

    static func snapshots() {
        let values = [bucket("gemini-5h", 0.75), bucket("gemini-weekly", 0.6), bucket("3p-5h", 0.5), bucket("3p-weekly", 0.2)]
        let snapshot = quota(values)
        for (group, window, expected) in [(AntigravityQuotaGroup.gemini, MenuBarQuotaWindow.fiveHour, 75),
                                           (.gemini, .weekly, 60), (.thirdParty, .fiveHour, 50), (.thirdParty, .weekly, 20)] {
            let ring = MenuBarQuotaSnapshot(antigravity: snapshot, group: group, preferredWindow: window, now: now)
            precondition(ring.remainingPercent == expected && ring.usedPercent == 100 - expected)
            precondition(ring.actualWindow == window)
            precondition(ring.percentage(showRemaining: true) == expected)
            precondition(ring.percentage(showRemaining: false) == 100 - expected)
        }
        for (fraction, expected, level) in [(0.0, 0, MenuBarQuotaSnapshot.Level.critical), (0.2, 20, .critical),
                                            (0.21, 21, .warning), (0.5, 50, .warning), (0.51, 51, .healthy),
                                            (0.755, 76, .healthy), (1.0, 100, .healthy)] {
            let ring = ring(quota([bucket("gemini-5h", fraction)]))
            precondition(ring.remainingPercent == expected && ring.level == level)
        }

        unknown(ring(nil))
        unknown(ring(snapshot, readFailed: true))
        unknown(ring(quota(values, age: 300)))
        unknown(ring(quota(values, age: 301)))
        unknown(ring(quota(values, age: -1)))
        precondition(ring(quota(values, age: 299.999)).remainingPercent == 75)
        unknown(ring(AntigravityQuotaSnapshot(capturedAt: Date(timeIntervalSince1970: .nan), planTier: nil, modelName: nil, buckets: values)))
        unknown(MenuBarQuotaSnapshot(antigravity: snapshot, group: .gemini, preferredWindow: .fiveHour, now: Date(timeIntervalSince1970: .infinity)))
        unknown(ring(quota([])))
        unknown(ring(quota([bucket("3p-5h", 1)])))
        unknown(ring(quota([bucket("gemini-weekly", 1)])))
        unknown(MenuBarQuotaSnapshot(antigravity: quota([bucket("gemini-5h", 1)]), group: .gemini, preferredWindow: .weekly, now: now))
        unknown(ring(quota([bucket("gemini-5h", 0.75), bucket("gemini-5h", 0.5)])))
        unknown(ring(quota([bucket("gemini-5h", 1, disabled: true)])))
        unknown(ring(quota([bucket("gemini-5h", nil)])))
        unknown(ring(quota([bucket("gemini-5h", nil, amount: 500)])))
        for invalid in [-0.1, 1.01, .nan, .infinity, -.infinity] {
            unknown(ring(quota([bucket("gemini-5h", invalid)])))
        }
        unknown(ring(quota([bucket("gemini-5h", 0.5, amount: -.infinity)])))

        // The existing account path keeps its weekly-to-five-hour fallback.
        let accountUsage = UsageResponse(planType: "test", rateLimit: RateLimit(allowed: true, limitReached: false,
            primaryWindow: WindowUsage(usedPercent: 28, limitWindowSeconds: 18_000, resetAfterSeconds: 100, resetAt: 1000),
            secondaryWindow: nil))
        let account = MenuBarQuotaSnapshot(usage: accountUsage, preferredWindow: .weekly)
        precondition(account.remainingPercent == 72 && account.actualWindow == .fiveHour)
        precondition(MenuBarQuotaSnapshot(usedPercent: 25).actualWindow == nil)
    }

    static func bucket(_ id: String, _ fraction: Double?, amount: Double? = nil, disabled: Bool = false) -> AntigravityQuotaBucket {
        AntigravityQuotaBucket(id: id, remainingFraction: fraction, remainingAmount: amount, resetAt: nil, disabled: disabled)
    }

    static func quota(_ buckets: [AntigravityQuotaBucket], age: TimeInterval = 0) -> AntigravityQuotaSnapshot {
        AntigravityQuotaSnapshot(capturedAt: now.addingTimeInterval(-age), planTier: nil, modelName: nil, buckets: buckets)
    }

    static func ring(_ snapshot: AntigravityQuotaSnapshot?, readFailed: Bool = false) -> MenuBarQuotaSnapshot {
        MenuBarQuotaSnapshot(antigravity: snapshot, group: .gemini, preferredWindow: .fiveHour, now: now, readFailed: readFailed)
    }

    static func unknown(_ snapshot: MenuBarQuotaSnapshot) {
        precondition(snapshot.usedPercent == nil && snapshot.remainingPercent == nil && snapshot.actualWindow == nil && snapshot.level == .unknown)
    }
}
