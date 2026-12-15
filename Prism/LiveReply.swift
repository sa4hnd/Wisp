import ActivityKit
import UIKit

/// Drives the Lock Screen / Dynamic Island Live Activity for replies, and keeps streaming alive in the background.
@MainActor
final class LiveReply {
    static let shared = LiveReply()

    var enabled: Bool { UserDefaults.standard.object(forKey: "liveActivities") as? Bool ?? true }

    private var activities: [UUID: Activity<ReplyAttributes>] = [:]
    private var lastState: [UUID: ReplyAttributes.ContentState] = [:]
    private var lastPush: [UUID: Date] = [:]
    private var bgTasks: [UUID: UIBackgroundTaskIdentifier] = [:]
    /// Last ActivityKit outcome, for diagnostics.
    var lastStatus = "none"

    // MARK: Background time

    /// Ask iOS for extra time so a reply keeps streaming after the app is closed (about 30 s).
    func beginBackground(_ cid: UUID, onExpire: @escaping @MainActor () -> Void) {
        endBackground(cid)
        bgTasks[cid] = UIApplication.shared.beginBackgroundTask(withName: "reply-\(cid)") {
            MainActor.assumeIsolated {
                onExpire()
                self.endBackground(cid)
            }
        }
    }

    func endBackground(_ cid: UUID) {
        if let t = bgTasks.removeValue(forKey: cid), t != .invalid { UIApplication.shared.endBackgroundTask(t) }
    }

    // MARK: Live Activity

    func start(cid: UUID, question: String) {
        guard enabled else { lastStatus = "disabled in app"; return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { lastStatus = "disabled in iOS Settings"; return }
        end(cid, phase: .done, immediately: true)
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let attrs = ReplyAttributes(chatID: cid.uuidString, question: q.isEmpty ? "Your question" : String(q.prefix(140)))
        let state = ReplyAttributes.ContentState(phase: .thinking, status: "Thinking", preview: "", startedAt: Date(), endedAt: nil)
        do {
            let a = try Activity.request(attributes: attrs, content: .init(state: state, staleDate: nil), pushType: nil)
            activities[cid] = a
            lastState[cid] = state
            lastPush[cid] = Date()
            lastStatus = "started \(a.id.prefix(6))"
        } catch {
            lastStatus = "error: \(error)"
        }
    }

    /// Called often while streaming; pushes at most about once a second unless the phase changes.
    func update(cid: UUID, message: ChatMessage) {
        guard let a = activities[cid], var s = lastState[cid] else { return }
        let (phase, status) = Self.phase(of: message)
        let phaseChanged = phase != s.phase
        guard phaseChanged || Date().timeIntervalSince(lastPush[cid] ?? .distantPast) > 1.0 else { return }
        let preview = Self.preview(of: message)
        guard phaseChanged || preview != s.preview else { return }
        s.phase = phase; s.status = status; s.preview = preview
        lastState[cid] = s
        lastPush[cid] = Date()
        Task { await a.update(.init(state: s, staleDate: nil)) }
    }

    func end(_ cid: UUID, phase: ReplyAttributes.Phase, message: ChatMessage? = nil, immediately: Bool = false) {
        guard let a = activities.removeValue(forKey: cid) else { return }
        var s = lastState.removeValue(forKey: cid) ?? .init(phase: phase, status: "", preview: "", startedAt: Date())
        s.phase = phase
        s.endedAt = Date()
        s.status = switch phase {
        case .done: "Answer ready"
        case .paused: "Paused. Open Wisp to finish"
        case .failed: "Something went wrong"
        default: s.status
        }
        if let message { s.preview = Self.preview(of: message) }
        let policy: ActivityUIDismissalPolicy = immediately ? .immediate : .after(Date().addingTimeInterval(phase == .done ? 15 * 60 : 60 * 60))
        Task { await a.end(.init(state: s, staleDate: nil), dismissalPolicy: policy) }
    }

    /// Clear finished activities when the user comes back to the app.
    func dismissAllFinished() {
        for a in Activity<ReplyAttributes>.activities where a.content.state.endedAt != nil {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }

    // MARK: Derivation

    static func phase(of m: ChatMessage) -> (ReplyAttributes.Phase, String) {
        guard let b = m.blocks.last(where: { $0.type != "_tool_results" }) else { return (.thinking, "Thinking") }
        switch b.type {
        case "thinking", "redacted_thinking": return (.thinking, "Thinking")
        case "server_tool_use", "web_search_tool_result": return (.searching, "Searching the web")
        case "tool_use":
            switch b["name"]?.string {
            case "calculate": return (.calculating, "Calculating")
            case ChatHistorySearch.name: return (.searching, "Searching past chats")
            case "memory": return (.writing, "Updating memory")
            case "find_images": return (.searching, "Finding images")
            case "read_webpage": return (.searching, "Reading a page")
            default: return (.thinking, "Working")
            }
        case "text":
            let t = b["text"]?.string ?? ""
            if let r = t.range(of: "```openui", options: .backwards), !t[r.upperBound...].contains("\n```") { return (.building, "Drawing a visual") }
            return (.writing, "Writing")
        default: return (.thinking, "Thinking")
        }
    }

    static func preview(of m: ChatMessage) -> String {
        var t = m.plainText
        // drop generated UI code and markdown/LaTeX noise
        while let s = t.range(of: "```") {
            if let e = t.range(of: "```", range: s.upperBound..<t.endIndex) { t.removeSubrange(s.lowerBound..<e.upperBound) } else { t.removeSubrange(s.lowerBound..<t.endIndex) }
        }
        t = t.replacingOccurrences(of: #"!\[[^\]]*\]\([^)]*\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[*#>`_]|\$\$?|\\\(|\\\)|\\\[|\\\]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        guard t.count > 140 else { return t }
        var tail = String(t.suffix(140))
        if let sp = tail.firstIndex(of: " ") { tail = String(tail[tail.index(after: sp)...]) }
        return "…" + tail
    }
}
