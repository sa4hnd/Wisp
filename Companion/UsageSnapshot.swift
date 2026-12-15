import Foundation

/// Deliberately separate from credentials, message history and provider responses.
/// Only aggregate values and plan display metadata may cross to the watch.
struct UsageSnapshot: Codable, Sendable {
    static let contextKey = "wisp.usage.v1"
    static func decode(_ data: Data?, newerThan previous: UsageSnapshot?) -> UsageSnapshot? {
        guard let data, let update = try? JSONDecoder().decode(Self.self, from: data),
              update.sent > (previous?.sent ?? .distantPast) else { return nil }
        return update
    }

    let sent: Date
    let plans: [Plan]
    let today: Double?
    let month: Double?
    let unpriced: Int

    enum Provider: String, Codable, Sendable {
        case pro, claude, plus
        var name: String { self == .claude ? "Claude" : "Codex" }
    }

    struct Plan: Codable, Sendable, Identifiable {
        let id: Provider
        let badge: String
        let price: Int?
        let checked: Date?
        let windows: [Window]
        let credits: Credits?
        let retry: Date?
        let failed: Bool
    }

    struct Window: Codable, Sendable {
        let name: String
        let seconds: Int
        let used: Double
        let reset: Date?
        func expired(at date: Date) -> Bool { (reset ?? .distantFuture) <= date }
        var remaining: Double { min(100, max(0, 100 - used)) }
    }

    struct Credits: Codable, Sendable {
        let status: String
        let spent: Double?
        let limit: Double?
        let currency: String
    }

    var totalPrice: Int? {
        let prices = plans.compactMap(\.price)
        return !prices.isEmpty && prices.count == plans.count ? prices.reduce(0, +) : nil
    }
}
