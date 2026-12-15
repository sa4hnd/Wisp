import Foundation
import CryptoKit
import SwiftUI

enum Role: String, Codable { case user, assistant }

/// A message stores its raw Anthropic content blocks so history can be replayed exactly.
struct ChatMessage: Identifiable, Codable, Hashable {
    var id = UUID()
    var role: Role
    var blocks: [JSONValue]
    var createdAt = Date()
    var isStreaming = false
    var error: String?
    var thinkingSeconds: Double?
    var model: String?

    var plainText: String {
        blocks.filter { $0.type == "text" }.compactMap { $0["text"]?.string }.joined(separator: "\n\n")
    }

    /// Keep the program in history for follow-ups, but share and speak the prose.
    var readableText: String {
        let text = plainText
        guard role == .assistant, text.contains("```") else { return text }
        return text.replacingOccurrences(
            of: #"(?ms)^```(?:openui|ui)[ \t]*\r?\n.*?(?:^```|\z)"#,
            with: "[Interactive view]", options: .regularExpression)
    }

    enum CodingKeys: String, CodingKey { case id, role, blocks, createdAt, error, thinkingSeconds, model }
}

enum ChatMode: String, Codable, Sendable {
    case standard, temporary, temporaryWithMemory
    var isTemporary: Bool { self != .standard }
    var readsContext: Bool { self != .temporary }
}

struct Conversation: Identifiable, Codable, Hashable {
    // Optional for compatibility with all previously saved chats.
    var mode: ChatMode?
    var chatMode: ChatMode { mode ?? .standard }
    var isTemporary: Bool { chatMode.isTemporary }
    var id = UUID()
    var title: String = "New Chat"
    var messages: [ChatMessage] = []
    var createdAt = Date()
    var updatedAt = Date()
    var pinned = false
    var model: String?
    var effort: Effort?
    var subjectID: UUID?
    var skillID: String?
    /// Summary standing in for the first `summaryCount` messages once a chat outgrows the context window.
    var summary: String?
    var summaryCount: Int?
}

struct Subject: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var icon: String
    var color: String          // named palette key
    var instructions: String = ""
    /// Space files every chat in this space can read (stored under Application Support/Spaces/<id>/).
    var files: [SpaceFile] = []

    var tint: Color { Palette.color(color) }

    init(id: UUID = UUID(), name: String, icon: String, color: String, instructions: String = "", files: [SpaceFile] = []) {
        self.id = id; self.name = name; self.icon = icon; self.color = color; self.instructions = instructions; self.files = files
    }

    enum CodingKeys: String, CodingKey { case id, name, icon, color, instructions, files }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        icon = try c.decode(String.self, forKey: .icon)
        color = try c.decode(String.self, forKey: .color)
        instructions = try c.decodeIfPresent(String.self, forKey: .instructions) ?? ""
        files = try c.decodeIfPresent([SpaceFile].self, forKey: .files) ?? []
    }
}

struct Skill: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var icon: String
    var detail: String
    var prompt: String
    var builtin = false

    static let builtins: [Skill] = [
        Skill(id: "tutor", name: "Tutor", icon: "graduationcap", detail: "Guides you with questions",
              prompt: "Act as a patient Socratic tutor. Don't dump full solutions at once: ask guiding questions, check understanding, then reveal steps. End with a quick check question.", builtin: true),
        Skill(id: "solver", name: "Step-by-Step", icon: "list.number", detail: "Full worked solutions",
              prompt: "Solve problems with complete, numbered worked steps. State givens, unknowns, assumptions, diagrams (as figures when useful), equations with LaTeX, units at every step, and box the final answer.", builtin: true),
        Skill(id: "simple", name: "Explain Simply", icon: "lightbulb", detail: "Intuition first, then math",
              prompt: "Explain concepts intuitively first with everyday examples and analogies, then the formal math. Keep it concise and visual (use figures/charts when they help).", builtin: true),
        Skill(id: "exam", name: "Exam Prep", icon: "checkmark.seal", detail: "Quizzes and practice",
              prompt: "Focus on exam preparation: key formulas, common mistakes, typical exam questions. Prefer interactive quizzes to test the user.", builtin: true),
        Skill(id: "summary", name: "Summarize", icon: "doc.text.magnifyingglass", detail: "Notes from PDFs & slides",
              prompt: "Summarize attached material into clean study notes: headings, key definitions, formulas (LaTeX), worked example, and a short 'remember' list.", builtin: true),
    ]
}

enum Palette {
    static let keys = ["orange", "blue", "green", "purple", "pink", "red", "teal", "indigo", "brown", "yellow"]
    static func color(_ k: String) -> Color {
        switch k {
        case "orange": .orange; case "blue": .blue; case "green": .green; case "purple": .purple
        case "pink": .pink; case "red": .red; case "teal": .teal; case "indigo": .indigo
        case "brown": .brown; case "yellow": .yellow; default: .gray
        }
    }
}

enum Effort: String, CaseIterable, Identifiable, Codable, Sendable {
    case low, medium, high, xhigh, max, ultra
    var id: String { rawValue }
    var title: String {
        switch self { case .low: "Low"; case .medium: "Medium"; case .high: "High"; case .xhigh: "Extra High"; case .max: "Max"; case .ultra: "Ultra" }
    }
    var subtitle: String {
        switch self {
        case .low: "Fastest answers"
        case .medium: "Balanced speed and depth"
        case .high: "Thinks carefully"
        case .xhigh: "Deep reasoning for hard problems"
        case .max: "Maximum reasoning effort"
        case .ultra: "Max effort with an extra accuracy check"
        }
    }
    var level: Double { Double(Effort.allCases.firstIndex(of: self)!) / Double(Effort.allCases.count - 1) }
    var symbol: String {
        switch self { case .low: "hare"; case .medium: "gauge.with.dots.needle.33percent"; case .high: "gauge.with.dots.needle.67percent"; case .xhigh: "gauge.with.dots.needle.100percent"; case .max: "flame"; case .ultra: "sparkles" }
    }
}

/// A pending attachment in the composer.
struct Attachment: Identifiable, Hashable {
    enum Kind: Hashable { case image, pdf, text }
    var id = UUID()
    var kind: Kind
    var name: String
    var mediaType: String
    var data: Data
    var thumbnail: UIImage?

    var block: JSONValue {
        switch kind {
        case .image:
            return ["type": "image", "source": ["type": "base64", "media_type": .string(mediaType), "data": .string(data.base64EncodedString())]]
        case .pdf:
            return ["type": "document", "title": .string(name), "citations": ["enabled": true], "source": ["type": "base64", "media_type": "application/pdf", "data": .string(data.base64EncodedString())]]
        case .text:
            return ["type": "document", "title": .string(name), "citations": ["enabled": true], "source": ["type": "text", "media_type": "text/plain", "data": .string(String(decoding: data, as: UTF8.self))]]
        }
    }

    var sizeLabel: String { ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file) }
}

enum Persistence {
    private static let writes = DispatchQueue(label: "wisp.history", qos: .utility)
    static var dir: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Conversations", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private static func read(_ url: URL, using decoder: JSONDecoder) -> Conversation? {
        guard let data = try? Data(contentsOf: url),
              let chat = try? decoder.decode(Conversation.self, from: data),
              !chat.isTemporary, !chat.messages.isEmpty else { return nil }
        return chat
    }

    static func load(_ id: UUID) -> Conversation? {
        let url = dir.appendingPathComponent("\(id.uuidString).json")
        guard let chat = read(url, using: JSONDecoder()), chat.id == id else { return nil }
        return chat
    }

    static func loadAll(excluding restoredID: UUID?) -> [Conversation] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        return files.compactMap { url in
            if let restoredID, UUID(uuidString: url.deletingPathExtension().lastPathComponent) == restoredID { return nil }
            return read(url, using: decoder)
        }
    }

    static func save(_ c: Conversation) {
        guard !c.isTemporary else { return }
        let url = dir.appendingPathComponent("\(c.id.uuidString).json")
        let snapshot = c
        writes.async {
            if let d = try? JSONEncoder().encode(snapshot) { try? d.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
        }
    }

    static func delete(_ id: UUID) {
        writes.async { try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(id.uuidString).json")) }
    }
}

final class ImageCache {
    static let shared = NSCache<NSString, UIImage>()
    static func image(base64: String) -> UIImage? {
        let key = Data(SHA256.hash(data: Data(base64.utf8))).base64EncodedString() as NSString
        if let i = shared.object(forKey: key) { return i }
        guard let d = Data(base64Encoded: base64), let i = UIImage(data: d) else { return nil }
        let thumb = i.preparingThumbnail(of: CGSize(width: 600, height: 600 * i.size.height / max(i.size.width, 1))) ?? i
        shared.setObject(thumb, forKey: key)
        return thumb
    }
}
