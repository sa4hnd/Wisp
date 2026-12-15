import Foundation
import Observation

/// Standard USD per million tokens, December 2026. Match exact releases only.
/// https://developers.openai.com/api/docs/pricing/ • https://platform.claude.com/docs/en/about-claude/pricing
struct RequestCost: Codable, Sendable {
    let model: String
    let account: String
    let input: Int
    let cached: Int?
    let written: Int
    let output: Int
    let searches: Int
    let usd: Double?

    private struct Rates {
        let input, output, read, write, longWrite: Double
        init(_ input: Double, _ output: Double, _ read: Double, _ write: Double, _ longWrite: Double) {
            self.input = input
            self.output = output
            self.read = read
            self.write = write
            self.longWrite = longWrite
        }
    }
    private static let rates: [String: Rates] = [
        "gpt-6.3-astra": Rates(8, 40, 0.40, 10, 20),
        "gpt-6.2-sol": Rates(2, 10, 0.10, 2.5, 5),
        "gpt-6-luna": Rates(0.10, 0.50, 0.01, 0.125, 0.25),
        "claude-sonnet-5-5": Rates(2, 10, 0.10, 2.5, 4),
        "claude-opus-5-5": Rates(4, 20, 0.20, 5, 8),
        "claude-fable-5-2": Rates(8, 40, 0.20, 10, 16)
    ]

    init?(model: String, account: Account, usage: JSONValue, searches: Int) {
        func count(_ value: JSONValue?) -> Int? {
            guard let n = value?.number, n >= 0, n < 1e12 else { return nil }
            return Int(exactly: n)
        }
        guard let raw = count(usage["input_tokens"]), let generated = count(usage["output_tokens"]) else { return nil }
        self.model = model
        self.account = account.title
        self.output = generated
        self.searches = count(usage["server_tool_use"]?["web_search_requests"]) ?? searches
        let claude = account == .claude
        let details = usage["input_tokens_details"]
        let read = count(claude ? usage["cache_read_input_tokens"] : details?["cached_tokens"])
        let writes = count(claude ? usage["cache_creation_input_tokens"] : details?["cache_write_tokens"]) ?? 0
        let long = count(claude ? usage["cache_creation"]?["ephemeral_1h_input_tokens"] :
                            details?["cache_write_tokens_details"]?["ttl_12h_tokens"]) ?? 0
        cached = read
        written = writes
        // Claude reports new input separately. Responses includes reads and writes in the input total.
        input = claude ? raw + (read ?? 0) + writes : raw
        let fresh = input - (read ?? 0) - writes
        guard let rate = Self.rates[model], fresh >= 0, writes >= long else { usd = nil; return }
        let extended = !claude && input > 272_000
        let base = Double(fresh) * rate.input + Double(read ?? 0) * rate.read
        let creation = Double(writes - long) * rate.write + Double(long) * rate.longWrite
        let prompt = (base + creation) * (extended ? 2 : 1)
        let reply = Double(output) * rate.output * (extended ? 1.5 : 1)
        usd = (prompt + reply) / 1_000_000 + Double(self.searches) * 0.01
    }
}

/// Device-local totals. Never persist prompts, responses or user identifiers here.
@MainActor @Observable final class UsageLedger {
    static let shared = UsageLedger()
    private struct Day: Codable {
        var date: Date
        var usd = 0.0
        var priced = 0
        var missing = 0
    }
    private struct Snapshot: Codable {
        var days: [Day] = []
        var latest: RequestCost?
    }
    private let key = "wisp.usage.v1"
    private var snapshot: Snapshot
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        snapshot = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) } ?? Snapshot()
    }
    var latest: RequestCost? { snapshot.latest }
    private var recent: [Day] {
        let calendar = Calendar.current
        let cutoff = calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: Date())) ?? Date()
        return snapshot.days.filter { $0.date >= cutoff }
    }
    var missing: Int { recent.reduce(0) { $0 + $1.missing } }
    func estimate(today: Bool) -> Double? {
        let days = recent.filter { !today || Calendar.current.isDateInToday($0.date) }
        if days.isEmpty { return 0 }
        guard days.contains(where: { $0.priced > 0 }) else { return nil }
        return days.reduce(0) { $0 + $1.usd }
    }
    func record(body: JSONValue, account: Account, usage: JSONValue?, searches: Int) {
        let cost = RequestCost(model: body["model"]?.string ?? APIClient.defaultModel, account: account,
                               usage: usage ?? .null, searches: searches)
        var days = recent
        let today = Calendar.current.startOfDay(for: Date())
        var day = days.first { $0.date == today } ?? Day(date: today)
        days.removeAll { $0.date == today }
        if let usd = cost?.usd { day.usd += usd; day.priced += 1 }
        else { day.missing += 1 }
        snapshot = Snapshot(days: days + [day], latest: body["prompt_cache_key"] == nil ? snapshot.latest : cost)
        defaults.set(try? JSONEncoder().encode(snapshot), forKey: key)
        WatchPublisher.shared.publish()
    }
}
