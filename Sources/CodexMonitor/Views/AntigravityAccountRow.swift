import SwiftUI

struct AntigravityAccountRow: View {
    @ObservedObject var monitor: AntigravityQuotaMonitor
    @ObservedObject private var localeManager = LocaleManager.shared
    var showDivider: Bool = false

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
                        Image(systemName: "sparkle")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(.blue)
                            .accessibilityHidden(true)
                    }

                VStack(alignment: .leading, spacing: 5) {
                    Text("Antigravity")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(SettingsPalette.primaryText)
                        .lineLimit(1)

                    if !monitor.isEnabled {
                        Label(L10n.accountHidden, systemImage: "eye.slash")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(SettingsPalette.tertiaryText)
                    }

                    Text(status)
                        .font(.system(size: 11))
                        .foregroundStyle(monitor.isStale && monitor.isEnabled ? Color.orange : SettingsPalette.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 12)

                if let primaryPercentText {
                    Text(primaryPercentText.text)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(primaryPercentText.color)
                        .lineLimit(1)
                        .frame(minWidth: 62, alignment: .trailing)
                }

                Menu {
                    Button {
                        AntigravityQuotaPreferences.setEnabled(!monitor.isEnabled)
                        monitor.refresh(force: true)
                    } label: {
                        Label(
                            monitor.isEnabled ? L10n.hideAccount : L10n.showAccount,
                            systemImage: monitor.isEnabled ? "eye.slash" : "eye"
                        )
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
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(SettingsPalette.subtleFill)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(SettingsPalette.border, lineWidth: 0.5)
                }
                .help(L10n.accountActions)
                .accessibilityLabel(monitor.isEnabled ? L10n.hideAccount : L10n.showAccount)
            }
            .padding(.vertical, 14)

            if showDivider {
                Divider()
                    .opacity(0.45)
            }
        }
        .accessibilityIdentifier("antigravityLocalAccount")
    }

    private var primaryPercentText: (text: String, color: Color)? {
        guard monitor.isEnabled,
              let snapshot = monitor.snapshot,
              let bucket = snapshot.buckets
                .filter({ !$0.disabled && $0.remainingFraction != nil })
                .sorted(by: AntigravityQuotaBucket.displaySort)
                .first,
              let fraction = bucket.remainingFraction,
              fraction.isFinite,
              (0...1).contains(fraction)
        else { return nil }
        let used = 100 - Int((fraction * 100).rounded())
        let color: Color
        if used >= 100 {
            color = Color(hex: "EF4444")
        } else if used >= 80 {
            color = Color(hex: "F97316")
        } else {
            color = Color(hex: "22C55E")
        }
        return ("\(used)%", color)
    }

    private var status: String {
        if !monitor.isEnabled { return L10n.accountHidden }
        if let snapshot = monitor.snapshot {
            let updated = monitor.isStale
                ? L10n.cachedUsageAsOf(snapshot.capturedAt)
                : L10n.updatedAt(time: snapshot.capturedAt.formatted(date: .omitted, time: .shortened))
            if let tier = snapshot.planTier, !tier.isEmpty {
                return "\(tier) · \(updated)"
            }
            return updated
        }
        switch localeManager.currentLanguage {
        case .en: return "Waiting for agy quota sync"
        case .ja: return "agy のクォータ同期を待機中"
        case .zhHans: return "等待 agy 额度同步"
        case .zhHant: return "等待 agy 額度同步"
        }
    }
}
