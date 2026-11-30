import Foundation
import Combine

@MainActor
final class AntigravityQuotaMonitor: ObservableObject {
    @Published private(set) var snapshot: AntigravityQuotaSnapshot?
    @Published private(set) var hasLocalInstallation = false
    @Published private(set) var isEnabled = true
    @Published private(set) var readFailed = false
    @Published private(set) var checkedAt = Date()

    private let cacheURL: URL
    private let credentialURL: URL
    private let defaults: UserDefaults
    private var timer: Timer?
    private var lastModificationDate: Date?
    private var lastFileSize: UInt64?
    private var hasReadCache = false

    var isConfigured: Bool {
        snapshot != nil || hasLocalInstallation || AntigravityQuotaPreferences.isConfigured(defaults: defaults)
    }

    var isVisible: Bool { isEnabled && isConfigured }

    var isStale: Bool {
        guard let snapshot else { return false }
        let age = checkedAt.timeIntervalSince(snapshot.capturedAt)
        return !age.isFinite || age < 0 || age >= 5 * 60 || readFailed
    }

    init(
        cacheURL: URL = AntigravityQuotaStore.defaultURL,
        credentialURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity-cli/antigravity-oauth-token"),
        defaults: UserDefaults = .standard
    ) {
        self.cacheURL = cacheURL
        self.credentialURL = credentialURL
        self.defaults = defaults
        refresh()
    }

    func start() {
        guard timer == nil else { return }
        refresh(force: true)
        let timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refresh() }
        }
        timer.tolerance = 0.5
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh(force: Bool = false) {
        checkedAt = Date()
        isEnabled = AntigravityQuotaPreferences.isEnabled(defaults: defaults)
        // Only test whether the CLI is configured; credentials are never read here.
        hasLocalInstallation = FileManager.default.fileExists(atPath: credentialURL.path)

        let attributes = try? FileManager.default.attributesOfItem(atPath: cacheURL.path)
        let modificationDate = attributes?[.modificationDate] as? Date
        let size = (attributes?[.size] as? NSNumber)?.uint64Value
        guard force || !hasReadCache || modificationDate != lastModificationDate || size != lastFileSize else {
            return
        }
        hasReadCache = true
        lastModificationDate = modificationDate
        lastFileSize = size

        do {
            snapshot = try AntigravityQuotaStore.load(at: cacheURL)
            readFailed = false
        } catch {
            // Keep the last readable snapshot until the next atomic capture arrives.
            readFailed = true
        }
    }

    deinit {
        timer?.invalidate()
    }
}
