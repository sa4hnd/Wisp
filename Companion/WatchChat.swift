import Foundation

/// Sent only by interactive WatchConnectivity messages. Never add transcripts to
/// the persistent usage context or pass through raw model/tool responses.
enum WatchChat {
    struct Choice: Codable, Identifiable {
        let id: String
        let name: String
    }

    struct Recent: Codable, Identifiable {
        let id: UUID
        let title: String
        let updated: Date
    }

    struct Library: Codable {
        let recent: [Recent]
        let models: [Choice]
        let efforts: [Choice]
        let model: String
        let effort: String
    }

    struct Turn: Codable {
        let chat: UUID
        let create: Bool
        let id: UUID
        let text: String
        let model: String?
        let effort: String?
    }

    enum Query: Codable {
        case library
        case open(UUID, before: UUID?)
        case send(Turn)
        case progress(UUID, reply: UUID)
        case stop(UUID, reply: UUID)
    }

    struct Line: Codable, Identifiable, Equatable {
        let id: UUID
        let user: Bool
        let text: String
        let activity: String?
        let error: String?
    }

    struct Page: Codable {
        let chat: UUID
        let title: String
        let lines: [Line]
        let hasEarlier: Bool
    }

    enum Response: Codable {
        case library(Library)
        case page(Page)
        case update(Line)
        case failure(String)
    }

    // Reserve space for JSON escaping and the other fields in a WCSession message.
    static func clipped(_ text: String, bytes: Int) -> String {
        guard text.utf8.count > bytes else { return text }
        var prefix = text.utf8.prefix(bytes)
        while String(bytes: prefix, encoding: .utf8) == nil { prefix = prefix.dropLast() }
        return String(decoding: prefix, as: UTF8.self) + "…\nContinue on iPhone."
    }
}
