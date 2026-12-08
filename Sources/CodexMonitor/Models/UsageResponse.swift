import Foundation

/// Local fetch state, kept separate from the provider's usage payload.
struct UsageFetchMetadata {
    let fetchedAt: Date
    let retryAt: Date?
    let isStale: Bool
}

struct UsageResponse: Codable {
    let planType: String
    let rateLimit: RateLimit?
    let credits: Credits?
    let rateLimitReachedType: RateLimitReached?
    let spendControl: SpendControl?
    var rateLimitResetCredits: RateLimitResetCredits?
    var fetchMetadata: UsageFetchMetadata? = nil
    
    enum CodingKeys: String, CodingKey {
        case planType = "plan_type"
        case rateLimit = "rate_limit"
        case credits
        case rateLimitReachedType = "rate_limit_reached_type"
        case spendControl = "spend_control"
        case rateLimitResetCredits = "rate_limit_reset_credits"
    }

    init(
        planType: String,
        rateLimit: RateLimit?,
        credits: Credits? = nil,
        rateLimitReachedType: RateLimitReached? = nil,
        spendControl: SpendControl? = nil,
        rateLimitResetCredits: RateLimitResetCredits? = nil
    ) {
        self.planType = planType
        self.rateLimit = rateLimit
        self.credits = credits
        self.rateLimitReachedType = rateLimitReachedType
        self.spendControl = spendControl
        self.rateLimitResetCredits = rateLimitResetCredits
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        planType = (try? container.decode(String.self, forKey: .planType)) ?? "unknown"
        rateLimit = try? container.decodeIfPresent(RateLimit.self, forKey: .rateLimit)
        credits = try? container.decodeIfPresent(Credits.self, forKey: .credits)
        rateLimitReachedType = try? container.decodeIfPresent(RateLimitReached.self, forKey: .rateLimitReachedType)
        spendControl = try? container.decodeIfPresent(SpendControl.self, forKey: .spendControl)
        rateLimitResetCredits = try? container.decodeIfPresent(RateLimitResetCredits.self, forKey: .rateLimitResetCredits)
        
        print("[CodexMonitor] Decoded UsageResponse: planType=\(planType), rateLimit=\(rateLimit != nil ? "present" : "nil"), credits=\(credits != nil ? "present" : "nil"), rateLimitReachedType=\(rateLimitReachedType != nil ? "present" : "nil")")
    }
}

extension UsageResponse {
    func withPlanType(_ newPlanType: String) -> UsageResponse {
        var copy = UsageResponse(
            planType: newPlanType,
            rateLimit: rateLimit,
            credits: credits,
            rateLimitReachedType: rateLimitReachedType,
            spendControl: spendControl,
            rateLimitResetCredits: rateLimitResetCredits
        )
        copy.fetchMetadata = fetchMetadata
        return copy
    }

    var displayPlanType: String {
        let normalizedPlanType = planType
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }

        switch normalizedPlanType {
        case "prolight", "prolite":
            return "Pro 5x"
        case "pro":
            return "Pro 20x"
        case "ultra", "grokultra", "xultra", "subscriptiontiergrokultra", "subscriptiontierultra":
            return "Ultra"
        case "heavy", "grokheavy", "supergrokheavy":
            return "Heavy"
        case "supergrok", "grokpro", "subscriptiontiergrokpro":
            return "SuperGrok"
        case "supergroklite":
            return "SuperGrok Lite"
        case "supergrokplus":
            return "SuperGrok Plus"
        case "super", "groksuper", "xsuper", "subscriptiontiergroksuper", "subscriptiontiersuper":
            return "Super"
        default:
            let upper = planType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if upper.hasPrefix("SUBSCRIPTION_TIER_") {
                var cleaned = String(upper.dropFirst("SUBSCRIPTION_TIER_".count))
                for prefix in ["GROK_", "X_"] where cleaned.hasPrefix(prefix) {
                    cleaned = String(cleaned.dropFirst(prefix.count))
                }
                let readable = cleaned
                    .split(whereSeparator: { $0 == "_" || $0 == "-" })
                    .map { $0.lowercased().localizedCapitalized }
                    .joined(separator: " ")
                if !readable.isEmpty { return readable }
            }
            return planType.localizedCapitalized
        }
    }
}

struct RateLimitReached: Codable {
    let type: String

    init(type: String) { self.type = type }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = (try? container.decode(String.self, forKey: .type)) ?? "unknown"
    }
}

struct RateLimit: Codable {
    let allowed: Bool
    let limitReached: Bool
    let primaryWindow: WindowUsage?
    let secondaryWindow: WindowUsage?
    let tertiaryWindow: WindowUsage?

    init(
        allowed: Bool,
        limitReached: Bool,
        primaryWindow: WindowUsage?,
        secondaryWindow: WindowUsage?,
        tertiaryWindow: WindowUsage? = nil
    ) {
        self.allowed = allowed
        self.limitReached = limitReached
        self.primaryWindow = primaryWindow
        self.secondaryWindow = secondaryWindow
        self.tertiaryWindow = tertiaryWindow
    }
    
    enum CodingKeys: String, CodingKey {
        case allowed
        case limitReached = "limit_reached"
        case primaryWindow = "primary_window"
        case secondaryWindow = "secondary_window"
        case tertiaryWindow = "tertiary_window"
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        allowed = (try? container.decode(Bool.self, forKey: .allowed)) ?? true
        limitReached = (try? container.decode(Bool.self, forKey: .limitReached)) ?? false
        primaryWindow = try? container.decodeIfPresent(WindowUsage.self, forKey: .primaryWindow)
        secondaryWindow = try? container.decodeIfPresent(WindowUsage.self, forKey: .secondaryWindow)
        tertiaryWindow = try? container.decodeIfPresent(WindowUsage.self, forKey: .tertiaryWindow)
    }
}

struct WindowUsage: Codable {
    let usedPercent: Int
    let limitWindowSeconds: Int
    let resetAfterSeconds: Int
    let resetAt: Int

    init(usedPercent: Int, limitWindowSeconds: Int, resetAfterSeconds: Int, resetAt: Int) {
        self.usedPercent = min(max(usedPercent, 0), 100)
        self.limitWindowSeconds = limitWindowSeconds
        self.resetAfterSeconds = resetAfterSeconds
        self.resetAt = resetAt
    }
    
    enum CodingKeys: String, CodingKey {
        case usedPercent = "used_percent"
        case limitWindowSeconds = "limit_window_seconds"
        case resetAfterSeconds = "reset_after_seconds"
        case resetAt = "reset_at"
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        usedPercent = (try? container.decode(Int.self, forKey: .usedPercent)) ?? 0
        limitWindowSeconds = (try? container.decode(Int.self, forKey: .limitWindowSeconds)) ?? 0
        resetAfterSeconds = (try? container.decode(Int.self, forKey: .resetAfterSeconds)) ?? 0
        resetAt = (try? container.decode(Int.self, forKey: .resetAt)) ?? 0
    }
}

struct Credits: Codable {
    let hasCredits: Bool
    let unlimited: Bool
    let overageLimitReached: Bool
    let balance: String?          // Team plan returns null
    let approxLocalMessages: Int?
    let approxCloudMessages: Int?
    
    enum CodingKeys: String, CodingKey {
        case hasCredits = "has_credits"
        case unlimited
        case overageLimitReached = "overage_limit_reached"
        case balance
        case approxLocalMessages = "approx_local_messages"
        case approxCloudMessages = "approx_cloud_messages"
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hasCredits = (try? container.decode(Bool.self, forKey: .hasCredits)) ?? false
        unlimited = (try? container.decode(Bool.self, forKey: .unlimited)) ?? false
        overageLimitReached = (try? container.decode(Bool.self, forKey: .overageLimitReached)) ?? false
        balance = try? container.decodeIfPresent(String.self, forKey: .balance)
        approxLocalMessages = try? container.decodeIfPresent(Int.self, forKey: .approxLocalMessages)
        approxCloudMessages = try? container.decodeIfPresent(Int.self, forKey: .approxCloudMessages)
    }
}

struct SpendControl: Codable {
    let reached: Bool
    let individualLimit: Double?
    
    enum CodingKeys: String, CodingKey {
        case reached
        case individualLimit = "individual_limit"
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        reached = (try? container.decode(Bool.self, forKey: .reached)) ?? false
        individualLimit = try? container.decodeIfPresent(Double.self, forKey: .individualLimit)
    }
}

struct RateLimitResetCredits: Codable {
    let availableCount: Int
    let credits: [RateLimitResetCredit]

    init(availableCount: Int, credits: [RateLimitResetCredit]) {
        self.availableCount = availableCount
        self.credits = credits
    }
    
    enum CodingKeys: String, CodingKey {
        case availableCount = "available_count"
        case credits
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        availableCount = (try? container.decode(Int.self, forKey: .availableCount)) ?? 0
        credits = (try? container.decodeIfPresent([RateLimitResetCredit].self, forKey: .credits)) ?? []
    }

    var availableCredits: [RateLimitResetCredit] {
        let available = credits.filter { $0.isAvailable }
        return available.sortedByExpiration()
    }

    var displayCredits: [RateLimitResetCredit] {
        let available = availableCredits
        if !available.isEmpty {
            return available
        }
        return credits.sortedByExpiration()
    }

    var nearestExpirationDate: Date? {
        displayCredits.compactMap(\.expiresDate).min()
    }
}

struct RateLimitResetCredit: Codable {
    let id: String?
    let resetType: String?
    let status: String?
    let grantedAt: String?
    let expiresAt: String?
    let redeemedAt: String?
    var remainingCount: Int? = nil
    var requiresLimit: Bool? = nil

    enum CodingKeys: String, CodingKey {
        case id
        case resetType = "reset_type"
        case status
        case grantedAt = "granted_at"
        case expiresAt = "expires_at"
        case redeemedAt = "redeemed_at"
        case remainingCount = "remaining_count"
        case requiresLimit = "requires_limit"
    }

    var isAvailable: Bool {
        (status ?? "available").lowercased() == "available"
    }

    var grantedDate: Date? {
        Self.parseISODate(grantedAt)
    }

    var expiresDate: Date? {
        Self.parseISODate(expiresAt)
    }

    var redeemedDate: Date? {
        Self.parseISODate(redeemedAt)
    }

    private static func parseISODate(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }

        let fractionalFormatter = ISO8601DateFormatter()
        fractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractionalFormatter.date(from: value) {
            return date
        }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }
}

private extension Array where Element == RateLimitResetCredit {
    func sortedByExpiration() -> [RateLimitResetCredit] {
        sorted { lhs, rhs in
            switch (lhs.expiresDate, rhs.expiresDate) {
            case let (left?, right?):
                return left < right
            case (.some, nil):
                return true
            case (nil, .some):
                return false
            case (nil, nil):
                return (lhs.grantedDate ?? .distantFuture) < (rhs.grantedDate ?? .distantFuture)
            }
        }
    }
}
