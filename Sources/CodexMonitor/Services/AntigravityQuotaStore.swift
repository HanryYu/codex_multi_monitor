import Foundation
import Darwin

enum AntigravityQuotaStore {
    static let maximumInputSize = 1_048_576
    static let defaultURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/CodexMonitor/antigravity-quota.json")

    enum StoreError: LocalizedError {
        case inputTooLarge
        case invalidJSON
        case missingQuota
        case noValidBuckets
        case invalidCache
        case invalidNumber
        case invalidBoolean

        var errorDescription: String? {
            switch self {
            case .inputTooLarge: return "Antigravity quota input exceeds 1 MiB."
            case .invalidJSON: return "Antigravity quota input is not a JSON object."
            case .missingQuota: return "Antigravity quota input has no quota object."
            case .noValidBuckets: return "Antigravity quota input has no valid quota buckets."
            case .invalidCache: return "The saved Antigravity quota is invalid."
            case .invalidNumber: return "Antigravity quota contains an invalid number."
            case .invalidBoolean: return "Antigravity quota contains an invalid disabled flag."
            }
        }
    }

    @discardableResult
    static func capture(_ data: Data, at url: URL = defaultURL, now: Date = Date()) throws -> AntigravityQuotaSnapshot {
        guard data.count <= maximumInputSize else { throw StoreError.inputTooLarge }
        let object: [String: Any]
        do {
            guard let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw StoreError.invalidJSON
            }
            object = decoded
        } catch {
            throw StoreError.invalidJSON
        }
        guard let quota = object["quota"] as? [String: Any] else { throw StoreError.missingQuota }

        let buckets = quota.keys.sorted().compactMap { id -> AntigravityQuotaBucket? in
            guard validBucketID(id), let values = quota[id] as? [String: Any] else { return nil }
            return try? parseBucket(id: id, values: values)
        }
        guard !buckets.isEmpty else { throw StoreError.noValidBuckets }
        let model = object["model"] as? [String: Any]
        let snapshot = AntigravityQuotaSnapshot(
            capturedAt: now,
            planTier: text(object["plan_tier"], maximumLength: 128),
            modelName: text(model?["display_name"], maximumLength: 256) ?? text(model?["id"], maximumLength: 256),
            buckets: buckets
        )
        guard validSnapshot(snapshot) else { throw StoreError.invalidCache }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let encoded = try encoder.encode(snapshot)
        guard encoded.count <= maximumInputSize else { throw StoreError.inputTooLarge }
        try writeAtomically(encoded, to: url)
        return snapshot
    }

    static func load(at url: URL = defaultURL) throws -> AntigravityQuotaSnapshot? {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch let error as NSError where error.domain == NSCocoaErrorDomain
            && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) {
            return nil
        }
        defer { try? handle.close() }
        var data = Data()
        while data.count <= maximumInputSize {
            let part = try handle.read(upToCount: min(65_536, maximumInputSize + 1 - data.count)) ?? Data()
            if part.isEmpty { break }
            data.append(part)
        }
        guard data.count <= maximumInputSize else { throw StoreError.inputTooLarge }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(AntigravityQuotaSnapshot.self, from: data), validSnapshot(snapshot) else {
            throw StoreError.invalidCache
        }
        return snapshot
    }

    private static func parseBucket(id: String, values: [String: Any]) throws -> AntigravityQuotaBucket {
        let fraction = try number(values["remaining_fraction"], maximum: 1)
        let amount = try number(values["remaining_amount"])
        let disabled: Bool
        if let raw = values["disabled"], !(raw is NSNull) {
            guard let value = raw as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else {
                throw StoreError.invalidBoolean
            }
            disabled = value.boolValue
        } else {
            disabled = false
        }
        guard fraction != nil || amount != nil || disabled else { throw StoreError.noValidBuckets }
        return AntigravityQuotaBucket(
            id: id,
            remainingFraction: fraction,
            remainingAmount: amount,
            resetAt: resetDate(values),
            disabled: disabled
        )
    }

    private static func number(_ raw: Any?, maximum: Double? = nil) throws -> Double? {
        guard let raw, !(raw is NSNull) else { return nil }
        guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() else {
            throw StoreError.invalidNumber
        }
        let number = value.doubleValue
        guard number.isFinite, number >= 0, maximum.map({ number <= $0 }) ?? true else {
            throw StoreError.invalidNumber
        }
        return number
    }

    private static func resetDate(_ values: [String: Any]) -> Date? {
        // Only absolute timestamps are supported. Missing or unrecognized reset
        // values never become a guessed five-hour deadline.
        for key in ["reset_at", "reset_time", "resets_at", "reset_at_ms", "reset_time_ms"] {
            guard let value = values[key] else { continue }
            if let number = try? number(value) {
                let seconds = key.hasSuffix("_ms") ? number / 1_000 : number
                if validTimestamp(seconds) { return Date(timeIntervalSince1970: seconds) }
            }
            if let value = value as? String {
                let formatter = ISO8601DateFormatter()
                for options: ISO8601DateFormatter.Options in [.withInternetDateTime, [.withInternetDateTime, .withFractionalSeconds]] {
                    formatter.formatOptions = options
                    if let date = formatter.date(from: value), validTimestamp(date.timeIntervalSince1970) { return date }
                }
            }
        }
        return nil
    }

    private static func text(_ raw: Any?, maximumLength: Int) -> String? {
        guard let raw = raw as? String else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= maximumLength,
              value.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return value
    }

    private static func validBucketID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 128 && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0)
        }
    }

    private static func validTimestamp(_ seconds: TimeInterval) -> Bool {
        seconds.isFinite && (0...253_402_300_799).contains(seconds)
    }

    private static func validSnapshot(_ snapshot: AntigravityQuotaSnapshot) -> Bool {
        guard validTimestamp(snapshot.capturedAt.timeIntervalSince1970), !snapshot.buckets.isEmpty,
              Set(snapshot.buckets.map(\.id)).count == snapshot.buckets.count else { return false }
        if let tier = snapshot.planTier, text(tier, maximumLength: 128) != tier { return false }
        if let model = snapshot.modelName, text(model, maximumLength: 256) != model { return false }
        return snapshot.buckets.allSatisfy { bucket in
            validBucketID(bucket.id)
                && (bucket.remainingFraction.map({ $0.isFinite && (0...1).contains($0) }) ?? true)
                && (bucket.remainingAmount.map({ $0.isFinite && $0 >= 0 }) ?? true)
                && (bucket.resetAt.map({ validTimestamp($0.timeIntervalSince1970) }) ?? true)
                && (bucket.remainingFraction != nil || bucket.remainingAmount != nil || bucket.disabled)
        }
    }

    private static func writeAtomically(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temporary = directory.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer {
            close(descriptor)
            unlink(temporary.path)
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        guard rename(temporary.path, url.path) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    }
}
