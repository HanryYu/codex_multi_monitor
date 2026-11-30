import Foundation

extension Notification.Name {
    static let menuBarTextChanged = Notification.Name("CodexMonitor.menuBarTextChanged")
}

@main
struct MonitorTests {
    @MainActor
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AntigravityMonitorTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cacheURL = directory.appendingPathComponent("quota.json")
        let credentialURL = directory.appendingPathComponent("configured")
        let suite = "CodexMonitor.AntigravityMonitorTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = AntigravityQuotaMonitor(cacheURL: cacheURL, credentialURL: credentialURL, defaults: defaults)
        precondition(monitor.isEnabled && !monitor.isConfigured && !monitor.isVisible && monitor.snapshot == nil)
        precondition(AntigravityQuotaPreferences.isEnabled(defaults: defaults))
        precondition(!AntigravityQuotaPreferences.isConfigured(defaults: defaults))
        try Data().write(to: credentialURL)
        monitor.refresh()
        precondition(monitor.isVisible && monitor.isConfigured && monitor.snapshot == nil)
        precondition(!AntigravityQuotaPreferences.isConfigured(defaults: defaults), "Automatic discovery must not create a manual preference")
        try FileManager.default.removeItem(at: credentialURL)
        monitor.refresh()
        precondition(!monitor.isConfigured && !monitor.isVisible)

        // Adding the local provider can show a waiting state before any cache or credential exists.
        AntigravityQuotaPreferences.enable(defaults: defaults)
        monitor.refresh()
        precondition(monitor.isConfigured && monitor.isVisible && monitor.isEnabled)
        precondition(!monitor.hasLocalInstallation && monitor.snapshot == nil)
        AntigravityQuotaPreferences.setEnabled(false, defaults: defaults)
        monitor.refresh()
        precondition(monitor.isConfigured && !monitor.isVisible && !monitor.isEnabled)
        let data = Data(#"{"quota":{"gemini-5h":{"remaining_fraction":0.75}}}"#.utf8)
        try AntigravityQuotaStore.capture(data, at: cacheURL, now: Date().addingTimeInterval(-600))
        monitor.refresh()
        precondition(monitor.snapshot?.buckets.count == 1)
        precondition(!monitor.isVisible && !monitor.isEnabled, "New quota captures must not undo an explicit hide")
        precondition(monitor.isStale)
        AntigravityQuotaPreferences.enable(defaults: defaults)
        monitor.refresh()
        precondition(monitor.isVisible && monitor.isEnabled && monitor.snapshot?.buckets.count == 1)
        try AntigravityQuotaStore.capture(data, at: cacheURL, now: Date().addingTimeInterval(600))
        monitor.refresh(force: true)
        precondition(monitor.isStale, "A future capture must not be presented as current")
        try Data("bad cache".utf8).write(to: cacheURL)
        monitor.refresh()
        precondition(monitor.snapshot?.buckets.count == 1 && monitor.readFailed)
        try AntigravityQuotaStore.capture(data, at: cacheURL)
        monitor.refresh()
        precondition(!monitor.readFailed && !monitor.isStale)
        monitor.start()
        let beforeTick = monitor.checkedAt
        for _ in 0..<100 { monitor.start() }
        precondition(monitor.checkedAt == beforeTick, "Repeated start must not refresh and trigger a subscription loop")
        RunLoop.main.run(until: Date().addingTimeInterval(2.5))
        precondition(monitor.checkedAt > beforeTick, "Active monitor must poll the cache")
        monitor.stop()
        let afterStop = monitor.checkedAt
        RunLoop.main.run(until: Date().addingTimeInterval(2.5))
        precondition(monitor.checkedAt == afterStop, "Stopped monitor must not poll")
        try FileManager.default.removeItem(at: cacheURL)
        monitor.refresh()
        precondition(monitor.snapshot == nil && monitor.isVisible)
        precondition(!monitor.hasLocalInstallation && monitor.isConfigured, "Explicitly enabled provider remains configured without credentials or a cache")
        print("AntigravityQuotaMonitor: automatic and explicit configuration, hiding and restoring, cache refresh, stale and malformed cache handling, idempotent start, and stop lifecycle passed")
    }
}
