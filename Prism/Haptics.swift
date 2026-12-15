import UIKit

/// Central haptics with pre-warmed generators (creating generators per tap causes latency).
/// Every event is rate-limited so streaming never turns into a buzz.
@MainActor
final class Haptics {
    static let shared = Haptics()
    private let soft = UIImpactFeedbackGenerator(style: .soft)
    private let light = UIImpactFeedbackGenerator(style: .light)
    private let medium = UIImpactFeedbackGenerator(style: .medium)
    private let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private let selection = UISelectionFeedbackGenerator()
    private let notify = UINotificationFeedbackGenerator()
    private var last: [String: Date] = [:]

    var enabled: Bool { UserDefaults.standard.object(forKey: "haptics") as? Bool ?? true }

    private init() { [soft, light, medium, rigid].forEach { $0.prepare() }; selection.prepare(); notify.prepare() }

    /// Returns false if the same kind fired less than `gap` seconds ago.
    private func allow(_ key: String, _ gap: TimeInterval) -> Bool {
        guard enabled else { return false }
        let now = Date()
        if let l = last[key], now.timeIntervalSince(l) < gap { return false }
        last[key] = now
        return true
    }

    // UI
    func tap() { guard allow("tap", 0.04) else { return }; light.impactOccurred(intensity: 0.7); light.prepare() }
    func press() { guard allow("press", 0.05) else { return }; medium.impactOccurred(intensity: 0.85); medium.prepare() }
    func select() { guard allow("select", 0.03) else { return }; selection.selectionChanged(); selection.prepare() }
    func success() { guard allow("success", 0.3) else { return }; notify.notificationOccurred(.success); notify.prepare() }
    func error() { guard allow("error", 0.3) else { return }; notify.notificationOccurred(.error); notify.prepare() }
    func warning() { guard allow("warning", 0.3) else { return }; notify.notificationOccurred(.warning); notify.prepare() }
    /// Rising-intensity tick, used by the effort slider.
    func level(_ v: Double) { guard enabled else { return }; rigid.impactOccurred(intensity: 0.35 + 0.65 * v); rigid.prepare() }
    /// Composer expanding/collapsing, sheets snapping.
    func morph() { guard allow("morph", 0.15) else { return }; soft.impactOccurred(intensity: 0.55); soft.prepare() }

    // Generation
    func streamStart() { guard allow("start", 0.2) else { return }; soft.impactOccurred(intensity: 0.7); soft.prepare() }
    func thinkStart() { guard allow("think", 1) else { return }; soft.impactOccurred(intensity: 0.45); soft.prepare() }
    func textStart() { guard allow("text", 1.5) else { return }; light.impactOccurred(intensity: 0.45); light.prepare() }
    func toolStart() { guard allow("tool", 0.3) else { return }; rigid.impactOccurred(intensity: 0.4); rigid.prepare() }
    func toolEnd() { guard allow("toolEnd", 0.3) else { return }; soft.impactOccurred(intensity: 0.6); soft.prepare() }
    /// Very subtle "typing" texture while text streams in.
    func streamTick() { guard allow("tick", 0.18) else { return }; soft.impactOccurred(intensity: 0.26); soft.prepare() }
    /// An interactive view finished building and came alive.
    func widgetReady() { guard allow("widget", 0.4) else { return }; rigid.impactOccurred(intensity: 0.55); rigid.prepare() }
    func streamEnd() { guard allow("end", 0.3) else { return }; light.impactOccurred(intensity: 0.55); light.prepare() }
}
