import SwiftUI

// MARK: - Shimmer (text sweep, like ChatGPT tool status)

struct Shimmer: ViewModifier {
    var active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var x: CGFloat = -1
    func body(content: Content) -> some View {
        if active && !reduceMotion {
            content
                .foregroundStyle(.secondary)
                .overlay {
                    GeometryReader { g in
                        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .primary, location: 0.5), .init(color: .clear, location: 1)],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: max(60, g.size.width * 0.5))
                            .offset(x: x * (g.size.width + 120) - 60)
                    }
                    .mask(content)
                    .allowsHitTesting(false)
                }
                .onAppear {
                    x = -0.3
                    withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: false)) { x = 1.1 }
                }
        } else {
            content.foregroundStyle(.secondary)
        }
    }
}

extension View {
    func shimmer(_ active: Bool) -> some View { modifier(Shimmer(active: active)) }
}

// MARK: - Segments

struct StatusItem: Identifiable {
    enum Kind { case thinking(String, Bool), tool(JSONValue, JSONValue?, Bool) }
    let id: String
    let kind: Kind
    var running: Bool {
        switch kind {
        case .thinking(_, let active), .tool(_, _, let active): active
        }
    }
}

enum Segment: Identifiable {
    case activity([StatusItem])
    case status([StatusItem])
    case markdown(String, Int)
    case widget(String, Int, Bool)
    case images([URL], Int)

    var id: String {
        switch self {
        case .activity: "activity"
        case .status(let s): "s-" + (s.first?.id ?? "")
        case .markdown(_, let i): "m-\(i)"
        case .widget(_, let i, _): "w-\(i)"
        case .images(_, let i): "i-\(i)"
        }
    }
}

/// Cache only fully delimited paragraphs of the growing Markdown tail.
/// Revalidate the prefix and segment numbers on citations, edits or tool boundaries.
final class ParagraphCache {
    private var prefix = ""
    private var base = 0
    private var segments: [Segment] = []

    func append(_ text: String, to output: inout [Segment], counter: inout Int) {
        if counter != base || !text.utf8.starts(with: prefix.utf8) {
            prefix = ""
            segments.removeAll(keepingCapacity: true)
            base = counter
        }
        var tail = text[text.utf8.index(text.startIndex, offsetBy: prefix.utf8.count)...]
        // Fenced blocks, display math and image groups can span blank lines.
        if let boundary = tail.range(of: "\n\n", options: .backwards),
           !tail.contains("```"), !tail.contains("~~~"), !tail.contains("$$"), !tail.contains("\\["), !tail.contains("![") {
            let finished = String(tail[..<boundary.upperBound])
            var next = base + segments.count
            MessageParser.appendChunks(&segments, finished, &next)
            prefix += finished
            tail = tail[boundary.upperBound...]
        }
        output += segments
        counter += segments.count
        MessageParser.appendChunks(&output, String(tail), &counter)
    }
}

enum MessageParser {
    static func host(_ s: String?) -> String? {
        guard let s, let h = URL(string: s)?.host() else { return nil }
        return h.replacingOccurrences(of: "www.", with: "")
    }

    /// Build render segments from raw content blocks.
    static func segments(_ m: ChatMessage, cache: ParagraphCache? = nil) -> [Segment] {
        var out: [Segment] = []
        var status: [StatusItem] = []
        var activity: [StatusItem] = []
        var activityPosition: Int?
        func addActivity(_ step: StatusItem) {
            flushText()
            if activityPosition == nil {
                flushStatus()
                activityPosition = out.count
            }
            activity.append(step)
        }
        var text = ""
        var counter = 0
        var results: [String: JSONValue] = [:]
        var shownImages = Set<URL>()
        for b in m.blocks {
            if b.type.hasSuffix("_tool_result"), let id = b["tool_use_id"]?.string { results[id] = b }
            if b.type == "_tool_results" { for r in b["results"]?.array ?? [] { if let id = r["tool_use_id"]?.string { results[id] = r } } }
        }
        func flushStatus() { if !status.isEmpty { out.append(.status(status)); status = [] } }
        func flushText(finalTail: Bool = false) {
            guard !text.isEmpty else { return }
            out += split(text, counter: &counter, cache: finalTail ? cache : nil, streaming: finalTail && m.isStreaming)
            text = ""
        }
        let lastIndex = m.blocks.count - 1
        let recovered = m.isStreaming ? [:] : SummaryParts.recovered(in: m.blocks)
        for (i, b) in m.blocks.enumerated() {
            switch b.type {
            case "thinking", "redacted_thinking":
                let running = m.isStreaming && i == lastIndex
                let raw = b.type == "thinking" ? (recovered[i] ?? b["thinking"]?.string ?? "") : ""
                let summary = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard running || !summary.isEmpty else {
                    flushText()
                    continue
                }
                addActivity(StatusItem(id: "t\(i)", kind: .thinking(summary, running)))
            case "server_tool_use", "tool_use":
                flushText()
                let id = b["id"]?.string ?? "\(i)"
                let running = m.isStreaming && results[id] == nil && (b["_running"] == .bool(true) || b["_json"] != nil)
                let step = StatusItem(id: id, kind: .tool(b, results[id], running))
                if b["name"] == "web_search" { addActivity(step) }
                else { status.append(step) }
                if b["name"] == "web_search", let images = b["input"]?["images"]?.array {
                    let urls = images.compactMap { item -> URL? in
                        guard let raw = item["image_url"]?.string, let url = URL(string: raw),
                              url.scheme == "https", url.host() != nil, shownImages.insert(url).inserted else { return nil }
                        return url
                    }
                    if !urls.isEmpty {
                        flushStatus()
                        out.append(.images(urls, counter)); counter += 1
                    }
                }
            case "text":
                let t = b["text"]?.string ?? ""
                guard !t.isEmpty else { continue }
                flushStatus()
                if !text.isEmpty, !text.hasSuffix("\n"), !t.hasPrefix("\n"),
                   text.hasSuffix("```") || t.hasPrefix("```") { text += "\n\n" }
                text += t
                // inline source pills (ChatGPT style) after cited spans
                var seen = Set<String>()
                for c in b["_citations"]?.array ?? [] {
                    // Citations into the user's own PDFs / notes: a page pill that opens the document there.
                    if c["url"] == nil, let di = c["document_index"]?.number {
                        let page = c["start_page_number"]?.number.map { Int($0) }
                        let label = page.map { "p. \($0)" } ?? String((c["document_title"]?.string ?? "notes").prefix(14))
                        guard !seen.contains(label), seen.count < 2 else { continue }
                        seen.insert(label)
                        var q = "doc=\(Int(di))"
                        if let page { q += "&page=\(page)" }
                        if let t = c["cited_text"]?.string, let e = t.prefix(160).addingPercentEncoding(withAllowedCharacters: .alphanumerics) { q += "&q=\(e)" }
                        text += " [`\u{2009}\(label)\u{2009}`](keystone://cite?\(q))"
                        continue
                    }
                    if let h = host(c["url"]?.string), !seen.contains(h), seen.count < 2 {
                        seen.insert(h)
                        var name = h.components(separatedBy: ".").dropLast().last ?? h
                        if name.count > 16 { name = String(name.prefix(15)) + "…" }
                        let u = c["url"]?.string ?? "https://\(h)"
                        text += " [`\u{2009}\(name)\u{2009}`](\(u))"
                    }
                }
            default: continue
            }
        }
        flushText(finalTail: true)
        flushStatus()
        // Thinking time is a reply total, even when the model pauses for tools.
        if let activityPosition { out.insert(.activity(activity), at: activityPosition) }
        // Providers sometimes include a second Markdown copy of a native image.
        var displayed = Set<URL>()
        var visualIndex = 0
        return out.compactMap { segment in
            // Number visuals independently of the Markdown before them. Resolving
            // a citation or a paragraph boundary cannot reset an existing control.
            if case .widget(let source, _, let done) = segment {
                defer { visualIndex += 1 }
                return .widget(source, visualIndex, done)
            }
            guard case .images(let urls, let id) = segment else { return segment }
            let unique = urls.filter { displayed.insert($0).inserted }
            return unique.isEmpty ? nil : .images(unique, id)
        }
    }

    /// A stable segment ID keeps each OpenUI renderer alive while the program grows.
    static func split(_ text: String, counter: inout Int, cache: ParagraphCache?, streaming: Bool) -> [Segment] {
        var out: [Segment] = []
        let normalized = text.utf8.contains(13) ? text.replacingOccurrences(of: "\r\n", with: "\n") : text
        var tail = normalized
        if normalized.contains("```") || normalized.contains("~~~") {
            var ordinary: Substring?
            var visual: (marker: Substring, start: String.Index, legacy: Bool)?
            var cursor = normalized.startIndex
            var blank = false

            func finish(_ end: String.Index, complete: Bool) {
                guard let current = visual else { return }
                if current.legacy {
                    out.append(.markdown("*This older view is archived.*", counter))
                } else {
                    out.append(.widget(String(normalized[current.start..<end]), counter, complete))
                }
                counter += 1
                visual = nil
                cursor = end
            }

            for line in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
                let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
                let last = line.endIndex == normalized.endIndex
                let next = last ? line.endIndex : normalized.index(after: line.endIndex)
                defer { blank = trimmed.isEmpty }
                if let fence = ordinary {
                    if trimmed.hasPrefix(fence), trimmed.dropFirst(fence.count).allSatisfy({ $0 == fence.first || $0.isWhitespace }) {
                        ordinary = nil
                    }
                    continue
                }
                let first = trimmed.first
                let marker = trimmed.prefix(while: { $0 == first && ($0 == "`" || $0 == "~") })
                if let current = visual {
                    if marker.hasPrefix(current.marker) {
                        let suffix = trimmed.dropFirst(marker.count)
                        if suffix.isEmpty || suffix.first?.isWhitespace == true || suffix.first == "[" {
                            finish(line.startIndex, complete: true)
                            cursor = suffix.isEmpty ? next : suffix.startIndex
                            continue
                        }
                    }
                    // A missing closing fence must not absorb the rest of a study answer.
                    if marker.count >= 3 || trimmed.hasPrefix("## ") ||
                        (blank && !trimmed.isEmpty && trimmed.contains(" ") && !trimmed.contains("=")
                         && trimmed.first?.isLetter == true && (!last || !streaming || trimmed.contains(". "))) {
                        finish(line.startIndex, complete: true)
                    } else { continue }
                }
                guard marker.count >= 3 else { continue }
                let info = trimmed.dropFirst(marker.count).trimmingCharacters(in: .whitespaces).lowercased()
                if last && streaming && ("openui".hasPrefix(info) || "ui".hasPrefix(info)) {
                    // Keep the preceding text visible while the language tag arrives.
                    appendChunks(&out, String(normalized[cursor..<line.startIndex]), &counter)
                    cursor = normalized.endIndex
                    break
                }
                guard info == "openui" || info == "ui" else { ordinary = marker; continue }
                appendChunks(&out, String(normalized[cursor..<line.startIndex]), &counter)
                visual = (marker, next, info == "ui")
            }
            if visual != nil { finish(normalized.endIndex, complete: !streaming) }
            tail = String(normalized[cursor...])
        }
        if streaming, tail.contains("!["), let r = tail.range(of: #"(?m)!\[[^\]\n]*(\]\([^)\n]*)?\z"#, options: .regularExpression) {
            tail.removeSubrange(r)
        }
        if let cache { cache.append(tail, to: &out, counter: &counter) }
        else { appendChunks(&out, tail, &counter) }
        return out
    }

    static let imageRegex = try! NSRegularExpression(pattern: #"!\[[^\]]*\]\((https?://[^)\s]+)[^)]*\)"#)

    /// Paragraphs that contain only images become one compact image row (like ChatGPT) instead of full-width pictures.
    static func appendChunks(_ out: inout [Segment], _ text: String, _ counter: inout Int) {
        for c in chunks(text) {
            guard c.contains("![") else { out.append(.markdown(c, counter)); counter += 1; continue }
            let ns = c as NSString
            let matches = imageRegex.matches(in: c, range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                let rest = imageRegex.stringByReplacingMatches(in: c, range: NSRange(location: 0, length: ns.length), withTemplate: "")
                if rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let urls = matches.compactMap { URL(string: ns.substring(with: $0.range(at: 1))) }
                    if case .images(let prev, let i)? = out.last { out[out.count - 1] = .images(prev + urls, i) }
                    else { out.append(.images(urls, counter)); counter += 1 }
                    continue
                }
            }
            out.append(.markdown(c, counter)); counter += 1
        }
    }

    /// Split markdown at blank lines (outside code fences) so finished paragraphs never re-render while streaming.
    static func chunks(_ s: String) -> [String] {
        var result: [String] = []
        var cur: [Substring] = []
        var inFence = false
        var inMath = false
        for line in s.split(separator: "\n", omittingEmptySubsequences: false) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") || t.hasPrefix("~~~") { inFence.toggle() }
            if !inFence {
                if t.components(separatedBy: "$$").count.isMultiple(of: 2) { inMath.toggle() }
                if t.contains("\\[") { inMath = true }
                if t.contains("\\]") { inMath = false }
            }
            if t.isEmpty && !inFence && !inMath {
                if !cur.isEmpty { result.append(cur.joined(separator: "\n")); cur = [] }
            } else {
                cur.append(line)
            }
        }
        if !cur.isEmpty { result.append(cur.joined(separator: "\n")) }
        return result.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    static func sources(_ m: ChatMessage) -> [(title: String, url: URL)] {
        var seen = Set<String>()
        var out: [(String, URL)] = []
        func add(_ title: String?, _ u: String?) {
            guard let u, let url = URL(string: u), ["https", "http"].contains(url.scheme), !seen.contains(u) else { return }
            seen.insert(u); out.append((title ?? url.host() ?? u, url))
        }
        for b in m.blocks {
            for c in b["_citations"]?.array ?? [] { add(c["title"]?.string, c["url"]?.string) }
        }
        for b in m.blocks where b.type == "server_tool_use" && b["name"]?.string == "web_search" {
            for image in b["input"]?["images"]?.array ?? [] { add(image["caption"]?.string, image["source_website_url"]?.string) }
            for source in b["input"]?["sources"]?.array ?? [] { add(source["title"]?.string, source["url"]?.string) }
        }
        for b in m.blocks where b.type == "web_search_tool_result" {
            for r in b["content"]?.array ?? [] { add(r["title"]?.string, r["url"]?.string) }
        }
        return out
    }
}

// MARK: - Assistant message (no bubble)

/// Picks the live (streaming) copy of a message when present so only this row re-renders per token.
struct AssistantRow: View {
    let message: ChatMessage
    // Retain the live object across the commit. The store can remove its entry
    // before SwiftUI replaces the initial, empty message value in this row.
    let live: LiveMessage?
    let inlineState: InlineState
    var canRegenerate: Bool
    var onRegenerate: () -> Void
    var onSend: (String) -> Void
    var body: some View {
        AssistantMessageView(message: live?.message ?? message, inlineState: inlineState,
                             canRegenerate: canRegenerate, onRegenerate: onRegenerate, onSend: onSend)
    }
}

struct AssistantMessageView: View {
    let message: ChatMessage
    let inlineState: InlineState
    var canRegenerate: Bool
    var onRegenerate: () -> Void
    var onSend: (String) -> Void
    @State private var paragraphs = ParagraphCache()
    @State private var showSources = false
    @State private var selecting = false

    var body: some View {
        let segs = MessageParser.segments(message, cache: paragraphs)
        let sources = message.isStreaming ? [] : MessageParser.sources(message)
        VStack(alignment: .leading, spacing: 17) {
            ForEach(segs) { seg in
                switch seg {
                case .activity(let steps):
                    ReplyActivity(steps: steps, seconds: message.thinkingSeconds)
                case .status(let items):
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(items) { StatusRow(item: $0) }
                    }
                    .transition(.opacity.combined(with: .offset(y: 4)))
                case .markdown(let t, _):
                    RichText(text: t)
                        .equatable()
                        .padding(.top, t.hasPrefix("#") && seg.id != segs.first?.id ? 6 : 0)
                        .contextMenu {
                            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = message.readableText }
                            Button("Select Text", systemImage: "selection.pin.in.out") { selecting = true }
                            Button("Read Aloud", systemImage: "speaker.wave.2") { Speaker.shared.toggle(message.id, text: message.readableText) }
                            ShareLink(item: message.readableText) { Label("Share", systemImage: "square.and.arrow.up") }
                        }
                        .transition(.opacity)
                case .images(let urls, _):
                    ImageStrip(urls: urls)
                        .transition(.opacity)
                case .widget(let source, let index, let done):
                    OpenUIBlock(source: source, complete: done, streaming: message.isStreaming,
                                interaction: inlineState.interaction(message: message.id, index: index), onSend: onSend)
                }
            }
            if message.isStreaming && needsIndicator(segs) {
                ThinkingOrb(active: true).accessibilityElement(children: .ignore).accessibilityLabel("Preparing reply").transition(.opacity)
            }
            if let err = message.error {
                if err == "Stopped." {
                    Text("You stopped this response")
                        .font(.subheadline).foregroundStyle(.tertiary)
                        .transition(.opacity)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "exclamationmark.circle")
                            Text(friendly(err))
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        if canRegenerate {
                            Button {
                                Haptics.shared.tap()
                                onRegenerate()
                            } label: {
                                Label("Retry", systemImage: "arrow.clockwise")
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 14).frame(height: 40)
                                    .overlay(Capsule().stroke(WispTheme.hairline, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .transition(.opacity.combined(with: .offset(y: 4)))
                }
            }
            if !message.isStreaming {
                let response = message.readableText
                HStack(spacing: 2) {
                    CopyButton(text: response)
                    SpeakButton(id: message.id, text: response)
                    if canRegenerate {
                        Button { Haptics.shared.tap(); onRegenerate() } label: { ActionIcon("arrow.trianglehead.2.clockwise") }
                            .accessibilityLabel("Regenerate")
                    }
                    Menu {
                        Button { selecting = true } label: { Label("Select Text", systemImage: "selection.pin.in.out") }
                        ShareLink(item: response) { Label("Share", systemImage: "square.and.arrow.up") }
                    } label: { ActionIcon("ellipsis") }
                        .accessibilityLabel("More")
                    Spacer()
                    if !sources.isEmpty {
                        Button { Haptics.shared.tap(); showSources = true } label: { SourcesPill(sources: sources) }
                    }
                }
                .padding(.trailing, -9)
                .offset(x: -9)
                .foregroundStyle(.secondary)
                .buttonStyle(PressableStyle())
                .transition(.opacity.combined(with: .offset(y: -4)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .sheet(isPresented: $showSources) { SourcesSheet(sources: sources) }
        .sheet(isPresented: $selecting) { SelectTextSheet(text: message.readableText) }

    }

    private func friendly(_ e: String) -> String {
        if ["context_length", "context window", "too many tokens", "prompt is too long", "context length"].contains(where: e.lowercased().contains) {
            return "This chat exceeds the model’s context limit. Your originals are saved. Start a new chat with the relevant files or enable long chat summaries in Settings."
        }
        if e.hasPrefix("Paused in background") { return "Wisp paused in the background. Ask to continue from here, or tap Retry to start over." }
        if e.contains("cut off") {
            return message.plainText.isEmpty ? "The response was interrupted. Tap Retry to try again." :
                "The response was interrupted. Ask to continue from here, or tap Retry to start over."
        }
        if e.lowercased().contains("offline") || e.contains("-1009") { return "You're offline. Check your connection and try again." }
        if e.contains("timed out") { return "The request timed out." }
        return "Something went wrong. \(e)"
    }

    private func needsIndicator(_ segs: [Segment]) -> Bool {
        guard let last = segs.last else { return true }
        if segs.contains(where: { segment in
            if case .activity(let steps) = segment { return steps.contains(where: \.running) }
            return false
        }) { return false }
        if case .status(let items) = last { return !items.contains(where: \.running) }
        return false
    }
}

private struct ThinkingOrb: View {
    var active: Bool

    var body: some View {
        Group {
            if active {
                AnimatedShaderCapsule { time in
                    ShaderLibrary.wispThinking(.boundingRect, .float(time))
                }
            } else {
                Circle().fill(ShaderLibrary.wispThinking(.boundingRect, .float(1.8)))
            }
        }
        .frame(width: 23, height: 23)
        .shadow(color: WispTheme.violet.opacity(active ? 0.55 : 0.22), radius: 5)
        .accessibilityHidden(true)
    }
}

private struct ReplyActivity: View {
    let steps: [StatusItem]
    let seconds: Double?
    @State private var expanded = false

    private var title: String {
        if let current = steps.last(where: \.running) {
            if case .tool = current.kind { return "Searching the web" }
            return "Thinking"
        }
        let searches = steps.filter { if case .tool = $0.kind { return true }; return false }.count
        var labels: [String] = []
        if let seconds, seconds.isFinite, seconds >= 1 {
            let total = Int(seconds.rounded())
            let duration = total < 60 ? "\(total)s" : "\(total / 60)m \(total % 60)s"
            labels.append("Thought for \(duration)")
        }
        if searches > 0 {
            labels.append(searches == 1 ? "1 web search" : "\(searches) web searches")
        }
        return labels.isEmpty ? "Thinking summary" : labels.joined(separator: " · ")
    }

    var body: some View {
        let active = steps.contains(where: \.running)
        let details = steps.filter { step in
            if case .thinking(let text, _) = step.kind { return !text.isEmpty }
            return true
        }
        VStack(alignment: .leading, spacing: 4) {
            Button {
                Haptics.shared.select()
                expanded.toggle()
            } label: {
                HStack(spacing: 8) {
                    ThinkingOrb(active: active)
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary.opacity(active ? 1 : 0.8))
                        .fixedSize(horizontal: false, vertical: true)
                    if !details.isEmpty {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.caption2.bold()).foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(!details.isEmpty)
            .accessibilityRemoveTraits(details.isEmpty ? .isButton : [])
            .accessibilityValue(details.isEmpty ? "" : (expanded ? "Expanded" : "Collapsed"))
            if expanded && !details.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(details) { step in
                        StatusRow(item: step)
                    }
                }
                .padding(.leading, 19)
                .overlay(alignment: .leading) {
                    Capsule().fill(WispTheme.accent.opacity(0.35)).frame(width: 2)
                }
                .padding(.leading, 10).padding(.bottom, 4)
            }
        }
    }
}

// MARK: - Status rows (thinking / tools)

struct StatusRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: StatusItem
    @State private var expanded = false

    var body: some View {
        switch item.kind {
        case .thinking(let summary, _):
            Text(summaryText(summary))
                .font(.subheadline)
                .lineLimit(nil)
                .lineSpacing(5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        case .tool(let use, let result, let running):
            let name = use["name"]?.string ?? "tool"
            switch name {
            case "web_search":
                let action = use["input"]
                let results = action?["sources"]?.array ?? result?["content"]?.array?.filter { $0.type == "web_search_result" } ?? []
                let detail = action?["query"]?.string ?? action?["queries"]?.array?.first?.string ?? MessageParser.host(action?["url"]?.string)
                row(icon: "globe", title: running ? "Searching the web" : (action?.type == "open_page" ? "Read page" : "Searched the web"),
                    subtitle: detail, running: running, expandable: !results.isEmpty) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(results.prefix(10).enumerated()), id: \.offset) { _, r in
                            if let u = r["url"]?.string, let url = URL(string: u), ["https", "http"].contains(url.scheme) {
                                Link(destination: url) {
                                    HStack(spacing: 8) {
                                        Favicon(host: url.host() ?? "")
                                        Text(r["title"]?.string ?? u).font(.footnote).lineLimit(1).foregroundStyle(.primary)
                                        Spacer(minLength: 0)
                                        Text(MessageParser.host(u) ?? "").font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                                    }
                                }
                            }
                        }
                    }
                }
            case "calculate":
                let label = use["input"]?["label"]?.string
                let out = result?["content"]?.string
                row(icon: "plus.forwardslash.minus", title: running ? "Calculating" : (label ?? "Calculated"), subtitle: running ? nil : out.map { "= " + shortNumber($0) },
                    running: running, expandable: !running) {
                    Text("\(use["input"]?["expression"]?.string ?? "")\n= \(out ?? "")")
                        .font(.system(.footnote, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                }
            case "create_file":
                Group {
                    if running {
                        HStack(spacing: 12) {
                            ProgressView().controlSize(.small)
                            Text("Writing file…").foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
                        .background(WispTheme.userBubble, in: .rect(cornerRadius: 18))
                    } else {
                        StudyFileButton(input: use["input"] ?? [:])
                    }
                }
                .frame(minHeight: 76)
                .transaction { $0.animation = nil }
            case "read_file":
                row(icon: "doc.text", title: running ? "Reading file" : "Read file", subtitle: use["input"]?["filename"]?.string, running: running, expandable: false) { EmptyView() }
            case ChatHistorySearch.name:
                let sources = result?["_sources"]?.array?.compactMap { $0.string.flatMap(UUID.init(uuidString:)) } ?? []
                let label = running ? "Searching past chats" : sources.isEmpty ? "Searched past chats" : "Used \(sources.count) past chat\(sources.count == 1 ? "" : "s")"
                row(icon: "clock.arrow.circlepath", title: label, subtitle: use["input"]?["query"]?.string,
                    running: running, expandable: !sources.isEmpty) {
                    HistorySources(ids: sources)
                }
            case "search_files":
                row(icon: "doc.text.magnifyingglass", title: running ? "Searching files" : "Searched files", subtitle: use["input"]?["query"]?.string, running: running, expandable: false) { EmptyView() }
            case "read_webpage":
                let u = use["input"]?["url"]?.string
                row(icon: "doc.text.magnifyingglass", title: running ? "Reading page" : "Read page", subtitle: MessageParser.host(u), running: running, expandable: false) { EmptyView() }
            case "find_images":
                let n = (result?["content"]?.string ?? "").components(separatedBy: "\n- ").count - 1
                row(icon: "photo.on.rectangle.angled", title: running ? "Finding images" : (n > 0 ? "Found \(n) images" : "Searched for images"),
                    subtitle: use["input"]?["query"]?.string, running: running, expandable: false) { EmptyView() }
            case "memory":
                MemoryStatusRow(input: use["input"] ?? [:], running: running)
            case "get_current_datetime":
                row(icon: "clock", title: running ? "Checking the time" : "Checked the time", subtitle: nil, running: running, expandable: false) { EmptyView() }
            default:
                row(icon: "wrench.and.screwdriver", title: running ? "Using \(name)" : "Used \(name)", subtitle: nil, running: running, expandable: false) { EmptyView() }
            }
        }
    }

    private func shortNumber(_ s: String) -> String {
        let parts = s.split(separator: ",")
        if parts.count > 1 { return parts.prefix(3).map { shortNumber(String($0)) }.joined(separator: ", ") + (parts.count > 3 ? ", …" : "") }
        guard let d = Double(s.trimmingCharacters(in: .whitespaces)), d.isFinite else { return String(s.prefix(24)) }
        if d == d.rounded(), abs(d) < 1e9 { return String(Int64(d)) }
        return String(format: abs(d) >= 1e6 || abs(d) < 1e-3 ? "%.4g" : "%.4f", d)
            .replacingOccurrences(of: #"(\.\d*?)0+$"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"\.$"#, with: "", options: .regularExpression)
    }

    private func summaryText(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }

    @ViewBuilder
    private func row<C: View>(icon: String?, title: String, subtitle: String?, running: Bool, expandable: Bool, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                guard expandable else { return }
                Haptics.shared.select()
                withAnimation(nil) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    if let icon {
                        Image(systemName: icon).font(.subheadline.weight(.medium)).foregroundStyle(WispTheme.accent)
                            .symbolEffect(.pulse, options: .repeating, isActive: running && !reduceMotion)
                    }
                    Text(title).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.tail).shimmer(running).layoutPriority(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.subheadline.monospacedDigit()).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.tail)
                    }
                    if expandable {
                        Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                    }
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(expandable)
            .accessibilityValue(expandable ? (expanded ? "Expanded" : "Collapsed") : "")
            if expanded && expandable {
                content()
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) { Capsule().fill(Color.secondary.opacity(0.25)).frame(width: 2) }
                    .transition(.opacity.combined(with: .offset(y: -6)))
            }
        }
    }
}

struct Favicon: View {
    let host: String
    var size: CGFloat = 16
    var body: some View {
        AsyncImage(url: URL(string: "https://www.google.com/s2/favicons?domain=\(host)&sz=64")) { img in
            img.resizable().scaledToFit()
        } placeholder: {
            Circle().fill(Color.secondary.opacity(0.2))
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

struct SourcesPill: View {
    let sources: [(title: String, url: URL)]
    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: -5) {
                ForEach(Array(sources.prefix(3).enumerated()), id: \.offset) { _, s in
                    Favicon(host: s.url.host() ?? "", size: 18)
                        .background(Circle().fill(Color(.systemBackground)).padding(-1.5))
                }
            }
            Text("Sources").font(.footnote.weight(.semibold))
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(WispTheme.bubble, in: Capsule())
    }
}

struct SourcesSheet: View {
    let sources: [(title: String, url: URL)]
    var body: some View {
        NavigationStack {
            List(Array(sources.enumerated()), id: \.offset) { i, s in
                Link(destination: s.url) {
                    HStack(spacing: 12) {
                        Favicon(host: s.url.host() ?? "", size: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.title).font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                            Text(s.url.host() ?? "").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Sources")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }
}

struct CopyButton: View {
    let text: String
    @State private var done = false
    var body: some View {
        Button {
            UIPasteboard.general.string = text
            Haptics.shared.success()
            done = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { done = false }
        } label: {
            ActionIcon(done ? "checkmark" : "square.on.square").contentTransition(.symbolEffect(.replace))
        }
        .accessibilityLabel("Copy")
    }
}

struct SpeakButton: View {
    let id: UUID
    let text: String
    @State private var speaker = Speaker.shared
    var body: some View {
        Button { speaker.toggle(id, text: text) } label: {
            Group {
                if speaker.loadingID == id { ProgressView().controlSize(.small) }
                else {
                    ActionIcon(speaker.speakingID == id ? "stop.circle" : "speaker.wave.2")
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.variableColor.iterative, isActive: speaker.speakingID == id)
                }
            }
            .frame(width: 38, height: 38)
        }
        .accessibilityLabel(speaker.speakingID == id ? "Stop reading" : "Read aloud")
    }
}

// MARK: - User message (bubble)

struct UserMessageView: View {
    let message: ChatMessage
    var onEdit: (String) -> Void
    @State private var editing = false
    @State private var draft = ""
    @State private var preview: UIImage?
    @State private var expandedText = false
    @State private var openDoc: CiteTarget?

    var images: [UIImage] {
        message.blocks.filter { $0.type == "image" }.compactMap { $0["source"]?["data"]?.string }.compactMap(ImageCache.image(base64:))
    }
    var docs: [JSONValue] { message.blocks.filter { $0.type == "document" } }

    /// Long messages fold to a few lines with a Show more button, like ChatGPT.
    static func isLong(_ t: String) -> Bool { t.count > 520 || t.split(separator: "\n", omittingEmptySubsequences: false).count > 9 }

    var body: some View {
        let images = self.images
        VStack(alignment: .trailing, spacing: 8) {
            if !images.isEmpty {
                let one = images.count == 1
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(one ? 220 : 104), spacing: 6), count: one ? 1 : min(images.count, 2)), alignment: .trailing, spacing: 6) {
                    ForEach(Array(images.enumerated()), id: \.offset) { _, img in
                        Image(uiImage: img).resizable().scaledToFill()
                            .frame(width: one ? 220 : 104, height: one ? 220 : 104)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .onTapGesture { preview = img }
                    }
                }
            }
            ForEach(Array(docs.enumerated()), id: \.offset) { _, d in
                let isText = d["source"]?["media_type"]?.string == "text/plain"
                FileChip(name: d["title"]?.string ?? "Document", subtitle: isText ? lineLabel(d["source"]?["data"]?.string ?? "") : nil)
                    .contentShape(Rectangle())
                    .onTapGesture { Haptics.shared.tap(); openDoc = CiteTarget(document: d, page: nil, quote: nil) }
            }
            let text = message.readableText
            if !text.isEmpty {
                let long = Self.isLong(text)
                VStack(alignment: .leading, spacing: 4) {
                    Text(text)
                        .font(.body).lineSpacing(3)
                        .lineLimit(long && !expandedText ? 7 : nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .mask {
                            if long && !expandedText {
                                LinearGradient(stops: [.init(color: .black, location: 0.7), .init(color: .black.opacity(0.05), location: 1)], startPoint: .top, endPoint: .bottom)
                            } else { Color.black }
                        }
                    if long {
                        Button {
                            Haptics.shared.tap()
                            // Commit the height in one layout pass. A spring here also
                            // animated other rows as WebKit reported new heights.
                            var transaction = Transaction(animation: nil)
                            transaction.disablesAnimations = true
                            withTransaction(transaction) { expandedText.toggle() }
                        } label: {
                            HStack(spacing: 4) {
                                Text(expandedText ? "Show less" : "Show more")
                                Image(systemName: "chevron.down").rotationEffect(.degrees(expandedText ? 180 : 0))
                            }
                            .font(.subheadline.weight(.semibold))
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                    .foregroundStyle(WispTheme.userText)
                    .padding(.horizontal, 17).padding(.vertical, 12)
                    .background(WispTheme.userBubble, in: .rect(cornerRadius: 23))
                    .overlay { RoundedRectangle(cornerRadius: 23).stroke(WispTheme.accent.opacity(0.14), lineWidth: 0.75) }
                    .contextMenu {
                        Button { UIPasteboard.general.string = text } label: { Label("Copy", systemImage: "doc.on.doc") }
                        Button { draft = text; editing = true } label: { Label("Edit", systemImage: "pencil") }
                        ShareLink(item: text) { Label("Share", systemImage: "square.and.arrow.up") }
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 56)
        .sheet(item: $openDoc) { DocumentViewer(target: $0) }
        .fullScreenCover(item: Binding(get: { preview.map(IdentifiedImage.init) }, set: { preview = $0?.image })) { p in
            ImageViewer(image: p.image)
        }
        .sheet(isPresented: $editing) {
            NavigationStack {
                TextEditor(text: $draft)
                    .scrollContentBackground(.hidden)
                    .padding()
                    .navigationTitle("Edit Message")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editing = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Send") { editing = false; onEdit(draft) }
                                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
    }
}

struct IdentifiedImage: Identifiable { let id = UUID(); let image: UIImage }

struct ImageViewer: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            Image(uiImage: image).resizable().scaledToFit()
                .scaleEffect(scale)
                .gesture(MagnifyGesture().onChanged { scale = max(1, $0.magnification) }.onEnded { _ in withAnimation(.spring) { scale = 1 } })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Button { dismiss() } label: { Image(systemName: "xmark").font(.headline).frame(width: 40, height: 40) }
                .buttonStyle(.glass).padding()
        }
    }
}

struct FileChip: View {
    let name: String
    let subtitle: String?
    var isPDF: Bool { name.lowercased().hasSuffix(".pdf") }
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isPDF ? "doc.richtext.fill" : "doc.text.fill")
                .font(.system(size: 17))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(WispTheme.violet.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.subheadline.weight(.medium)).lineLimit(1)
                Text(subtitle ?? (isPDF ? "PDF" : (name as NSString).pathExtension.uppercased().ifEmpty("File"))).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(8).padding(.trailing, 8)
        .background(WispTheme.bubble, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}


/// "Updated saved memory" like ChatGPT. Tapping it opens the memory manager.
struct MemoryStatusRow: View {
    let input: JSONValue
    let running: Bool
    @State private var show = false
    var title: String {
        switch input["action"]?.string {
        case "delete": running ? "Forgetting" : "Removed from memory"
        case "update": running ? "Updating memory" : "Updated saved memory"
        default: running ? "Saving to memory" : "Saved to memory"
        }
    }
    var body: some View {
        Button {
            Haptics.shared.tap()
            show = true
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "bookmark")
                    .font(.footnote.weight(.semibold))
                    .symbolVariant(running ? .none : .fill)
                    .symbolEffect(.bounce, value: running)
                    .contentTransition(.symbolEffect(.replace))
                Text(title).font(.subheadline.weight(.medium)).shimmer(running)
                Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $show) { MemoryView() }
        .onChange(of: running) { _, r in if !r { Haptics.shared.success() } }
    }
}


/// Action-row icon with a full 38pt hit target (small glyphs were hard to hit and felt unresponsive).
struct ActionIcon: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View {
        Image(systemName: name)
            .font(.system(size: 15.5, weight: .regular))
            .frame(width: 38, height: 38)
            .contentShape(Rectangle())
    }
}

/// Select any part of a reply across paragraphs, like ChatGPT's "Select Text".
struct SelectTextSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            SelectableText(text: text)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Select Text")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                    ToolbarItem(placement: .topBarLeading) {
                        Button { UIPasteboard.general.string = text; Haptics.shared.success(); dismiss() } label: { Text("Copy All") }
                    }
                }
        }
    }
}

private struct SelectableText: UIViewRepresentable {
    let text: String
    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.isEditable = false
        v.isSelectable = true
        v.backgroundColor = .clear
        v.font = .preferredFont(forTextStyle: .body)
        v.adjustsFontForContentSizeCategory = true
        v.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 40, right: 16)
        v.text = text
        return v
    }
    func updateUIView(_ v: UITextView, context: Context) {}
}

private struct HistorySources: View {
    @Environment(ChatStore.self) private var store
    let ids: [UUID]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(ids, id: \.self) { id in
                if let index = store.index(id) {
                    Button {
                        guard store.index(id) != nil else { return }
                        store.select(id)
                    } label: {
                        HStack {
                            Text(store.conversations[index].title).font(.subheadline).lineLimit(2)
                            Spacer()
                            Image(systemName: "arrow.up.right").font(.caption)
                        }
                        .foregroundStyle(WispTheme.accent)
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                } else {
                    Text("Chat deleted").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }
}
