import SwiftUI
import WebKit

/// A portable transcript. Never serialize raw provider blocks, embedded files,
/// tool responses, saved memories, or private model state into a shared file.
struct ChatTranscript: Encodable {
    struct Turn: Encodable {
        let role: Role
        let createdAt: Date
        let text: String

        init(_ message: ChatMessage) {
            role = message.role
            createdAt = message.createdAt
            var labels = [String]()
            var sources = [String]()
            for block in message.blocks {
                switch block.type {
                case "image": labels.append("[Image]")
                case "document": labels.append("[Attachment: \(block["title"]?.string ?? "Document")]")
                case "tool_use" where block["name"]?.string == "create_file":
                    if let name = block["input"]?["filename"]?.string { labels.append("[File: \(name)]") }
                case "text":
                    for citation in block["_citations"]?.array ?? [] {
                        var source: String
                        if let url = citation["url"]?.string,
                           let scheme = URL(string: url)?.scheme?.lowercased(), ["http", "https"].contains(scheme) {
                            source = url
                        } else if let title = citation["document_title"]?.string {
                            source = title
                            if let page = citation["start_page_number"]?.number { source += ", p. \(page.formatted())" }
                        } else { continue }
                        if !sources.contains(source) { sources.append(source) }
                    }
                default: break
                }
            }
            var parts = [message.readableText]
            if !labels.isEmpty { parts.append(labels.joined(separator: "\n")) }
            if !sources.isEmpty { parts.append("Sources\n" + sources.map { "- " + $0 }.joined(separator: "\n")) }
            text = parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
    }

    let title: String
    let updatedAt: Date
    let messages: [Turn]

    init(_ chat: Conversation) {
        title = chat.title
        updatedAt = chat.updatedAt
        messages = chat.messages.map(Turn.init).filter { !$0.text.isEmpty }
    }

    func render(markdown: Bool) -> String {
        var sections = [(markdown ? "# " : "") + title]
        for turn in messages {
            let speaker = turn.role == .user ? "You" : "Wisp"
            sections.append((markdown ? "## " : "") + speaker + "\n\n" + turn.text)
        }
        return sections.joined(separator: "\n\n") + "\n"
    }

    private var filename: String {
        let invalid = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:"))
        let clean = title.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".-")))
        var name = ""
        for character in clean.prefix(80) {
            guard name.utf8.count + character.utf8.count <= 180 else { break }
            name.append(character)
        }
        return name.isEmpty ? "Wisp Chat" : name
    }

    enum Format: String, CaseIterable {
        case pdf, docx, md, txt, json
        var label: String {
            switch self {
            case .pdf: "PDF"
            case .docx: "Word (.docx)"
            case .md: "Markdown (.md)"
            case .txt: "Plain Text (.txt)"
            case .json: "JSON Transcript"
            }
        }
    }

    @concurrent
    static func export(_ chat: Conversation, as format: Format) async throws -> URL {
        let transcript = ChatTranscript(chat)
        let data: Data
        switch format {
        case .pdf:
            guard let pdf = await ChatExporter.pdf(transcript) else { throw CocoaError(.fileWriteUnknown) }
            data = pdf
        case .docx: data = WordDocument.render(transcript.render(markdown: true))
        case .md: data = Data(transcript.render(markdown: true).utf8)
        case .txt: data = Data(transcript.render(markdown: false).utf8)
        case .json:
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            data = try encoder.encode(transcript)
        }
        try Task.checkCancellation()
        return try StudyFiles.write(data, named: transcript.filename + "." + format.rawValue)
    }
}

@MainActor @Observable
private final class ChatExportState {
    var preparing = false
    var file: IdentifiedURL?
    var failed = false

    func start(_ chat: Conversation, format: ChatTranscript.Format) {
        guard !preparing, file == nil else { return }
        preparing = true
        Haptics.shared.tap()
        Task {
            defer { preparing = false }
            do {
                file = IdentifiedURL(url: try await ChatTranscript.export(chat, as: format))
                Haptics.shared.success()
            } catch {
                failed = true
                Haptics.shared.error()
            }
        }
    }
}

/// Present from the root so closing a title menu or a sidebar row never
/// dismisses the share sheet or destroys its file while it is being prepared.
struct ChatExportPresenter: ViewModifier {
    @State private var state = ChatExportState()

    func body(content: Content) -> some View {
        @Bindable var state = state
        content.environment(state)
            .overlay(alignment: .top) {
                if state.preparing { Toast(text: "Preparing export…", icon: nil, loading: true) }
            }
            .sheet(item: $state.file) { item in
                ShareSheet(items: [item.url])
                    .presentationDetents([.medium, .large])
                    .onDisappear { try? FileManager.default.removeItem(at: item.url.deletingLastPathComponent()) }
            }
            .alert("Couldn’t export this chat", isPresented: $state.failed) {
                Button("OK", role: .cancel) {}
            } message: { Text("Check the available storage or try another format.") }
    }
}

struct ChatExportMenu: View {
    let chat: Conversation
    @Environment(ChatExportState.self) private var state
    @Environment(ChatStore.self) private var store

    var body: some View {
        Menu {
            ForEach(ChatTranscript.Format.allCases, id: \.self) { format in
                Button(format.label) { state.start(chat, format: format) }
            }
        } label: { Label("Export Chat", systemImage: "square.and.arrow.down") }
        .disabled(state.preparing || store.isStreaming(chat.id))
    }
}

@MainActor
enum ChatExporter {
    static func pdf(_ transcript: ChatTranscript) async -> Data? {
        await PDFJob(html: html(transcript)).run()
    }

    static func document(_ text: String) async -> Data? {
        await PDFJob(html: layout(markdown(text))).run()
    }

    static func html(_ c: ChatTranscript) -> String {
        var body = "<h1>\(esc(c.title))</h1><p class=meta>Wisp · \(c.updatedAt.formatted(date: .long, time: .omitted))</p>"
        for m in c.messages {
            let t = m.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { continue }
            if m.role == .user { body += "<div class=q>\(esc(t).replacingOccurrences(of: "\n", with: "<br>"))</div>" }
            else { body += "<div class=a>\(markdown(t))</div>" }
        }
        return layout(body)
    }

    // loadHTMLString cannot reliably read relative file URLs in a sandbox.
    // Embed only the trusted bundled renderer and its fonts, once per process.
    private static let mathAssets: String = {
        let root = WidgetShell.directory.appendingPathComponent("katex")
        func asset(_ name: String) -> String {
            (try? String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)) ?? ""
        }
        var css = asset("katex.min.css")
        let fonts = root.appendingPathComponent("fonts")
        for name in (try? FileManager.default.contentsOfDirectory(atPath: fonts.path)) ?? [] where name.hasSuffix(".woff2") {
            if let bytes = try? Data(contentsOf: fonts.appendingPathComponent(name)) {
                css = css.replacingOccurrences(of: "url(fonts/\(name))", with: "url(data:font/woff2;base64,\(bytes.base64EncodedString()))")
            }
        }
        return "<style>\(css)</style><script>\(asset("katex.min.js"))</script><script>\(asset("auto-render.min.js"))</script>"
    }()

    private static func layout(_ body: String) -> String {
        return """
        <!doctype html><html><head><meta charset=utf-8>
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; font-src data:">
        \(mathAssets)
        <style>
        @page{margin:22mm 18mm}body{font:11.5pt/1.55 -apple-system,system-ui;color:#111;margin:0}
        h1{font-size:22pt;margin:0 0 2pt;letter-spacing:-.01em}.meta{color:#888;font-size:9.5pt;margin:0 0 18pt}
        h2{font-size:15pt;margin:16pt 0 6pt}h3{font-size:12.5pt;margin:12pt 0 4pt}p{margin:0 0 8pt}
        .q{background:#eef3ff;color:#0b2d7a;border-radius:12pt;padding:8pt 12pt;margin:18pt 0 10pt;font-weight:500;break-inside:avoid}
        .a{margin-bottom:6pt}ul,ol{margin:0 0 8pt;padding-left:18pt}li{margin:2pt 0}
        table{border-collapse:collapse;margin:6pt 0 10pt;font-size:10.5pt}td,th{border:1px solid #ddd;padding:4pt 7pt;text-align:left}th{background:#f5f5f5}
        code{font:10pt ui-monospace,Menlo;background:#f3f3f3;padding:1pt 4pt;border-radius:4pt}pre{background:#f6f6f6;padding:9pt;border-radius:8pt;white-space:pre-wrap;font:9.5pt ui-monospace,Menlo}
        .iv{color:#888;font-style:italic;border:1px dashed #ccc;border-radius:8pt;padding:6pt 10pt;margin:6pt 0}
        body{overflow-wrap:anywhere}h1,h2,h3{break-after:avoid}tr,.katex-display{break-inside:avoid}
        table{width:100%;table-layout:fixed}.katex-display{margin:8pt 0}
        </style></head><body>\(body)
        <script>renderMathInElement(document.body,{delimiters:[{left:'$$',right:'$$',display:true},{left:'\\\\[',right:'\\\\]',display:true},{left:'\\\\(',right:'\\\\)',display:false},{left:'$',right:'$',display:false}],throwOnError:false});</script>
        </body></html>
        """
    }

    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func inline(_ s: String) -> String {
        var t = esc(s)
        t = t.replacingOccurrences(of: #"!\[[^\]]*\]\([^)]*\)"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\[`[^`]*`\]\([^)]*\)"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\*\*(.+?)\*\*"#, with: "<b>$1</b>", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])"#, with: "<i>$1</i>", options: .regularExpression)
        t = t.replacingOccurrences(of: #"`([^`]+)`"#, with: "<code>$1</code>", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\[([^\]]+)\]\((https?://[^)]+)\)"#, with: "<a href=\"$2\">$1</a>", options: .regularExpression)
        return t
    }

    /// Small Markdown → HTML converter for exported notes.
    static func markdown(_ text: String) -> String {
        var out = "", para: [String] = [], list: (ordered: Bool, items: [String])?, table: [[String]] = []
        var inCode = false, code = "", inUI = false
        func flushPara() { if !para.isEmpty { out += "<p>" + para.map(inline).joined(separator: " ") + "</p>"; para = [] } }
        func flushList() { if let l = list { out += (l.ordered ? "<ol>" : "<ul>") + l.items.map { "<li>\(inline($0))</li>" }.joined() + (l.ordered ? "</ol>" : "</ul>"); list = nil } }
        func flushTable() {
            guard !table.isEmpty else { return }
            out += "<table>" + table.enumerated().map { i, r in "<tr>" + r.map { i == 0 ? "<th>\(inline($0))</th>" : "<td>\(inline($0))</td>" }.joined() + "</tr>" }.joined() + "</table>"
            table = []
        }
        func flushAll() { flushPara(); flushList(); flushTable() }
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if inUI { if line.hasPrefix("```") { inUI = false; out += "<div class=iv>Interactive view (open the chat in Wisp)</div>" }; continue }
            if inCode { if line.hasPrefix("```") { out += "<pre>\(esc(code))</pre>"; code = ""; inCode = false } else { code += raw + "\n" }; continue }
            if line.hasPrefix("```openui") || line.hasPrefix("```ui") { flushAll(); inUI = true; continue }
            if line.hasPrefix("```") { flushAll(); inCode = true; continue }
            if line.isEmpty { flushAll(); continue }
            if line.hasPrefix("|") {
                flushPara(); flushList()
                let cells = line.trimmingCharacters(in: CharacterSet(charactersIn: "|")).components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                if !cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) { table.append(cells) }
                continue
            }
            flushTable()
            if let r = line.range(of: #"^#{1,6} "#, options: .regularExpression) {
                flushAll()
                let level = min(3, line[r].filter { $0 == "#" }.count)
                out += "<h\(level)>\(inline(String(line[r.upperBound...])))</h\(level)>"
                continue
            }
            if let r = line.range(of: #"^([-*•]|\d+[.)]) "#, options: .regularExpression) {
                flushPara()
                let ordered = line[r].first?.isNumber == true
                if list == nil || list!.ordered != ordered { flushList(); list = (ordered, []) }
                list!.items.append(String(line[r.upperBound...]))
                continue
            }
            flushList()
            para.append(line)
        }
        flushAll()
        if inCode { out += "<pre>\(esc(code))</pre>" }
        return out
    }
}

@MainActor
private final class PaperRenderer: UIPrintPageRenderer {
    override var paperRect: CGRect { CGRect(x: 0, y: 0, width: 595.2, height: 841.8) }
    override var printableRect: CGRect { paperRect.insetBy(dx: 48, dy: 54) }
}

@MainActor
private final class PDFJob: NSObject, WKNavigationDelegate {
    private let html: String
    private var web: WKWebView?
    private var cont: CheckedContinuation<Data?, Never>?
    private var timeout: Task<Void, Never>?
    init(html: String) { self.html = html }

    func run() async -> Data? {
        await withCheckedContinuation { c in
            cont = c
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 595, height: 842), configuration: config)
            w.navigationDelegate = self
            web = w
            timeout = Task { [self] in
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                finish(nil)
            }
            w.loadHTMLString(html, baseURL: nil)
        }
    }

    private func finish(_ data: Data?) {
        timeout?.cancel()
        timeout = nil
        web?.navigationDelegate = nil
        web = nil
        cont?.resume(returning: data)
        cont = nil
    }

    func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor [self] in
            _ = try? await w.callAsyncJavaScript("await document.fonts.ready; return true", arguments: [:], in: nil, contentWorld: .page)
            guard web === w else { return }
            let renderer = PaperRenderer()
            renderer.addPrintFormatter(w.viewPrintFormatter(), startingAtPageAt: 0)
            let count = renderer.numberOfPages
            guard count > 0 else { finish(nil); return }
            renderer.prepare(forDrawingPages: NSRange(location: 0, length: count))
            let data = UIGraphicsPDFRenderer(bounds: renderer.paperRect).pdfData { context in
                for page in 0..<count {
                    context.beginPage()
                    renderer.drawPage(at: page, in: renderer.paperRect)
                }
            }
            finish(PDFDocument(data: data)?.pageCount == count ? data : nil)
        }
    }

    func webView(_ w: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(nil) }
    func webView(_ w: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(nil) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(nil) }
}

/// UIKit share sheet for a file URL.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

import PDFKit
import CryptoKit

enum StudyFiles {
    static let tools: [JSONValue] = [
        ["name":"read_file","description":"Read an attached document by exact filename, starting at a 1-based page and optional 0-based character offset. Follow the continuation to read more.",
         "input_schema":["type":"object","properties":["filename":["type":"string"],"page":["type":"integer","minimum":1],"offset":["type":"integer","minimum":0]],"required":["filename"]]],
        ["name":"search_files","description":"Search attached text, PDFs and space files by phrase or keywords. Full phrases rank first, then passages matching several terms. Returns matching passages with source names and PDF page numbers. Use for precise citations.",
         "input_schema":["type":"object","properties":["query":["type":"string"]],"required":["query"]]],
        ["name":"create_file","description":"Create a downloadable file. For PDF use .pdf and Markdown with a title, headings, tables and LaTeX equations. For editable Word documents use .docx and Markdown with headings, lists, bold, tables and plain Unicode math. Also supports .md, .txt and .csv. Supply the complete content as text, never base64, HTML, OpenUI or a link. Each call displays a file card.",
         "input_schema":["type":"object","properties":["filename":["type":"string"],"content":["type":"string"]],"required":["filename","content"]]]
    ]

    static func filename(_ input: JSONValue) -> String? {
        guard let name = input["filename"]?.string, !name.hasPrefix("."), name.count < 120,
              !name.contains("/"), !name.contains("\\"), !name.contains("\0"),
              name.utf8.count <= 240, name.rangeOfCharacter(from: .controlCharacters) == nil,
              ["txt","md","csv","pdf","docx"].contains((name as NSString).pathExtension.lowercased()),
              let text = input["content"]?.string, text.utf8.count <= 2_000_000, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return name
    }

    static func write(_ data: Data, named name: String) throws -> URL {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            return url
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
    }

    @concurrent
    static func prepare(name: String, content: String) async throws -> URL {
        let bytes: Data
        switch (name as NSString).pathExtension.lowercased() {
        case "pdf":
            guard let pdf = await ChatExporter.document(content) else { throw CocoaError(.fileWriteUnknown) }
            bytes = pdf
        case "docx": bytes = WordDocument.render(content)
        default: bytes = Data(content.utf8)
        }
        try Task.checkCancellation()
        return try write(bytes, named: name)
    }

    private static let cache: NSCache<NSData, NSArray> = {
        let cache = NSCache<NSData, NSArray>()
        cache.totalCostLimit = 24 * 1024 * 1024
        cache.countLimit = 16
        return cache
    }()

    private static func pages(_ doc: JSONValue) -> [String] {
        guard doc.type == "document", let raw = doc["source"]?["data"]?.string else { return [] }
        guard doc["source"]?.type == "base64" else { return [raw] }
        let key = Data(SHA256.hash(data: Data(raw.utf8))) as NSData
        if let hit = cache.object(forKey: key) as? [String] { return hit }
        guard let data = Data(base64Encoded: raw), let pdf = PDFDocument(data: data), !pdf.isLocked else { return [] }
        let text = (0..<pdf.pageCount).map { pdf.page(at: $0)?.string ?? "" }
        cache.setObject(text as NSArray, forKey: key, cost: text.reduce(0) { $0 + $1.utf8.count })
        return text
    }

    static func read(_ docs: [JSONValue], input: JSONValue) async -> String {
        guard let name = input["filename"]?.string, let doc = docs.first(where: { $0["title"]?.string == name }) else {
            return "Available files: " + docs.compactMap { $0["title"]?.string }.joined(separator: ", ")
        }
        let text = pages(doc)
        let page = input["page"]?.number ?? 1
        guard page >= 1, page <= Double(text.count) else { return "Page unavailable. Readable pages: \(text.count)" }
        let start = Int(page) - 1
        let offset = input["offset"]?.number ?? 0
        guard offset >= 0, offset <= Double(text[start].count), let skip = Int(exactly: offset) else { return "Invalid character offset." }
        var remaining = 24_000
        var output = ""
        for i in start..<min(start + 4, text.count) {
            let initial = i == start ? skip : 0
            let page = text[i].dropFirst(initial)
            let part = page.prefix(remaining)
            output += "[\(name), page \(i+1) of \(text.count)] "
            output += text[i].isEmpty ? "No text layer. Inspect the original attachment." : String(part)
            output += "\n"
            remaining -= part.count
            if part.endIndex != page.endIndex {
                return output + "[Continue read_file at page \(i+1), offset \(initial + part.count)]"
            }
            if remaining == 0 || i == start + 3 {
                if i + 1 < text.count { output += "[Continue read_file at page \(i+2), offset 0]" }
                break
            }
        }
        return output
    }

    private struct Hit {
        let score: Int
        let passage: String
    }

    static func search(_ docs: [JSONValue], query: String) async -> String {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return "Enter a search phrase." }
        return await Task.detached(priority: .userInitiated) {
            let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
            let terms = Set(q.lowercased().split { !$0.isLetter && !$0.isNumber }.prefix(24).map(String.init))
            var hits: [Hit] = []
            for doc in docs where doc.type == "document" {
                let title = doc["title"]?.string ?? "Attachment"
                let document = pages(doc)
                for (i, text) in document.enumerated() {
                    // Overlap keeps phrases across a boundary searchable, including in single-page text files.
                    var chunkOffset = 0
                    var start = text.startIndex
                    var lastExact: String.Index?
                    while start < text.endIndex {
                        let end = text.index(start, offsetBy: 1100, limitedBy: text.endIndex) ?? text.endIndex
                        let chunk = text[start..<end]
                        let exact = chunk.range(of: q, options: options)?.lowerBound
                        let score = terms.reduce(0) { $0 + (chunk.range(of: $1, options: options) == nil ? 0 : 1) }
                        if (exact != nil || score > 0) && (exact == nil || exact != lastExact) {
                            let rank = score + (exact == nil ? 0 : 100)
                            let at = hits.firstIndex { $0.score < rank } ?? hits.count
                            if at < 10 {
                                hits.insert(Hit(score: rank, passage: "[\(title), page \(i+1) of \(document.count), offset \(chunkOffset)] \(chunk)"), at: at)
                                if hits.count > 10 { hits.removeLast() }
                            }
                            lastExact = exact
                        }
                        guard end != text.endIndex else { break }
                        start = text.index(end, offsetBy: -200)
                        chunkOffset += 900
                    }
                }
            }
            return hits.isEmpty ? "No matching text. Scanned pages may not contain searchable text." : hits.map(\.passage).joined(separator: "\n\n")
        }.value
    }
}

struct StudyFileButton: View {
    let input: JSONValue
    @State private var file: IdentifiedURL?
    @State private var failed = false
    @State private var preparing = false
    @State private var job: Task<Void, Never>?
    var body: some View {
        if let name = StudyFiles.filename(input), let content = input["content"]?.string {
            let ext = (name as NSString).pathExtension.lowercased()
            let kind = ext == "pdf" ? "PDF" : ext == "docx" ? "Word document" : ext.uppercased()
            Button {
                preparing = true
                job = Task {
                    defer { preparing = false }
                    do {
                        let url = try await StudyFiles.prepare(name: name, content: content)
                        if Task.isCancelled { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()); return }
                        file = IdentifiedURL(url: url)
                    } catch {
                        if !Task.isCancelled { failed = true }
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: ext == "pdf" ? "doc.richtext" : "doc.text").font(.title2).foregroundStyle(WispTheme.accent)
                    VStack(alignment: .leading) {
                        Text(name).font(.headline).lineLimit(2)
                        Text(preparing ? "Preparing \(kind)…" : "\(kind) · Save or share").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if preparing { ProgressView() } else { Image(systemName: "square.and.arrow.up") }
                }.padding(16).background(WispTheme.userBubble, in: RoundedRectangle(cornerRadius: 18))
            }.buttonStyle(.plain)
            .disabled(preparing)
            .onDisappear { job?.cancel() }
            .sheet(item: $file) { item in
                ShareSheet(items: [item.url]).onDisappear { try? FileManager.default.removeItem(at: item.url.deletingLastPathComponent()) }
            }
            .alert("Couldn’t prepare this file.", isPresented: $failed) { Button("OK") {} }
        }
    }
}
