import SwiftUI
import MarkdownUI
import SwiftMath

// MARK: - LaTeX preprocessing

enum MathPreprocessor {
    static func encode(_ latex: String) -> String {
        Data(latex.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ s: String) -> String {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    static func inline(_ latex: String) -> String { "![math](math://inline/\(encode(latex)))" }
    static func block(_ latex: String) -> String { "\n\n![math](math://block/\(encode(latex)))\n\n" }

    /// Converts $…$, $$…$$, \(…\), \[…\] into image links, leaving code untouched.
    static func process(_ text: String) -> String {
        guard text.contains("$") || text.contains("\\(") || text.contains("\\[") else { return text }
        var segments: [(code: Bool, lines: [Substring])] = []
        var inFence = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let t = line.trimmingCharacters(in: .whitespaces)
            let isFence = t.hasPrefix("```") || t.hasPrefix("~~~")
            let code = inFence || isFence
            if isFence { inFence.toggle() }
            if let last = segments.last, last.code == code { segments[segments.count - 1].lines.append(line) }
            else { segments.append((code, [line])) }
        }
        return segments.map { seg in
            let joined = seg.lines.joined(separator: "\n")
            return seg.code ? joined : transform(joined)
        }.joined(separator: "\n")
    }

    private static func transform(_ s: String) -> String {
        let chars = Array(s)
        var out = ""
        var i = 0
        func find(_ token: String, from: Int) -> Int? {
            let t = Array(token)
            var j = from
            while j <= chars.count - t.count {
                if chars[j] == "\\" && t != ["\\", ")"] && t != ["\\", "]"] { j += 2; continue }
                if Array(chars[j..<j + t.count]) == t { return j }
                j += 1
            }
            return nil
        }
        while i < chars.count {
            let c = chars[i]
            // inline code: copy verbatim
            if c == "`" {
                var ticks = 0
                while i + ticks < chars.count && chars[i + ticks] == "`" { ticks += 1 }
                let fence = String(repeating: "`", count: ticks)
                if let end = find(fence, from: i + ticks) {
                    out += String(chars[i..<end + ticks]); i = end + ticks; continue
                }
                out += fence; i += ticks; continue
            }
            if c == "\\" && i + 1 < chars.count {
                let n = chars[i + 1]
                if n == "[", let end = find("\\]", from: i + 2) {
                    out += block(String(chars[i + 2..<end]).trimmingCharacters(in: .whitespacesAndNewlines)); i = end + 2; continue
                }
                if n == "(", let end = find("\\)", from: i + 2) {
                    out += inline(String(chars[i + 2..<end]).trimmingCharacters(in: .whitespaces)); i = end + 2; continue
                }
                if n == "$" { out += "\\$"; i += 2; continue }
            }
            if c == "$" {
                if i + 1 < chars.count && chars[i + 1] == "$" {
                    if let end = find("$$", from: i + 2) {
                        let latex = String(chars[i + 2..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !latex.isEmpty { out += block(latex); i = end + 2; continue }
                    }
                } else if i + 1 < chars.count, !chars[i + 1].isWhitespace {
                    // find closing $ on same paragraph
                    var j = i + 1
                    var found: Int?
                    while j < chars.count {
                        if chars[j] == "\\" { j += 2; continue }
                        if chars[j] == "\n" && j + 1 < chars.count && chars[j + 1] == "\n" { break }
                        if chars[j] == "$" {
                            let prevOK = !chars[j - 1].isWhitespace
                            let nextOK = j + 1 >= chars.count || !chars[j + 1].isNumber
                            if prevOK && nextOK { found = j }
                            break
                        }
                        j += 1
                    }
                    if let end = found {
                        let latex = String(chars[i + 1..<end])
                        // avoid currency like "$5 and $10"
                        if !latex.isEmpty {
                            out += inline(latex); i = end + 1; continue
                        }
                    }
                }
            }
            out.append(c); i += 1
        }
        return out
    }
}

// MARK: - Math rendering

enum MathRenderer {
    static let cache = NSCache<NSString, UIImage>()

    static func render(_ latex: String, display: Bool, size: CGFloat) -> UIImage? {
        let key = "\(display)|\(size)|\(latex)" as NSString
        if let c = cache.object(forKey: key) { return c }
        let latex = normalize(latex)
        var m = MathImage(latex: latex, fontSize: size, textColor: .black, labelMode: display ? .display : .text, textAlignment: .left)
        m.font = .latinModernFont
        let (err, img, info) = m.asImage()
        guard err == nil, var image = img, image.size.width > 0 else { return nil }
        if let info, !display { image = image.withBaselineOffset(fromBottom: max(0, info.descent)) }
        image = image.withRenderingMode(.alwaysTemplate)
        cache.setObject(image, forKey: key)
        return image
    }

    /// Rewrite LaTeX that SwiftMath doesn't support into equivalents it does.
    static func normalize(_ s: String) -> String {
        var t = s
        for (a, b) in [("\\dfrac", "\\frac"), ("\\tfrac", "\\frac"), ("\\cfrac", "\\frac"), ("\\displaystyle", ""), ("\\textstyle", ""),
                       ("\\text{", "\\mathrm{"), ("\\textrm{", "\\mathrm{"), ("\\textbf{", "\\mathbf{"), ("\\operatorname{", "\\mathrm{"),
                       ("\\mathrm{ ", "\\mathrm{"), ("\\dots", "\\ldots"), ("\\tag{", "\\mathrm{("), ("\\leqslant", "\\leq"), ("\\geqslant", "\\geq"),
                       ("\\left.", ""), ("\\right.", ""), ("\\!", ""), ("\\displaylines", "")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        // \boxed{x} -> x ; \,\; spacing in \mathrm keeps working
        while let r = t.range(of: "\\boxed{") {
            t.replaceSubrange(r, with: "{")
        }
        // Preserve the command slash and use explicit spaces inside upright units.
        if let pattern = try? NSRegularExpression(pattern: #"\\mathrm\{([^{}]*)\}"#) {
            let matches = pattern.matches(in: t, range: NSRange(t.startIndex..., in: t))
            for match in matches.reversed() {
                guard let range = Range(match.range(at: 1), in: t) else { continue }
                let units = t[range].replacingOccurrences(of: " ", with: "\\,")
                t.replaceSubrange(range, with: units)
            }
        }
        return t
    }

    static func fallback(_ latex: String, size: CGFloat) -> UIImage {
        let font = UIFont.monospacedSystemFont(ofSize: size * 0.85, weight: .regular)
        let s = NSAttributedString(string: latex, attributes: [.font: font, .foregroundColor: UIColor.black])
        let r = UIGraphicsImageRenderer(size: CGSize(width: min(8192, max(1, s.size().width)), height: min(1024, max(1, s.size().height))))
        return r.image { _ in s.draw(at: .zero) }.withRenderingMode(.alwaysTemplate)
    }
}

/// Synchronous inline images (math and citation pills) so streaming text never flashes without them.
enum InlineImages {
    @MainActor static func install() {
        InlineImageSync.resolve = { url in
            guard url.scheme == "math" else { return nil }
            let latex = MathPreprocessor.decode(url.lastPathComponent)
            let img = MathRenderer.render(latex, display: false, size: 22) ?? MathRenderer.fallback(latex, size: 17)
            return Image(uiImage: img).renderingMode(.template)
        }
    }
}

struct MathInlineImageProvider: InlineImageProvider {
    func image(with url: URL, label: String) async throws -> Image {
        if url.scheme == "cite" { return Image(uiImage: CitePill.image(url.host() ?? "source")).renderingMode(.template) }
        guard url.scheme == "math" else { throw URLError(.unsupportedURL) }
        let latex = MathPreprocessor.decode(url.lastPathComponent)
        let img = MathRenderer.render(latex, display: false, size: 22) ?? MathRenderer.fallback(latex, size: 17)
        return Image(uiImage: img).renderingMode(.template)
    }
}

struct MathImageProvider: ImageProvider {
    func makeImage(url: URL?) -> some View {
        if let url, url.scheme == "math" {
            let latex = MathPreprocessor.decode(url.lastPathComponent)
            let display = url.host == "block"
            MathBlockView(latex: latex, display: display)
        } else {
            WebImage(url: url)
        }
    }
}

struct MathBlockView: View {
    let latex: String
    let display: Bool
    @ScaledMetric(relativeTo: .body) private var equationSize: CGFloat = 23
    @ScaledMetric(relativeTo: .body) private var equationInset: CGFloat = 16
    var body: some View {
        if let img = MathRenderer.render(latex, display: display, size: display ? equationSize : 22) {
            ScrollView(.horizontal, showsIndicators: false) {
                Image(uiImage: img).renderingMode(.template)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 2)
                    .padding(.vertical, display ? equationInset : 0)
                    .frame(maxWidth: .infinity, alignment: display ? .center : .leading)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .defaultScrollAnchor(display ? .center : .leading, for: .alignment)
            .accessibilityLabel(latex)
        } else {
            Text(latex).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Inline source pill

enum CitePill {
    static let cache = NSCache<NSString, UIImage>()
    static func image(_ host: String) -> UIImage {
        var name = host.components(separatedBy: ".").dropLast().last ?? host
        if name.count > 18 { name = String(name.prefix(17)) + "…" }
        if let c = cache.object(forKey: name as NSString) { return c }
        let font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        let str = NSAttributedString(string: name, attributes: [.font: font, .foregroundColor: UIColor.black.withAlphaComponent(0.75)])
        let ts = str.size()
        let h: CGFloat = 19, pad: CGFloat = 8
        let size = CGSize(width: ceil(ts.width) + pad * 2, height: h)
        let img = UIGraphicsImageRenderer(size: size).image { _ in
            UIColor.black.withAlphaComponent(0.13).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: h / 2).fill()
            str.draw(at: CGPoint(x: pad, y: (h - ts.height) / 2))
        }
        let out = img.withBaselineOffset(fromBottom: 4.5).withRenderingMode(.alwaysTemplate)
        cache.setObject(out, forKey: name as NSString)
        return out
    }
}

// MARK: - Markdown view

struct RichText: View, Equatable {
    let text: String
    @ScaledMetric(relativeTo: .body) private var bodySize = 17.0
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.text == rhs.text }
    var body: some View {
        Markdown(MathPreprocessor.process(text))
            .markdownTheme(.prism)
            .markdownTextStyle { FontSize(bodySize) }
            .markdownImageProvider(MathImageProvider())
            .markdownInlineImageProvider(MathInlineImageProvider())
    }
}

extension Theme {
    @MainActor static let prism = Theme()
        .text { ForegroundColor(.primary) }
        // Inline code doubles as the citation pill ([`source`](url)): small, grey, tappable.
        .code {
            FontFamilyVariant(.monospaced)
            FontSize(.em(0.86))
            FontWeight(.medium)
            ForegroundColor(WispTheme.accent)
            BackgroundColor(WispTheme.accent.opacity(0.10))
        }
        .strong { FontWeight(.semibold) }
        .link { ForegroundColor(WispTheme.accent) }
        .heading1 { c in
            c.label.relativeLineSpacing(.em(0.16)).markdownMargin(top: 24, bottom: 14).markdownTextStyle { FontWeight(.semibold); FontSize(.em(1.38)) }
        }
        .heading2 { c in
            c.label.relativeLineSpacing(.em(0.16)).markdownMargin(top: 22, bottom: 12).markdownTextStyle { FontWeight(.semibold); FontSize(.em(1.29)) }
        }
        .heading3 { c in
            c.label.relativeLineSpacing(.em(0.16)).markdownMargin(top: 18, bottom: 10).markdownTextStyle { FontWeight(.semibold); FontSize(.em(1.18)) }
        }
        .paragraph { c in
            c.label.fixedSize(horizontal: false, vertical: true)
                .relativeLineSpacing(.em(0.24))
                .markdownMargin(top: .em(0), bottom: .em(1))
        }
        .listItem { c in c.label.markdownMargin(top: .em(0.49), bottom: .em(0.14)) }
        .blockquote { c in
            HStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 2).fill(WispTheme.accent.opacity(0.6)).frame(width: 3)
                c.label.markdownTextStyle { ForegroundColor(.secondary) }.padding(.leading, 12)
            }
            .fixedSize(horizontal: false, vertical: true)
            .markdownMargin(top: 0, bottom: 12)
        }
        .codeBlock { c in CodeBlockView(configuration: c) }
        .table { c in
            ScrollView(.horizontal, showsIndicators: false) {
                c.label
                    .markdownTableBorderStyle(.init(color: WispTheme.hairline))
                    .markdownTableBackgroundStyle(.alternatingRows(Color.clear, WispTheme.bubble))
            }
            .defaultScrollAnchor(.leading)
            .markdownMargin(top: 0, bottom: 14)
        }
        .tableCell { c in
            c.label
                .markdownTextStyle { if c.row == 0 { FontWeight(.semibold) }; FontSize(.em(0.92)) }
                .padding(.vertical, 7).padding(.horizontal, 11)
        }
        .thematicBreak {
            Divider().markdownMargin(top: 16, bottom: 16)
        }
}

struct CodeBlockView: View {
    let configuration: CodeBlockConfiguration
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(configuration.language?.ifEmpty("Code") ?? "Code")
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = configuration.content
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation { copied = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { withAnimation { copied = false } }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.medium))
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Color.secondary.opacity(0.08))

            ScrollView(.horizontal, showsIndicators: false) {
                configuration.label
                    .fixedSize(horizontal: false, vertical: true)
                    .relativeLineSpacing(.em(0.25))
                    .markdownTextStyle { FontFamilyVariant(.monospaced); FontSize(.em(0.82)) }
                    .padding(14)
            }
            .defaultScrollAnchor(.leading)
        }
        .background(WispTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.secondary.opacity(0.15)))
        .markdownMargin(top: 2, bottom: 14)
    }
}


struct WebImage: View {
    let url: URL?
    var body: some View {
        if let url { ImageStrip(urls: [url]).padding(.vertical, 4) }
    }
}
