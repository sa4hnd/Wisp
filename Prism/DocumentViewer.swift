import SwiftUI
import PDFKit

/// What a citation pill points at: the n-th document sent in the chat, a page, and the quoted text.
struct CiteTarget: Identifiable {
    let id = UUID()
    let document: JSONValue
    let page: Int?
    let quote: String?

    /// Parses `keystone://cite?doc=0&page=3&q=...` against the chat's documents (in the order they were sent).
    static func from(_ url: URL, in c: Conversation, prefix: [JSONValue] = []) -> CiteTarget? {
        guard url.scheme == "keystone", url.host() == "cite",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func v(_ k: String) -> String? { items.first { $0.name == k }?.value }
        let docs = prefix + c.messages.filter { $0.role == .user }.flatMap { $0.blocks.filter { $0.type == "document" } }
        guard let i = v("doc").flatMap(Int.init), docs.indices.contains(i) else { return nil }
        return CiteTarget(document: docs[i], page: v("page").flatMap(Int.init), quote: v("q")?.removingPercentEncoding)
    }
}

struct DocumentViewer: View {
    let target: CiteTarget
    @Environment(\.dismiss) private var dismiss

    var title: String { target.document["title"]?.string ?? "Document" }
    var isPDF: Bool { target.document["source"]?["media_type"]?.string == "application/pdf" }

    var body: some View {
        NavigationStack {
            Group {
                if isPDF, let b64 = target.document["source"]?["data"]?.string, let d = Data(base64Encoded: b64), let doc = PDFDocument(data: d) {
                    PDFPage(document: doc, page: target.page, quote: target.quote).ignoresSafeArea(edges: .bottom)
                } else {
                    TextDocument(text: target.document["source"]?["data"]?.string ?? "", quote: target.quote)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                if let p = target.page {
                    ToolbarItem(placement: .principal) {
                        VStack(spacing: 1) {
                            Text(title).font(.headline).lineLimit(1)
                            Text("Page \(p)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .onAppear { Haptics.shared.tap() }
    }
}

private struct PDFPage: UIViewRepresentable {
    let document: PDFDocument
    let page: Int?
    let quote: String?
    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.document = document
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.backgroundColor = .systemBackground
        DispatchQueue.main.async {
            if let p = page, let pg = document.page(at: max(0, p - 1)) { v.go(to: pg) }
            if let q = quote?.trimmingCharacters(in: .whitespacesAndNewlines), q.count > 3 {
                let probe = String(q.prefix(60))
                if let sel = document.findString(probe, withOptions: [.caseInsensitive]).first(where: { s in
                    page.map { p in s.pages.contains { document.index(for: $0) == p - 1 } } ?? true
                }) {
                    sel.color = UIColor.systemYellow.withAlphaComponent(0.45)
                    v.highlightedSelections = [sel]
                    v.go(to: sel)
                }
            }
        }
        return v
    }
    func updateUIView(_ v: PDFView, context: Context) {}
}

private struct TextDocument: UIViewRepresentable {
    let text: String
    let quote: String?
    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.isEditable = false
        v.backgroundColor = .clear
        v.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 40, right: 16)
        let a = NSMutableAttributedString(string: text, attributes: [.font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: UIColor.label])
        if let q = quote?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty {
            let r = (text as NSString).range(of: q, options: .caseInsensitive)
            if r.location != NSNotFound {
                a.addAttribute(.backgroundColor, value: UIColor.systemYellow.withAlphaComponent(0.4), range: r)
                DispatchQueue.main.async { v.scrollRangeToVisible(r) }
            }
        }
        v.attributedText = a
        return v
    }
    func updateUIView(_ v: UITextView, context: Context) {}
}
