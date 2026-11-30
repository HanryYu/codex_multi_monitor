import SwiftUI

struct AntigravityAccountRow: View {
    @ObservedObject var monitor: AntigravityQuotaMonitor
    @ObservedObject private var localeManager = LocaleManager.shared

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkle")
                .font(.system(size: 19))
                .foregroundStyle(.blue)
                .frame(width: 36, height: 36)
                .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 5) {
                Text("Antigravity")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(SettingsPalette.primaryText)
                Text(status)
                    .font(.system(size: 11))
                    .foregroundStyle(monitor.isStale && monitor.isEnabled ? Color.orange : SettingsPalette.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            Button {
                AntigravityQuotaPreferences.setEnabled(!monitor.isEnabled)
                monitor.refresh(force: true)
            } label: {
                Image(systemName: monitor.isEnabled ? "eye" : "eye.slash")
                    .font(.system(size: 15))
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .foregroundStyle(SettingsPalette.secondaryText)
            .help(monitor.isEnabled ? L10n.hideAccount : L10n.showAccount)
            .accessibilityLabel(monitor.isEnabled ? L10n.hideAccount : L10n.showAccount)
        }
        .padding(.vertical, 14)
        .accessibilityIdentifier("antigravityLocalAccount")
    }

    private var status: String {
        if !monitor.isEnabled { return L10n.accountHidden }
        if let snapshot = monitor.snapshot {
            return monitor.isStale
                ? L10n.cachedUsageAsOf(snapshot.capturedAt)
                : L10n.updatedAt(time: snapshot.capturedAt.formatted(date: .omitted, time: .shortened))
        }
        switch localeManager.currentLanguage {
        case .en: return "Waiting for agy quota sync"
        case .ja: return "agy のクォータ同期を待機中"
        case .zhHans: return "等待 agy 额度同步"
        case .zhHant: return "等待 agy 額度同步"
        }
    }
}
