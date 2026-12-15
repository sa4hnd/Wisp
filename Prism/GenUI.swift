import SwiftUI
import WebKit
import JavaScriptCore

enum GenUIPrompt {
    static let text: String = {
        guard let catalog = try? String(contentsOf: WidgetShell.directory.appending(path: "catalog.txt"), encoding: .utf8) else { return "" }
        return """
        Compose a single flowing answer. Alternate ordinary Markdown and small inline OpenUI Lang programs wherever visual structure helps the reader. A visual can be a single row, a figure or a local interaction. Put each visual exactly where it explains something, then continue in prose. Never announce an "interactive view" or add generic reset, expand, open or follow-up controls. Avoid duplicating the visual in prose. Keep the key conclusion and equations readable in Markdown.
        Design the response from the user's intent and actual data. You have no preset layouts or required components. Compose any combination of the available primitives, custom SVG geometry, local state, expressions and actions. Invent a purpose-built interaction when manipulating something helps understanding. Use static visuals or just prose whenever that works better. Never invent facts or user state. Use concise labels and keep important details readable.
        When the user wants an animation, a moving diagram or a live simulation, use Motion(scene,[...]) with an Svg scene and Flow or Animate tracks. This plays locally with its own pause button. Keep Motion inside Col or Card and the tracks outside Svg. Use meaningful motion, such as multiple flowing streaks along curved paths inside a fluid, with speed and path linked to slider values. Use translucent hex colors for trails. Keep tracks clear of labels. Use up to 12 tracks and avoid unnecessary controls. Base readouts on the actual equations and distinguish illustrative motion from a numerical simulation. Use a static Svg for still diagrams.
        For diagrams, draw the essential geometry first. Put a real shape directly in a short Svg declaration, referencing named layers for later details. Define each layer immediately after its parent, using short lines. Prefer a 360 by 240 viewBox when it suits the subject. Add labels and controls after the drawing. Avoid long chains of dependencies. Use ordinary Markdown for surrounding text and standalone equations.
        Use one or more independent programs each fenced by a line containing ```openui and a closing line containing ```. Outside these fences use normal Markdown. Inside each fence, start with root = Col([...]) and follow the catalog. One assignment per line. Put state and the visible structure first. Every program has its own scope. Use small named parts, including named shapes for complex SVGs. A Card is optional for related groups. Do not nest cards. Use the dark theme colors. Avoid viewport units and wide layouts. Allow titles and captions to wrap at 320pt, with a readable SVG viewBox. Use @Set for local changes and @ToAssistant only for an intentional follow-up. Never emit executable code, remote resources or raw HTML inside programs.
        \(catalog)
        """
    }()
}

// MARK: - Calculator tool (JavaScriptCore)

enum Calculator {
    // Only numeric literals, operators and named math functions may reach JavaScriptCore.
    // No statements, arbitrary identifiers, property traversal or unbounded loops.
    private static let tokens = try! NSRegularExpression(
        pattern: #"\s+|(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?|(?:Math\.)?(?:PI|E|LN2|LN10|LOG2E|LOG10E|SQRT1_2|SQRT2|deg)\b|(?:Math\.)?(?:abs|acos|acosh|asin|asinh|atan2?|atanh|cbrt|ceil|cosh?|exp|expm1|floor|hypot|log10|log2|log1p|log|max|min|pow|round|sign|sinh?|sqrt|tanh?|trunc)(?=\s*\()|[()+*/%,\-]"#)

    static func evaluate(_ expr: String) -> String {
        let input = expr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard input.utf8.count <= 2048, !input.isEmpty, !input.contains("//"), !input.contains("/*"),
              tokens.stringByReplacingMatches(in: input, range: NSRange(input.startIndex..., in: input), withTemplate: "").isEmpty
        else { return "Error: use one numeric expression with math functions and ** for powers." }
        guard let ctx = JSContext() else { return "Error: calculator unavailable." }
        ctx.evaluateScript("for (const k of Object.getOwnPropertyNames(Math)) { this[k] = Math[k]; } const deg = Math.PI/180;")
        guard let value = ctx.evaluateScript("(\(input))"), value.isNumber, value.toDouble().isFinite else {
            return "Error: invalid or non-finite result. Check the expression and its domain."
        }
        return String(value.toDouble())
    }
}

// The shell and renderer ship with the app. Generated output is passed as data only.
enum WidgetShell {
    static let directory = Bundle.main.bundleURL.appending(path: "Web", directoryHint: .isDirectory)
    static let shell = directory.appending(path: "openui.html")
    @MainActor static var warm: WidgetHost?
    @MainActor static func prewarm() {
        if warm == nil { warm = WidgetHost() }
    }
}

@MainActor
final class Interaction {
    var values: [String: Any] = [:]
    var height: CGFloat = 0
}

/// Keep the state of controls when the latest turn moves into lazy history.
/// Values live only in this chat screen and never enter a provider request.
@MainActor
final class InlineState {
    private let entries = NSCache<NSString, Interaction>()
    init() { entries.countLimit = 128 }

    func interaction(message: UUID, index: Int) -> Interaction {
        let key = "\(message.uuidString):\(index)" as NSString
        if let entry = entries.object(forKey: key) { return entry }
        let entry = Interaction()
        entries.setObject(entry, forKey: key)
        return entry
    }
}


@MainActor
final class WidgetHost: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    private var height: CGFloat = 0
    private var scale: CGFloat = 1
    private var reloadCount = 0
    var onHeight: ((CGFloat) -> Void)?
    var onSend: ((String) -> Void)?
    var interaction = Interaction()
    private var loaded = false
    private var motionVisible = false

    func setMotionVisible(_ visible: Bool) {
        guard motionVisible != visible else { return }
        motionVisible = visible
        if loaded { syncVisibility() }
    }

    private func syncVisibility() {
        webView.callAsyncJavaScript("window.wispVisible = visible; window.dispatchEvent(new Event('wispvisibility'))",
                                    arguments: ["visible": motionVisible], in: nil, in: .page, completionHandler: nil)
    }
    private var pending: (String, Bool)?
    private var sent: (String, Bool)?
    private var scheduled = false
    private var lastPush = Date.distantPast
    private var growth: [Date] = []
    private var reservedDrawing = false
    var onDrawing: ((CGFloat) -> Void)?


    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        let ucc = WKUserContentController()
        cfg.userContentController = ucc
        cfg.suppressesIncrementalRendering = false
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 360, height: 10), configuration: cfg)
        super.init()
        ucc.add(MessageProxy(self), name: "prism")
        webView.clipsToBounds = true
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.navigationDelegate = self
        webView.loadFileURL(WidgetShell.shell, allowingReadAccessTo: WidgetShell.shell.deletingLastPathComponent())
    }

    /// Stream partial OpenUI programs. Streaming updates are coalesced to ~16 fps; the final one goes straight through.
    func render(_ source: String, final: Bool, scale: CGFloat) {
        if let s = sent, s.0 == source, s.1 == final, self.scale == scale { return }
        self.scale = scale
        pending = (source, final)
        guard loaded else { return }
        let wait = final ? 0 : max(0, 0.06 - Date().timeIntervalSince(lastPush))
        if wait == 0 { flush() }
        else if !scheduled {
            scheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.scheduled = false; self?.flush() }
        }
    }

    private func flush() {
        guard loaded, let p = pending else { return }
        pending = nil
        sent = p
        lastPush = Date()
        webView.callAsyncJavaScript("window.renderWisp(source, complete, state, scale)",
            arguments: ["source": p.0, "complete": p.1, "state": interaction.values, "scale": scale],
            in: nil, in: .page) { [weak self] result in
                if case .failure = result, p.1 { self?.onHeight?(0) }
            }
    }

    func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        syncVisibility()
        flush()
    }

    func handle(_ body: Any) {
        guard let body = body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "failed":
            if sent?.1 == true { onHeight?(0) }
        case "height":
            // Reserve the first drawing once, using its actual viewBox aspect
            // ratio. Later labels and controls cannot resize a streaming row.
            if !reservedDrawing, sent?.1 != true, let bottom = (body["drawing"] as? NSNumber)?.doubleValue,
               bottom.isFinite, bottom > 0 {
                reservedDrawing = true
                onDrawing?(min(540, ceil(bottom) + 8))
            }
            guard let v = (body["value"] as? NSNumber)?.doubleValue, v.isFinite, v > 4, abs(v - height) >= 1 else { return }
            // Content sized from its container (vh, height:100%, responsive charts) grows every time we grow the
            // frame. Detect that loop and stop following it instead of laying out forever.
            let now = Date()
            growth = growth.filter { now.timeIntervalSince($0) < 2 }
            if sent?.1 == true && v > height {
                guard growth.count < 10 else { return }
                growth.append(now)
            }
            // A loading or incomplete tree must not pull earlier content off screen.
            if sent?.1 != true && v < height { return }
            let bounded = min(v, 4000)
            webView.scrollView.isScrollEnabled = v > bounded
            height = bounded
            interaction.height = bounded
            onHeight?(bounded)
        case "send":
            guard sent?.1 == true, let t = (body["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !t.isEmpty, t.utf8.count <= 4096 else { return }
            onSend?(t)
        case "state":
            if let values = body["value"] as? [String: Any] { interaction.values = values }
        case "copy":
            if let text = body["text"] as? String, text.utf8.count <= 65_536 {
                UIPasteboard.general.string = text
                Haptics.shared.success()
            }
        case "link":
            if let text = body["text"] as? String, let url = URL(string: text), url.scheme == "https", url.host() != nil {
                UIApplication.shared.open(url)
            }
        default: break
        }
    }

    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = a.request.url else { decisionHandler(.cancel); return }
        if a.navigationType == .linkActivated, url.scheme == "https" { UIApplication.shared.open(url) }
        decisionHandler(a.targetFrame?.isMainFrame == true && url == WidgetShell.shell ? .allow : .cancel)
    }

    func webViewWebContentProcessDidTerminate(_ w: WKWebView) {
        // Reload and replay the last content if WebKit was killed in the background.
        guard reloadCount < 2 else { onHeight?(0); return }
        reloadCount += 1
        loaded = false
        height = 0
        pending = pending ?? sent
        sent = nil
        w.loadFileURL(WidgetShell.shell, allowingReadAccessTo: WidgetShell.shell.deletingLastPathComponent())
    }
}

private final class MessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: WidgetHost?
    init(_ t: WidgetHost) { target = t }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard m.frameInfo.isMainFrame else { return }
        let body = m.body
        MainActor.assumeIsolated { target?.handle(body) }
    }
}

/// The program owns its own layout. A paragraph-sized placeholder reserves
/// space only until the first useful render, with no surrounding app chrome.
struct OpenUIBlock: View {
    let source: String
    let complete: Bool
    let streaming: Bool
    let interaction: Interaction
    var onSend: (String) -> Void
    @ScaledMetric(relativeTo: .body) private var pointSize: CGFloat = 17
    @State private var height: CGFloat?
    @Environment(\.scenePhase) private var phase
    @State private var visible = false
    @State private var previewHeight: CGFloat = 112
    @State private var proposed = ""
    @State private var confirming = false
    @State private var failed = false

    var body: some View {
        let measured = height ?? interaction.height
        let final = complete || !streaming
        ZStack(alignment: .topLeading) {
            WidgetWebView(source: source, final: final, visible: visible && phase == .active, scale: pointSize / 17, interaction: interaction, onDrawing: { bottom in
                previewHeight = max(previewHeight, bottom)
            }, onSend: { text in
                guard !confirming else { return }
                proposed = text
                confirming = true
            }) { value in
                if value > 4 { height = value; failed = false }
                else { failed = true }
            }
            .frame(height: failed ? 1 : max(1, measured))
            .opacity(measured > 4 && !failed ? 1 : 0)
            .allowsHitTesting(final && !failed)
            .accessibilityHidden(measured <= 4 || failed)

            if failed {
                Text("This part of the answer couldn’t be displayed.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else if measured <= 4 {
                SkeletonLine(width: nil, height: 36, radius: 10)
            }
        }
        // Give a growing program one stable viewport. Its internal layout can
        // change repeatedly without moving the chat above it on every update.
        .frame(height: final ? nil : previewHeight, alignment: .topLeading)
        .clipped()
        .mask {
            if !final && measured > previewHeight {
                LinearGradient(stops: [.init(color: .black, location: 0.76), .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            } else { Color.black }
        }
        .transaction { $0.animation = nil }
        .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
        .onDisappear { visible = false }
        .task(id: final) {
            guard final else { return }
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled && height == nil { failed = true }
        }
        .alert("Send follow-up?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Send") { onSend(proposed) }.disabled(streaming)
        } message: { Text(proposed) }
    }
}

/// One web view per row (re-parenting WKWebViews leaves them blank).
struct WidgetWebView: UIViewRepresentable {
    let source: String
    var final: Bool
    let visible: Bool
    let scale: CGFloat
    let interaction: Interaction
    var onDrawing: (CGFloat) -> Void
    var onSend: (String) -> Void
    var onHeight: (CGFloat) -> Void

    func makeCoordinator() -> WidgetHost {
        let host = WidgetShell.warm ?? WidgetHost()
        WidgetShell.warm = nil
        // At most one spare. Load it while the provider is still generating
        // this block, so a second figure need not wait for WebKit startup.
        if !final { Task { @MainActor in WidgetShell.prewarm() } }
        return host
    }
    func makeUIView(context: Context) -> WKWebView {
        let host = context.coordinator
        host.interaction = interaction
        host.setMotionVisible(visible)
        host.onDrawing = onDrawing
        host.onHeight = onHeight
        host.onSend = onSend
        host.render(source, final: final, scale: scale)
        return host.webView
    }
    func updateUIView(_ w: WKWebView, context: Context) {
        context.coordinator.setMotionVisible(visible)
        context.coordinator.onDrawing = onDrawing
        context.coordinator.onHeight = onHeight
        context.coordinator.onSend = onSend
        context.coordinator.render(source, final: final, scale: scale)
    }
}

/// Placeholder bar with a soft sweeping highlight.
struct SkeletonLine: View {
    var width: CGFloat?
    var height: CGFloat?
    var radius: CGFloat? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let r = radius ?? min((height ?? 16) / 2, 8)
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.5) / 1.5
            RoundedRectangle(cornerRadius: r, style: .continuous)
                .fill(Color.primary.opacity(0.07))
                .overlay {
                    GeometryReader { g in
                        LinearGradient(colors: [.clear, Color.primary.opacity(0.08), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 220)
                            .offset(x: -220 + (g.size.width + 220) * t)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: r, style: .continuous))
                }
        }
        .frame(maxWidth: width == nil ? .infinity : nil, maxHeight: height == nil ? .infinity : nil, alignment: .leading)
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}
