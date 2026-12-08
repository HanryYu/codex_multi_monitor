import Foundation
import SwiftUI
import AppKit
import UserNotifications

@MainActor
class AccountStore: ObservableObject {
    @Published var accounts: [Account] = []
    @Published var usageData: [UUID: Result<UsageResponse, APIError>] = [:]
    @Published var resetCreditsData: [UUID: Result<RateLimitResetCredits, APIError>] = [:]
    @Published var isLoading = false
    @Published var lastRefreshTime: Date?
    @Published private(set) var queuedWeeklyRefreshAccountIDs: Set<UUID> = []
    
    private let userDefaults = UserDefaults.standard
    private let accountsKey = "saved_accounts"
    private let limitedStateKey = "CodexMonitor.limitedNotificationState.v1"
    private let sentNotificationKeysKey = "CodexMonitor.sentNotificationKeys.v1"
    private let scheduledRecoveryNotificationPrefix = "quota_recovery_"
    private let scheduledRecoverySentKeyPrefix = "scheduled-recovery:"
    // v1 recorded a reset as handled when activation was merely scheduled. Start from a new
    // success-only state so an upgrade can retry the current 0%-used weekly window once.
    private let weeklyQuotaActivationStateKey = "CodexMonitor.weeklyQuotaActivationState.v2"
    private let weeklyQuotaFullActivationStateKey = "CodexMonitor.weeklyQuotaFullActivationState.v2"
    private let weeklyQuotaUsageStateKey = "CodexMonitor.weeklyQuotaUsageState.v1"
    private let legacyWeeklyQuotaNextActivationAtKey = "CodexMonitor.weeklyQuotaNextActivationAt.v2"
    // v3 stores a seven-day eligibility boundary after every successful request. The previous
    // v2 value retried missing windows hourly and could repeatedly consume real weekly quota.
    private let weeklyQuotaNextActivationAtKey = "CodexMonitor.weeklyQuotaNextActivationAt.v3"
    private let weeklyQuotaPendingVerificationKey = "CodexMonitor.weeklyQuotaPendingVerification.v1"
    private let cloudRevisionKey = "CodexMonitor.iCloudAccountRevision.v1"
    private let cloudSyncStore = ICloudAccountSyncStore()
    private var cloudSyncObserver: NSObjectProtocol?
    private var recoveryNotificationObserver: NSObjectProtocol?
    private var weeklyActivationRefreshTask: Task<Void, Never>?
    private var weeklyActivationBatchInProgress = false
    private var refreshAllTask: Task<Void, Never>?
    
    enum OverallStatus {
        case healthy, warning, critical, noAccounts
    }
    
    var overallStatus: OverallStatus {
        let visibleAccounts = accounts.filter { !$0.isHidden }
        guard !visibleAccounts.isEmpty else { return .noAccounts }
        
        var hasCritical = false
        var hasWarning = false
        
        for account in visibleAccounts {
            if case .success(let usage) = usageData[account.id] {
                if let rateLimit = usage.rateLimit {
                    let primaryUsed = rateLimit.primaryWindow?.usedPercent ?? 0
                    let secondaryUsed = rateLimit.secondaryWindow?.usedPercent ?? 0
                    let tertiaryUsed = rateLimit.tertiaryWindow?.usedPercent ?? 0
                    let maxUsed = max(primaryUsed, secondaryUsed, tertiaryUsed)
                    
                    if rateLimit.limitReached {
                        hasCritical = true
                    } else if maxUsed >= 80 {
                        hasWarning = true
                    }
                } else if usage.rateLimitReachedType != nil {
                    // rate_limit 为 null 但 rate_limit_reached_type 有值，视为限额已达
                    hasCritical = true
                }
            }
        }
        
        if hasCritical { return .critical }
        if hasWarning { return .warning }
        return .healthy
    }
    
    /// Returns the top 2 primary_window.usedPercent values from all accounts, sorted descending
    var topUsagePercentages: [Int] {
        let visibleAccounts = accounts.filter { !$0.isHidden }
        guard !visibleAccounts.isEmpty else { return [] }
        
        var percentages: [Int] = []
        for account in visibleAccounts {
            if case .success(let usage) = usageData[account.id],
               let primaryPercent = usage.rateLimit?.primaryWindow?.usedPercent {
                percentages.append(primaryPercent)
            }
        }
        
        return percentages.sorted(by: >).prefix(2).map { $0 }
    }
    
    init() {
        loadAccounts()
        reconcileAccountsFromICloudOnLaunch()
        startICloudAccountSync()
        if !accounts.isEmpty {
            publishAccountsToICloud()
        }

        recoveryNotificationObserver = NotificationCenter.default.addObserver(
            forName: .recoveryNotificationEnabledChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleRecoveryNotificationPreferenceChanged()
            }
        }
    }

    deinit {
        if let cloudSyncObserver {
            cloudSyncStore.removeObserver(cloudSyncObserver)
        }
        if let recoveryNotificationObserver {
            NotificationCenter.default.removeObserver(recoveryNotificationObserver)
        }
    }
    
    func loadAccounts() {
        guard let data = userDefaults.data(forKey: accountsKey) else { return }

        do {
            let decoder = JSONDecoder()
            accounts = try decoder.decode([Account].self, from: data)

            // Migrate tokens from Keychain on first run after update
            let accountIDs = accounts.map { $0.id.uuidString }
            SecureTokenStore.migrateFromKeychain(accountIDs: accountIDs)

            // Load tokens from encrypted local storage
            for i in 0..<accounts.count {
                if let token = SecureTokenStore.load(accountID: accounts[i].id.uuidString) {
                    accounts[i].authToken = token
                }
            }

            if enrichAccountIdentitiesFromTokens() {
                saveAccounts()
            }
        } catch {
            print("Failed to load accounts: \(error)")
        }
    }
    
    func saveAccounts(syncToCloud: Bool = true) {
        do {
            let encoder = JSONEncoder()
            let data = try encoder.encode(accounts)
            userDefaults.set(data, forKey: accountsKey)

            // Save tokens to encrypted local storage
            for account in accounts {
                SecureTokenStore.save(accountID: account.id.uuidString, token: account.authToken)
            }

            if syncToCloud {
                publishAccountsToICloud()
            }
        } catch {
            print("Failed to save accounts: \(error)")
        }
    }

    private func reconcileAccountsFromICloudOnLaunch() {
        cloudSyncStore.synchronize()
        guard let payload = cloudSyncStore.loadPayload() else { return }

        let lastRevision = userDefaults.object(forKey: cloudRevisionKey) as? Date ?? .distantPast
        if accounts.isEmpty || payload.revision > lastRevision {
            applyCloudPayload(payload)
        }
    }

    private func startICloudAccountSync() {
        cloudSyncObserver = cloudSyncStore.observeRemoteChanges { [weak self] payload in
            Task { @MainActor in
                self?.applyRemoteCloudPayloadIfNewer(payload)
            }
        }
    }

    private func applyRemoteCloudPayloadIfNewer(_ payload: CloudAccountSyncPayload?) {
        guard let payload else { return }
        let lastRevision = userDefaults.object(forKey: cloudRevisionKey) as? Date ?? .distantPast
        guard payload.revision > lastRevision else { return }
        applyCloudPayload(payload)
    }

    private func applyCloudPayload(_ payload: CloudAccountSyncPayload) {
        accounts = payload.accounts.map { synced in
            Account(
                id: synced.id,
                name: synced.name,
                authToken: synced.authToken,
                createdAt: synced.createdAt,
                source: AccountSource(rawValue: synced.source) ?? .manual,
                accountID: synced.accountID,
                accountEmail: synced.accountEmail,
                localAuthInvalid: synced.localAuthInvalid,
                provider: AccountProvider(rawValue: synced.provider ?? "codex") ?? .codex,
                isHidden: synced.isHidden ?? false,
                openCodeWorkspaceID: synced.openCodeWorkspaceID,
                claudeOrganizationID: synced.claudeOrganizationID
            )
        }

        userDefaults.set(payload.revision, forKey: cloudRevisionKey)
        saveAccounts(syncToCloud: false)
    }

    private func publishAccountsToICloud() {
        let revision = Date()
        let syncedAccounts = accounts.map { account in
            CloudSyncedAccount(
                id: account.id,
                name: account.name,
                authToken: account.authToken,
                createdAt: account.createdAt,
                source: account.source.rawValue,
                accountID: account.accountID,
                accountEmail: account.accountEmail,
                localAuthInvalid: account.localAuthInvalid,
                provider: account.provider.rawValue,
                isHidden: account.isHidden,
                openCodeWorkspaceID: account.openCodeWorkspaceID,
                claudeOrganizationID: account.claudeOrganizationID,
                updatedAt: revision
            )
        }

        if let savedRevision = cloudSyncStore.saveAccounts(syncedAccounts, revision: revision) {
            userDefaults.set(savedRevision, forKey: cloudRevisionKey)
        }
    }

    @discardableResult
    func enrichAccountIdentitiesFromTokens() -> Bool {
        var changed = false

        for index in accounts.indices {
            let identity = AuthTokenIdentityParser.parse(accessToken: accounts[index].authToken)

            if let accountID = identity.accountID, accounts[index].accountID != accountID {
                accounts[index].accountID = accountID
                changed = true
            }

            if let email = identity.email, accounts[index].accountEmail != email {
                accounts[index].accountEmail = email
                changed = true
            }
        }

        return changed
    }
    
    func addAccount(_ account: Account) {
        accounts.append(account)
        saveAccounts()
    }

    func syncLocalAgentAccounts() async {
        let discovered = await AgentAuthDiscoveryService.discover()
        var changed = false

        for auth in discovered {
            if let index = accounts.firstIndex(where: {
                $0.provider == auth.provider && $0.source == .localAuth
                    && !($0.provider == .claude
                        && (try? ClaudeUsageCredential.parse($0.authToken).isCookie) == true)
            }) {
                if accounts[index].authToken != auth.token {
                    accounts[index].authToken = auth.token
                    changed = true
                }
                if accounts[index].accountEmail != auth.email {
                    accounts[index].accountEmail = auth.email
                    changed = true
                }
                if accounts[index].accountID != auth.accountID {
                    accounts[index].accountID = auth.accountID
                    changed = true
                }
                if accounts[index].localAuthInvalid {
                    accounts[index].localAuthInvalid = false
                    changed = true
                }
            } else {
                accounts.append(Account(
                    name: auth.displayName,
                    authToken: auth.token,
                    source: .localAuth,
                    accountID: auth.accountID,
                    accountEmail: auth.email,
                    provider: auth.provider
                ))
                changed = true
            }
        }

        if changed { saveAccounts() }
    }
    
    func updateAccount(_ account: Account) {
        if let index = accounts.firstIndex(where: { $0.id == account.id }) {
            accounts[index] = account
            saveAccounts()
        }
    }

    func reauthenticateAccount(id: UUID) async throws {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else {
            throw ProviderReauthenticationError.unsupported
        }
        let account = accounts[index]

        switch account.provider {
        case .codex:
            let credential = try await ProviderReauthenticationService.shared
                .reauthenticateCodex(account)
            accounts[index].authToken = credential.accessToken
            let identity = AuthTokenIdentityParser.parse(accessToken: credential.accessToken)
            accounts[index].accountID = identity.accountID ?? accounts[index].accountID
            accounts[index].accountEmail = identity.email ?? accounts[index].accountEmail
            accounts[index].localAuthInvalid = false
        case .grok:
            let credential = try await ProviderReauthenticationService.shared.reauthenticateGrok()
            accounts[index].authToken = credential.token
            accounts[index].accountID = credential.accountID ?? accounts[index].accountID
            accounts[index].accountEmail = credential.email ?? accounts[index].accountEmail
            accounts[index].localAuthInvalid = false
        case .claude, .openCodeGo:
            throw ProviderReauthenticationError.unsupported
        }

        saveAccounts()
        await refreshAll()
    }

    func setAccountHidden(_ hidden: Bool, id: UUID) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[index].isHidden = hidden
        saveAccounts()
    }

    func moveAccounts(fromOffsets source: IndexSet, toOffset destination: Int) {
        guard !source.isEmpty else { return }
        accounts.move(fromOffsets: source, toOffset: destination)
        saveAccounts()
    }

    func reorderAccounts(byOrderedIDs orderedIDs: [UUID]) {
        guard orderedIDs.count == accounts.count else { return }
        let accountsByID = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0) })
        let reordered = orderedIDs.compactMap { accountsByID[$0] }
        guard reordered.count == accounts.count else { return }
        guard reordered.map(\.id) != accounts.map(\.id) else { return }
        accounts = reordered
        saveAccounts()
    }
    
    func deleteAccount(at offsets: IndexSet) {
        for index in offsets {
            let account = accounts[index]
            SecureTokenStore.delete(accountID: account.id.uuidString)
            CodexAuthBundleStore.delete(accountID: account.id)
            usageData.removeValue(forKey: account.id)
            resetCreditsData.removeValue(forKey: account.id)
            cancelScheduledRecoveryNotifications(for: account.id)
            removeScheduledRecoverySentKeys(for: account.id)
        }
        accounts.remove(atOffsets: offsets)
        saveAccounts()
    }
    
    func deleteAccount(id: UUID) {
        if let index = accounts.firstIndex(where: { $0.id == id }) {
            SecureTokenStore.delete(accountID: id.uuidString)
            CodexAuthBundleStore.delete(accountID: id)
            usageData.removeValue(forKey: id)
            resetCreditsData.removeValue(forKey: id)
            cancelScheduledRecoveryNotifications(for: id)
            removeScheduledRecoverySentKeys(for: id)
            accounts.remove(at: index)
            saveAccounts()
        }
    }
    
    func refreshAll() async {
        // Timers, wake notifications, and manual refreshes can arrive together.
        // Wait for the shared refresh, including credential discovery, to finish.
        if let refreshAllTask {
            await refreshAllTask.value
            return
        }

        let task = Task { await performRefreshAll() }
        refreshAllTask = task
        await task.value
        refreshAllTask = nil
    }

    private func performRefreshAll() async {
        if UserDefaults.standard.bool(forKey: PreferencesKeys.autoImportEnabled) {
            await syncLocalAgentAccounts()
        }
        guard !accounts.isEmpty else { return }
        
        isLoading = true
        print("[CodexMonitor] refreshAll: refreshing \(accounts.count) accounts")
        var credentialUpdates: [UUID: String] = [:]
        
        await withTaskGroup(of: AccountRefreshResult.self) { group in
            for account in accounts {
                group.addTask {
                    let usageResult: Result<UsageResponse, APIError>
                    let resetCreditsResult: Result<RateLimitResetCredits, APIError>
                    var requestAccount = account

                    do {
                        let fetched = try await Self.fetchUsageWithCredentialRecovery(for: account)
                        requestAccount = fetched.account
                        let usage = fetched.usage
                        print("[CodexMonitor] refreshAll: [\(account.name)] success — plan=\(usage.planType), rateLimit=\(usage.rateLimit != nil ? "yes" : "nil"), credits=\(usage.credits != nil ? "yes" : "nil")")
                        usageResult = .success(usage)
                    } catch let error as APIError {
                        print("[CodexMonitor] refreshAll: [\(account.name)] APIError: \(error.localizedDescription)")
                        usageResult = .failure(error)
                    } catch {
                        print("[CodexMonitor] refreshAll: [\(account.name)] unexpected error: \(error)")
                        usageResult = .failure(.invalidResponse)
                    }

                    do {
                        if account.provider == .claude {
                            // Claude returns reset grants with usage; share its cache and backoff.
                            let usage = try usageResult.get()
                            guard let credits = usage.rateLimitResetCredits else {
                                throw APIError.unsupported
                            }
                            resetCreditsResult = .success(credits)
                        } else {
                            guard account.provider == .codex else {
                                throw APIError.unsupported
                            }
                            if case .failure(let usageError) = usageResult, usageError.isUnauthorized {
                                throw usageError
                            }
                            let resetResult = try await Self.fetchResetCreditsWithCredentialRecovery(
                                for: requestAccount
                            )
                            requestAccount = resetResult.account
                            let resetCredits = resetResult.credits
                            print("[CodexMonitor] refreshAll: [\(account.name)] reset credits available=\(resetCredits.availableCount)")
                            resetCreditsResult = .success(resetCredits)
                        }
                    } catch let error as APIError {
                        print("[CodexMonitor] refreshAll: [\(account.name)] reset credits APIError: \(error.localizedDescription)")
                        resetCreditsResult = .failure(error)
                    } catch {
                        print("[CodexMonitor] refreshAll: [\(account.name)] reset credits unexpected error: \(error)")
                        resetCreditsResult = .failure(.invalidResponse)
                    }

                    return AccountRefreshResult(
                        accountID: account.id,
                        usage: usageResult,
                        resetCredits: resetCreditsResult,
                        refreshedAuthToken: requestAccount.authToken == account.authToken
                            ? nil
                            : requestAccount.authToken
                    )
                }
            }
            
            for await result in group {
                if case .success(let usage) = result.usage,
                   usage.fetchMetadata?.isStale != true,
                   let account = accounts.first(where: { $0.id == result.accountID }) {
                    QuotaEquivalenceEstimator.shared.observe(
                        accountID: account.id,
                        provider: account.provider,
                        usage: usage
                    )
                }
                usageData[result.accountID] = result.usage
                resetCreditsData[result.accountID] = result.resetCredits
                if let refreshedAuthToken = result.refreshedAuthToken {
                    credentialUpdates[result.accountID] = refreshedAuthToken
                }
            }
        }

        if !credentialUpdates.isEmpty {
            for index in accounts.indices {
                if let refreshedAuthToken = credentialUpdates[accounts[index].id] {
                    accounts[index].authToken = refreshedAuthToken
                }
            }
            saveAccounts()
        }
        
        isLoading = false
        lastRefreshTime = Date()
        
        processUsageNotifications()
        
        // Update status bar icon
        if let appDelegate = NSApp.delegate as? AppDelegate {
            appDelegate.updateStatusBarIcon()
        }
    }

    private nonisolated static func fetchUsageWithCredentialRecovery(
        for account: Account
    ) async throws -> (usage: UsageResponse, account: Account) {
        var requestAccount = account

        if account.provider == .codex {
            do {
                requestAccount = try await refreshedCodexAccount(account, forceRefresh: false)
            } catch {
                throw authenticationExpiredError(provider: "Codex", error: error)
            }
        }

        do {
            let usage = try await APIService.shared.fetchUsage(for: requestAccount)
            return (usage, requestAccount)
        } catch let error as APIError where error.isUnauthorized {
            do {
                switch account.provider {
                case .codex:
                    requestAccount = try await refreshedCodexAccount(
                        account,
                        forceRefresh: true,
                        rejectedAccessToken: requestAccount.authToken
                    )
                case .grok:
                    // A web session has no relationship to ~/.grok/auth.json;
                    // never replace it with whichever CLI account is local.
                    guard !GrokCredentialRecovery.isCookieCredential(account.authToken) else {
                        throw error
                    }
                    let credential = try await AgentAuthDiscoveryService.forceRefreshGrok(for: account)
                    requestAccount.authToken = credential.token
                    requestAccount.accountEmail = credential.email ?? requestAccount.accountEmail
                    requestAccount.accountID = credential.accountID ?? requestAccount.accountID
                case .claude, .openCodeGo:
                    throw error
                }

                let usage = try await APIService.shared.fetchUsage(for: requestAccount)
                return (usage, requestAccount)
            } catch let retryError as APIError where retryError.isUnauthorized {
                throw APIError.authenticationExpired(
                    provider: account.provider.displayName,
                    detail: "sign in to this account again"
                )
            } catch {
                throw authenticationExpiredError(
                    provider: account.provider.displayName,
                    error: error
                )
            }
        }
    }

    private nonisolated static func fetchResetCreditsWithCredentialRecovery(
        for account: Account
    ) async throws -> (credits: RateLimitResetCredits, account: Account) {
        do {
            let credits = try await APIService.shared.fetchRateLimitResetCredits(
                authToken: account.authToken,
                accountID: account.accountID
            )
            return (credits, account)
        } catch let error as APIError where error.isUnauthorized {
            do {
                let refreshedAccount = try await refreshedCodexAccount(
                    account,
                    forceRefresh: true,
                    rejectedAccessToken: account.authToken
                )
                let credits = try await APIService.shared.fetchRateLimitResetCredits(
                    authToken: refreshedAccount.authToken,
                    accountID: refreshedAccount.accountID
                )
                return (credits, refreshedAccount)
            } catch let retryError as APIError where retryError.isUnauthorized {
                throw APIError.authenticationExpired(
                    provider: "Codex",
                    detail: "sign in to this account again"
                )
            } catch {
                throw authenticationExpiredError(provider: "Codex", error: error)
            }
        }
    }

    private nonisolated static func refreshedCodexAccount(
        _ account: Account,
        forceRefresh: Bool,
        rejectedAccessToken: String? = nil
    ) async throws -> Account {
        let credential = try await CodexCredentialRefreshService.shared.credential(
            for: account,
            forceRefresh: forceRefresh,
            rejectedAccessToken: rejectedAccessToken
        )
        var refreshedAccount = account
        refreshedAccount.authToken = credential.accessToken
        let identity = AuthTokenIdentityParser.parse(accessToken: credential.accessToken)
        refreshedAccount.accountID = identity.accountID ?? refreshedAccount.accountID
        refreshedAccount.accountEmail = identity.email ?? refreshedAccount.accountEmail
        return refreshedAccount
    }

    private nonisolated static func authenticationExpiredError(
        provider: String,
        error: Error
    ) -> APIError {
        let detail = String(error.localizedDescription
            .replacingOccurrences(of: "\n", with: " ")
            .prefix(240))
        return .authenticationExpired(provider: provider, detail: detail)
    }

    func refreshFullWeeklyQuotaAccounts() async -> WeeklyQuotaManualRefreshResult {
        let requests = accounts.compactMap { account -> WeeklyQuotaActivationRequest? in
            guard account.provider == .codex,
                  case .success(let usage) = usageData[account.id],
                  WeeklyQuotaActivationPolicy.shouldManuallyActivate(
                      hasRateLimit: usage.rateLimit != nil,
                      weeklyUsedPercent: usage.rateLimit?.secondaryWindow?.usedPercent
                  )
            else { return nil }

            if let weeklyWindow = usage.rateLimit?.secondaryWindow {
                return WeeklyQuotaActivationRequest(
                    account: account,
                    resetKey: weeklyWindow.resetAt > 0
                        ? String(weeklyWindow.resetAt)
                        : "unknown",
                    usedPercent: weeklyWindow.usedPercent,
                    marksFullReset: true,
                    reason: "manual refresh for fully available weekly quota"
                )
            }

            return WeeklyQuotaActivationRequest(
                account: account,
                resetKey: WeeklyQuotaActivationPolicy.missingWindowResetKey,
                usedPercent: 0,
                marksFullReset: true,
                reason: "manual refresh for missing weekly window"
            )
        }

        guard !requests.isEmpty else {
            return WeeklyQuotaManualRefreshResult(eligibleCount: 0, succeededCount: 0)
        }
        guard !weeklyActivationBatchInProgress else {
            WeeklyQuotaLogger.log("manual activation skipped reason=activation-batch-already-in-progress")
            return WeeklyQuotaManualRefreshResult(
                eligibleCount: requests.count,
                succeededCount: 0
            )
        }

        weeklyActivationBatchInProgress = true
        defer { weeklyActivationBatchInProgress = false }
        WeeklyQuotaLogger.log("manual activation started eligibleAccounts=\(requests.count)")
        var executions: [WeeklyQuotaActivationExecutionResult] = []
        for request in requests {
            let succeeded = await CodexQuotaActivationService.shared.activate(
                account: request.account,
                allowWhenAutomaticActivationIsDisabled: true
            )
            executions.append(WeeklyQuotaActivationExecutionResult(
                request: request,
                succeeded: succeeded
            ))
        }

        let successfulRequests = executions.compactMap { execution in
            execution.succeeded ? execution.request : nil
        }
        for request in successfulRequests {
            commitWeeklyQuotaActivationSuccess(request)
        }
        for execution in executions where !execution.succeeded {
            scheduleWeeklyQuotaActivationRetry(execution.request, reason: "manual CLI request failed")
        }
        if !successfulRequests.isEmpty {
            scheduleRefreshAfterWeeklyQuotaActivation()
        }

        return WeeklyQuotaManualRefreshResult(
            eligibleCount: requests.count,
            succeededCount: successfulRequests.count
        )
    }

    func forceRefreshWeeklyQuota(accountID: UUID) async -> WeeklyQuotaAccountRefreshResult {
        guard let account = accounts.first(where: { $0.id == accountID }) else {
            return .accountNotFound
        }
        guard account.provider == .codex else {
            return .unsupportedProvider
        }
        guard case .ready = CodexQuotaActivationService.availability() else {
            return .codexNotFound
        }
        guard CodexQuotaActivationService.hasUsableAuthBundle(for: account) else {
            return .missingCredentials
        }
        if weeklyActivationBatchInProgress {
            WeeklyQuotaLogger.log(
                "forced manual activation queued account=\(account.name) reason=activation-batch-already-in-progress"
            )
            queuedWeeklyRefreshAccountIDs.insert(account.id)

            let waitDeadline = Date().addingTimeInterval(5 * 60)
            while weeklyActivationBatchInProgress,
                  Date() < waitDeadline,
                  !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
            }
            queuedWeeklyRefreshAccountIDs.remove(account.id)
            guard !Task.isCancelled else { return .failed }
            guard !weeklyActivationBatchInProgress else {
                WeeklyQuotaLogger.log(
                    "forced manual activation failed account=\(account.name) reason=queue-timeout"
                )
                return .busy
            }
            guard accounts.contains(where: { $0.id == account.id }) else {
                return .accountNotFound
            }
        }

        let weeklyWindow: WindowUsage?
        if case .success(let usage) = usageData[account.id] {
            weeklyWindow = usage.rateLimit?.secondaryWindow
        } else {
            weeklyWindow = nil
        }
        let request = WeeklyQuotaActivationRequest(
            account: account,
            resetKey: weeklyWindow.map { window in
                window.resetAt > 0 ? String(window.resetAt) : "unknown"
            } ?? WeeklyQuotaActivationPolicy.missingWindowResetKey,
            usedPercent: weeklyWindow?.usedPercent,
            marksFullReset: true,
            reason: "forced manual refresh from account settings"
        )

        weeklyActivationBatchInProgress = true
        defer { weeklyActivationBatchInProgress = false }
        WeeklyQuotaLogger.log("forced manual activation started account=\(account.name)")

        let activationResult = await CodexQuotaActivationService.shared.activateDetailed(
            account: account,
            allowWhenAutomaticActivationIsDisabled: true
        )
        if activationResult.succeeded {
            commitWeeklyQuotaActivationSuccess(
                request,
                scheduleNextCheckFromNow: weeklyWindow == nil
            )
            if let weeklyWindow {
                let accountKey = account.id.uuidString
                var nextActivationAt = loadWeeklyQuotaNextActivationAt()
                nextActivationAt[accountKey] = WeeklyQuotaActivationPolicy
                    .provisionalManualRefreshNextActivationTimestamp(
                        existing: nextActivationAt[accountKey],
                        observedResetAt: weeklyWindow.resetAt,
                        now: Date().timeIntervalSince1970
                    )
                saveWeeklyQuotaNextActivationAt(nextActivationAt)
            }
            scheduleRefreshAfterWeeklyQuotaActivation()
            return .succeeded
        }

        WeeklyQuotaLogger.log(
            "forced manual activation failed account=\(account.name) reason=\(activationResult.logReason) existing schedule preserved"
        )
        switch activationResult {
        case .succeeded:
            return .succeeded
        case .missingAccountID, .missingCredentials:
            return .missingCredentials
        case .alreadyInProgress:
            return .busy
        case .codexNotFound:
            return .codexNotFound
        case .timedOut:
            return .timedOut
        case .launchFailed:
            return .launchFailed
        case .commandFailed(let exitStatus):
            return .commandFailed(exitStatus: exitStatus)
        case .unexpectedReply:
            return .unexpectedReply
        case .automaticDisabled:
            return .failed
        }
    }
    
    // MARK: - Usage Notifications

    private func processUsageNotifications() {
        var sentKeys = loadSentNotificationKeys()
        var nextLimitedState = loadLimitedNotificationState()
        var weeklyQuotaActivationState = loadWeeklyQuotaActivationState()
        var weeklyQuotaFullActivationState = loadWeeklyQuotaFullActivationState()
        var weeklyQuotaUsageState = loadWeeklyQuotaUsageState()
        var weeklyQuotaNextActivationAt = loadWeeklyQuotaNextActivationAt()
        var weeklyQuotaPendingVerification = loadWeeklyQuotaPendingVerification()
        var weeklyQuotaActivationRequests: [WeeklyQuotaActivationRequest] = []
        let canEvaluateWeeklyActivation = !weeklyActivationBatchInProgress
        let activeAccountIDs = Set(accounts.map { $0.id.uuidString })
        nextLimitedState = nextLimitedState.filter { activeAccountIDs.contains($0.key) }
        weeklyQuotaActivationState = weeklyQuotaActivationState.filter { activeAccountIDs.contains($0.key) }
        weeklyQuotaFullActivationState = weeklyQuotaFullActivationState.filter { activeAccountIDs.contains($0.key) }
        weeklyQuotaUsageState = weeklyQuotaUsageState.filter { activeAccountIDs.contains($0.key) }
        weeklyQuotaNextActivationAt = weeklyQuotaNextActivationAt.filter { activeAccountIDs.contains($0.key) }
        weeklyQuotaPendingVerification = weeklyQuotaPendingVerification.filter { activeAccountIDs.contains($0.key) }

        for account in accounts {
            guard case .success(let usage) = usageData[account.id] else {
                if account.provider == .codex {
                    let errorSummary: String
                    if case .failure(let error) = usageData[account.id] {
                        errorSummary = error.localizedDescription
                    } else {
                        errorSummary = "no-usage-result"
                    }
                    WeeklyQuotaLogger.log(
                        "evaluate skipped account=\(account.name) reason=usage-unavailable error=\(errorSummary)"
                    )
                }
                continue
            }

            // A stale snapshot is display-only, not evidence of a new quota state.
            guard usage.fetchMetadata?.isStale != true else { continue }
            let windows = notificationWindows(for: usage)
            let currentLimited = Dictionary(
                uniqueKeysWithValues: windows
                    .filter(\.isLimited)
                    .map { ($0.id, PersistedLimitState(limitType: $0.limitType, resetAt: $0.resetAt)) }
            )

            sendWarningNotificationsIfNeeded(
                account: account,
                windows: windows,
                sentKeys: &sentKeys
            )
            scheduleLimitRecoveryNotificationsIfNeeded(
                account: account,
                windows: windows,
                sentKeys: &sentKeys
            )
            sendRecoveryNotificationsIfNeeded(
                account: account,
                previous: nextLimitedState[account.id.uuidString] ?? [:],
                current: currentLimited,
                sentKeys: &sentKeys
            )
            if canEvaluateWeeklyActivation {
                scheduleWeeklyQuotaActivationIfNeeded(
                    account: account,
                    windows: windows,
                    activationState: &weeklyQuotaActivationState,
                    fullActivationState: &weeklyQuotaFullActivationState,
                    usageState: &weeklyQuotaUsageState,
                    nextActivationAt: &weeklyQuotaNextActivationAt,
                    pendingVerification: &weeklyQuotaPendingVerification,
                    requests: &weeklyQuotaActivationRequests
                )
            }

            nextLimitedState[account.id.uuidString] = currentLimited.isEmpty ? nil : currentLimited
        }

        saveSentNotificationKeys(sentKeys)
        saveLimitedNotificationState(nextLimitedState)
        if canEvaluateWeeklyActivation {
            saveWeeklyQuotaActivationState(weeklyQuotaActivationState)
            saveWeeklyQuotaFullActivationState(weeklyQuotaFullActivationState)
            saveWeeklyQuotaUsageState(weeklyQuotaUsageState)
            saveWeeklyQuotaNextActivationAt(weeklyQuotaNextActivationAt)
            saveWeeklyQuotaPendingVerification(weeklyQuotaPendingVerification)
        } else {
            WeeklyQuotaLogger.log("automatic evaluation deferred reason=activation-batch-in-progress")
        }

        if !weeklyQuotaActivationRequests.isEmpty {
            performWeeklyQuotaActivations(weeklyQuotaActivationRequests)
        }
    }

    private func handleRecoveryNotificationPreferenceChanged() {
        if userDefaults.bool(forKey: PreferencesKeys.recoveryNotificationEnabled) {
            scheduleRecoveryNotificationsForCurrentUsage()
        } else {
            cancelScheduledRecoveryNotifications()
            removeScheduledRecoverySentKeys()
        }
    }

    private func scheduleRecoveryNotificationsForCurrentUsage() {
        var sentKeys = loadSentNotificationKeys()

        for account in accounts {
            guard case .success(let usage) = usageData[account.id] else { continue }
            guard usage.fetchMetadata?.isStale != true else { continue }
            scheduleLimitRecoveryNotificationsIfNeeded(
                account: account,
                windows: notificationWindows(for: usage),
                sentKeys: &sentKeys
            )
        }

        saveSentNotificationKeys(sentKeys)
    }

    private func sendWarningNotificationsIfNeeded(
        account: Account,
        windows: [UsageNotificationWindow],
        sentKeys: inout Set<String>
    ) {
        guard UserDefaults.standard.bool(forKey: PreferencesKeys.usageWarningNotificationEnabled) else { return }

        let threshold = UserDefaults.standard.integer(forKey: PreferencesKeys.alertThreshold)
        let alertThreshold = threshold > 0 ? threshold : 80

        for window in windows {
            guard let usedPercent = window.usedPercent,
                  usedPercent >= alertThreshold,
                  usedPercent < 100,
                  !window.isLimited
            else { continue }

            let key = "warning:\(account.id.uuidString):\(window.id):\(window.resetKey):\(alertThreshold)"
            guard !sentKeys.contains(key) else { continue }

            sendUsageWarningNotification(
                accountName: account.name,
                limitType: window.limitType,
                usedPercent: usedPercent,
                resetAt: window.resetAt
            )
            sentKeys.insert(key)
        }
    }

    private func scheduleLimitRecoveryNotificationsIfNeeded(
        account: Account,
        windows: [UsageNotificationWindow],
        sentKeys: inout Set<String>
    ) {
        guard UserDefaults.standard.bool(forKey: PreferencesKeys.recoveryNotificationEnabled) else { return }

        for window in windows where window.isLimited {
            guard let resetAt = window.resetAt, resetAt > 0 else { continue }

            let key = scheduledRecoverySentKey(
                accountID: account.id,
                stateID: window.id,
                resetKey: window.resetKey
            )
            guard !sentKeys.contains(key) else { continue }

            scheduleRecoveryNotification(
                accountID: account.id,
                accountName: account.name,
                limitType: window.limitType,
                stateID: window.id,
                resetAt: resetAt
            )
            sentKeys.insert(key)
        }
    }

    private func sendRecoveryNotificationsIfNeeded(
        account: Account,
        previous: [String: PersistedLimitState],
        current: [String: PersistedLimitState],
        sentKeys: inout Set<String>
    ) {
        for (stateID, previousState) in previous where current[stateID] == nil {
            let key = "recovery:\(account.id.uuidString):\(stateID):\(previousState.resetKey)"
            guard !sentKeys.contains(key) else { continue }

            cancelScheduledRecoveryNotification(
                accountID: account.id,
                stateID: stateID,
                resetKey: previousState.resetKey
            )

            let scheduledKey = scheduledRecoverySentKey(
                accountID: account.id,
                stateID: stateID,
                resetKey: previousState.resetKey
            )
            let scheduledRecoveryWasQueued = sentKeys.contains(scheduledKey)
            let hasFixedRecoveryTime = previousState.resetAt != nil

            if UserDefaults.standard.bool(forKey: PreferencesKeys.recoveryNotificationEnabled),
               hasFixedRecoveryTime,
               !scheduledRecoveryWasQueued {
                sendRecoveryNotification(accountName: account.name, limitType: previousState.limitType)
            }

            sentKeys.insert(key)
        }
    }

    private func scheduleWeeklyQuotaActivationIfNeeded(
        account: Account,
        windows: [UsageNotificationWindow],
        activationState: inout [String: String],
        fullActivationState: inout [String: String],
        usageState: inout [String: Int],
        nextActivationAt: inout [String: TimeInterval],
        pendingVerification: inout [String: Bool],
        requests: inout [WeeklyQuotaActivationRequest]
    ) {
        guard account.provider == .codex else { return }
        let weeklyWindow = windows.first(where: {
            CodexQuotaActivationService.isWeeklyRecovery(stateID: $0.id)
        })

        let accountKey = account.id.uuidString
        let previousResetKey = activationState[accountKey]
        let now = Date().timeIntervalSince1970
        let storedNextActivationAt = nextActivationAt[accountKey]
        let scheduledActivationIsDue = storedNextActivationAt.map { now >= $0 } ?? false
        let isPendingVerification = pendingVerification[accountKey] == true

        guard let weeklyWindow else {
            let previousResetSummary = previousResetKey ?? "none"
            let nextAttemptSummary = storedNextActivationAt.map { String($0) } ?? "none"
            WeeklyQuotaLogger.log(
                "evaluate account=\(account.name) weeklyWindow=missing previousResetKey=\(previousResetSummary) nextEligibleAt=\(nextAttemptSummary) scheduledDue=\(scheduledActivationIsDue) pendingVerification=\(isPendingVerification)"
            )

            // A missing window without a prior observed cycle is not proof of an official reset.
            // Baseline it and wait until a real cycle boundary can be established.
            guard previousResetKey != nil else {
                activationState[accountKey] = WeeklyQuotaActivationPolicy.missingWindowResetKey
                WeeklyQuotaLogger.log("activation skipped account=\(account.name) reason=missing-window-without-cycle-baseline")
                return
            }

            guard let trigger = WeeklyQuotaActivationPolicy.triggerForMissingWindow(
                previousResetKey: previousResetKey,
                scheduledActivationIsDue: scheduledActivationIsDue,
                now: now
            ) else {
                WeeklyQuotaLogger.log("activation skipped account=\(account.name) reason=missing-window-without-reliable-reset-signal")
                return
            }

            _ = requestWeeklyQuotaActivation(
                account: account,
                currentResetKey: WeeklyQuotaActivationPolicy.missingWindowResetKey,
                currentUsedPercent: 0,
                marksFullReset: trigger.marksFullReset,
                reason: trigger.reason,
                requests: &requests
            )
            return
        }

        let currentResetKey = weeklyWindow.resetKey
        let usedPercentSummary = weeklyWindow.usedPercent.map { String($0) } ?? "unknown"
        let previousResetSummary = previousResetKey ?? "none"
        let fullResetSummary = fullActivationState[accountKey] ?? "none"
        let nextActivationSummary = storedNextActivationAt.map { String($0) } ?? "none"
        WeeklyQuotaLogger.log(
            "evaluate account=\(account.name) weeklyUsedPercent=\(usedPercentSummary) currentResetKey=\(currentResetKey) previousResetKey=\(previousResetSummary) fullResetKey=\(fullResetSummary) nextEligibleAt=\(nextActivationSummary) scheduledDue=\(scheduledActivationIsDue) pendingVerification=\(isPendingVerification)"
        )

        if nextActivationAt[accountKey] == nil,
           let resetAt = weeklyWindow.resetAt,
           resetAt > 0 {
            nextActivationAt[accountKey] = TimeInterval(resetAt)
        }

        // A successful request can leave the rounded percentage at 0% used while creating a new
        // reset key. The first returned window is verification/baseline data, never a new trigger.
        if WeeklyQuotaActivationPolicy.shouldBaselineReturnedWindow(
            previousResetKey: previousResetKey,
            isPendingVerification: isPendingVerification
        ) {
            activationState[accountKey] = currentResetKey
            fullActivationState[accountKey] = currentResetKey
            usageState[accountKey] = weeklyWindow.usedPercent ?? 0
            if isPendingVerification,
               let verifiedNextActivationAt = WeeklyQuotaActivationPolicy.verifiedNextActivationTimestamp(
                   existing: nextActivationAt[accountKey],
                   observedResetAt: weeklyWindow.resetAt
               ) {
                nextActivationAt[accountKey] = verifiedNextActivationAt
            }
            pendingVerification[accountKey] = nil
            WeeklyQuotaLogger.log("activation verified account=\(account.name) weekly-window-baselined without-request")
            return
        }

        let currentUsedPercent = weeklyWindow.usedPercent
        let previousUsedPercent = usageState[accountKey]
        guard let trigger = WeeklyQuotaActivationPolicy.trigger(
            currentResetKey: currentResetKey,
            previousResetKey: previousResetKey,
            currentUsedPercent: currentUsedPercent,
            previousUsedPercent: previousUsedPercent,
            scheduledActivationIsDue: nextActivationAt[accountKey].map { now >= $0 } ?? false
        ) else {
            if previousResetKey == nil {
                activationState[accountKey] = currentResetKey
            }
            if let currentUsedPercent {
                usageState[accountKey] = currentUsedPercent
            }
            WeeklyQuotaLogger.log("activation skipped account=\(account.name) reason=policy-not-triggered")
            return
        }

        switch requestWeeklyQuotaActivation(
            account: account,
            currentResetKey: currentResetKey,
            currentUsedPercent: currentUsedPercent,
            marksFullReset: trigger.marksFullReset,
            reason: trigger.reason,
            requests: &requests
        ) {
        case .scheduled:
            break
        case .disabled:
            return
        case .missingAuthBundle:
            return
        }
    }

    private func requestWeeklyQuotaActivation(
        account: Account,
        currentResetKey: String,
        currentUsedPercent: Int?,
        marksFullReset: Bool,
        reason: String,
        requests: inout [WeeklyQuotaActivationRequest]
    ) -> WeeklyQuotaActivationScheduleResult {
        guard UserDefaults.standard.bool(forKey: PreferencesKeys.quotaActivationEnabled) else {
            WeeklyQuotaLogger.log("activation skipped account=\(account.name) reason=automatic-disabled")
            return .disabled
        }

        guard CodexQuotaActivationService.hasUsableAuthBundle(for: account) else {
            WeeklyQuotaLogger.log("activation skipped account=\(account.name) reason=missing-auth-bundle")
            return .missingAuthBundle
        }

        requests.append(WeeklyQuotaActivationRequest(
            account: account,
            resetKey: currentResetKey,
            usedPercent: currentUsedPercent,
            marksFullReset: marksFullReset,
            reason: reason
        ))
        WeeklyQuotaLogger.log("activation queued account=\(account.name) reason=\(reason) resetKey=\(currentResetKey)")
        return .scheduled
    }

    private func performWeeklyQuotaActivations(_ requests: [WeeklyQuotaActivationRequest]) {
        guard !weeklyActivationBatchInProgress else {
            WeeklyQuotaLogger.log(
                "automatic activation batch coalesced accounts=\(requests.count) reason=batch-already-in-progress"
            )
            return
        }
        weeklyActivationBatchInProgress = true

        Task { [weak self] in
            guard let self else { return }
            defer { self.weeklyActivationBatchInProgress = false }
            WeeklyQuotaLogger.log("automatic activation batch started accounts=\(requests.count) mode=sequential")
            var hasSuccessfulRequest = false
            for request in requests {
                let succeeded = await CodexQuotaActivationService.shared.activate(account: request.account)

                if succeeded {
                    self.commitWeeklyQuotaActivationSuccess(request)
                    hasSuccessfulRequest = true
                } else {
                    self.scheduleWeeklyQuotaActivationRetry(request, reason: "automatic CLI request failed")
                }
            }

            if hasSuccessfulRequest {
                self.scheduleRefreshAfterWeeklyQuotaActivation()
            }
        }
    }

    private func commitWeeklyQuotaActivationSuccess(
        _ request: WeeklyQuotaActivationRequest,
        scheduleNextCheckFromNow: Bool = true
    ) {
        let accountKey = request.account.id.uuidString
        var activationState = loadWeeklyQuotaActivationState()
        activationState[accountKey] = request.resetKey
        saveWeeklyQuotaActivationState(activationState)

        if request.marksFullReset {
            var fullActivationState = loadWeeklyQuotaFullActivationState()
            fullActivationState[accountKey] = request.resetKey
            saveWeeklyQuotaFullActivationState(fullActivationState)
        }

        if let usedPercent = request.usedPercent {
            var usageState = loadWeeklyQuotaUsageState()
            usageState[accountKey] = usedPercent
            saveWeeklyQuotaUsageState(usageState)
        }

        if scheduleNextCheckFromNow {
            var nextActivationAt = loadWeeklyQuotaNextActivationAt()
            let now = Date().timeIntervalSince1970
            nextActivationAt[accountKey] = WeeklyQuotaActivationPolicy.nextScheduledActivationTimestamp(after: now)
            saveWeeklyQuotaNextActivationAt(nextActivationAt)
        }

        var pendingVerification = loadWeeklyQuotaPendingVerification()
        pendingVerification[accountKey] = true
        saveWeeklyQuotaPendingVerification(pendingVerification)

        let nextCheckSummary = scheduleNextCheckFromNow ? "7d-from-now" : "preserved-until-verification"
        WeeklyQuotaLogger.log(
            "activation state committed account=\(request.account.name) reason=\(request.reason) nextCheck=\(nextCheckSummary) pendingVerification=true"
        )
    }

    private func scheduleWeeklyQuotaActivationRetry(
        _ request: WeeklyQuotaActivationRequest,
        reason: String
    ) {
        let accountKey = request.account.id.uuidString
        var nextActivationAt = loadWeeklyQuotaNextActivationAt()
        nextActivationAt[accountKey] = WeeklyQuotaActivationPolicy.nextScheduledActivationTimestamp(
            after: Date().timeIntervalSince1970
        )
        saveWeeklyQuotaNextActivationAt(nextActivationAt)

        // A failed/ambiguous CLI completion may still have reached the service. Prefer a
        // conservative seven-day cooldown over risking another quota-consuming request.
        var pendingVerification = loadWeeklyQuotaPendingVerification()
        pendingVerification[accountKey] = true
        saveWeeklyQuotaPendingVerification(pendingVerification)
        WeeklyQuotaLogger.log("activation retry suppressed account=\(request.account.name) cooldownDays=7 reason=\(reason)")
    }

    private func scheduleRefreshAfterWeeklyQuotaActivation() {
        weeklyActivationRefreshTask?.cancel()
        weeklyActivationRefreshTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(5))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            await self.refreshAll()
        }
    }

    private func notificationWindows(for usage: UsageResponse) -> [UsageNotificationWindow] {
        var windows: [UsageNotificationWindow] = []

        if let rateLimit = usage.rateLimit {
            let reachedType = usage.rateLimitReachedType?.type.lowercased()
            let primaryUsed = rateLimit.primaryWindow?.usedPercent ?? -1
            let secondaryUsed = rateLimit.secondaryWindow?.usedPercent ?? -1

            if let primary = rateLimit.primaryWindow {
                windows.append(UsageNotificationWindow(
                    id: "primary:\(primary.limitWindowSeconds)",
                    limitType: limitTypeLabel(seconds: primary.limitWindowSeconds),
                    usedPercent: primary.usedPercent,
                    resetAt: primary.resetAt > 0 ? primary.resetAt : nil,
                    isLimited: isWindowLimited(
                        window: primary,
                        rateLimit: rateLimit,
                        reachedType: reachedType,
                        preferredType: "primary",
                        maxUsedPercent: max(primaryUsed, secondaryUsed)
                    )
                ))
            }

            if let secondary = rateLimit.secondaryWindow {
                windows.append(UsageNotificationWindow(
                    id: "secondary:\(secondary.limitWindowSeconds)",
                    limitType: limitTypeLabel(seconds: secondary.limitWindowSeconds),
                    usedPercent: secondary.usedPercent,
                    resetAt: secondary.resetAt > 0 ? secondary.resetAt : nil,
                    isLimited: isWindowLimited(
                        window: secondary,
                        rateLimit: rateLimit,
                        reachedType: reachedType,
                        preferredType: "secondary",
                        maxUsedPercent: max(primaryUsed, secondaryUsed)
                    )
                ))
            }
        }

        if let reachedType = usage.rateLimitReachedType, !windows.contains(where: \.isLimited) {
            windows.append(UsageNotificationWindow(
                id: "reached:\(reachedType.type)",
                limitType: limitTypeLabel(reachedType: reachedType.type),
                usedPercent: 100,
                resetAt: nil,
                isLimited: true
            ))
        }

        if let credits = usage.credits, credits.overageLimitReached {
            windows.append(UsageNotificationWindow(
                id: "credits",
                limitType: L10n.creditsLimitReached,
                usedPercent: nil,
                resetAt: nil,
                isLimited: true
            ))
        }

        if let spendControl = usage.spendControl, spendControl.reached {
            windows.append(UsageNotificationWindow(
                id: "spend-control",
                limitType: L10n.spendLimitReached,
                usedPercent: nil,
                resetAt: nil,
                isLimited: true
            ))
        }

        return windows
    }

    private func isWindowLimited(
        window: WindowUsage,
        rateLimit: RateLimit,
        reachedType: String?,
        preferredType: String,
        maxUsedPercent: Int
    ) -> Bool {
        guard rateLimit.limitReached else { return false }

        // When reachedType is available, use it to determine which window is actually limited.
        // Weekly limit takes priority — if weekly is hit, 5-hour is no longer relevant.
        if let reachedType {
            if preferredType == "primary" {
                // Only mark primary as limited if reachedType explicitly says primary/5h
                return reachedType == "primary"
                    || reachedType.contains("5h")
                    || reachedType.contains("5hour")
                    || reachedType.contains("hour")
            } else {
                // Only mark secondary as limited if reachedType explicitly says secondary/weekly
                return reachedType == "secondary"
                    || reachedType.contains("weekly")
                    || reachedType.contains("7d")
                    || reachedType.contains("week")
            }
        }

        // Fallback: no reachedType info — mark window as limited if at 100%
        return window.usedPercent >= 100
    }

    private func limitTypeLabel(seconds: Int) -> String {
        let hours = seconds / 3600
        if hours >= 168 {
            return L10n.weeklyLimit()
        }
        return L10n.hourlyLimit(hours: max(hours, 1))
    }

    private func limitTypeLabel(reachedType: String) -> String {
        let type = reachedType.lowercased()
        if type.contains("5h") || type.contains("5hour") || type.contains("hour") || type == "primary" {
            return L10n.hourlyLimit(hours: 5)
        }
        if type.contains("weekly") || type.contains("7d") || type.contains("week") || type == "secondary" {
            return L10n.weeklyLimit()
        }
        return L10n.limitReached
    }

    private func sendUsageWarningNotification(accountName: String, limitType: String, usedPercent: Int, resetAt: Int?) {
        let content = UNMutableNotificationContent()
        content.title = "CodexMonitor"
        content.body = L10n.usageWarningNotification(
            accountName: accountName,
            limitType: limitType,
            usedPercent: usedPercent,
            resetTime: resetTimeString(resetAt)
        )
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "usage_warning_\(UUID().uuidString)",
            content: content,
            trigger: nil
        )

        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                print("[CodexMonitor] Failed to send usage warning notification: \(error)")
            }
        }
    }

    private func sendRecoveryNotification(accountName: String, limitType: String) {
        let content = RecoveryNotificationContent.make(accountName: accountName, limitType: limitType)

        let request = UNNotificationRequest(
            identifier: "limit_recovered_\(accountName)_\(Date().timeIntervalSince1970)",
            content: content,
            trigger: nil
        )

        UNUserNotificationCenter.current().add(request) { error in
            if let error = error {
                print("[CodexMonitor] Failed to send recovery notification: \(error)")
            }
        }
    }

    private func scheduleRecoveryNotification(
        accountID: UUID,
        accountName: String,
        limitType: String,
        stateID: String,
        resetAt: Int
    ) {
        let recoveryDate = Date(timeIntervalSince1970: TimeInterval(resetAt))
        let timeInterval = max(recoveryDate.timeIntervalSinceNow, 1)
        let content = RecoveryNotificationContent.make(accountName: accountName, limitType: limitType)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: timeInterval, repeats: false)
        let request = UNNotificationRequest(
            identifier: scheduledRecoveryNotificationIdentifier(
                accountID: accountID,
                stateID: stateID,
                resetKey: String(resetAt)
            ),
            content: content,
            trigger: trigger
        )

        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                print("[CodexMonitor] Failed to schedule recovery notification: \(error)")
            } else {
                print("[CodexMonitor] Scheduled recovery notification for \(accountName) at \(recoveryDate)")
            }
        }
    }

    private func cancelScheduledRecoveryNotification(accountID: UUID, stateID: String, resetKey: String) {
        let identifier = scheduledRecoveryNotificationIdentifier(
            accountID: accountID,
            stateID: stateID,
            resetKey: resetKey
        )
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
    }

    private func cancelScheduledRecoveryNotifications(for accountID: UUID? = nil) {
        let prefix: String
        if let accountID {
            prefix = "\(scheduledRecoveryNotificationPrefix)\(accountID.uuidString)_"
        } else {
            prefix = scheduledRecoveryNotificationPrefix
        }

        UNUserNotificationCenter.current().getPendingNotificationRequests { requests in
            let identifiers = requests
                .map(\.identifier)
                .filter { $0.hasPrefix(prefix) }

            if !identifiers.isEmpty {
                UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
            }
        }
    }

    private func scheduledRecoveryNotificationIdentifier(
        accountID: UUID,
        stateID: String,
        resetKey: String
    ) -> String {
        let safeStateID = stateID
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        return "\(scheduledRecoveryNotificationPrefix)\(accountID.uuidString)_\(safeStateID)_\(resetKey)"
    }

    private func scheduledRecoverySentKey(accountID: UUID, stateID: String, resetKey: String) -> String {
        "\(scheduledRecoverySentKeyPrefix)\(accountID.uuidString):\(stateID):\(resetKey)"
    }

    private func removeScheduledRecoverySentKeys(for accountID: UUID? = nil) {
        let prefix: String
        if let accountID {
            prefix = "\(scheduledRecoverySentKeyPrefix)\(accountID.uuidString):"
        } else {
            prefix = scheduledRecoverySentKeyPrefix
        }

        let filtered = loadSentNotificationKeys().filter { !$0.hasPrefix(prefix) }
        saveSentNotificationKeys(filtered)
    }

    private func resetTimeString(_ resetAt: Int?) -> String? {
        guard let resetAt, resetAt > 0 else { return nil }
        let resetDate = Date(timeIntervalSince1970: TimeInterval(resetAt))
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: resetDate)
    }

    private func loadSentNotificationKeys() -> Set<String> {
        let values = userDefaults.stringArray(forKey: sentNotificationKeysKey) ?? []
        return Set(values)
    }

    private func saveSentNotificationKeys(_ keys: Set<String>) {
        let capped = Array(keys).suffix(500)
        userDefaults.set(Array(capped), forKey: sentNotificationKeysKey)
    }

    private func loadLimitedNotificationState() -> [String: [String: PersistedLimitState]] {
        guard let data = userDefaults.data(forKey: limitedStateKey),
              let decoded = try? JSONDecoder().decode([String: [String: PersistedLimitState]].self, from: data)
        else { return [:] }
        return decoded
    }

    private func saveLimitedNotificationState(_ state: [String: [String: PersistedLimitState]]) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        userDefaults.set(data, forKey: limitedStateKey)
    }

    private func loadWeeklyQuotaActivationState() -> [String: String] {
        userDefaults.dictionary(forKey: weeklyQuotaActivationStateKey) as? [String: String] ?? [:]
    }

    private func saveWeeklyQuotaActivationState(_ state: [String: String]) {
        userDefaults.set(state, forKey: weeklyQuotaActivationStateKey)
    }

    private func loadWeeklyQuotaFullActivationState() -> [String: String] {
        userDefaults.dictionary(forKey: weeklyQuotaFullActivationStateKey) as? [String: String] ?? [:]
    }

    private func saveWeeklyQuotaFullActivationState(_ state: [String: String]) {
        userDefaults.set(state, forKey: weeklyQuotaFullActivationStateKey)
    }

    private func loadWeeklyQuotaUsageState() -> [String: Int] {
        userDefaults.dictionary(forKey: weeklyQuotaUsageStateKey) as? [String: Int] ?? [:]
    }

    private func saveWeeklyQuotaUsageState(_ state: [String: Int]) {
        userDefaults.set(state, forKey: weeklyQuotaUsageStateKey)
    }

    private func loadWeeklyQuotaNextActivationAt() -> [String: TimeInterval] {
        if let current = userDefaults.dictionary(forKey: weeklyQuotaNextActivationAtKey)
            as? [String: TimeInterval] {
            return current
        }

        guard let legacy = userDefaults.dictionary(forKey: legacyWeeklyQuotaNextActivationAtKey)
            as? [String: TimeInterval]
        else { return [:] }

        let activationState = loadWeeklyQuotaActivationState()
        var corrected: [String: TimeInterval] = [:]
        for (accountKey, timestamp) in legacy {
            corrected[accountKey] = WeeklyQuotaActivationPolicy.migratedNextActivationTimestamp(
                legacyTimestamp: timestamp,
                activationResetKey: activationState[accountKey]
            )
        }
        saveWeeklyQuotaNextActivationAt(corrected)
        WeeklyQuotaLogger.log("migrated weekly activation schedule v2-to-v3 accounts=\(corrected.count)")
        return corrected
    }

    private func saveWeeklyQuotaNextActivationAt(_ state: [String: TimeInterval]) {
        userDefaults.set(state, forKey: weeklyQuotaNextActivationAtKey)
    }

    private func loadWeeklyQuotaPendingVerification() -> [String: Bool] {
        userDefaults.dictionary(forKey: weeklyQuotaPendingVerificationKey) as? [String: Bool] ?? [:]
    }

    private func saveWeeklyQuotaPendingVerification(_ state: [String: Bool]) {
        userDefaults.set(state, forKey: weeklyQuotaPendingVerificationKey)
    }
}

private struct UsageNotificationWindow {
    let id: String
    let limitType: String
    let usedPercent: Int?
    let resetAt: Int?
    let isLimited: Bool

    var resetKey: String {
        resetAt.map(String.init) ?? "unknown"
    }
}

private struct PersistedLimitState: Codable {
    let limitType: String
    let resetAt: Int?

    var resetKey: String {
        resetAt.map(String.init) ?? "unknown"
    }
}

private enum WeeklyQuotaActivationScheduleResult {
    case scheduled
    case disabled
    case missingAuthBundle
}

struct WeeklyQuotaManualRefreshResult {
    let eligibleCount: Int
    let succeededCount: Int

    var failedCount: Int {
        eligibleCount - succeededCount
    }
}

enum WeeklyQuotaAccountRefreshResult: Sendable, Equatable {
    case succeeded
    case failed
    case busy
    case missingCredentials
    case codexNotFound
    case accountNotFound
    case unsupportedProvider
    case timedOut
    case launchFailed
    case commandFailed(exitStatus: Int32)
    case unexpectedReply
}

private extension CodexQuotaActivationResult {
    var logReason: String {
        switch self {
        case .succeeded: return "succeeded"
        case .automaticDisabled: return "automatic-disabled"
        case .missingAccountID: return "missing-account-id"
        case .missingCredentials: return "missing-credentials"
        case .alreadyInProgress: return "already-in-progress"
        case .codexNotFound: return "codex-not-found"
        case .timedOut: return "timeout"
        case .launchFailed: return "launch-failed"
        case .commandFailed(let exitStatus): return "command-failed-\(exitStatus)"
        case .unexpectedReply: return "unexpected-reply"
        }
    }
}

private struct WeeklyQuotaActivationRequest: Sendable {
    let account: Account
    let resetKey: String
    let usedPercent: Int?
    let marksFullReset: Bool
    let reason: String
}

private struct WeeklyQuotaActivationExecutionResult: Sendable {
    let request: WeeklyQuotaActivationRequest
    let succeeded: Bool
}

private struct AccountRefreshResult {
    let accountID: UUID
    let usage: Result<UsageResponse, APIError>
    let resetCredits: Result<RateLimitResetCredits, APIError>
    let refreshedAuthToken: String?
}
