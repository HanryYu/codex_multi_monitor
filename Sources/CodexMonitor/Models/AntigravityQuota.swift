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
}
