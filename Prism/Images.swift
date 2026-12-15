import SwiftUI

/// Downloads and downsamples web images once; every later render is a synchronous cache hit,
/// so streaming re-renders never reload or flicker pictures.
@MainActor
final class RemoteImages {
    static let shared = RemoteImages()
    private let cache = NSCache<NSURL, UIImage>()
    private var retryAfter: [URL: Date] = [:]
    private var inflight: [URL: Task<UIImage?, Never>] = [:]
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 8 << 20, diskCapacity: 120 << 20)
        c.requestCachePolicy = .useProtocolCachePolicy
        c.httpShouldSetCookies = false
        c.httpCookieStorage = nil
        c.timeoutIntervalForRequest = 20
        c.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"]
        return URLSession(configuration: c)
    }()

    func cached(_ url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }
    func hasFailed(_ url: URL) -> Bool { (retryAfter[url] ?? .distantPast) > Date() }

    func load(_ url: URL, maxPixel: CGFloat = 1600) async -> UIImage? {
        if let c = cached(url) { return c }
        guard url.scheme == "https", url.host != nil, !hasFailed(url) else { return nil }
        if let t = inflight[url] { return await t.value }
        let session = session
        let t = Task<UIImage?, Never>.detached(priority: .userInitiated) {
            guard let (data, resp) = try? await session.data(from: url),
                  (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
                  let img = UIImage(data: data) else { return nil }
            let scale = min(1, maxPixel / max(img.size.width, img.size.height))
            return await img.byPreparingThumbnail(ofSize: CGSize(width: img.size.width * scale, height: img.size.height * scale)) ?? img
        }
        inflight[url] = t
        let img = await t.value
        inflight[url] = nil
        if let img {
            retryAfter[url] = nil
            cache.setObject(img, forKey: url as NSURL)
        } else { retryAfter[url] = Date().addingTimeInterval(30) }
        return img
    }
}

struct RemoteImage: View {
    let url: URL
    var onFail: () -> Void = {}
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .transition(.opacity)
            } else {
                SkeletonLine(width: nil, height: nil, radius: 0)
            }
        }
        .task(id: url) {
            if let c = RemoteImages.shared.cached(url) { image = c; return }
            image = nil
            let img = await RemoteImages.shared.load(url)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { image = img }
            if img == nil { onFail() }
        }
        .onAppear { if image == nil { image = RemoteImages.shared.cached(url) } }
    }
}

/// Compact row of web images, like ChatGPT: one image is a medium card, several are a scrolling row of tiles.
/// Tapping opens a full-screen gallery.
struct ImageStrip: View {
    let urls: [URL]
    @State private var failed = Set<URL>()
    @State private var open: GalleryItem?

    var visible: [URL] { urls.filter { !failed.contains($0) && !RemoteImages.shared.hasFailed($0) } }

    var body: some View {
        let items = visible
        Group {
            if items.count == 1, let u = items.first {
                tile(u, index: 0, size: CGSize(width: 250, height: 180))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if !items.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(items.enumerated()), id: \.element) { i, u in
                            tile(u, index: i, size: CGSize(width: i == 0 ? 200 : 150, height: 150))
                        }
                    }
                }
                .defaultScrollAnchor(.leading)
                .scrollClipDisabled()
            }
        }
        .onAppear { failed = failed.filter { RemoteImages.shared.hasFailed($0) } }
        .animation(.snappy, value: items)
        .fullScreenCover(item: $open) { g in ImageGallery(urls: items, start: g.index) }
    }

    private func tile(_ u: URL, index: Int, size: CGSize) -> some View {
        RemoteImage(url: u) { failed.insert(u) }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(WispTheme.hairline, lineWidth: 0.5))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .onTapGesture {
                Haptics.shared.tap()
                open = GalleryItem(index: index)
            }
            .contextMenu {
                Link(destination: u) { Label("Open in Safari", systemImage: "safari") }
                Button { UIPasteboard.general.url = u } label: { Label("Copy Link", systemImage: "link") }
            }
            .accessibilityAddTraits(.isImage)
    }
}

struct GalleryItem: Identifiable { let index: Int; var id: Int { index } }

/// Full-screen viewer: swipe between images, pinch or double-tap to zoom, share.
struct ImageGallery: View {
    let urls: [URL]
    @State var index: Int
    @Environment(\.dismiss) private var dismiss
    @State private var chrome = true

    init(urls: [URL], start: Int) { self.urls = urls; _index = State(initialValue: start) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $index) {
                ForEach(Array(urls.enumerated()), id: \.offset) { i, u in
                    ZoomableImage(url: u, onTap: { withAnimation(.easeOut(duration: 0.2)) { chrome.toggle() } })
                        .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: urls.count > 1 && chrome ? .automatic : .never))
            .ignoresSafeArea()
            .onChange(of: index) { _, _ in Haptics.shared.select() }

            if chrome {
                VStack {
                    HStack {
                        Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44) }
                            .buttonStyle(.glass)
                            .accessibilityLabel("Close")
                        Spacer()
                        if urls.indices.contains(index), let img = RemoteImages.shared.cached(urls[index]) {
                            ShareLink(item: Image(uiImage: img), preview: SharePreview("Image", image: Image(uiImage: img))) {
                                Image(systemName: "square.and.arrow.up").font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44)
                            }
                            .buttonStyle(.glass)
                        }
                    }
                    .padding(.horizontal, 16)
                    Spacer()
                }
                .transition(.opacity)
            }
        }
        .statusBarHidden(!chrome)
    }
}

private struct ZoomableImage: View {
    let url: URL
    var onTap: () -> Void
    @State private var scale: CGFloat = 1
    @State private var base: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scaleEffect(scale)
        .offset(offset)
        .gesture(MagnifyGesture()
            .onChanged { scale = max(1, base * $0.magnification) }
            .onEnded { _ in
                base = scale
                if scale <= 1.01 { withAnimation(.spring) { scale = 1; base = 1; offset = .zero; lastOffset = .zero } }
            })
        .simultaneousGesture(scale > 1 ? DragGesture()
            .onChanged { offset = CGSize(width: lastOffset.width + $0.translation.width, height: lastOffset.height + $0.translation.height) }
            .onEnded { _ in lastOffset = offset } : nil)
        .onTapGesture(count: 2) {
            Haptics.shared.tap()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                if scale > 1 { scale = 1; base = 1; offset = .zero; lastOffset = .zero } else { scale = 2.5; base = 2.5 }
            }
        }
        .onTapGesture(count: 1, perform: onTap)
        .task { image = await RemoteImages.shared.load(url) }
    }
}
