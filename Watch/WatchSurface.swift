import SwiftUI
import ImageIO

/// Generated from the iPhone's wispAurora and wispFlame shaders. Cache a
/// single decoded image per effect and crop just the current frame.
private enum Surfaces {
    static let cache = NSCache<NSString, CGImage>()
    static func strip(_ name: String) -> CGImage? {
        if let image = cache.object(forKey: name as NSString) { return image }
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        cache.setObject(image, forKey: name as NSString, cost: image.bytesPerRow * image.height)
        return image
    }
}

struct WatchSurface: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.scenePhase) private var phase
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    let name: String
    let tint: Color
    var offset: Int = 0

    var body: some View {
        let paused = reduceMotion || lowPower || dimmed || phase != .active
        TimelineView(.animation(minimumInterval: 1.0 / 16, paused: paused)) { context in
            let tick = paused ? 18 : Int((context.date.timeIntervalSinceReferenceDate * 16).truncatingRemainder(dividingBy: 94))
            // Play forward and back with no seam or redundant endpoint frames.
            let index = (tick + offset) % 94
            let frame = min(index, 94 - index)
            if let strip = Surfaces.strip(name),
               let crop = strip.cropping(to: CGRect(x: 0, y: frame * (strip.height / 48),
                                                    width: strip.width, height: strip.height / 48)) {
                Image(decorative: crop, scale: 2).resizable()
            } else {
                Rectangle().fill(tint.gradient)
            }
        }
        .clipShape(Capsule())
        .accessibilityHidden(true)
        .allowsHitTesting(false)
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }
}
