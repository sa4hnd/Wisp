import Foundation

/// Search visible messages in the in-memory archive. No second copy of the
/// archive to maintain, and no indexing of tool results, files, or reasoning.
enum ChatHistorySearch {
    static let name = "search_chat_history"
    static let tool: JSONValue = [
        "name": .string(name),
        "description": "Only when the user asks to find, recall or continue an earlier Wisp conversation. Search other chats by topic, title or space. The most relevant excerpts are returned automatically.",
        "input_schema": [
            "type": "object", "additionalProperties": false,
            "properties": [
                "query": ["type": "string", "description": "Short topic keywords in the original language. Omit dates and filler. Use an empty string only for an explicit request for recent chats or a date alone."],
                "period": ["type": "string", "enum": ["any", "today", "yesterday", "this_week", "last_week", "last_month"], "description": "Local calendar period. Use any unless specified."]
            ],
            "required": ["query"]
        ]
    ]

    struct Match: Identifiable, Sendable {
        let id: UUID
        let title: String
        let date: Date
        let excerpt: String
        let score: Int

        var context: JSONValue {
            ["title": .string(title), "date": .string(date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())),
             "excerpt": .string(excerpt)]
        }
    }

    static func interval(_ period: String, now: Date, calendar: Calendar) -> DateInterval? {
        let unit: Calendar.Component
        switch period {
        case "today", "yesterday": unit = .day
        case "this_week", "last_week": unit = .weekOfYear
        case "last_month": unit = .month
        default: return nil
        }
        let offset = period == "today" || period == "this_week" ? 0 : -1
        guard let date = calendar.date(byAdding: unit, value: offset, to: now) else { return nil }
        return calendar.dateInterval(of: unit, for: date)
    }

    @concurrent
    static func search(_ input: JSONValue, in chats: [Conversation], excluding current: UUID,
                       spaces: [UUID: String], now: Date = .now, calendar: Calendar = .current) async -> [Match] {
        let period = interval(input["period"]?.string ?? "any", now: now, calendar: calendar)
        let query = String((input["query"]?.string ?? "").prefix(160)).trimmingCharacters(in: .whitespacesAndNewlines)
        let words = query.split { !$0.isLetter && !$0.isNumber }.prefix(10).map(String.init)
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        func rank(_ text: String) -> Int {
            guard !query.isEmpty else { return 0 }
            if text.range(of: query, options: options) != nil { return words.count + 3 }
            return words.reduce(0) { $0 + (text.range(of: $1, options: options) == nil ? 0 : 1) }
        }

        var hits: [Match] = []
        for chat in chats where chat.id != current && !chat.isTemporary {
            if Task.isCancelled { return [] }
            let space = chat.subjectID.flatMap { spaces[$0] } ?? ""
            let heading = String(chat.title.prefix(120))
            let titleScore = max(rank(heading), rank(space))
            var best: (index: Int, score: Int)?
            for (i, message) in chat.messages.enumerated().reversed() {
                if Task.isCancelled { return [] }
                if let period, !(period.start..<period.end).contains(message.createdAt) { continue }
                guard !message.isStreaming, message.error == nil else { continue }
                let text = message.readableText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let score = rank(text)
                if score > (best?.score ?? -1) { best = (i, score) }
                if query.isEmpty || score >= words.count + 3 { break }
            }
            guard let best, query.isEmpty || best.score + titleScore > 0 else { continue }

            // Include the other half of the exchange and the stopping point,
            // even if the last message never repeated the search terms.
            var indices = Set<Int>()
            let partner = chat.messages[best.index].role == .user ? best.index + 1 : best.index - 1
            indices.insert(best.index)
            indices.insert(partner)
            if period == nil { indices.formUnion(chat.messages.indices.suffix(2)) }
            let lines = indices.sorted().compactMap { i -> String? in
                guard chat.messages.indices.contains(i) else { return nil }
                let m = chat.messages[i]
                if let period, !(period.start..<period.end).contains(m.createdAt) { return nil }
                guard !m.isStreaming, m.error == nil else { return nil }
                let text = m.readableText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                let limit = i == best.index ? 2000 : 900
                let focus = text.range(of: query, options: options)?.lowerBound
                    ?? words.lazy.compactMap { text.range(of: $0, options: options)?.lowerBound }.first
                let start = focus.flatMap { text.index($0, offsetBy: -limit / 3, limitedBy: text.startIndex) }
                    ?? (focus == nil && m.role == .assistant ? text.suffix(limit).startIndex : text.startIndex)
                let part = text[start...].prefix(limit)
                let label = m.role == .user ? "You" : "Wisp"
                return "\(label): " + (start > text.startIndex ? "…" : "") + part + (part.endIndex < text.endIndex ? "…" : "")
            }
            hits.append(Match(id: chat.id, title: heading, date: chat.messages[best.index].createdAt,
                              excerpt: lines.joined(separator: "\n\n"), score: best.score * 2 + titleScore))
            hits.sort { $0.score == $1.score ? $0.date > $1.date : $0.score > $1.score }
            if hits.count > 5 { hits.removeLast() }
        }
        return hits
    }
}
