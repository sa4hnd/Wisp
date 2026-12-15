import ActivityKit
import Foundation

/// Live Activity for a reply being generated (shared by the app and the widget extension).
struct ReplyAttributes: ActivityAttributes {
    enum Phase: String, Codable, Hashable {
        case thinking, searching, calculating, building, writing, done, paused, failed
    }

    struct ContentState: Codable, Hashable {
        var phase: Phase
        /// Short status, e.g. "Searching the web".
        var status: String
        /// Last line or two of the answer so far.
        var preview: String
        var startedAt: Date
        var endedAt: Date?
    }

    var chatID: String
    var question: String
}

extension ReplyAttributes.Phase {
    var symbol: String {
        switch self {
        case .thinking: "brain"
        case .searching: "globe"
        case .calculating: "function"
        case .building: "pencil.and.ruler"
        case .writing: "text.alignleft"
        case .done: "checkmark"
        case .paused: "pause.fill"
        case .failed: "exclamationmark"
        }
    }
    var isActive: Bool { ![.done, .paused, .failed].contains(self) }
}
