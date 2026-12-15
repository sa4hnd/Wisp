// swiftc Companion/*.swift Scripts/check-watch.swift -o /tmp/wisp-watch-check && /tmp/wisp-watch-check
import Foundation
import ImageIO
import SwiftUI

@main
struct WatchChecks {
    static func main() throws {
        let turn = WatchChat.Turn(chat: UUID(), create: true, id: UUID(), text: "سڵاو 🌙", model: nil, effort: "high")
        let wire = try JSONEncoder().encode(WatchChat.Query.send(turn))
        guard case .send(let received) = try JSONDecoder().decode(WatchChat.Query.self, from: wire) else {
            fatalError("Watch chat turn failed to decode")
        }
        precondition(received.id == turn.id && received.chat == turn.chat && received.text == turn.text)
        let long = String(repeating: "🌙", count: 5000)
        let clipped = WatchChat.clipped(long, bytes: 17_999)
        precondition(!clipped.contains("�") && clipped.hasSuffix("Continue on iPhone."))
        let line = WatchChat.Line(id: UUID(), user: false, text: clipped, activity: "Writing", error: nil)
        let update = try JSONEncoder().encode(WatchChat.Response.update(line))
        guard case .update(let result) = try JSONDecoder().decode(WatchChat.Response.self, from: update) else {
            fatalError("Watch chat update failed to decode")
        }
        precondition(line == result && update.count < 60_000)
        print("Watch chat requests, streaming updates and Unicode length limits passed.")
        let now = Date()
        let window = UsageSnapshot.Window(name: "Weekly", seconds: 604800, used: 83.25, reset: now)
        let plan = UsageSnapshot.Plan(id: .pro, badge: "Pro 200", price: 200, checked: now,
                                      windows: [window], credits: nil, retry: nil, failed: false)
        let snapshot = UsageSnapshot(sent: now, plans: [plan], today: 0.01, month: 0.2, unpriced: 0)
        let bytes = try JSONEncoder().encode(snapshot)
        let decoded = UsageSnapshot.decode(bytes, newerThan: nil)!
        precondition(decoded.totalPrice == 200 && decoded.plans.first?.windows.first?.remaining == 16.75)
        precondition(!window.expired(at: now.addingTimeInterval(-1)) && window.expired(at: now))
        precondition(UsageSnapshot.decode(Data(), newerThan: snapshot) == nil)
        precondition(UsageSnapshot.decode(bytes, newerThan: decoded) == nil)
        let empty = UsageSnapshot(sent: now.addingTimeInterval(1), plans: [], today: nil, month: nil, unpriced: 0)
        precondition(empty.totalPrice == nil && UsageSnapshot.decode(bytes, newerThan: empty) == nil)
        let cleared = try JSONEncoder().encode(empty)
        precondition(UsageSnapshot.decode(cleared, newerThan: decoded)?.plans.isEmpty == true)
        let keys = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
        precondition(Set(keys.keys) == ["sent", "plans", "today", "month", "unpriced"])
        for (left, heat) in [(100.0, Float(0)), (25, 0.55), (10, 1), (0, 0)] {
            let style = AllowanceStyle(remaining: left, tint: .blue)
            precondition(style.heat == heat && style.fraction == left / 100)
        }
        let providers = ["plus", "pro", "claude"]
        let effects = providers.map { "badge-" + $0 } + (providers + ["critical", "empty", "low"]).map { "bar-" + $0 }
        for name in effects {
            let url = URL(fileURLWithPath: "Watch/Frames/\(name).png")
            let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
            let badge = name.hasPrefix("badge")
            precondition(image.width == (badge ? 152 : 328) && image.height == (badge ? 48 : 16) * 48)
            let pixels = image.dataProvider!.data! as Data
            let stride = image.bytesPerRow * image.height / 48
            let frames = Set((0..<48).map { pixels[$0 * stride ..< ($0 + 1) * stride] })
            precondition(frames.count == 48, "Repeated frames in \(name)")
        }
        print("Watch snapshot ordering, expiry, costs, thresholds and 432 animation frames passed.")
    }
}
