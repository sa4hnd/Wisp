import Foundation
import CryptoKit

struct APIError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

enum StreamEvent {
    case routed(Account)
    case responseItems([JSONValue], scope: String, usage: JSONValue?)
    case blockStart(index: Int, block: JSONValue)
    case textDelta(index: Int, text: String)
    case thinkingDelta(index: Int, text: String)
    case thinkingSnapshot(index: Int, text: String)
    case signatureDelta(index: Int, signature: String)
    case inputJSONDelta(index: Int, json: String)
    case citation(index: Int, citation: JSONValue)
    case blockStop(index: Int)
    case messageDelta(stopReason: String?)
    case error(String)
}

/// One public summary per Responses reasoning item. A provider can stream
/// several parts, send just the final snapshot, or revise an earlier heading.
struct SummaryParts {
    private var parts: [Int: String] = [:]
    private var last = -1

    // Earlier versions kept the final Responses item for replay but displayed
    // only deltas. Recover unambiguous matches without rewriting saved chats.
    static func recovered(in blocks: [JSONValue]) -> [Int: String] {
        var pending: [Int] = []
        var result: [Int: String] = [:]
        for (index, block) in blocks.enumerated() {
            if block.type == "thinking", block["signature"] == nil, block["_codex"] == nil {
                pending.append(index)
            }
            guard block.type == "_response" else { continue }
            defer { pending.removeAll() }
            guard !pending.isEmpty else { continue }
            let items = (block["items"]?.array ?? []).filter { $0.type == "reasoning" }
            guard items.count == pending.count else { continue }
            for (pos, item) in zip(pending, items) {
                let text = (item["summary"]?.array ?? []).compactMap {
                    $0.type == "summary_text" ? $0["text"]?.string : nil
                }.joined(separator: "\n\n")
                let prior = blocks[pos]["thinking"]?.string ?? ""
                if !prior.isEmpty, text.hasPrefix(prior), text != prior { result[pos] = text }
            }
        }
        return result
    }

    mutating func receive(_ value: String, part: Int, snapshot: Bool, index: Int) -> StreamEvent? {
        guard !value.isEmpty, part >= 0 else { return nil }
        let previous = parts[part] ?? ""
        if snapshot {
            guard previous != value, !previous.hasPrefix(value) else { return nil }
            parts[part] = value
        } else {
            parts[part, default: ""] += value
        }
        defer { last = max(last, part) }
        if !snapshot && part >= last {
            let separator = part > last && last >= 0 ? "\n\n" : ""
            return .thinkingDelta(index: index, text: separator + value)
        }
        let text = parts.keys.sorted().compactMap { parts[$0] }.joined(separator: "\n\n")
        return .thinkingSnapshot(index: index, text: text)
    }
}

import Security

enum Account: String, CaseIterable, Sendable, Identifiable {
    case pro = "subscription", plus, claude
    var id: String { rawValue }
    var title: String { switch self { case .pro: "Codex Pro"; case .plus: "Codex Plus"; case .claude: "Claude" } }
    var codexOrder: [Account] { self == .plus ? [.plus, .pro] : [.pro, .plus] }
    func purpose(preferredCodex: Account) -> String {
        if self == .claude { return "Claude models" }
        return self == preferredCodex ? "Primary" : "Fallback"
    }
    var client: Subscription { switch self { case .pro: .shared; case .plus: .plus; case .claude: .claude } }
    func badge(usage: Usage?, claudePlan: String) -> String {
        if self == .claude { return claudePlan == "Max 20x" ? "Ultra" : claudePlan }
        return usage?.codexBadge ?? (self == .pro ? "Pro" : "Plus")
    }

    static func identify(_ data: Data) throws -> Account {
        let j = JSONValue.parse(data)
        if j?["type"]?.string == "claude" { return .claude }
        guard j?["account_id"]?.string != nil else { throw APIError(message: "Choose a Codex or Claude subscription export.") }
        return j?["plan_type"]?.string == "plus" ? .plus : .pro
    }
}

struct UsageCooldown: LocalizedError, Sendable {
    let until: Date
    var errorDescription: String? { "Usage updates are temporarily limited." }

    static func deadline(_ header: String?, now: Date = .now) -> Date {
        let value = header?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let seconds = Double(value), seconds.isFinite, seconds >= 0, seconds <= 31_536_000 {
            return now.addingTimeInterval(max(15, seconds + 1))
        }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let date = format.date(from: value) { return max(now.addingTimeInterval(15), date.addingTimeInterval(1)) }
        return now.addingTimeInterval(90)
    }
}

struct Usage: Codable, Sendable {
    // Published US web prices in USD. These exclude tax, promotions and usage credits.
    static func monthlyPrice(for badge: String) -> Int? {
        switch badge {
        case "Plus": 20
        case "Pro 100", "Max 5x": 100
        case "Pro 200", "Max 20x", "Ultra": 200
        case "Pro 500": 500
        default: nil
        }
    }

    struct ExtraUsage: Codable, Sendable {
        enum Status: String, Codable, Sendable {
            case enabled = "On", disabled = "Off", empty = "Out of credits"
            case capped = "Limit reached", unavailable = "Unavailable"
        }
        let status: Status
        let spent: Double?
        let limit: Double?
        let currency: String

        init?(_ data: JSONValue?) {
            guard let data, data.object != nil else { return nil }
            let reason = data["disabled_reason"]?.string
            if data["user_disabled"] == true || reason == "user_disabled" { status = .disabled }
            else if data["spend_limit_reached"] == true || reason == "spend_limit_reached" { status = .capped }
            else if reason == "out_of_credits" { status = .empty }
            else if data["is_enabled"] == true { status = .enabled }
            else if data["is_enabled"] == false, reason == nil { status = .disabled }
            else { status = .unavailable }
            // Both fields are reported in hundredths of the billing currency.
            spent = data["used_credits"]?.double.flatMap { $0 >= 0 ? $0 / 100 : nil }
            limit = data["monthly_limit"]?.double.flatMap { $0 >= 0 ? $0 / 100 : nil }
            currency = data["currency"]?.string ?? "USD"
        }
    }

    // CLIProxy uses these display names for the Codex plan identifiers.
    var codexBadge: String {
        switch plan.lowercased() {
        case "pro": return "Pro 200"
        case "prolite", "pro_lite", "pro-lite": return "Pro 100"
        case "promax", "pro_max", "pro-max": return "Pro 500"
        default: return plan
        }
    }

    static func claudeBadge(_ profile: JSONValue) -> String {
        switch profile["organization"]?["rate_limit_tier"]?.string {
        case "default_claude_max_20x": return "Ultra"
        case "default_claude_max_5x": return "Max 5x"
        default: return "Max"
        }
    }

    struct Window: Codable, Sendable {
        let seconds: Int
        let used: Double
        let reset: Date?
        var label: String {
            switch seconds {
            case 604800: return "Weekly"
            case 86400: return "Daily"
            default: return seconds % 3600 == 0 ? "\(seconds / 3600)-hour" : "\(seconds / 60)-minute"
            }
        }
    }
    let plan: String
    let windows: [Window]
    let checked: Date
    let extraUsage: ExtraUsage?

    init(_ json: JSONValue, account: Account = .pro) throws {
        checked = Date()
        extraUsage = account == .claude ? ExtraUsage(json["extra_usage"]) : nil
        if account == .claude {
            plan = "Max"
            windows = ["five_hour", "seven_day"].compactMap { key -> Window? in
                guard let w = json[key], let value = w["utilization"]?.double else { return nil }
                let raw = w["resets_at"]?.string ?? ""
                let parser = ISO8601DateFormatter()
                parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                let date = parser.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
                return Window(seconds: key == "five_hour" ? 18000 : 604800, used: value, reset: date)
            }
            return
        }
        guard let name = json["plan_type"]?.string else { throw APIError(message: "No subscription details returned.") }
        plan = name.capitalized
        windows = ["primary_window", "secondary_window"].compactMap { key in
            guard let w = json["rate_limit"]?[key], let value = w["used_percent"]?.double,
                  let duration = w["limit_window_seconds"]?.double else { return nil }
            return Window(seconds: Int(duration), used: value, reset: w["reset_at"]?.double.map(Date.init(timeIntervalSince1970:)))
        }
    }
}

actor Subscription {
    static let shared = Subscription(.pro)
    static let plus = Subscription(.plus)
    static let claude = Subscription(.claude)
    let account: Account
    init(_ account: Account) { self.account = account }
    static let session = URLSession(configuration: .ephemeral)
    private struct Tokens: Codable {
        var access_token: String
        let account_id: String
        var refresh_token: String?
    }
    private var query: [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "org.example.wisp.codex",
        kSecAttrAccount as String: account.rawValue
    ] }
    private var renewal: Task<Tokens, Error>?
    private var generation = 0
    private var textSearchOnly = Set<String>()

    private func save(_ tokens: Tokens) throws {
        let fields: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(tokens),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(fields) { _, b in b } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw APIError(message: "Unable to save the subscription in Keychain.") }
    }

    func connect(_ data: Data) throws {
        let j = JSONValue.parse(data)
        guard try Account.identify(data) == account,
              let access = j?["access_token"]?.string, !access.isEmpty,
              let id = j?[account == .claude ? "account_uuid" : "account_id"]?.string, !id.isEmpty else {
            throw APIError(message: "Invalid subscription file.")
        }
        let t = Tokens(access_token: access, account_id: id, refresh_token: j?["refresh_token"]?.string)
        try save(t)
        invalidateSession()
    }

    /// Verify the candidate directly with Anthropic before changing the Keychain.
    /// An expired current access token is never required for this request.
    func replaceClaudeToken(_ input: String) async throws {
        let token = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard account == .claude, token.hasPrefix("sk-ant-oat"), (32...4096).contains(token.utf8.count),
              token.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw APIError(message: "Paste a Claude Code OAuth token beginning with sk-ant-oat.")
        }
        let version = generation
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/profile")!,
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        let (data, response) = try await Self.session.data(for: request, delegate: NoProfileRedirects())
        try Task.checkCancellation()
        guard generation == version else { throw CancellationError() }
        let status = (response as? HTTPURLResponse)?.statusCode
        if status == 401 || status == 403 {
            throw APIError(message: "Claude rejected this token. Check that it’s a fresh Claude Code token.")
        }
        guard status == 200, let result = JSONValue.parse(data), let profile = result["account"],
              let id = profile["uuid"]?.string, let uuid = UUID(uuidString: id) else {
            throw APIError(message: "Couldn’t verify the token with Claude. Try again in a moment.")
        }
        guard profile["has_claude_max"] == true else {
            throw APIError(message: "This token doesn’t belong to a Claude Max or Ultra subscription.")
        }
        let previous = try storedTokens()
        var tokens = previous ?? Tokens(access_token: token, account_id: id)
        guard UUID(uuidString: tokens.account_id) == uuid else {
            throw APIError(message: "This token belongs to a different account. Disconnect Claude first to switch accounts.")
        }
        tokens.access_token = token
        try save(tokens)
        // The verified account has not changed. Keep its last usage reading so the
        // card stays filled, but let the fresh token query usage immediately.
        invalidateSession(keepUsage: previous != nil)
        UserDefaults.standard.removeObject(forKey: cooldownKey)
        cacheClaudePlan(result)
    }

    // The usage endpoint omits the Max multiplier. Refresh it independently
    // so a slow profile lookup can never block quota readings or chat.
    static let claudePlanKey = "usage.claudePlan"
    private var profileCheck: Date?

    private func cacheClaudePlan(_ profile: JSONValue) {
        UserDefaults.standard.set(Usage.claudeBadge(profile), forKey: Self.claudePlanKey)
        profileCheck = .now
    }

    func refreshClaudePlanIfNeeded() async {
        guard account == .claude, let tokens = try? storedTokens(),
              let id = UUID(uuidString: tokens.account_id),
              Date.now.timeIntervalSince(profileCheck ?? .distantPast) > 3600 else { return }
        let version = generation
        profileCheck = .now
        guard let profile = try? await json("api/oauth/profile"), version == generation,
              let uuid = profile["account"]?["uuid"]?.string, UUID(uuidString: uuid) == id,
              profile["account"]?["has_claude_max"] == true else { return }
        cacheClaudePlan(profile)
    }

    private final class NoProfileRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    private func invalidateSession(keepUsage: Bool = false) {
        if !keepUsage {
            if account == .claude {
                UserDefaults.standard.removeObject(forKey: Self.claudePlanKey)
                profileCheck = nil
            }
            UserDefaults.standard.removeObject(forKey: usageKey)
            UserDefaults.standard.removeObject(forKey: cooldownKey)
        }
        textSearchOnly.removeAll()
        generation += 1
        renewal?.cancel()
        renewal = nil
    }

    func disconnect() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw APIError(message: "Couldn't remove the account.") }
        invalidateSession()
    }

    private func read() throws -> Tokens {
        guard let tokens = try storedTokens() else {
            throw APIError(message: account == .claude ? "Add your Claude token in Usage." : "Import \(account.title) in Usage.")
        }
        return tokens
    }

    private func storedTokens() throws -> Tokens? {
        var q = query
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw APIError(message: "Couldn’t read the subscription in Keychain. Unlock your device and try again.")
        }
        return try JSONDecoder().decode(Tokens.self, from: data)
    }

    private func refresh(_ old: Tokens) async throws -> Tokens {
        if let renewal { return try await renewal.value }
        guard let token = old.refresh_token else { throw APIError(message: "Session expired. Import a fresh subscription file.") }
        let version = generation
        let task = Task<Tokens, Error> {
            defer { if version == generation { renewal = nil } }
            var r = URLRequest(url: URL(string: "https://auth.openai.com/oauth/token")!)
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONEncoder().encode(["grant_type": "refresh_token", "refresh_token": token, "client_id": "app_EMoamEEZ73f0CkXaXp7hrann"])
            let (data, response) = try await Self.session.data(for: r)
            guard (response as? HTTPURLResponse)?.statusCode == 200, let j = JSONValue.parse(data),
                  let access = j["access_token"]?.string else { throw APIError(message: "Session expired. Import a fresh subscription file.") }
            guard version == generation else { throw CancellationError() }
            let next = Tokens(access_token: access, account_id: old.account_id, refresh_token: j["refresh_token"]?.string ?? token)
            try save(next)
            return next
        }
        renewal = task
        return try await task.value
    }

    // Opaque response items are only valid for their originating account.
    private func replayScope() throws -> String {
        let id = try read().account_id
        return Data(SHA256.hash(data: Data(id.utf8))).base64EncodedString()
    }

    func connected() -> Bool { (try? read()) != nil }

    private var usageKey: String { "usageSnapshot." + account.rawValue }

    private var cooldownKey: String { "usageRetryAfter." + account.rawValue }

    func snapshot() -> Usage? {
        guard let data = UserDefaults.standard.data(forKey: usageKey) else { return nil }
        return try? JSONDecoder().decode(Usage.self, from: data)
    }

    func usage(force: Bool = false) async throws -> Usage {
        // Manual refresh, sidebar, launch and the model picker share the same deadline.
        if let until = UserDefaults.standard.object(forKey: cooldownKey) as? Date, until > .now {
            throw UsageCooldown(until: until)
        }
        if !force, let last = snapshot(), Date().timeIntervalSince(last.checked) < 90,
           !last.windows.contains(where: { ($0.reset ?? .distantFuture) <= Date() }) { return last }
        let version = generation
        let result = try await Usage(json(account == .claude ? "api/oauth/usage" : "wham/usage"), account: account)
        guard version == generation else { throw CancellationError() }
        UserDefaults.standard.removeObject(forKey: cooldownKey)
        UserDefaults.standard.set(try? JSONEncoder().encode(result), forKey: usageKey)
        return result
    }

    func open(_ path: String, body: Data? = nil) async throws -> URLSession.AsyncBytes {
        var t = try read()
        let version = generation
        for attempt in 0...1 {
            let base = account == .claude ? "https://api.anthropic.com/" : "https://chatgpt.com/backend-api/"
            var r = URLRequest(url: URL(string: base + path)!)
            r.timeoutInterval = body == nil ? 25 : 600
            r.setValue("Bearer " + t.access_token, forHTTPHeaderField: "Authorization")
            if account == .claude {
                r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
                // Subscription tokens are only accepted from requests identified as Claude Code.
                // Without this, Anthropic answers with a bare 429 "Error" regardless of quota.
                r.setValue("claude-code-20250219,oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
                r.setValue("cli", forHTTPHeaderField: "x-app")
                r.setValue("claude-cli/2.1.348 (external, cli)", forHTTPHeaderField: "User-Agent")
            } else {
                r.setValue(t.account_id, forHTTPHeaderField: "ChatGPT-Account-Id")
                r.setValue("codex_cli_rs", forHTTPHeaderField: "originator")
                r.setValue("codex_cli_rs/0.176.0", forHTTPHeaderField: "User-Agent")
            }
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.setValue(body == nil ? "application/json" : "text/event-stream", forHTTPHeaderField: "Accept")
            if let body { r.httpMethod = "POST"; r.httpBody = body }
            let (bytes, response) = try await Self.session.bytes(for: r)
            guard version == generation else { throw CancellationError() }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 200 { return bytes }
            if code == 401 && account == .claude {
                bytes.task.cancel()
                throw APIError(message: "Claude session expired. Open Usage and tap Replace Claude token.")
            }
            if code == 401 && attempt == 0 && account != .claude {
                bytes.task.cancel()
                let current = try read()
                t = current.access_token == t.access_token ? try await refresh(current) : current
                continue
            }
            if code == 429, path == "api/oauth/usage" || path == "wham/usage" {
                bytes.task.cancel()
                let header = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After")
                let until = UsageCooldown.deadline(header)
                UserDefaults.standard.set(until, forKey: cooldownKey)
                throw UsageCooldown(until: until)
            }
            var data = Data()
            for try await b in bytes { data.append(b); if data.count > 8192 { break } }
            let message = JSONValue.parse(data)?["error"]?["message"]?.string
            if code == 429 {
                let fallback = body == nil ? "Model list temporarily unavailable." : "Requests are temporarily rate limited. Try again later."
                throw APIError(message: "\(account.title) · \(message ?? fallback)")
            }
            throw APIError(message: message ?? "\(account.title) returned HTTP \(code). Check your subscription in Usage.")
        }
        throw APIError(message: "Reconnect your subscription.")
    }

    /// Subscription gateways may support fewer options than the public API.
    /// Negotiate before consuming the first event, never after a tool has run.
    func openResponses(_ body: JSONValue) async throws -> (URLSession.AsyncBytes, String) {
        let version = generation
        let model = body["model"]?.string ?? APIClient.defaultModel
        let scope = try replayScope()
        var images = !textSearchOnly.contains(model) && body["tools"]?.array?.contains { $0["name"] == "web_search" } == true
        var compatibility = false
        while true {
            try Task.checkCancellation()
            guard version == generation else { throw CancellationError() }
            let request = APIClient.payload(body, scope: scope, compatibility: compatibility, images: images)
            do {
                let bytes = try await open("codex/responses", body: request.data)
                return (bytes, scope)
            } catch let error as APIError {
                let detail = error.message.lowercased()
                guard !compatibility, version == generation,
                      ["include", "encrypted", "developer", "unsupported parameter", "invalid item", "http 400",
                       "unknown parameter", "image_settings", "search_content_types", "web_search_call.results",
                       "web_search_call.action.sources"].contains(where: detail.contains) else { throw error }
                if images {
                    images = false
                    if detail.contains("image_settings") || detail.contains("search_content_types") || detail.contains("web_search_call.results") {
                        textSearchOnly.insert(model)
                    }
                } else {
                    compatibility = true
                }
            }
        }
    }

    func json(_ path: String) async throws -> JSONValue {
        let bytes = try await open(path)
        var data = Data()
        for try await b in bytes { data.append(b) }
        guard let json = JSONValue.parse(data) else { throw APIError(message: "Invalid subscription response.") }
        return json
    }
}

enum APIClient {
    static let defaultModel = "gpt-6.3-astra"

    static let codexModels = ["gpt-6.2-sol", defaultModel, "gpt-6-luna"]
    static let claudeModels = ["claude-sonnet-5-5", "claude-opus-5-5", "claude-fable-5-2"]

    static func family(_ id: String) -> String? {
        let parts = id.split(separator: "-")
        guard parts.count >= 3 else { return nil }
        if parts[0] == "gpt", parts.count == 3, Double(parts[1]) != nil { return String(parts[2]) }
        if parts[0] == "claude", parts.dropFirst(2).allSatisfy({ Int($0) != nil }) { return String(parts[1]) }
        return nil
    }

    // Only expose one release per family. The subscription catalog can lag verified releases.
    static func newest(_ listed: [String], baselines: [String]) -> [String] {
        baselines.map { baseline in
            listed.filter { family($0) == family(baseline) }.reduce(baseline) { best, candidate in
                best.compare(candidate, options: .numeric) == .orderedAscending ? candidate : best
            }
        }
    }

    static func models(_ account: Account) async throws -> [String] {
        if account == .claude {
            let response = try await account.client.json("v1/models")
            let ids = (response["data"]?.array ?? []).compactMap { $0["id"]?.string }
            return newest(ids, baselines: claudeModels)
        }
        let response = try await account.client.json("codex/models?client_version=0.176.0")
        let listed = (response["models"]?.array ?? []).compactMap { m in
            m["visibility"]?.string == "list" ? m["slug"]?.string : nil
        }
        return newest(listed, baselines: codexModels)
    }

    // Keep saved conversations compatible while translating their blocks into Responses items.
    static func payload(_ body: JSONValue, scope: String? = nil, compatibility: Bool = false, images: Bool = true) -> JSONValue {
        var input: [JSONValue] = []
        let instructions = body["system"] ?? "Follow the user's instructions precisely."
        if !compatibility, body["system"] != nil {
            input.append(["role": "developer", "content": [["type": "input_text", "text": instructions]]])
        }
        for m in body["messages"]?.array ?? [] {
            // With store:false the input history carries the complete output, including
            // encrypted reasoning, search actions, message phases and call IDs.
            if !compatibility, let scope, let replay = m["_response"], replay["scope"]?.string == scope,
               replay["model"] == body["model"], let items = replay["items"]?.array, !items.isEmpty {
                input += items
                continue
            }
            let role = m["role"] ?? "user"
            if let text = m["content"]?.string { input.append(["role": role, "content": .string(text)]); continue }
            var parts: [JSONValue] = []
            func flush() {
                if !parts.isEmpty { input.append(["role": role, "content": .array(parts)]); parts.removeAll() }
            }
            for b in m["content"]?.array ?? [] {
                let source = b["source"]
                let data = source?["data"]?.string ?? ""
                switch b.type {
                case "text": parts.append(["type": role == "assistant" ? "output_text" : "input_text", "text": b["text"] ?? ""])
                case "image":
                    let mime = source?["media_type"]?.string ?? "image/jpeg"
                    parts.append(["type": "input_image", "image_url": .string("data:\(mime);base64,\(data)")])
                case "document":
                    let name = b["title"]?.string ?? "Notes.pdf"
                    if source?.type == "base64" {
                        parts.append(["type": "input_file", "filename": .string(name), "file_data": .string("data:application/pdf;base64," + data)])
                    } else { parts.append(["type": "input_text", "text": .string(name + "\n" + data)]) }
                case "tool_use":
                    flush()
                    input.append(["type": "function_call", "call_id": b["id"] ?? "", "name": b["name"] ?? "", "arguments": .string(b["input"]?.compactString ?? "{}")])
                case "tool_result":
                    flush()
                    input.append(["type": "function_call_output", "call_id": b["tool_use_id"] ?? "", "output": b["content"] ?? ""])
                default: break
                }
            }
            flush()
        }
        let tools: [JSONValue] = (body["tools"]?.array ?? []).map { tool in
            if tool["name"]?.string == "web_search" {
                if images && !compatibility {
                    return ["type": "web_search", "search_content_types": ["text", "image"],
                            "image_settings": ["max_results": 4, "caption": true]]
                }
                return ["type": "web_search"]
            }
            return ["type": "function", "name": tool["name"] ?? "", "description": tool["description"] ?? "", "parameters": tool["input_schema"] ?? [:], "strict": false]
        }
        var reasoning: JSONValue = ["effort": body["output_config"]?["effort"] ?? "low"]
        if body["thinking"]?["display"]?.string == "summarized" { reasoning["summary"] = "auto" }
        var result: JSONValue = ["model": body["model"] ?? .string(defaultModel), "stream": true, "store": false,
            "instructions": compatibility || body["system"] == nil ? instructions : "Follow the developer message and answer the user.",
            "input": .array(input),
            "tools": .array(tools), "reasoning": reasoning]
        result["prompt_cache_key"] = body["prompt_cache_key"]
        if !compatibility {
            var include: [JSONValue] = ["reasoning.encrypted_content"]
            if tools.contains(where: { $0.type == "web_search" }) {
                include.append("web_search_call.action.sources")
                if images { include.append("web_search_call.results") }
            }
            result["include"] = .array(include)
        }
        if let schema = body["output_config"]?["format"]?["schema"] {
            result["text"] = ["format": ["type": "json_schema", "name": "response", "strict": true, "schema": schema]]
        }
        return result
    }

    static func complete(_ body: JSONValue, preferredCodex: Account) async throws -> JSONValue {
        var text = ""
        for try await event in stream(body, preferredCodex: preferredCodex) {
            if case .textDelta(_, let delta) = event { text += delta }
            if case .error(let msg) = event { throw APIError(message: msg) }
        }
        return ["content": [["type": "text", "text": .string(text)]]]
    }

    // Only retry before the first piece of a response. Never replay partially executed tools.
    static func stream(_ body: JSONValue, preferredCodex: Account, continuingWith routed: Account? = nil) -> AsyncThrowingStream<StreamEvent, Error> {
        if body["model"]?.string?.hasPrefix("claude-") == true { return anthropic(body) }
        // Once a tool round starts, its follow-ups belong to the same subscription.
        if let routed, routed != .claude { return codex(body, account: routed) }
        return AsyncThrowingStream { out in
            let task = Task {
                var firstError: Error?
                for account in preferredCodex.codexOrder {
                    if let firstError, !(await account.client.connected()) {
                        out.finish(throwing: firstError)
                        return
                    }
                    var started = false
                    do {
                        try Task.checkCancellation()
                        for try await event in codex(body, account: account) {
                            try Task.checkCancellation()
                            if !started { out.yield(.routed(account)) }
                            started = true
                            out.yield(event)
                        }
                        out.finish()
                        return
                    } catch {
                        guard !started, !Task.isCancelled, !(error is CancellationError), firstError == nil else {
                            out.finish(throwing: error)
                            return
                        }
                        firstError = error
                    }
                }
                out.finish(throwing: firstError)
            }
            out.onTermination = { _ in task.cancel() }
        }
    }

    private static func anthropic(_ body: JSONValue) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var request = body
                    request["prompt_cache_key"] = nil
                    if body["prompt_cache_key"] != nil { request["cache_control"] = ["type": "ephemeral"] }
                    request["stream"] = true
                    request["max_tokens"] = body["max_tokens"] ?? 32000
                    // The first system block must be the Claude Code identity for subscription tokens.
                    var system: [JSONValue] = [["type": "text", "text": "You are Claude Code, Anthropic's official CLI for Claude."]]
                    if let text = body["system"]?.string, !text.isEmpty {
                        system.append(["type": "text", "text": .string(text)])
                    } else if let blocks = body["system"]?.array {
                        system += blocks
                    }
                    request["system"] = .array(system)
                    if var thinking = body["thinking"] {
                        thinking["type"] = "adaptive"
                        request["thinking"] = thinking
                    }
                    if let tools = body["tools"]?.array {
                        request["tools"] = .array(tools.map { t -> JSONValue in
                            t["name"]?.string == "web_search" ? ["type":"web_search_20250305","name":"web_search","max_uses":5] : t
                        })
                    }
                    var usage: JSONValue = [:]
                    var searches = 0
                    let bytes = try await Subscription.claude.open("v1/messages", body: request.data)
                    defer { bytes.task.cancel() }
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard line.hasPrefix("data:"), let j = JSONValue.parse(String(line.dropFirst(5))) else { continue }
                        let idx = Int(j["index"]?.double ?? 0)
                        switch j.type {
                        case "message_start":
                            usage = j["message"]?["usage"] ?? [:]
                        case "content_block_start":
                            if j["content_block"]?["name"] == "web_search" { searches += 1 }
                            if let b = j["content_block"] { continuation.yield(.blockStart(index: idx, block: b)) }
                        case "content_block_delta":
                            guard let d = j["delta"] else { break }
                            switch d.type {
                            case "text_delta": continuation.yield(.textDelta(index: idx, text: d["text"]?.string ?? ""))
                            case "thinking_delta": continuation.yield(.thinkingDelta(index: idx, text: d["thinking"]?.string ?? ""))
                            case "signature_delta": continuation.yield(.signatureDelta(index: idx, signature: d["signature"]?.string ?? ""))
                            case "input_json_delta": continuation.yield(.inputJSONDelta(index: idx, json: d["partial_json"]?.string ?? ""))
                            case "citations_delta": if let c = d["citation"] { continuation.yield(.citation(index: idx, citation: c)) }
                            default: break
                            }
                        case "content_block_stop": continuation.yield(.blockStop(index: idx))
                        case "message_stop":
                            await UsageLedger.shared.record(body: body, account: .claude, usage: usage, searches: searches)
                            continuation.finish()
                            return
                        case "message_delta":
                            for (key, value) in j["usage"]?.object ?? [:] { usage[key] = value }
                            continuation.yield(.messageDelta(stopReason: j["delta"]?["stop_reason"]?.string))
                        case "error": continuation.yield(.error(j["error"]?["message"]?.string ?? "Stream error"))
                        default: break
                        }
                    }
                    throw APIError(message: "Claude stopped before completing the reply.")
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func codex(_ body: JSONValue, account: Account) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, scope) = try await account.client.openResponses(body)
                    defer { bytes.task.cancel() }
                    var calls = false
                    var indices: [Int: Int] = [:]
                    var completed: [Int: JSONValue] = [:]
                    var received: [Int: [Int: String]] = [:]
                    var summaries: [Int: SummaryParts] = [:]
                    let showSummary = body["thinking"]?["display"]?.string == "summarized"

                    func summary(_ text: String?, output: Int, part: Int, snapshot: Bool) {
                        guard showSummary, let text else { return }
                        let index = indices[output] ?? indices.count
                        guard let event = summaries[output, default: SummaryParts()].receive(
                            text, part: part, snapshot: snapshot, index: index
                        ) else { return }
                        if indices[output] == nil {
                            indices[output] = index
                            continuation.yield(.blockStart(index: index, block: ["type":"thinking", "thinking":"", "_codex":true]))
                        }
                        continuation.yield(event)
                    }

                    // A stream can omit deltas, or provide only the final message.
                    // Reconcile each content part independently. Never replace a
                    // visible answer or append a second copy of the same text.
                    func emit(_ value: String, output: Int, part: Int, snapshot: Bool) {
                        guard !value.isEmpty else { return }
                        let delta: String
                        if snapshot {
                            let prior = received[output]?[part] ?? ""
                            guard value.utf8.count > prior.utf8.count,
                                  value.utf8.starts(with: prior.utf8) else { return }
                            delta = String(decoding: value.utf8.dropFirst(prior.utf8.count), as: UTF8.self)
                        } else {
                            delta = value
                        }
                        received[output, default: [:]][part, default: ""] += delta
                        let index = indices[output] ?? indices.count
                        if indices[output] == nil {
                            indices[output] = index
                            continuation.yield(.blockStart(index: index, block: ["type": "text", "text": ""]))
                        }
                        continuation.yield(.textDelta(index: index, text: delta))
                    }
                    func reconcile(_ item: JSONValue, output: Int) {
                        if item.type == "reasoning" {
                            for (part, entry) in (item["summary"]?.array ?? []).enumerated() where entry.type == "summary_text" {
                                summary(entry["text"]?.string, output: output, part: part, snapshot: true)
                            }
                            return
                        }
                        guard item.type == "message", let contents = item["content"]?.array else { return }
                        for (part, content) in contents.enumerated() where content.type == "output_text" || content.type == "refusal" {
                            emit(content["text"]?.string ?? content["refusal"]?.string ?? "",
                                 output: output, part: part, snapshot: true)
                        }
                    }
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard line.hasPrefix("data:"), let j = JSONValue.parse(String(line.dropFirst(5))) else { continue }
                        let key = Int(j["output_index"]?.double ?? 0)
                        let idx = indices[key] ?? indices.count
                        func start(_ block: JSONValue) {
                            guard indices[key] == nil else { return }
                            indices[key] = idx
                            continuation.yield(.blockStart(index: idx, block: block))
                        }
                        switch j.type {
                        case "response.output_item.added":
                            if showSummary, j["item"]?.type == "reasoning" {
                                start(["type":"thinking", "thinking":"", "_codex":true])
                            }
                            if let item = j["item"], item.type == "web_search_call" {
                                start(["type":"server_tool_use", "name":"web_search", "id":item["id"] ?? "", "_codex":true])
                            }
                        case "response.output_text.delta", "response.refusal.delta":
                            emit(j["delta"]?.string ?? "", output: key, part: Int(j["content_index"]?.double ?? 0), snapshot: false)
                        case "response.output_text.done", "response.refusal.done":
                            emit(j["text"]?.string ?? j["refusal"]?.string ?? "", output: key,
                                 part: Int(j["content_index"]?.double ?? 0), snapshot: true)
                        case "response.reasoning_summary_text.delta", "response.reasoning_summary_text.done",
                             "response.reasoning_summary_part.added", "response.reasoning_summary_part.done":
                            let text = j["delta"]?.string ?? j["text"]?.string ?? j["part"]?["text"]?.string
                            summary(text, output: key, part: Int(j["summary_index"]?.number ?? 0),
                                    snapshot: j.type != "response.reasoning_summary_text.delta")
                        case "response.output_text.annotation.added":
                            if let c = j["annotation"] { continuation.yield(.citation(index: idx, citation: c)) }
                        case "response.output_item.done":
                            completed[key] = j["item"]
                            if let item = j["item"] { reconcile(item, output: key) }
                            if let item = j["item"], item.type == "web_search_call" {
                                start(["type":"server_tool_use", "name":"web_search", "id":item["id"] ?? "", "_codex":true])
                                var action = item["action"] ?? [:]
                                if let results = item["results"]?.array {
                                    action["images"] = .array(Array(results.filter { $0.type == "image_result" }.prefix(4)))
                                }
                                continuation.yield(.inputJSONDelta(index: idx, json: action.compactString))
                            }
                            if let item = j["item"], item.type == "function_call" {
                                calls = true
                                start(["type": "tool_use", "id": item["call_id"] ?? "", "name": item["name"] ?? ""])
                                continuation.yield(.inputJSONDelta(index: idx, json: item["arguments"]?.string ?? "{}"))
                            }
                            if indices[key] != nil { continuation.yield(.blockStop(index: idx)) }
                        case "response.completed", "response.incomplete":
                            let output = j["response"]?["output"]?.array ?? []
                            for (offset, item) in output.enumerated() {
                                let key = item["id"]?.string.flatMap { id in completed.first { $0.value["id"]?.string == id }?.key } ?? offset
                                reconcile(item, output: key)
                            }
                            let items = output.isEmpty ? completed.keys.sorted().compactMap { completed[$0] } : output
                            let searches = items.filter { $0.type == "web_search_call" }.count
                            await UsageLedger.shared.record(body: body, account: account, usage: j["response"]?["usage"], searches: searches)
                            if j.type == "response.incomplete" {
                                if j["response"]?["incomplete_details"]?["reason"] == "max_output_tokens" {
                                    continuation.yield(.messageDelta(stopReason: "max_tokens"))
                                    continuation.finish()
                                    return
                                }
                                throw APIError(message: "The response was cut off.")
                            }
                            continuation.yield(.responseItems(items, scope: scope, usage: j["response"]?["usage"]))
                            continuation.yield(.messageDelta(stopReason: calls ? "tool_use" : "end_turn"))
                            continuation.finish()
                            return
                        case "response.failed", "error":
                            throw APIError(message: j["response"]?["error"]?["message"]?.string ?? j["message"]?.string ?? "Incomplete Codex response.")
                        default: break
                        }
                    }
                    throw APIError(message: "The response was cut off.")
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

extension String {
    func ifEmpty(_ s: String) -> String { isEmpty ? s : self }
}
