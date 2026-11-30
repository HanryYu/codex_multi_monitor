import Foundation

// swiftc Sources/CodexMonitor/Models/AntigravityQuota.swift Sources/CodexMonitor/Services/AntigravityQuotaStore.swift scripts/test_antigravity_quota.swift -o /tmp/test_antigravity_quota
@main
struct AntigravityQuotaTests {
    static let now = Date(timeIntervalSince1970: 1_796_030_400)

    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AntigravityQuotaTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cacheURL = directory.appendingPathComponent("nested/quota.json")
        let missing = try AntigravityQuotaStore.load(at: cacheURL)
        precondition(missing == nil)

        let input = Data("""
        {"quota":{"gemini-5h":{"remaining_fraction":0.75,"remaining_amount":90,"reset_at":"2026-11-30T16:00:00Z","token":"BUCKET_SECRET"},"3p-5h":{"remaining_fraction":0,"disabled":false}},"plan_tier":" pro ","model":{"id":"model-id","display_name":" Gemini ","api_key":"MODEL_SECRET"},"access_token":"TOP_SECRET","messages":["PRIVATE_MESSAGE"]}
        """.utf8)
        let first = try AntigravityQuotaStore.capture(input, at: cacheURL, now: now)
        precondition(first.capturedAt == now && first.planTier == "pro" && first.modelName == "Gemini")
        precondition(first.buckets.map(\.id) == ["3p-5h", "gemini-5h"])
        precondition(first.buckets[0].remainingFraction == 0 && !first.buckets[0].disabled)
        precondition(first.buckets[1].remainingFraction == 0.75 && first.buckets[1].remainingAmount == 90)
        precondition(first.buckets[1].resetAt == ISO8601DateFormatter().date(from: "2026-11-30T16:00:00Z"))
        let loaded = try AntigravityQuotaStore.load(at: cacheURL)
        precondition(loaded == first)
        let persisted = try Data(contentsOf: cacheURL)
        let savedText = String(decoding: persisted, as: UTF8.self)
        for forbidden in ["BUCKET_SECRET", "MODEL_SECRET", "TOP_SECRET", "PRIVATE_MESSAGE", "access_token", "messages", "api_key"] {
            precondition(!savedText.contains(forbidden), "Only quota metadata may be persisted")
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: cacheURL.path)
        precondition((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let directoryAttributes = try FileManager.default.attributesOfItem(atPath: cacheURL.deletingLastPathComponent().path)
        precondition((directoryAttributes[.posixPermissions] as? NSNumber)?.intValue == 0o700)

        let invalid = [
            "{", "[]", "{}", "{\"quota\":null}", "{\"quota\":[]}", "{\"quota\":{}}",
            "{\"quota\":{\"gemini-5h\":{}}}",
            "{\"quota\":{\"gemini-5h\":{\"remaining_fraction\":null}}}",
            "{\"quota\":{\"gemini-5h\":{\"remaining_fraction\":1.01}}}",
            "{\"quota\":{\"gemini-5h\":{\"remaining_fraction\":-0.01}}}",
            "{\"quota\":{\"gemini-5h\":{\"remaining_fraction\":true}}}",
            "{\"quota\":{\"gemini-5h\":{\"remaining_fraction\":\"0.5\"}}}",
            "{\"quota\":{\"gemini-5h\":{\"remaining_fraction\":1e400}}}",
            "{\"quota\":{\"gemini-5h\":{\"remaining_amount\":-1}}}",
            "{\"quota\":{\"gemini-5h\":{\"remaining_amount\":false}}}",
            "{\"quota\":{\"gemini-5h\":{\"disabled\":false}}}",
            "{\"quota\":{\"gemini-5h\":{\"remaining_fraction\":0.5,\"disabled\":1}}}",
            "{\"quota\":{\"../outside\":{\"remaining_fraction\":0.5}}}"
        ]
        for raw in invalid {
            try expectFailure { try AntigravityQuotaStore.capture(Data(raw.utf8), at: cacheURL, now: now) }
            let unchanged = try Data(contentsOf: cacheURL)
            precondition(unchanged == persisted, "Invalid input must preserve the previous cache")
        }
        try expectFailure {
            try AntigravityQuotaStore.capture(Data(repeating: 32, count: 1_048_577), at: cacheURL, now: now)
        }
        let unchanged = try Data(contentsOf: cacheURL)
        precondition(unchanged == persisted)

        let partial = try capture("""
        {"quota":{"gemini-5h":{"disabled":true},"3p-5h":{"remaining_amount":12},"invalid":{"remaining_fraction":2}},"model":{"id":"fallback-id"}}
        """, at: cacheURL)
        precondition(partial.buckets.count == 2 && partial.modelName == "fallback-id")
        let amountOnly = partial.buckets[0]
        let disabled = partial.buckets[1]
        precondition(amountOnly.remainingFraction == nil && amountOnly.remainingAmount == 12 && amountOnly.resetAt == nil)
        precondition(disabled.disabled && disabled.remainingFraction == nil && disabled.remainingAmount == nil)

        for raw in [
            "\"reset_at\":1796054400", "\"reset_time\":1796054400",
            "\"reset_at_ms\":1796054400000", "\"reset_time_ms\":1796054400000",
            "\"resets_at\":\"2026-11-30T16:00:00.000Z\""
        ] {
            let snapshot = try capture("{\"quota\":{\"gemini-5h\":{\"remaining_fraction\":1,\(raw)}}}", at: cacheURL)
            precondition(snapshot.buckets[0].resetAt == Date(timeIntervalSince1970: 1_796_054_400))
        }
        for raw in ["\"reset_at\":true", "\"reset_time\":-1", "\"reset_at\":\"in 5 hours\"", "\"reset_in\":18000"] {
            let snapshot = try capture("{\"quota\":{\"gemini-5h\":{\"remaining_fraction\":0.5,\(raw)}}}", at: cacheURL)
            precondition(snapshot.buckets[0].resetAt == nil, "Unsupported reset values must not become guessed timestamps")
        }

        let failures = FailureCollector()
        DispatchQueue.concurrentPerform(iterations: 180) { index in
            do {
                if index.isMultiple(of: 3) {
                    let fraction = Double(index % 101) / 100
                    let payload = "{\"quota\":{\"gemini-5h\":{\"remaining_fraction\":\(fraction),\"remaining_amount\":\(index)}}}"
                    _ = try capture(payload, at: cacheURL)
                } else {
                    guard let snapshot = try AntigravityQuotaStore.load(at: cacheURL), snapshot.buckets.count == 1 else {
                        throw AntigravityQuotaStore.StoreError.invalidCache
                    }
                }
            } catch {
                failures.append(error)
            }
        }
        precondition(failures.messages.isEmpty, "Concurrent capture/load failed: \(failures.messages)")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: cacheURL.deletingLastPathComponent().path)
        precondition(leftovers == ["quota.json"], "Atomic writes must clean up temporary files")

        let target = directory.appendingPathComponent("unrelated.txt")
        try Data("untouched".utf8).write(to: target)
        let symlink = directory.appendingPathComponent("symlink.json")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: target)
        _ = try capture("{\"quota\":{\"gemini-5h\":{\"remaining_fraction\":0.5}}}", at: symlink)
        let targetContents = try String(contentsOf: target, encoding: .utf8)
        precondition(targetContents == "untouched", "Saving a cache must not follow a destination symlink")

        try Data("{}".utf8).write(to: cacheURL)
        try expectFailure { try AntigravityQuotaStore.load(at: cacheURL) }
        try Data(repeating: 32, count: 1_048_577).write(to: cacheURL)
        try expectFailure { try AntigravityQuotaStore.load(at: cacheURL) }

        print("AntigravityQuota: parsing, missing and disabled quotas, reset timestamps, input limits, private whitelist cache, rejection preservation and concurrent atomic writes passed")
    }

    private static func capture(_ raw: String, at url: URL) throws -> AntigravityQuotaSnapshot {
        try AntigravityQuotaStore.capture(Data(raw.utf8), at: url, now: now)
    }

    private static func expectFailure<T>(_ operation: () throws -> T) throws {
        do {
            _ = try operation()
            preconditionFailure("Expected invalid quota data to fail")
        } catch {}
    }

    private final class FailureCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [String] = []
        var messages: [String] {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        func append(_ error: Error) {
            lock.lock()
            defer { lock.unlock() }
            storage.append(error.localizedDescription)
        }
    }
}
