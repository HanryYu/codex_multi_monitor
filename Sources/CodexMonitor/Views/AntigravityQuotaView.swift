import SwiftUI

struct AntigravityQuotaView: View {
    @ObservedObject var monitor: AntigravityQuotaMonitor
    @ObservedObject private var localeManager = LocaleManager.shared
    let displayMode: DisplayMode
    let resetTimeFormat: ResetTimeFormat

    private var enabledBuckets: [AntigravityQuotaBucket] {
        (monitor.snapshot?.buckets ?? [])
            .filter { !$0.disabled }
            .sorted(by: AntigravityQuotaBucket.displaySort)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "sparkle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.blue)
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)

                Text("Antigravity")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.primary.opacity(0.85))
                    .lineLimit(1)

                if let tier = monitor.snapshot?.planTier, !tier.isEmpty {
                    Text(tier)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.blue)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.12))
                        .clipShape(Capsule())
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 7)

            VStack(alignment: .leading, spacing: 8) {
                if let snapshot = monitor.snapshot {
                    if enabledBuckets.isEmpty {
                        statusText(localized(
                            "No active quota pools", "利用できるクォータはありません",
                            "暂无启用的额度池", "暫無啟用的額度池"
                        ))
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                            ForEach(enabledBuckets) { bucket in
                                quotaCard(bucket)
                            }
                        }
                    }

                    Text(monitor.isStale
                         ? L10n.cachedUsageAsOf(snapshot.capturedAt)
                         : L10n.updatedAt(time: snapshot.capturedAt.formatted(date: .omitted, time: .shortened)))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(monitor.isStale ? Color.orange : Color.secondary)
                        .padding(.horizontal, 4)
                } else {
                    statusText(monitor.readFailed
                        ? localized("Waiting for a new quota snapshot", "クォータの再同期を待機中", "等待重新同步额度", "等待重新同步額度")
                        : localized("Waiting for agy quota sync", "agy のクォータ同期を待機中", "等待 agy 额度同步", "等待 agy 額度同步"))
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
        .menuBarGlassSurface(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder
    private func quotaCard(_ bucket: AntigravityQuotaBucket) -> some View {
        if let fraction = bucket.remainingFraction, fraction.isFinite, (0...1).contains(fraction) {
            let remaining = Int((fraction * 100).rounded())
            let used = 100 - remaining
            QuotaCardView(
                label: label(for: bucket.id),
                displayPercent: displayMode == .remaining ? remaining : used,
                usedPercent: used,
                displayMode: displayMode,
                isLimited: fraction <= 0,
                resetAt: resetEpoch(bucket.resetAt),
                resetTimeFormat: resetTimeFormat
            )
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(label(for: bucket.id))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if let amount = bucket.remainingAmount, amount.isFinite, amount >= 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(amount.formatted(.number.precision(.fractionLength(0...2))))
                            .font(.system(size: 15, weight: .semibold).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text(L10n.remaining)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(L10n.noData)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                if let resetText = resetText(bucket.resetAt) {
                    Text(resetText)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .frame(height: 82)
            .background(Color.primary.opacity(0.03))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func statusText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
    }

    private func label(for id: String) -> String {
        let normalized = id.lowercased()
        let provider: String
        if normalized.hasPrefix("gemini-") {
            provider = "Gemini"
        } else if normalized.hasPrefix("3p-") {
            provider = "Claude / GPT"
        } else {
            return id
        }
        if normalized.contains("5h") {
            return "\(provider) · \(L10n.compactQuotaWindow(seconds: 5 * 3600))"
        }
        if normalized.contains("week") || normalized.contains("7d") {
            return "\(provider) · \(L10n.compactQuotaWindow(seconds: 7 * 86400))"
        }
        if normalized.contains("daily") || normalized.contains("24h") {
            return "\(provider) · \(L10n.compactQuotaWindow(seconds: 86400))"
        }
        return id
    }

    private func resetEpoch(_ date: Date?) -> Int {
        guard let seconds = date?.timeIntervalSince1970,
              seconds.isFinite, seconds > 0, seconds < Double(Int.max) else { return 0 }
        return Int(seconds)
    }

    private func resetText(_ date: Date?) -> String? {
        guard let date, date > monitor.checkedAt else { return nil }
        if resetTimeFormat == .absolute { return L10n.resetAbsoluteTime(date) }
        return L10n.resetRelative(RelativeResetTime(seconds: Int(date.timeIntervalSince(monitor.checkedAt))))
    }

    private func localized(_ en: String, _ ja: String, _ zhHans: String, _ zhHant: String) -> String {
        switch localeManager.currentLanguage {
        case .en: return en
        case .ja: return ja
        case .zhHans: return zhHans
        case .zhHant: return zhHant
        }
    }
}
