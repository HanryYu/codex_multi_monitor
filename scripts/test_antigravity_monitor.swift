import Foundation

@main
struct MonitorTests {
    @MainActor
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AntigravityMonitorTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cacheURL = directory.appendingPathComponent("quota.json")
        let credentialURL = directory.appendingPathComponent("configured")
        let monitor = AntigravityQuotaMonitor(cacheURL: cacheURL, credentialURL: credentialURL)
        precondition(!monitor.isVisible && monitor.snapshot == nil)
        try Data().write(to: credentialURL)
        monitor.refresh()
        precondition(monitor.isVisible && monitor.snapshot == nil)
        let data = Data(#"{"quota":{"gemini-5h":{"remaining_fraction":0.75}}}"#.utf8)
        try AntigravityQuotaStore.capture(data, at: cacheURL, now: Date().addingTimeInterval(-600))
        monitor.refresh()
        precondition(monitor.snapshot?.buckets.count == 1)
        precondition(monitor.isStale)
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
        print("AntigravityQuotaMonitor: visibility, cache refresh, stale and malformed cache handling, idempotent start, and stop lifecycle passed")
    }
}
