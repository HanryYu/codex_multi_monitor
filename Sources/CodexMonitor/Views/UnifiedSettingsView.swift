import SwiftUI
import AppKit
import UserNotifications

enum SettingsPalette {
    static let canvas = Color(nsColor: .windowBackgroundColor)
    static let surface = Color(nsColor: .controlBackgroundColor)
    static let primaryText = Color(nsColor: .labelColor)
    static let secondaryText = Color(nsColor: .secondaryLabelColor)
    static let tertiaryText = Color(nsColor: .tertiaryLabelColor)
    static let border = Color(nsColor: .separatorColor)
    static let subtleFill = Color.primary.opacity(0.055)
    static let selectedFill = Color.primary.opacity(0.075)
}

// MARK: - Unified Settings Window

struct UnifiedSettingsView: View {
    @ObservedObject var accountStore: AccountStore
    @ObservedObject var localeManager = LocaleManager.shared
    @State private var selectedTab: SettingsTab = .accounts

    enum SettingsTab: String, CaseIterable {
        case accounts
        case preferences
        case about

        var label: String {
            switch self {
            case .accounts: return L10n.settingsTabAccounts
            case .preferences: return L10n.settingsTabPreferences
            case .about: return L10n.settingsTabAbout
            }
        }

        var icon: String {
            switch self {
            case .accounts: return "person.2"
            case .preferences: return "gearshape"
            case .about: return "info.circle"
            }
        }
    }

    init(accountStore: AccountStore, initialTab: SettingsTab = .accounts) {
        self.accountStore = accountStore
        self._selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                SettingsTopToolbar(selectedTab: $selectedTab)

                Divider()
                    .opacity(0.8)

                Group {
                    switch selectedTab {
                    case .accounts:
                        AccountManagementContentView(accountStore: accountStore)
                    case .preferences:
                        PreferencesContentView(accountStore: accountStore)
                    case .about:
                        AboutSettingsContentView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(SettingsPalette.canvas)
            }

            TrafficLightsView()
                .padding(.top, 16)
                .padding(.leading, 16)
        }
        .frame(width: 540, height: 640)
        .background(SettingsPalette.canvas)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(SettingsPalette.border, lineWidth: 0.5)
        }
        .onChange(of: localeManager.currentLanguage) { _, _ in
            if let window = NSApp.windows.first(where: {
                $0.title.contains("Codex Monitor") || $0.title.contains("CodexMonitor")
                || $0.title.contains("設定") || $0.title.contains("设置")
            }) {
                window.title = L10n.codexMonitorSettings
            }
        }
    }
}

// MARK: - Settings Toolbar

struct SettingsTopToolbar: View {
    @Binding var selectedTab: UnifiedSettingsView.SettingsTab

    var body: some View {
        ZStack {
            Color.clear
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
                .allowsWindowActivationEvents(true)
                .accessibilityHidden(true)

            HStack(spacing: 12) {
                ForEach(UnifiedSettingsView.SettingsTab.allCases, id: \.self) { tab in
                    Button {
                        selectedTab = tab
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 25, weight: selectedTab == tab ? .medium : .regular))
                                .symbolRenderingMode(.monochrome)
                                .frame(height: 26)

                            Text(tab.label)
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .foregroundStyle(selectedTab == tab ? SettingsPalette.primaryText : SettingsPalette.secondaryText)
                        .frame(width: 64, height: 52)
                        .background {
                            if selectedTab == tab {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(SettingsPalette.selectedFill)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tab.label)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 88)
        .background(SettingsPalette.canvas)
    }
}

struct TrafficLightsView: View {
    var body: some View {
        HStack(spacing: 10) {
            trafficLight(color: Color(hex: "FF5F56"), border: Color(hex: "E0443E")) {
                NSApp.keyWindow?.close()
            }
            trafficLight(color: Color(hex: "FFBD2E"), border: Color(hex: "DEA123")) {
                NSApp.keyWindow?.miniaturize(nil)
            }
            trafficLight(color: Color(hex: "27C93F"), border: Color(hex: "1AAB29")) {
                NSApp.keyWindow?.zoom(nil)
            }
        }
    }

    private func trafficLight(color: Color, border: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .overlay {
                    Circle()
                        .stroke(border.opacity(0.55), lineWidth: 1)
                }
                .frame(width: 12, height: 12)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Account Management Content (no Done button, no own window management)

struct AccountManagementContentView: View {
    @ObservedObject var accountStore: AccountStore
    @ObservedObject var localeManager = LocaleManager.shared
    @StateObject private var antigravityQuota = AntigravityQuotaMonitor()
    @State private var showingAddForm = false
    @State private var editingAccount: Account?
    @State private var accountPendingDeletion: Account?
    @State private var refreshingAccountIDs: Set<UUID> = []
    @State private var accountRefreshResults: [UUID: WeeklyQuotaAccountRefreshResult] = [:]
    @State private var reconnectingAccountIDs: Set<UUID> = []
    @State private var accountReconnectResults: [UUID: AccountReconnectResult] = [:]
    @State private var displayOrderRevision = 0

    private var managementItems: [AccountDisplayItem] {
        _ = displayOrderRevision
        return AccountDisplayOrder.orderedItems(
            accountIDs: accountStore.accounts.map(\.id),
            includeAntigravity: antigravityQuota.isConfigured
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                Text(L10n.monitoredAccountList)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(SettingsPalette.primaryText)

                Spacer()

                Button(action: { showingAddForm = true }) {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 14, weight: .medium))
                        Text(L10n.addAccount)
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color(hex: "3B82F6"))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 16)

            Divider()
                .opacity(0.55)
                .padding(.horizontal, 24)

            if accountStore.accounts.isEmpty && !antigravityQuota.isConfigured {
                VStack(spacing: 12) {
                    Image(systemName: "person.badge.plus")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text(L10n.noAccountsYet)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    Button(action: { showingAddForm = true }) {
                        Text(L10n.addAccount)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color(hex: "3B82F6"))
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let items = managementItems
                let accountsByID = Dictionary(uniqueKeysWithValues: accountStore.accounts.map { ($0.id, $0) })
                List {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        let showDivider = index != items.count - 1
                        switch item {
                        case .account(let accountID):
                            if let account = accountsByID[accountID] {
                                AccountSettingsRow(
                                    account: account,
                                    status: accountStatus(for: account),
                                    showDivider: showDivider,
                                    isRefreshingQuota: refreshingAccountIDs.contains(account.id),
                                    isQueuedForRefresh: accountStore.queuedWeeklyRefreshAccountIDs.contains(account.id),
                                    refreshResult: accountRefreshResults[account.id],
                                    isReconnecting: reconnectingAccountIDs.contains(account.id),
                                    reconnectResult: accountReconnectResults[account.id],
                                    refreshQuotaAction: { forceRefreshWeeklyQuota(for: account) },
                                    reconnectAction: { reconnect(account) },
                                    editAction: { editingAccount = account },
                                    hideAction: { accountStore.setAccountHidden(!account.isHidden, id: account.id) },
                                    deleteAction: { accountPendingDeletion = account }
                                )
                                .listRowInsets(EdgeInsets())
                                .listRowSeparator(.hidden)
                                .listRowBackground(SettingsPalette.canvas)
                                .moveDisabled(refreshingAccountIDs.contains(account.id))
                            }
                        case .antigravity:
                            AntigravityAccountRow(
                                monitor: antigravityQuota,
                                showDivider: showDivider
                            )
                            .listRowInsets(EdgeInsets())
                            .listRowSeparator(.hidden)
                            .listRowBackground(SettingsPalette.canvas)
                        }
                    }
                    .onMove(perform: moveManagementItems(fromOffsets:toOffset:))
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 24)
                .padding(.top, 8)
            }
        }
        .background(SettingsPalette.canvas)
        .onAppear { antigravityQuota.start() }
        .onDisappear { antigravityQuota.stop() }
        .onReceive(NotificationCenter.default.publisher(for: .menuBarTextChanged)) { _ in
            antigravityQuota.refresh(force: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .accountDisplayOrderChanged)) { _ in
            displayOrderRevision &+= 1
        }
        .sheet(isPresented: $showingAddForm) {
            AddAccountSheet(accountStore: accountStore, isPresented: $showingAddForm)
        }
        .sheet(item: $editingAccount) { account in
            EditAccountSheetWrapper(accountStore: accountStore, account: account, editingAccount: $editingAccount)
        }
        .alert(item: $accountPendingDeletion) { account in
            Alert(
                title: Text(L10n.deleteAccount),
                message: Text(L10n.deleteAccountConfirmation(accountName: account.accountEmail ?? account.name)),
                primaryButton: .destructive(Text(L10n.deleteAccount)) {
                    accountStore.deleteAccount(id: account.id)
                    accountRefreshResults[account.id] = nil
                    refreshingAccountIDs.remove(account.id)
                    accountReconnectResults[account.id] = nil
                    reconnectingAccountIDs.remove(account.id)
                },
                secondaryButton: .cancel(Text(L10n.cancel))
            )
        }
    }

    private func moveManagementItems(fromOffsets source: IndexSet, toOffset destination: Int) {
        guard !source.isEmpty else { return }
        let orderedAccountIDs = AccountDisplayOrder.move(
            items: managementItems,
            fromOffsets: source,
            toOffset: destination
        )
        accountStore.reorderAccounts(byOrderedIDs: orderedAccountIDs)
        displayOrderRevision &+= 1
    }

    func maskedToken(_ token: String) -> String {
        guard token.count > 12 else { return "••••••••" }
        let prefix = token.prefix(8)
        let suffix = token.suffix(4)
        return "\(prefix)••••\(suffix)"
    }

    /// Resolve the limit-reached label for an account's usage data.
    /// Returns nil if the account has not reached any limit.
    func resolvedLimitLabel(for usage: UsageResponse) -> String? {
        if let reachedType = usage.rateLimitReachedType {
            let t = reachedType.type.lowercased()
            if t == "primary" || t.contains("5h") || t.contains("5hour") || t.contains("hour") {
                return L10n.fiveHourLimitReached()
            } else if t == "secondary" || t.contains("weekly") || t.contains("7d") || t.contains("week") {
                return L10n.weeklyLimitReached()
            }
            return L10n.limitReached
        }
        if let rl = usage.rateLimit, rl.limitReached {
            return L10n.limitReached
        }
        return nil
    }

    private func accountStatus(for account: Account) -> AccountSettingsStatus? {
        guard let result = accountStore.usageData[account.id] else { return nil }

        switch result {
        case .success(let usage):
            if let label = resolvedLimitLabel(for: usage) {
                return AccountSettingsStatus(text: label, color: Color(hex: "EF4444"))
            } else if let percent = usage.rateLimit?.primaryWindow?.usedPercent {
                return AccountSettingsStatus(
                    text: "\(percent)%",
                    color: percent >= 80 ? Color(hex: "F97316") : Color(hex: "22C55E")
                )
            } else if let credits = usage.credits {
                if credits.unlimited {
                    return AccountSettingsStatus(text: "∞", color: Color(hex: "22C55E"))
                } else if let balance = credits.balance {
                    return AccountSettingsStatus(
                        text: balance,
                        color: credits.hasCredits ? Color(hex: "22C55E") : Color(hex: "EF4444")
                    )
                }
            }
            return AccountSettingsStatus(text: "—", color: SettingsPalette.secondaryText)
        case .failure:
            return AccountSettingsStatus(text: "!", color: Color(hex: "EF4444"))
        }
    }

    private func forceRefreshWeeklyQuota(for account: Account) {
        guard account.provider == .codex,
              !refreshingAccountIDs.contains(account.id)
        else { return }

        refreshingAccountIDs.insert(account.id)
        accountRefreshResults[account.id] = nil

        Task { @MainActor in
            let result = await accountStore.forceRefreshWeeklyQuota(accountID: account.id)
            accountRefreshResults[account.id] = result
            refreshingAccountIDs.remove(account.id)
        }
    }

    private func reconnect(_ account: Account) {
        guard [.codex, .grok].contains(account.provider),
              !reconnectingAccountIDs.contains(account.id)
        else { return }

        reconnectingAccountIDs.insert(account.id)
        accountReconnectResults[account.id] = nil
        Task { @MainActor in
            do {
                try await accountStore.reauthenticateAccount(id: account.id)
                accountReconnectResults[account.id] = .succeeded
            } catch {
                accountReconnectResults[account.id] = .failed(error.localizedDescription)
            }
            reconnectingAccountIDs.remove(account.id)
        }
    }
}

private struct AccountSettingsStatus {
    let text: String
    let color: Color
}

private enum AccountReconnectResult {
    case succeeded
    case failed(String)
}

private struct AccountSettingsRow: View {
    let account: Account
    let status: AccountSettingsStatus?
    let showDivider: Bool
    let isRefreshingQuota: Bool
    let isQueuedForRefresh: Bool
    let refreshResult: WeeklyQuotaAccountRefreshResult?
    let isReconnecting: Bool
    let reconnectResult: AccountReconnectResult?
    let refreshQuotaAction: () -> Void
    let reconnectAction: () -> Void
    let editAction: () -> Void
    let hideAction: () -> Void
    let deleteAction: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(SettingsPalette.tertiaryText)
                    .frame(width: 14, height: 28)
                    .contentShape(Rectangle())
                    .help(L10n.dragAccountToReorder)
                    .accessibilityLabel(L10n.dragAccountToReorder)

                Circle()
                    .fill(SettingsPalette.subtleFill)
                    .frame(width: 36, height: 36)
                    .overlay {
                        ProviderIconView(provider: account.provider, size: 19)
                    }

                VStack(alignment: .leading, spacing: 5) {
                    Text(primaryLabel)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(SettingsPalette.primaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if account.isHidden {
                        Label(L10n.accountHidden, systemImage: "eye.slash")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(SettingsPalette.tertiaryText)
                    }

                    Text(detailLabel)
                        .font(.system(size: 11).monospaced())
                        .foregroundStyle(SettingsPalette.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 12)

                if let status {
                    Text(status.text)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(status.color)
                        .lineLimit(1)
                        .frame(minWidth: 62, alignment: .trailing)
                }

                HStack(spacing: 1) {
                    if account.provider == .codex {
                        Button(action: refreshQuotaAction) {
                            Group {
                                if isRefreshingQuota {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: refreshIcon)
                                        .font(.system(size: 15, weight: .regular))
                                        .foregroundStyle(refreshColor)
                                }
                            }
                            .frame(width: 26, height: 26)
                        }
                        .buttonStyle(.plain)
                        .disabled(isRefreshingQuota)
                        .help(refreshHelp)
                        .accessibilityLabel(refreshHelp)
                    }

                    Menu {
                        if account.provider == .codex || account.provider == .grok {
                            Button(action: reconnectAction) {
                                Label(L10n.reconnectAccount, systemImage: "person.badge.key")
                            }
                            .disabled(isReconnecting)

                            Divider()
                        }

                        Button(action: editAction) {
                            Label(L10n.editAccount, systemImage: "pencil")
                        }

                        Button(action: hideAction) {
                            Label(
                                account.isHidden ? L10n.showAccount : L10n.hideAccount,
                                systemImage: account.isHidden ? "eye" : "eye.slash"
                            )
                        }

                        Divider()

                        Button(role: .destructive, action: deleteAction) {
                            Label(L10n.deleteAccount, systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(SettingsPalette.secondaryText)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .disabled(isRefreshingQuota || isReconnecting)
                    .help(L10n.accountActions)
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(SettingsPalette.subtleFill)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(SettingsPalette.border, lineWidth: 0.5)
                }
            }
            .padding(.vertical, 14)

            if isQueuedForRefresh || refreshResult != nil {
                HStack(spacing: 5) {
                    Image(systemName: isQueuedForRefresh ? "clock" : refreshIcon)
                    Text(isQueuedForRefresh ? L10n.manualAccountWeeklyRefreshQueued : refreshHelp)
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(isQueuedForRefresh ? Color.orange : refreshColor)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 48)
                .padding(.bottom, 10)
                .accessibilityLabel(isQueuedForRefresh ? L10n.manualAccountWeeklyRefreshQueued : refreshHelp)
            }

            if isReconnecting || reconnectResult != nil {
                HStack(spacing: 5) {
                    if isReconnecting {
                        ProgressView().controlSize(.small)
                        Text(L10n.reconnectAccountRunning(provider: account.provider.displayName))
                            .foregroundStyle(Color.orange)
                    } else {
                        switch reconnectResult {
                        case .succeeded:
                            Image(systemName: "checkmark.circle.fill")
                            Text(L10n.reconnectAccountSucceeded)
                                .foregroundStyle(Color(hex: "22C55E"))
                        case .failed(let message):
                            Image(systemName: "exclamationmark.circle.fill")
                            Text(message)
                                .foregroundStyle(Color(hex: "EF4444"))
                        case nil:
                            EmptyView()
                        }
                    }
                }
                .font(.system(size: 10.5, weight: .medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 48)
                .padding(.bottom, 10)
            }

            if showDivider {
                Divider()
                    .opacity(0.45)
            }
        }
    }

    private var primaryLabel: String {
        if let email = account.accountEmail, !email.isEmpty {
            return email
        }
        return account.name
    }

    private var detailLabel: String {
        var parts = [account.provider.displayName, maskedToken(account.authToken)]
        if let email = account.accountEmail, !email.isEmpty {
            parts.append(email)
        } else {
            parts.append(account.name)
        }
        return parts.joined(separator: " · ")
    }

    private var refreshIcon: String {
        switch refreshResult {
        case .succeeded:
            return "checkmark.circle.fill"
        case .failed, .busy, .missingCredentials, .codexNotFound, .accountNotFound,
             .unsupportedProvider, .timedOut, .launchFailed, .commandFailed, .unexpectedReply:
            return "exclamationmark.circle.fill"
        case nil:
            return "arrow.clockwise"
        }
    }

    private var refreshColor: Color {
        switch refreshResult {
        case .succeeded:
            return Color(hex: "22C55E")
        case .failed, .missingCredentials, .codexNotFound, .accountNotFound,
             .unsupportedProvider, .timedOut, .launchFailed, .commandFailed, .unexpectedReply:
            return Color(hex: "EF4444")
        case .busy:
            return Color.orange
        case nil:
            return SettingsPalette.secondaryText
        }
    }

    private var refreshHelp: String {
        if isRefreshingQuota {
            return L10n.manualAccountWeeklyRefreshRunning
        }

        switch refreshResult {
        case .succeeded:
            return L10n.manualAccountWeeklyRefreshSucceeded
        case .failed:
            return L10n.manualAccountWeeklyRefreshFailed
        case .busy:
            return L10n.manualAccountWeeklyRefreshBusy
        case .missingCredentials:
            return L10n.manualAccountWeeklyRefreshMissingCredentials
        case .codexNotFound:
            return L10n.quotaActivationCodexNotFound
        case .accountNotFound, .unsupportedProvider:
            return L10n.manualAccountWeeklyRefreshUnavailable
        case .timedOut:
            return L10n.manualAccountWeeklyRefreshTimedOut
        case .launchFailed:
            return L10n.manualAccountWeeklyRefreshLaunchFailed
        case .commandFailed(let exitStatus):
            return L10n.manualAccountWeeklyRefreshCommandFailed(exitStatus: exitStatus)
        case .unexpectedReply:
            return L10n.manualAccountWeeklyRefreshUnexpectedReply
        case nil:
            return L10n.manualAccountWeeklyRefreshHelp
        }
    }

    private func maskedToken(_ token: String) -> String {
        guard token.count > 12 else { return "••••••••" }
        return "\(token.prefix(4))...\(token.suffix(4))"
    }
}

// MARK: - Preferences Content (no Done button, no window close logic)

struct PreferencesContentView: View {
    @ObservedObject var accountStore: AccountStore
    @ObservedObject var localeManager = LocaleManager.shared
    @ObservedObject private var updater = GitHubReleaseUpdater.shared
    @State private var refreshInterval: RefreshInterval = .fiveMinutes
    @State private var launchAtLogin: Bool = false
    @State private var alertThreshold: Double = 80
    @State private var showResetRadar: Bool = true
    @State private var showQuotaAllowanceSummary: Bool = true
    @State private var resetTimeFormat: ResetTimeFormat = .relative
    @State private var selectedLanguage: LanguageOption = .system
    @State private var autoImportEnabled: Bool = false
    @State private var usageWarningNotificationEnabled: Bool = true
    @State private var recoveryNotificationEnabled: Bool = true
    @State private var quotaActivationEnabled: Bool = false
    @State private var isRefreshingFullWeeklyQuota = false
    @State private var manualWeeklyRefreshStatus: String?
    @State private var manualWeeklyRefreshFailed = false
    @State private var fiveHourRefreshEnabled = false
    @State private var fiveHourRefreshTime = Date()
    @State private var fiveHourRefreshAdvanced = false
    @State private var fiveHourRefreshModel = ""
    @State private var cloudModels: [CodexCloudModel] = []
    @State private var accountRefreshEnabled: [UUID: Bool] = [:]
    @State private var wakeMacForRefresh = false
    @State private var ownsWakeSchedule = false
    @State private var wakeScheduleStatus: String?
    @State private var isLoadingModels = false
    @State private var modelSourceText: String?
    @State private var automaticUpdatesEnabled: Bool = true
    @State private var notificationTestStatus: String?
    @State private var notificationNeedsSettings = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                MenuBarQuotaSettingsView(accountStore: accountStore)
                displaySettingsSection
                notificationSettingsSection
                quotaActivationSettingsSection
                generalSettingsSection
                updateSettingsSection
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(SettingsPalette.canvas)
        .onAppear {
            loadPreferences()
        }
        .onChange(of: localeManager.currentLanguage) { _, _ in
            selectedLanguage = localeManager.currentLanguageOption
        }
    }

    private var displaySettingsSection: some View {
        SettingGroupCard(label: L10n.displaySection, systemImage: "eye") {
            SettingsCheckbox(
                title: L10n.showResetRadar,
                description: L10n.showResetRadarDesc,
                isChecked: $showResetRadar
            )
            .onChange(of: showResetRadar) { _, newValue in
                UserDefaults.standard.set(newValue, forKey: PreferencesKeys.showResetRadar)
                NotificationCenter.default.post(name: .resetRadarVisibilityChanged, object: nil)
            }

            CardDivider()

            SettingsCheckbox(
                title: L10n.showQuotaAllowanceSummary,
                description: L10n.showQuotaAllowanceSummaryDesc,
                isChecked: $showQuotaAllowanceSummary
            )
            .onChange(of: showQuotaAllowanceSummary) { _, newValue in
                UserDefaults.standard.set(newValue, forKey: PreferencesKeys.showQuotaAllowanceSummary)
                NotificationCenter.default.post(name: .quotaAllowanceSummaryVisibilityChanged, object: nil)
            }

            CardDivider()

            HStack(alignment: .center, spacing: 16) {
                SettingTextBlock(
                    title: L10n.resetTimeFormat,
                    description: L10n.resetTimeFormatDesc
                )

                Spacer(minLength: 12)

                SettingsSegmentedControl(
                    selection: $resetTimeFormat,
                    options: [
                        .init(label: L10n.relativeTime, value: .relative),
                        .init(label: L10n.absoluteTime, value: .absolute)
                    ]
                )
                .onChange(of: resetTimeFormat) { _, newValue in
                    UserDefaults.standard.set(newValue.rawValue, forKey: PreferencesKeys.resetTimeFormat)
                    NotificationCenter.default.post(name: .resetTimeFormatChanged, object: nil)
                }
            }
        }
    }

    private var notificationSettingsSection: some View {
        SettingGroupCard(label: L10n.notificationSection, systemImage: "bell") {
            SettingsCheckbox(
                title: L10n.usageWarningNotificationLabel,
                description: L10n.usageWarningNotificationDesc,
                isChecked: $usageWarningNotificationEnabled
            )
            .onChange(of: usageWarningNotificationEnabled) { _, newValue in
                UserDefaults.standard.set(newValue, forKey: PreferencesKeys.usageWarningNotificationEnabled)
                if newValue { requestNotificationPermissionIfNeeded() }
            }

            if usageWarningNotificationEnabled {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(L10n.usageAlertThreshold)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(SettingsPalette.secondaryText)

                        Spacer()

                        Text("\(Int(alertThreshold))%")
                            .font(.system(size: 13, weight: .bold).monospacedDigit())
                            .foregroundStyle(Color(hex: "3B82F6"))
                    }

                    Slider(value: $alertThreshold, in: 50...95, step: 5)
                        .tint(Color(hex: "3B82F6"))
                        .onChange(of: alertThreshold) { _, newValue in
                            UserDefaults.standard.set(Int(newValue), forKey: PreferencesKeys.alertThreshold)
                        }

                    Text(L10n.usageAlertThresholdDesc)
                        .font(.system(size: 10))
                        .foregroundStyle(SettingsPalette.tertiaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 24)
                .padding(.top, 1)
            }

            CardDivider()

            HStack(alignment: .center, spacing: 12) {
                SettingsCheckbox(
                    title: L10n.recoveryNotificationLabel,
                    description: L10n.recoveryNotificationDesc,
                    isChecked: $recoveryNotificationEnabled
                )
                .onChange(of: recoveryNotificationEnabled) { _, newValue in
                    UserDefaults.standard.set(newValue, forKey: PreferencesKeys.recoveryNotificationEnabled)
                    NotificationCenter.default.post(name: .recoveryNotificationEnabledChanged, object: nil)
                    if newValue { requestNotificationPermissionIfNeeded() }
                }

                Spacer(minLength: 12)

                SettingsActionButton(title: L10n.testNotificationButton, action: sendTestNotification)
            }

            if notificationNeedsSettings {
                SettingsActionButton(title: L10n.openNotificationSettingsButton, action: openNotificationSettings)
            }

            if let notificationTestStatus {
                Text(notificationTestStatus)
                    .font(.system(size: 10))
                    .foregroundStyle(notificationNeedsSettings ? Color.red : SettingsPalette.secondaryText)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var generalSettingsSection: some View {
        SettingGroupCard(label: L10n.generalSection, systemImage: "display") {
            SettingsCheckbox(
                title: L10n.launchAtLogin,
                description: nil,
                isChecked: $launchAtLogin
            )
            .onChange(of: launchAtLogin) { _, newValue in
                toggleLaunchAtLogin(enable: newValue)
            }

            CardDivider()

            SettingsCheckbox(
                title: L10n.autoImportLocalAccounts,
                description: L10n.autoImportLocalAccountsDesc,
                isChecked: $autoImportEnabled
            )
            .onChange(of: autoImportEnabled) { _, newValue in
                UserDefaults.standard.set(newValue, forKey: PreferencesKeys.autoImportEnabled)
                NotificationCenter.default.post(name: .autoImportChanged, object: nil)
            }

            CardDivider()

            HStack(alignment: .center, spacing: 16) {
                SettingTextBlock(
                    title: L10n.dataRefreshInterval,
                    description: L10n.dataRefreshIntervalDesc
                )

                Spacer(minLength: 12)

                SettingsDropdown(selection: $refreshInterval, options: RefreshInterval.allCases.map {
                    .init(label: $0.label, value: $0)
                })
                .onChange(of: refreshInterval) { _, newValue in
                    UserDefaults.standard.set(newValue.rawValue, forKey: PreferencesKeys.refreshInterval)
                    NotificationCenter.default.post(name: .refreshIntervalChanged, object: nil)
                }
            }

            CardDivider()

            HStack(alignment: .center, spacing: 16) {
                Text(L10n.language)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(SettingsPalette.primaryText)

                Spacer(minLength: 12)

                SettingsDropdown(selection: $selectedLanguage, options: LanguageOption.allCases.map {
                    .init(label: $0.displayName, value: $0)
                })
                .onChange(of: selectedLanguage) { _, newValue in
                    LocaleManager.shared.setLanguage(newValue)
                }
            }
        }
    }

    private var quotaActivationSettingsSection: some View {
        SettingGroupCard(label: L10n.quotaAutomationSection, systemImage: "bolt.circle") {
            SettingsCheckbox(
                title: L10n.fiveHourRefreshLabel,
                description: L10n.fiveHourRefreshDesc,
                badge: "Beta",
                isChecked: Binding(
                    get: { fiveHourRefreshEnabled },
                    set: { setFiveHourRefreshEnabled($0) }
                )
            )

            // This stays mounted when the main switch is off, including for legacy leftovers.
            if let wakeScheduleStatus {
                Text(wakeScheduleStatus)
                    .font(.system(size: 10))
                    .foregroundStyle(.red)
                    .padding(.leading, 24)
            }
            if FiveHourRefreshControl.State(
                refreshEnabled: fiveHourRefreshEnabled,
                wakeEnabled: wakeMacForRefresh,
                ownsWakeSchedule: ownsWakeSchedule
            ).needsWakeCleanup {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.wakeScheduleCleanupNeeded)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    SettingsActionButton(title: L10n.cancelWakeSchedule) {
                        setFiveHourRefreshEnabled(false)
                    }
                }
                .padding(.leading, 24)
            }

            if fiveHourRefreshEnabled {
                HStack {
                    SettingTextBlock(title: L10n.refreshTimeLabel, description: L10n.refreshTimeDesc)
                    Spacer()
                    SettingsTimePicker(selection: Binding(
                        get: { fiveHourRefreshTime },
                        set: { value in
                            guard !wakeMacForRefresh || MacWakeScheduler.configure(for: value, enabled: true) else {
                                wakeScheduleStatus = L10n.wakeScheduleFailed
                                return
                            }
                            fiveHourRefreshTime = value
                            FiveHourQuotaRefreshSettings.setTime(value, for: nil)
                            wakeScheduleStatus = nil
                        }
                    ))
                }
                .padding(.leading, 24)

                SettingsCheckbox(
                    title: L10n.wakeMacLabel,
                    description: L10n.wakeMacDesc,
                    isChecked: Binding(
                        get: { wakeMacForRefresh },
                        set: { setFiveHourRefreshEnabled($0) }
                    )
                )
                .padding(.leading, 24)

                SettingsCheckbox(title: L10n.advancedSettingsLabel, description: L10n.advancedSettingsDesc, isChecked: $fiveHourRefreshAdvanced)
                    .padding(.leading, 24)
                    .onChange(of: fiveHourRefreshAdvanced) { _, value in UserDefaults.standard.set(value, forKey: PreferencesKeys.fiveHourRefreshAdvanced) }

                if fiveHourRefreshAdvanced {
                    HStack {
                        SettingTextBlock(title: L10n.refreshModelLabel, description: L10n.refreshModelDesc)
                        Spacer()
                        if isLoadingModels {
                            ProgressView()
                                .controlSize(.small)
                            Text(L10n.loadingModels)
                                .font(.system(size: 11))
                                .foregroundStyle(SettingsPalette.secondaryText)
                        } else if cloudModels.isEmpty {
                            SettingsActionButton(title: L10n.refreshModels) {
                                Task { await loadCloudModels() }
                            }
                        } else {
                            SettingsDropdown(selection: $fiveHourRefreshModel, options: cloudModels.map { .init(label: $0.displayName, value: $0.slug) })
                                .onChange(of: fiveHourRefreshModel) { _, value in UserDefaults.standard.set(value, forKey: PreferencesKeys.fiveHourRefreshModel) }
                            SettingsActionButton(title: L10n.refreshModels) {
                                Task { await loadCloudModels() }
                            }
                        }
                    }
                    .padding(.leading, 24)

                    if let modelSourceText {
                        Text(modelSourceText).font(.system(size: 10)).foregroundStyle(SettingsPalette.tertiaryText).padding(.leading, 24)
                    }

                    ForEach(accountStore.accounts.filter { $0.provider == .codex }) { account in
                        HStack(spacing: 10) {
                            Toggle("", isOn: Binding(
                                get: { accountRefreshEnabled[account.id] ?? true },
                                set: { value in
                                    accountRefreshEnabled[account.id] = value
                                    FiveHourQuotaRefreshSettings.setAccountEnabled(value, id: account.id)
                                }
                            )).labelsHidden()
                            Text(account.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                            Spacer()
                            SettingsTimePicker(selection: Binding(
                                get: { FiveHourQuotaRefreshSettings.time(for: account.id) },
                                set: { FiveHourQuotaRefreshSettings.setTime($0, for: account.id) }
                            ))
                        }
                        .padding(.leading, 24)
                    }
                }

            }

            CardDivider()

            SettingsCheckbox(
                title: L10n.quotaActivationLabel,
                description: L10n.quotaActivationDesc,
                badge: "Beta",
                isChecked: $quotaActivationEnabled
            )
            .onChange(of: quotaActivationEnabled) { _, newValue in
                UserDefaults.standard.set(newValue, forKey: PreferencesKeys.quotaActivationEnabled)
                NotificationCenter.default.post(name: .quotaActivationChanged, object: nil)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.quotaActivationScopeNote)
                if let quotaActivationAvailabilityText {
                    Text(quotaActivationAvailabilityText)
                }
            }
            .font(.system(size: 10))
            .foregroundStyle(SettingsPalette.tertiaryText)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 24)

            HStack(alignment: .center, spacing: 12) {
                SettingTextBlock(
                    title: L10n.manualWeeklyRefreshLabel,
                    description: L10n.manualWeeklyRefreshDesc
                )

                Spacer(minLength: 12)

                if isRefreshingFullWeeklyQuota {
                    ProgressView()
                        .controlSize(.small)
                }

                SettingsActionButton(
                    title: isRefreshingFullWeeklyQuota
                        ? L10n.manualWeeklyRefreshRunning
                        : L10n.manualWeeklyRefreshButton,
                    disabled: isRefreshingFullWeeklyQuota || !isQuotaActivationAvailable,
                    action: refreshFullWeeklyQuotaAccounts
                )
            }
            .padding(.leading, 24)

            if let manualWeeklyRefreshStatus {
                Text(manualWeeklyRefreshStatus)
                    .font(.system(size: 10))
                    .foregroundStyle(manualWeeklyRefreshFailed ? Color.red : SettingsPalette.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 24)
            }
        }
    }

    private var updateSettingsSection: some View {
        SettingGroupCard(label: L10n.updateSection, systemImage: "arrow.clockwise") {
            HStack(alignment: .top, spacing: 12) {
                SettingsCheckbox(
                    title: L10n.automaticUpdates,
                    description: updater.statusText,
                    isChecked: $automaticUpdatesEnabled
                )
                .onChange(of: automaticUpdatesEnabled) { _, newValue in
                    UserDefaults.standard.set(newValue, forKey: PreferencesKeys.automaticUpdatesEnabled)
                    if newValue {
                        GitHubReleaseUpdater.shared.checkAutomaticallyIfNeeded()
                    }
                }

                Spacer(minLength: 12)

                HStack(spacing: 8) {
                    SettingsActionButton(
                        title: updater.isChecking || updater.isDownloading
                            ? L10n.updateCheckingButton
                            : L10n.checkForUpdatesButton,
                        disabled: updater.isChecking || updater.isDownloading
                    ) {
                        Task {
                            await updater.checkForUpdates(downloadIfAvailable: true, userInitiated: true)
                        }
                    }

                    SettingsActionButton(
                        title: L10n.installUpdateButton,
                        disabled: updater.downloadedURL == nil
                    ) {
                        updater.installDownloadedUpdate()
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    private func loadPreferences() {
        let saved = UserDefaults.standard.integer(forKey: PreferencesKeys.refreshInterval)
        if saved == 0 && !UserDefaults.standard.bool(forKey: "has_set_refresh_interval") {
            refreshInterval = .fiveMinutes
            UserDefaults.standard.set(RefreshInterval.fiveMinutes.rawValue, forKey: PreferencesKeys.refreshInterval)
            UserDefaults.standard.set(true, forKey: "has_set_refresh_interval")
        } else {
            refreshInterval = RefreshInterval(rawValue: saved) ?? .fiveMinutes
        }

        launchAtLogin = LoginItemService.isEnabled

        let savedThreshold = UserDefaults.standard.integer(forKey: PreferencesKeys.alertThreshold)
        alertThreshold = savedThreshold > 0 ? Double(savedThreshold) : 80

        showResetRadar = (UserDefaults.standard.object(forKey: PreferencesKeys.showResetRadar) as? Bool) ?? true

        showQuotaAllowanceSummary = (UserDefaults.standard.object(
            forKey: PreferencesKeys.showQuotaAllowanceSummary
        ) as? Bool) ?? true

        let formatString = UserDefaults.standard.string(forKey: PreferencesKeys.resetTimeFormat) ?? ResetTimeFormat.relative.rawValue
        resetTimeFormat = ResetTimeFormat(rawValue: formatString) ?? .relative

        let langString = UserDefaults.standard.string(forKey: "app_language")
        selectedLanguage = LanguageOption.from(saved: langString)

        autoImportEnabled = UserDefaults.standard.bool(forKey: PreferencesKeys.autoImportEnabled)

        // Notification toggles (default true)
        let warningVal = UserDefaults.standard.object(forKey: PreferencesKeys.usageWarningNotificationEnabled) as? Bool
        if let warningVal {
            usageWarningNotificationEnabled = warningVal
        } else {
            usageWarningNotificationEnabled = (UserDefaults.standard.object(forKey: PreferencesKeys.usageAlertEnabled) as? Bool) ?? true
        }

        let recoveryVal = UserDefaults.standard.object(forKey: PreferencesKeys.recoveryNotificationEnabled) as? Bool
        recoveryNotificationEnabled = recoveryVal ?? true

        quotaActivationEnabled = UserDefaults.standard.bool(forKey: PreferencesKeys.quotaActivationEnabled)
        fiveHourRefreshEnabled = UserDefaults.standard.bool(forKey: PreferencesKeys.fiveHourRefreshEnabled)
        fiveHourRefreshTime = FiveHourQuotaRefreshSettings.time(for: nil)
        fiveHourRefreshAdvanced = UserDefaults.standard.bool(forKey: PreferencesKeys.fiveHourRefreshAdvanced)
        wakeMacForRefresh = UserDefaults.standard.bool(forKey: PreferencesKeys.fiveHourRefreshWakeEnabled)
        ownsWakeSchedule = UserDefaults.standard.bool(forKey: PreferencesKeys.fiveHourRefreshOwnsWakeSchedule)
        accountRefreshEnabled = Dictionary(uniqueKeysWithValues: accountStore.accounts.map { ($0.id, FiveHourQuotaRefreshSettings.accountEnabled($0.id)) })
        Task { await loadCloudModels() }

        let automaticUpdatesVal = UserDefaults.standard.object(forKey: PreferencesKeys.automaticUpdatesEnabled) as? Bool
        automaticUpdatesEnabled = automaticUpdatesVal ?? true
    }

    private func setFiveHourRefreshEnabled(_ enabled: Bool) {
        let defaults = UserDefaults.standard
        let result = FiveHourRefreshControl.setEnabled(
            enabled,
            current: .init(
                refreshEnabled: defaults.bool(forKey: PreferencesKeys.fiveHourRefreshEnabled),
                wakeEnabled: defaults.bool(forKey: PreferencesKeys.fiveHourRefreshWakeEnabled),
                ownsWakeSchedule: defaults.bool(forKey: PreferencesKeys.fiveHourRefreshOwnsWakeSchedule)
            ),
            stopRefreshing: {
                defaults.set(false, forKey: PreferencesKeys.fiveHourRefreshEnabled)
                NotificationCenter.default.post(name: .fiveHourRefreshChanged, object: nil)
            },
            configureWake: { MacWakeScheduler.configure(for: fiveHourRefreshTime, enabled: $0) }
        )
        fiveHourRefreshEnabled = result.state.refreshEnabled
        wakeMacForRefresh = result.state.wakeEnabled
        ownsWakeSchedule = result.state.ownsWakeSchedule
        defaults.set(result.state.refreshEnabled, forKey: PreferencesKeys.fiveHourRefreshEnabled)
        defaults.set(result.state.wakeEnabled, forKey: PreferencesKeys.fiveHourRefreshWakeEnabled)
        defaults.set(result.state.ownsWakeSchedule, forKey: PreferencesKeys.fiveHourRefreshOwnsWakeSchedule)
        switch result.failure {
        case .enableWake: wakeScheduleStatus = L10n.wakeRequiredFailed
        case .disableWake: wakeScheduleStatus = L10n.wakeScheduleCancelFailed
        case nil: wakeScheduleStatus = nil
        }
        NotificationCenter.default.post(name: .fiveHourRefreshChanged, object: nil)
    }

    @MainActor
    private func loadCloudModels() async {
        isLoadingModels = true
        let result = await CodexCloudModelService.fetch()
        cloudModels = result.models
        switch result.source {
        case .live: modelSourceText = L10n.modelsLoadedLive
        case .cache: modelSourceText = L10n.modelsLoadedFromCache
        case .unavailable: modelSourceText = L10n.modelsUnavailable
        }
        if let selected = FiveHourQuotaRefreshSettings.selectedModel(from: result.models) {
            fiveHourRefreshModel = selected
            UserDefaults.standard.set(selected, forKey: PreferencesKeys.fiveHourRefreshModel)
        }
        isLoadingModels = false
    }

    private func toggleLaunchAtLogin(enable: Bool) {
        let success = LoginItemService.setEnabled(enable)
        launchAtLogin = success ? enable : LoginItemService.isEnabled
    }

    private func sendTestNotification() {
        let center = UNUserNotificationCenter.current()
        notificationNeedsSettings = false

        func enqueueTestNotification() {
            let accountName = accountStore.accounts.first?.name ?? L10n.notificationTestAccountName
            let content = RecoveryNotificationContent.make(
                accountName: accountName,
                limitType: L10n.fiveHourLimitReached()
            )

            let request = UNNotificationRequest(
                identifier: "notification_test_\(UUID().uuidString)",
                content: content,
                trigger: nil
            )

            center.add(request) { error in
                DispatchQueue.main.async {
                    if let error {
                        notificationTestStatus = notificationErrorMessage(error)
                    } else {
                        notificationTestStatus = L10n.notificationTestSent
                        notificationNeedsSettings = false
                    }
                }
            }
        }

        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                enqueueTestNotification()
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, error in
                    if granted {
                        enqueueTestNotification()
                    } else {
                        DispatchQueue.main.async {
                            if let error {
                                notificationTestStatus = notificationErrorMessage(error)
                            } else {
                                notificationTestStatus = L10n.notificationPermissionDenied
                                notificationNeedsSettings = true
                            }
                        }
                    }
                }
            case .denied:
                DispatchQueue.main.async {
                    notificationTestStatus = L10n.notificationPermissionDenied
                    notificationNeedsSettings = true
                }
            @unknown default:
                DispatchQueue.main.async {
                    notificationTestStatus = L10n.notificationPermissionDenied
                    notificationNeedsSettings = true
                }
            }
        }
    }

    private func notificationErrorMessage(_ error: Error) -> String {
        let nsError = error as NSError
        if nsError.domain == UNErrorDomain,
           nsError.code == UNError.Code.notificationsNotAllowed.rawValue {
            notificationNeedsSettings = true
            return L10n.notificationsNotAllowed
        }
        return L10n.notificationTestFailed(
            error: "\(nsError.localizedDescription) (\(nsError.domain) \(nsError.code))"
        )
    }

    private func openNotificationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    /// Check notification authorization and request if not yet granted
    private func requestNotificationPermissionIfNeeded() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus != .authorized else { return }
            DispatchQueue.main.async {
                AppDelegate.requestNotificationAuthorization()
            }
        }
    }

    private var quotaActivationAvailabilityText: String? {
        switch CodexQuotaActivationService.availability() {
        case .ready:
            return nil
        case .codexNotFound:
            return L10n.quotaActivationCodexNotFound
        }
    }

    private var isQuotaActivationAvailable: Bool {
        switch CodexQuotaActivationService.availability() {
        case .ready:
            return true
        case .codexNotFound:
            return false
        }
    }

    private func refreshFullWeeklyQuotaAccounts() {
        guard !isRefreshingFullWeeklyQuota else { return }

        isRefreshingFullWeeklyQuota = true
        manualWeeklyRefreshStatus = nil
        manualWeeklyRefreshFailed = false

        Task { @MainActor in
            let result = await accountStore.refreshFullWeeklyQuotaAccounts()
            if result.eligibleCount == 0 {
                manualWeeklyRefreshStatus = L10n.manualWeeklyRefreshNone
            } else if result.failedCount == 0 {
                manualWeeklyRefreshStatus = L10n.manualWeeklyRefreshSucceeded(result.succeededCount)
            } else {
                manualWeeklyRefreshFailed = true
                manualWeeklyRefreshStatus = L10n.manualWeeklyRefreshPartial(
                    succeeded: result.succeededCount,
                    total: result.eligibleCount
                )
            }
            isRefreshingFullWeeklyQuota = false
        }
    }
}

// MARK: - About Content

struct AboutSettingsContentView: View {
    private let githubURL = URL(string: "https://github.com/HanryYu")!
    private let xURL = URL(string: "https://x.com/ryanhan_top")!
    private let feedbackURL = URL(string: "mailto:suggestion@hanry.top?subject=Codex%20Monitor%20Feedback")!
    private let licenseURL = URL(string: "https://github.com/HanryYu/codex_multi_monitor/blob/main/LICENSE")!
    private let codexResetURL = URL(string: "https://codex.gussuriworks.com/en")!
    private let codexResetAPIURL = URL(string: "https://codex.gussuriworks.com/api/current?locale=en")!

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 62)

            Image(nsImage: aboutAppIcon)
                .resizable()
                .interpolation(.high)
                .antialiased(true)
                .scaledToFit()
                .frame(width: 80, height: 80)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            Text("Codex Monitor")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(SettingsPalette.primaryText)
                .padding(.top, 20)

            Text(L10n.aboutVersion(version: AppVersion.current))
                .font(.system(size: 12))
                .foregroundStyle(SettingsPalette.secondaryText)
                .padding(.top, 4)

            HStack(spacing: 10) {
                AboutIconLinkButton(
                    label: L10n.aboutGitHub,
                    icon: .resource(name: "GitHub_Invertocat_Black", extension: "png"),
                    destination: githubURL
                )

                AboutIconLinkButton(
                    label: L10n.aboutX,
                    icon: .text("𝕏"),
                    destination: xURL
                )

                AboutIconLinkButton(
                    label: L10n.aboutFeedback,
                    icon: .system("envelope"),
                    destination: feedbackURL
                )
            }
            .padding(.top, 24)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "heart.text.square")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)

                    Text(L10n.aboutAcknowledgements)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(SettingsPalette.primaryText)

                    Spacer()

                    Link("Codex Reset Observatory ↗", destination: codexResetURL)
                        .font(.system(size: 11, weight: .semibold))
                }

                Text(L10n.aboutCodexResetAcknowledgement)
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsPalette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    Text(L10n.aboutReferences + ":")
                    Link("/api/current", destination: codexResetAPIURL)
                }
                .font(.system(size: 10))
                .foregroundStyle(SettingsPalette.tertiaryText)
            }
            .padding(14)
            .frame(maxWidth: 440, alignment: .leading)
            .background(SettingsPalette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(SettingsPalette.border, lineWidth: 0.7)
            }
            .padding(.horizontal, 36)
            .padding(.top, 24)

            Spacer(minLength: 20)

            VStack(spacing: 4) {
                Text("Build with ♥️ in Seattle")

                HStack(spacing: 5) {
                    Text("2026 Ryan Hansen")
                    Text("·")
                    Link("GPL v3.0", destination: licenseURL)
                        .foregroundStyle(SettingsPalette.secondaryText)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(SettingsPalette.tertiaryText)
            .multilineTextAlignment(.center)
            .padding(.bottom, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SettingsPalette.canvas)
    }

    private var aboutAppIcon: NSImage {
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: iconURL) {
            return image
        }
        return NSApp.applicationIconImage
    }
}

private enum AboutLinkIcon {
    case system(String)
    case text(String)
    case resource(name: String, extension: String)
}

private struct AboutIconLinkButton: View {
    let label: String
    let icon: AboutLinkIcon
    let destination: URL

    var body: some View {
        Link(destination: destination) {
            Group {
                switch icon {
                case .system(let name):
                    Image(systemName: name)
                        .font(.system(size: 16, weight: .medium))
                case .text(let value):
                    Text(value)
                        .font(.system(size: 18, weight: .medium))
                case .resource(let name, let fileExtension):
                    if let url = Bundle.main.url(forResource: name, withExtension: fileExtension),
                       let image = NSImage(contentsOf: url) {
                        Image(nsImage: image)
                            .resizable()
                            .renderingMode(.template)
                            .scaledToFit()
                            .frame(width: 19, height: 19)
                    } else {
                        Text("GH")
                            .font(.system(size: 11, weight: .bold))
                    }
                }
            }
            .foregroundStyle(SettingsPalette.primaryText)
            .frame(width: 42, height: 42)
            .background(SettingsPalette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(SettingsPalette.border, lineWidth: 0.7)
            }
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - TSX Settings Components

struct SettingGroupCard<Content: View>: View {
    let label: String
    let systemImage: String
    private let content: Content

    init(label: String, systemImage: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.systemImage = systemImage
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(SettingsPalette.subtleFill)
                    .frame(width: 24, height: 24)
                    .overlay {
                        Image(systemName: systemImage)
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(SettingsPalette.secondaryText)
                    }

                Text(label)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(SettingsPalette.primaryText)
            }
            .padding(.leading, 1)

            VStack(alignment: .leading, spacing: 12) {
                content
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SettingsPalette.surface.opacity(0.72))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(SettingsPalette.border, lineWidth: 0.6)
            }
        }
        .padding(.bottom, 24)
    }
}

struct SettingsCheckbox: View {
    let title: String
    let description: String?
    var badge: String? = nil
    @Binding var isChecked: Bool

    var body: some View {
        Button {
            isChecked.toggle()
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(isChecked ? Color(hex: "3B82F6") : SettingsPalette.surface)
                        .frame(width: 16, height: 16)
                        .overlay {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .stroke(isChecked ? Color(hex: "3B82F6") : SettingsPalette.border, lineWidth: 1)
                        }
                        .overlay {
                            if isChecked {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }

                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(SettingsPalette.primaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    if let badge {
                        Text(badge)
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 6)
                            .frame(height: 16)
                            .background(Color.accentColor.opacity(0.14))
                            .clipShape(Capsule())
                    }
                }

                if let description, !description.isEmpty {
                    Text(description)
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsPalette.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 24)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SettingTextBlock: View {
    let title: String
    let description: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(SettingsPalette.primaryText)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            if let description, !description.isEmpty {
                Text(description)
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsPalette.secondaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SettingsOption<Value: Hashable>: Identifiable {
    let label: String
    let value: Value
    var id: Value { value }
}

struct SettingsSegmentedControl<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [SettingsOption<Value>]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options) { option in
                Button {
                    selection = option.value
                } label: {
                    Text(option.label)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(selection == option.value ? SettingsPalette.primaryText : SettingsPalette.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .padding(.horizontal, 13)
                        .frame(height: 28)
                        .background {
                            if selection == option.value {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(SettingsPalette.surface)
                                    .shadow(color: .black.opacity(0.08), radius: 2, x: 0, y: 1)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .stroke(SettingsPalette.border, lineWidth: 0.5)
                                    }
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(SettingsPalette.subtleFill)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(SettingsPalette.border, lineWidth: 0.6)
        }
    }
}

struct SettingsDropdown<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [SettingsOption<Value>]

    var body: some View {
        Picker("", selection: $selection) {
            ForEach(options) { option in
                Text(option.label).tag(option.value)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .font(.system(size: 12, weight: .medium))
        .controlSize(.small)
        .frame(width: 118)
    }
}

struct SettingsTimePicker: View {
    @Binding var selection: Date

    private var selectedMinutes: Binding<Int> {
        Binding(
            get: {
                let components = Calendar.current.dateComponents([.hour, .minute], from: selection)
                return (components.hour ?? 0) * 60 + (components.minute ?? 0)
            },
            set: { value in
                selection = Calendar.current.date(
                    bySettingHour: value / 60,
                    minute: value % 60,
                    second: 0,
                    of: selection
                ) ?? selection
            }
        )
    }

    var body: some View {
        Picker("", selection: selectedMinutes) {
            ForEach(Array(stride(from: 0, to: 24 * 60, by: 15)), id: \.self) { minutes in
                Text(timeLabel(minutes: minutes)).tag(minutes)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .font(.system(size: 12, weight: .medium).monospacedDigit())
        .controlSize(.small)
        .frame(width: 104)
    }

    private func timeLabel(minutes: Int) -> String {
        let date = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter.string(from: date)
    }
}

struct SettingsActionButton: View {
    let title: String
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: disabled ? {} : action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(disabled ? SettingsPalette.tertiaryText : SettingsPalette.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 13)
                .frame(height: 32)
                .background(disabled ? SettingsPalette.surface.opacity(0.55) : SettingsPalette.subtleFill)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(SettingsPalette.border.opacity(disabled ? 0.45 : 1), lineWidth: 0.8)
                }
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}

struct CardDivider: View {
    var body: some View {
        Divider()
            .opacity(0.55)
    }
}
