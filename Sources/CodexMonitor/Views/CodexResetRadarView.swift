import AppKit
import SwiftUI

struct CodexResetRadarView: View {
    @ObservedObject var service: CodexResetService
    let resetTimeFormat: ResetTimeFormat
    @StateObject private var detailsPanel = CodexResetDetailsPanelController()
    @StateObject private var avatarStore = CodexResetAvatarStore()
    @State private var delayedHoverTask: Task<Void, Never>?

    private let siteURL = URL(string: "https://codex.gussuriworks.com/en")!

    var body: some View {
        Button(action: toggleDetails) {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(accentColor.opacity(isHighlightedState ? 0.12 : 0.08))
                    if isHighlightedState {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(accentColor)
                    } else {
                        RadarIconView(color: accentColor)
                    }
                }
                .frame(width: 24, height: 24)

                radarTitle

                Spacer(minLength: 4)

                probabilityValue

                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(detailsPanel.isShown ? 180 : 0))
                    .animation(.easeInOut(duration: 0.16), value: detailsPanel.isShown)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .frame(height: radarHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(height: radarHeight)
        .background(CodexResetPanelAnchor(controller: detailsPanel))
        .menuBarGlassSurface(
            in: RoundedRectangle(cornerRadius: 10, style: .continuous),
            tint: glassTint,
            isInteractive: true
        )
        .onDisappear {
            delayedHoverTask?.cancel()
            detailsPanel.close()
        }
        .onHover(perform: updateHover)
        .accessibilityLabel(accessibilityText)
        .accessibilityValue(detailsPanel.isShown ? "Open" : "Closed")
        .help(detailsPanel.isShown ? "Close reset details" : "Open reset details")
    }

    private var isHighlightedState: Bool {
        service.snapshot?.resetSchedule() != nil || service.snapshot?.hasRecentConfirmedReset() == true
    }

    private var probabilityText: String {
        guard let probability = service.snapshot?.primaryProbability24h() else { return "--%" }
        return "\(probability)%"
    }

    private var radarHeight: CGFloat {
        isHighlightedState ? 46 : 40
    }

    private var radarTitle: some View {
        Group {
            if let schedule = service.snapshot?.resetSchedule() {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Next Reset Confirmed")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(formattedResetTime(schedule))
                        .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(.blue)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .help(scheduledResetHelp(schedule))
                .accessibilityHidden(true)
            } else if let resetDate = service.snapshot?.recentConfirmedResetDate() {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Reset Completed")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(resetDate.formatted(.relative(presentation: .named)))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.green)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .accessibilityHidden(true)
            } else {
                Text("Codex Reset Radar")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .layoutPriority(2)
    }

    private func formattedResetTime(
        _ schedule: CodexResetSchedule,
        relativeTo date: Date = Date()
    ) -> String {
        switch resetTimeFormat {
        case .relative:
            let seconds = max(0, Int(schedule.expectedAt.timeIntervalSince(date)))
            return L10n.resetRelative(RelativeResetTime(seconds: seconds))
        case .absolute:
            return L10n.resetAbsoluteTime(schedule.expectedAt)
        }
    }

    private func scheduledResetHelp(_ schedule: CodexResetSchedule) -> String {
        let localTime = L10n.compactDateTime(schedule.expectedAt)
        return "Next reset confirmed: \(localTime) · \(schedule.originalTimeLabel)"
    }

    @ViewBuilder
    private var probabilityValue: some View {
        if service.isLoading {
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.6)
                    .frame(width: 10, height: 10)

                Text(L10n.refreshing)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: 76, alignment: .trailing)
            .transition(.opacity)
        } else {
            if service.snapshot?.resetSchedule() != nil {
                Text(probabilityText)
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(accentColor.opacity(0.10), in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(accentColor.opacity(0.14), lineWidth: 0.5)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: 54, alignment: .trailing)
                    .transition(.opacity)
            } else if service.snapshot?.hasRecentConfirmedReset() == true {
                Text("Done")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.green.opacity(0.10), in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(Color.green.opacity(0.18), lineWidth: 0.5)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: 54, alignment: .trailing)
                    .transition(.opacity)
            } else {
                Text(probabilityText)
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .foregroundStyle(accentColor)
                    .frame(width: 76, alignment: .trailing)
                    .transition(.opacity)
            }
        }
    }

    private var accessibilityText: String {
        let action = detailsPanel.isShown ? "Close details" : "Open details"
        if service.isLoading {
            return "Codex Reset Radar, \(L10n.refreshing). \(action)"
        }
        if service.snapshot?.hasRecentConfirmedReset() == true {
            return "Codex Reset Radar, verified reset signal. \(action)"
        }
        if let schedule = service.snapshot?.resetSchedule() {
            return "Codex Reset Radar, next reset confirmed, \(formattedResetTime(schedule)). \(action)"
        }
        return "Codex Reset Radar, \(probabilityText) in the next 24 hours. \(action)"
    }

    private var accentColor: Color {
        guard let snapshot = service.snapshot else {
            return service.errorMessage == nil ? .secondary : .red
        }
        if service.errorMessage != nil { return .red }
        if snapshot.feed.stale { return .orange }
        if snapshot.hasRecentConfirmedReset() { return .green }
        return .blue
    }

    private var glassTint: Color? {
        if service.errorMessage != nil {
            return Color.red.opacity(0.05)
        }
        if service.snapshot?.feed.stale == true {
            return Color.orange.opacity(0.05)
        }
        if service.snapshot?.hasRecentConfirmedReset() == true && service.snapshot?.resetSchedule() == nil {
            return Color.green.opacity(0.05)
        }
        if service.snapshot?.resetSchedule() != nil {
            return Color.blue.opacity(0.05)
        }
        return nil
    }

    private func toggleDetails() {
        delayedHoverTask?.cancel()
        detailsPanel.toggle(feedCard)
    }

    private func updateHover(_ isHovering: Bool) {
        delayedHoverTask?.cancel()
        guard isHovering, !detailsPanel.isShown else { return }

        scheduleHoverDetails()
    }

    private func scheduleHoverDetails() {
        delayedHoverTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            detailsPanel.show(feedCard)
        }
    }

    private var feedCard: some View {
        CodexResetFeedCard(
            service: service,
            avatarStore: avatarStore,
            resetTimeFormat: resetTimeFormat,
            sourceURL: siteURL
        )
    }
}

private struct CodexResetFeedCard: View {
    @ObservedObject var service: CodexResetService
    @ObservedObject var avatarStore: CodexResetAvatarStore
    let resetTimeFormat: ResetTimeFormat
    let sourceURL: URL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let snapshot = service.snapshot {
                feedContent(snapshot)
            } else if service.isLoading {
                loadingContent
            } else {
                errorContent
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func feedContent(_ snapshot: CodexResetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Group {
                    if let avatar = avatarStore.image {
                        Image(nsImage: avatar)
                            .resizable()
                            .scaledToFill()
                    } else {
                        ZStack {
                            Circle().fill(Color.primary.opacity(0.08))
                            Text("T")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(width: 38, height: 38)
                .clipShape(Circle())

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(snapshot.feed.profile.name)
                            .font(.system(size: 13, weight: .bold))
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.blue)
                    }
                    HStack(spacing: 4) {
                        Text("@\(snapshot.feed.profile.handle)")
                        if let postDate = displayedPostDate(snapshot) {
                            Text("·")
                            Text(CodexResetPostTimestamp.text(for: postDate))
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
                    .help(displayedPostDate(snapshot)?.formatted(date: .abbreviated, time: .shortened) ?? "")
                }
                .layoutPriority(1)

                Spacer(minLength: 8)

                if let status = headerFeedStatus(snapshot) {
                    Text(status.title)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(status.color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(status.color.opacity(0.11))
                        .clipShape(Capsule())
                }

                refreshButton
            }

            Text(displayText(snapshot))
                .font(.system(size: 13))
                .foregroundStyle(.primary)
                .lineSpacing(2)
                .lineLimit(7)
                .textSelection(.enabled)

            if let tweet = snapshot.latestTweet,
               tweet.replies != nil || tweet.likes != nil {
                HStack(spacing: 15) {
                    if let replies = tweet.replies {
                        metric("bubble", count: replies)
                    }
                    if let likes = tweet.likes {
                        metric("heart", count: likes)
                    }
                }
                .foregroundStyle(.secondary)
            }

            Divider().opacity(0.4)

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(forecastTitle(snapshot))
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("\(snapshot.primaryProbability24h())%")
                        .font(.system(size: 19, weight: .bold).monospacedDigit())
                        .foregroundStyle(snapshot.resetSchedule() == nil
                                         ? forecastColor(snapshot.primaryProbability24h())
                                         : Color.blue)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 3) {
                    HStack(spacing: 8) {
                        if let p12 = snapshot.probability12h {
                            Text("12h \(p12)%")
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text("48h \(snapshot.primaryProbability48h())%")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        if let p72 = snapshot.probability72h {
                            Text("72h \(p72)%")
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(snapshot.resetSchedule() == nil
                         ? snapshot.forecast.confidence.capitalized + " confidence"
                         : "Time announced")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
            }

            if let note = snapshot.forecast.confidenceNote?.nonEmpty {
                Text(note)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let schedule = snapshot.resetSchedule() {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.blue)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Next Reset Confirmed")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(formattedResetTime(schedule))
                            .font(.system(size: 14, weight: .bold).monospacedDigit())
                            .foregroundStyle(.blue)
                        Text(schedule.originalTimeLabel)
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.blue.opacity(0.075), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.blue.opacity(0.14), lineWidth: 0.5)
                }
            }

            if let lastResetAt = snapshot.forecast.lastResetAt?.codexResetDate {
                VStack(alignment: .leading, spacing: 2) {
                    let titleSuffix = snapshot.forecast.latestResetTitle.map { " · \($0)" } ?? ""
                    Text("Last verified reset \(lastResetAt.formatted(.relative(presentation: .named)))\(titleSuffix)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    if let regularExpected = snapshot.forecast.regularResetExpectedAt?.codexResetDate,
                       regularExpected > Date() {
                        let seconds = max(0, Int(regularExpected.timeIntervalSinceNow))
                        let regularText = resetTimeFormat == .relative
                            ? L10n.resetRelative(RelativeResetTime(seconds: seconds))
                            : L10n.resetAbsoluteTime(regularExpected)
                        Text("Regular cycle forecast: \(regularText)")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let reference = snapshot.communityReference {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(reference.sourceName)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let p6 = reference.probability6h {
                            Text("6h \(p6)%")
                                .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if let p24 = reference.probability24h {
                            Text("24h \(p24)%")
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.primary)
                        }
                    }

                    if let headline = reference.headline {
                        Text(headline)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }

                    let statParts = communityStatParts(reference)
                    if !statParts.isEmpty {
                        Text(statParts.joined(separator: " · "))
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if snapshot.feed.stale || service.errorMessage != nil {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(service.errorMessage == nil ? "Feed is delayed; showing the last cached update." : "Live refresh failed; showing cached data.")
                }
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.orange)
            }

            HStack {
                Link("Observatory ↗", destination: sourceURL)
                    .font(.system(size: 8.5))
                    .foregroundStyle(.tertiary)
                if let reference = snapshot.communityReference {
                    Text("·")
                        .font(.system(size: 8.5))
                        .foregroundStyle(.tertiary)
                    Link("\(reference.sourceName) ↗", destination: reference.sourceURL)
                        .font(.system(size: 8.5))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Button("Open on X ↗", action: openDisplayedPost)
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.blue)
            }
        }
        .padding(16)
    }

    private var loadingContent: some View {
        HStack(spacing: 10) {
            HStack(spacing: 9) {
                ProgressView().controlSize(.small)
                Text("Checking Observatory's latest signal…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            refreshButton
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }

    private var refreshButton: some View {
        Button {
            Task { await service.refreshLatest() }
        } label: {
            Group {
                if service.isLoading {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .semibold))
                }
            }
            .frame(width: 24, height: 24)
            .contentShape(Circle())
        }
        .buttonStyle(.borderless)
        .disabled(service.isLoading)
        .help(service.isLoading ? L10n.refreshing : L10n.refreshModels)
        .accessibilityLabel(service.isLoading ? L10n.refreshing : L10n.refreshModels)
    }

    private var errorContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Codex Reset Observatory is unavailable", systemImage: "wifi.exclamationmark")
                .font(.system(size: 12, weight: .semibold))
            Text(service.errorMessage ?? "The community API did not respond.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(3)
            Button("Try Again") {
                Task { await service.refreshLatest() }
            }
                .controlSize(.small)
        }
        .padding(16)
    }

    private func displayText(_ snapshot: CodexResetSnapshot) -> String {
        snapshot.latestTweet?.text
            ?? snapshot.activeSignal?.summary
            ?? "No recent posts were returned by the feed."
    }

    private func displayedPostDate(_ snapshot: CodexResetSnapshot) -> Date? {
        (snapshot.latestTweet?.at ?? snapshot.activeSignal?.at)?.codexResetDate
    }

    private func noteworthyFeedStatus(_ snapshot: CodexResetSnapshot) -> (title: String, color: Color)? {
        if snapshot.feed.stale { return ("Feed delayed", .orange) }
        if snapshot.hasRecentConfirmedReset() { return ("Reset confirmed", .green) }
        if snapshot.resetSchedule() != nil { return ("Reset scheduled", .blue) }
        if snapshot.activeSignal != nil { return ("Active signal", .blue) }
        if snapshot.latestTweet?.verificationStatus == "confirmed" { return ("Reset confirmed", .green) }
        if snapshot.latestTweet?.resetVerificationCandidate == true { return ("Reset candidate", .orange) }
        return nil
    }

    private func headerFeedStatus(_ snapshot: CodexResetSnapshot) -> (title: String, color: Color)? {
        if snapshot.feed.stale { return ("Feed delayed", .orange) }
        if snapshot.resetSchedule() != nil { return nil }
        return noteworthyFeedStatus(snapshot)
    }

    private func forecastTitle(_ snapshot: CodexResetSnapshot) -> String {
        if snapshot.hasRecentConfirmedReset() { return "Verified reset signal" }
        if snapshot.resetSchedule() != nil { return "Scheduled reset · Next 24h" }
        return "Community forecast · Next 24h"
    }

    private func formattedResetTime(
        _ schedule: CodexResetSchedule,
        relativeTo date: Date = Date()
    ) -> String {
        switch resetTimeFormat {
        case .relative:
            let seconds = max(0, Int(schedule.expectedAt.timeIntervalSince(date)))
            return L10n.resetRelative(RelativeResetTime(seconds: seconds))
        case .absolute:
            return L10n.resetAbsoluteTime(schedule.expectedAt)
        }
    }

    private func metric(_ systemImage: String, count: Int) -> some View {
        Label(formatCount(count), systemImage: systemImage)
            .font(.system(size: 10))
    }

    private func formatCount(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000) }
        if count >= 1_000 { return String(format: "%.1fK", Double(count) / 1_000) }
        return "\(count)"
    }

    private func forecastColor(_ probability: Int) -> Color {
        probability > 0 ? .blue : .secondary
    }

    private func communityStatParts(_ reference: CodexResetCommunityReference) -> [String] {
        var parts: [String] = []
        if let count30d = reference.resetsLast30Days {
            parts.append("\(count30d) in 30d")
        }
        if let medianDays = reference.recentMedianGapDays, medianDays.isFinite, medianDays > 0 {
            parts.append(String(format: "median %.1fd gap", medianDays))
        }
        if let total = reference.totalResets {
            parts.append("\(total) tracked")
        }
        return parts
    }

    private func openDisplayedPost() {
        guard let snapshot = service.snapshot else { return }
        let url = snapshot.latestTweet?.url ?? snapshot.activeSignal?.url ?? URL(string: "https://x.com/thsottiaux")!
        NSWorkspace.shared.open(url)
    }
}

private struct RadarIconView: View {
    let color: Color

    private static let image: NSImage? = {
        let image = NSImage(named: NSImage.Name("RadarLucide"))
            ?? Bundle.main.url(forResource: "RadarLucide", withExtension: "png").flatMap(NSImage.init(contentsOf:))
        image?.isTemplate = true
        return image
    }()

    var body: some View {
        Group {
            if let image = Self.image {
                Image(nsImage: image)
                    .resizable()
                    .renderingMode(.template)
                    .scaledToFit()
            } else {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .resizable()
                    .scaledToFit()
            }
        }
        .foregroundStyle(color)
        .frame(width: 14, height: 14)
    }
}
