import Foundation

struct AntigravityQuotaSnapshot: Codable, Equatable {
    let capturedAt: Date
    let planTier: String?
    let modelName: String?
    let buckets: [AntigravityQuotaBucket]
}

struct AntigravityQuotaBucket: Identifiable, Codable, Equatable {
    let id: String
    let remainingFraction: Double?
    let remainingAmount: Double?
    let resetAt: Date?
    let disabled: Bool

    static func displaySort(_ lhs: AntigravityQuotaBucket, _ rhs: AntigravityQuotaBucket) -> Bool {
        let leftKey = lhs.displaySortKey
        let rightKey = rhs.displaySortKey
        if leftKey != rightKey { return leftKey < rightKey }
        return lhs.id.localizedStandardCompare(rhs.id) == .orderedAscending
    }

    private var displaySortKey: (Int, Int) {
        let normalized = id.lowercased()
        let providerRank: Int
        if normalized.hasPrefix("gemini-") {
            providerRank = 0
        } else if normalized.hasPrefix("3p-") {
            providerRank = 1
        } else {
            providerRank = 2
        }

        let windowRank: Int
        if normalized.contains("5h") {
            windowRank = 0
        } else if normalized.contains("daily") || normalized.contains("24h") {
            windowRank = 1
        } else if normalized.contains("week") || normalized.contains("7d") {
            windowRank = 2
        } else {
            windowRank = 3
        }
        return (providerRank, windowRank)
    }
}
