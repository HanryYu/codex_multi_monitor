import SwiftUI

struct MenuBarQuotaSettingsView: View {
    @ObservedObject var accountStore: AccountStore
    @ObservedObject private var localeManager = LocaleManager.shared

    @State private var iconStyle = MenuBarIconStyle.ring
    @State private var displayMode = DisplayMode.remaining
    @State private var showPercentage = false
    @State private var appearance = MenuBarQuotaAppearance()
    @State private var sourceRows: [MenuBarQuotaSource?] = []
    @State private var sourceQuotaWindows: [MenuBarQuotaSource: MenuBarQuotaWindow] = [:]
    @State private var displayOrderRevision = 0

    private var availableAccounts: [Account] {
        accountStore.accounts.filter { !$0.isHidden }
    }

    private var availableAccountIDs: [UUID] {
        availableAccounts.map(\.id)
    }

    private var availableSources: [MenuBarQuotaSource] {
        _ = displayOrderRevision
        let visibleIDs = Set(availableAccountIDs)
        let ordered = AccountDisplayOrder.orderedVisibleItems(
            allAccountIDs: accountStore.accounts.map(\.id),
            visibleAccountIDs: visibleIDs,
            includeAntigravity: true
        )
        return ordered.flatMap { item -> [MenuBarQuotaSource] in
            switch item {
            case .account(let id):
                return [.account(id)]
            case .antigravity:
                return AntigravityQuotaGroup.allCases.map(MenuBarQuotaSource.antigravity)
            }
        }
    }

    private var hasAntigravitySelection: Bool {
        sourceRows.compactMap { $0 }.contains { source in
            if case .antigravity = source { return true }
            return false
        }
    }

    private var hasAccountSelection: Bool {
        sourceRows.compactMap { $0 }.contains { $0.accountID != nil }
    }

    private var availabilitySignature: [String] {
        accountStore.accounts.map { "\($0.id.uuidString):\($0.isHidden)" }
    }

    var body: some View {
        VStack(spacing: 0) {
            MenuBarQuotaAppearanceSettingsView(
                iconStyle: $iconStyle,
                displayMode: $displayMode,
                showPercentage: $showPercentage,
                appearance: $appearance
            )

            SettingGroupCard(label: MenuBarQuotaL10n.accountsSection, systemImage: "chart.donut") {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(sourceRows.indices), id: \.self) { index in
                        sourceSelectionRow(at: index)
                    }

                    Button(action: addSourceRow) {
                        Label(MenuBarQuotaL10n.addAccountRing, systemImage: "plus")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.borderless)
                    .disabled(sourceRows.count >= availableSources.count)

                    if hasAntigravitySelection {
                        Text(MenuBarQuotaL10n.antigravitySyncHelp)
                            .font(.system(size: 10))
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if hasAccountSelection {
                        Text(MenuBarQuotaL10n.quotaWindowHelp)
                            .font(.system(size: 10))
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                }
            }
        }
        .onAppear(perform: loadPreferences)
        .onReceive(NotificationCenter.default.publisher(for: .menuBarTextChanged)) { _ in
            loadSourceQuotaWindows()
        }
        .onReceive(NotificationCenter.default.publisher(for: .accountDisplayOrderChanged)) { _ in
            displayOrderRevision &+= 1
            loadSourceQuotaWindows()
        }
        .onChange(of: availabilitySignature) { _, _ in
            loadSourceQuotaWindows()
            sourceRows = makeSourceRows(
                from: MenuBarQuotaPreferences.selectedSources(availableAccountIDs: availableAccountIDs)
            )
        }
        .onChange(of: localeManager.currentLanguage) { _, _ in
            // Observing the locale refreshes the computed strings in this view.
        }
    }

    private func sourceSelectionRow(at index: Int) -> some View {
        let currentSource = sourceRows.indices.contains(index) ? sourceRows[index] : nil
        let selectedElsewhere = Set<MenuBarQuotaSource>(sourceRows.enumerated().compactMap { pair -> MenuBarQuotaSource? in
            guard pair.offset != index else { return nil }
            return pair.element
        })
        let selectableSources = availableSources.filter {
            $0 == currentSource || !selectedElsewhere.contains($0)
        }

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(MenuBarQuotaL10n.accountRing(index + 1))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 58, alignment: .leading)

                Picker(MenuBarQuotaL10n.selectAccount, selection: sourceSelectionBinding(at: index)) {
                    Text(MenuBarQuotaL10n.selectAccount).tag(nil as MenuBarQuotaSource?)
                    ForEach(selectableSources) { source in
                        Text(sourceLabel(source)).tag(Optional(source))
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: .infinity, alignment: .trailing)

                Button {
                    removeSourceRow(at: index)
                } label: {
                    Image(systemName: "minus.circle")
                        .foregroundStyle(Color.secondary)
                }
                .buttonStyle(.plain)
                .help(MenuBarQuotaL10n.removeAccountRing)
                .accessibilityLabel(MenuBarQuotaL10n.removeAccountRing)
            }
            HStack(spacing: 8) {
                Text(MenuBarQuotaL10n.quotaPeriod)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondary)
                Spacer(minLength: 8)
                SettingsSegmentedControl(
                    selection: quotaWindowBinding(for: currentSource),
                    options: [
                        .init(label: MenuBarQuotaL10n.windowLabel(.fiveHour), value: .fiveHour),
                        .init(label: MenuBarQuotaL10n.windowLabel(.weekly), value: .weekly)
                    ]
                )
                .disabled(currentSource == nil)
                .opacity(currentSource == nil ? 0.55 : 1)
            }
            .padding(.leading, 66)
            .padding(.trailing, 22)
        }
        .padding(.vertical, 4)
    }

    private func quotaWindowBinding(for source: MenuBarQuotaSource?) -> Binding<MenuBarQuotaWindow> {
        Binding(
            get: { source.flatMap { sourceQuotaWindows[$0] } ?? .fiveHour },
            set: { window in
                guard let source else { return }
                sourceQuotaWindows[source] = window
                MenuBarQuotaPreferences.setQuotaWindow(window, for: source)
            }
        )
    }

    private func loadSourceQuotaWindows() {
        sourceQuotaWindows = Dictionary(uniqueKeysWithValues: availableSources.map {
            ($0, MenuBarQuotaPreferences.quotaWindow(for: $0))
        })
    }

    private func sourceSelectionBinding(at index: Int) -> Binding<MenuBarQuotaSource?> {
        Binding(
            get: { sourceRows.indices.contains(index) ? sourceRows[index] : nil },
            set: { newValue in
                guard sourceRows.indices.contains(index) else { return }
                if let newValue {
                    guard availableSources.contains(newValue),
                          !sourceRows.enumerated().contains(where: { $0.offset != index && $0.element == newValue })
                    else { return }
                }
                sourceRows[index] = newValue
                let selected = sourceRows.compactMap { $0 }
                MenuBarQuotaPreferences.migrateLegacyQuotaWindow(for: selected.compactMap(\.accountID))
                MenuBarQuotaPreferences.saveSources(selected)
                loadSourceQuotaWindows()
            }
        )
    }

    private func sourceLabel(_ source: MenuBarQuotaSource) -> String {
        switch source {
        case .account(let id):
            return availableAccounts.first(where: { $0.id == id }).map(accountLabel)
                ?? MenuBarQuotaL10n.selectAccount
        case .antigravity(let group):
            return "Antigravity · \(group.title)"
        }
    }

    private func accountLabel(_ account: Account) -> String {
        let identity = account.accountEmail ?? account.accountID
        let base = "\(account.provider.displayName) · \(account.name)"
        guard let identity, !identity.isEmpty else { return base }
        return "\(base) (\(identity))"
    }

    private func addSourceRow() {
        guard sourceRows.count < availableSources.count else { return }
        sourceRows.append(nil)
    }

    private func removeSourceRow(at index: Int) {
        guard sourceRows.indices.contains(index) else { return }
        sourceRows.remove(at: index)
        MenuBarQuotaPreferences.saveSources(sourceRows.compactMap { $0 })
        if sourceRows.isEmpty {
            sourceRows = [nil]
        }
    }

    private func loadPreferences() {
        let defaults = UserDefaults.standard
        sourceRows = makeSourceRows(
            from: MenuBarQuotaPreferences.selectedSources(availableAccountIDs: availableAccountIDs, defaults: defaults)
        )

        let selected = sourceRows.compactMap { $0 }
        MenuBarQuotaPreferences.migrateLegacyQuotaWindow(for: selected.compactMap(\.accountID), defaults: defaults)
        loadSourceQuotaWindows()

        // Keep legacy selections, including hidden accounts, until the user edits them.
        // Only fix the initial effective selection when neither format has been saved.
        if defaults.object(forKey: MenuBarQuotaPreferences.sourceIDsKey) == nil,
           defaults.object(forKey: MenuBarQuotaPreferences.accountIDsKey) == nil {
            MenuBarQuotaPreferences.saveSources(selected, defaults: defaults)
        }
    }

    private func makeSourceRows(from selected: [MenuBarQuotaSource]) -> [MenuBarQuotaSource?] {
        selected.isEmpty ? [nil] : selected.map(Optional.some)
    }
}
