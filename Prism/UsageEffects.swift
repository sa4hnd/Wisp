import SwiftUI

/// Animate only the GPU surfaces. Text, layout and accessibility remain native.
struct AnimatedShaderCapsule: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    private static let start = Date.now
    let shader: (Float) -> Shader

    var body: some View {
        let paused = reduceMotion || lowPower || phase != .active
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: paused)) { tick in
            let time = paused ? Float(1.8) : Float(tick.date.timeIntervalSince(Self.start))
            Capsule().fill(shader(time))
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

}

struct PlanBadge: View {
    let tint: Color
    let title: String

    var body: some View {
        Text(title)
            .font(.system(.subheadline, design: .rounded, weight: .bold))
            .tracking(0.35)
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.65), radius: 1, y: 1)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background {
                Capsule().fill(tint.opacity(0.22)).blur(radius: 8)
                AnimatedShaderCapsule { time in
                    ShaderLibrary.wispAurora(.boundingRect, .float(time), .color(tint))
                }
            }
    }
}

struct AllowanceBar: View {
    @Environment(\.layoutDirection) private var direction
    let style: AllowanceStyle
    let windowSeconds: Int

    var body: some View {
        AnimatedShaderCapsule { time in
            let offset = Float(windowSeconds) / 86_400
            return ShaderLibrary.wispFlame(.boundingRect, .float(time + offset), .color(style.tint),
                                           .float(Float(style.fraction)), .float(style.heat))
        }
        .frame(height: 9)
        .scaleEffect(x: direction == .rightToLeft ? -1 : 1)
    }
}
