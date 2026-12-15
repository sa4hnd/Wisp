import Foundation
import WatchConnectivity

/// Send only the most recent snapshot. All subscription access stays on iPhone.
@MainActor
final class WatchPublisher: NSObject, WCSessionDelegate {
    static let shared = WatchPublisher()
    private weak var store: ChatStore?
    private var ready = false
    private var lastSnapshot: Data?

    func start(store: ChatStore) {
        guard WCSession.isSupported() else { return }
        self.store = store
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func usageDidRefresh() {
        ready = true
        publish()
    }

    func publish() {
        guard ready, let store, WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        let badge = UserDefaults.standard.string(forKey: Subscription.claudePlanKey) ?? "Max"
        let plans: [UsageSnapshot.Plan] = (store.preferredCodex.codexOrder + [.claude]).compactMap { account in
            guard store.connected.contains(account) else { return nil }
            let usage = store.limits[account]
            let title = account.badge(usage: usage, claudePlan: badge)
            let provider: UsageSnapshot.Provider
            switch account {
            case .pro: provider = .pro
            case .plus: provider = .plus
            case .claude: provider = .claude
            }
            let windows = (usage?.windows ?? []).map {
                UsageSnapshot.Window(name: $0.label, seconds: $0.seconds, used: $0.used, reset: $0.reset)
            }
            let credits = usage?.extraUsage.map {
                UsageSnapshot.Credits(status: $0.status.rawValue, spent: $0.spent, limit: $0.limit, currency: $0.currency)
            }
            return UsageSnapshot.Plan(id: provider, badge: title, price: Usage.monthlyPrice(for: title),
                                      checked: usage?.checked, windows: windows, credits: credits,
                                      retry: store.usageRetryDates[account], failed: store.usageErrors[account] != nil)
        }
        let ledger = UsageLedger.shared
        let value = UsageSnapshot(sent: .now, plans: plans, today: ledger.estimate(today: true),
                                  month: ledger.estimate(today: false), unpriced: ledger.missing)
        guard let data = try? JSONEncoder().encode(value) else { return }
        lastSnapshot = data
        // A later update or a foreground request can retry a failed transfer.
        try? session.updateApplicationContext([UsageSnapshot.contextKey: data])
    }

    private func refresh(force: Bool) async {
        guard let store else { return }
        Task {
            let priorBadge = UserDefaults.standard.string(forKey: Subscription.claudePlanKey)
            await Subscription.claude.refreshClaudePlanIfNeeded()
            if !store.checkingUsage, priorBadge != UserDefaults.standard.string(forKey: Subscription.claudePlanKey) {
                publish()
            }
        }
        await store.refreshUsage(force: force)
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard state == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        Task { @MainActor in await self.refresh(force: false) }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        guard session.isPaired, session.isWatchAppInstalled else { return }
        Task { @MainActor in await self.refresh(force: false) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        guard let force = message["refreshUsage"] as? Bool else { replyHandler([:]); return }
        Task { @MainActor in
            let previous = self.lastSnapshot
            await self.refresh(force: force)
            // Return a fresh reading immediately without waiting for background delivery.
            // If a check was already running, its application context will follow.
            if let data = self.lastSnapshot, data != previous {
                replyHandler([UsageSnapshot.contextKey: data])
            } else {
                replyHandler([:])
            }
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        Task { @MainActor in
            self.lastSnapshot = nil
            session.activate()
        }
    }
}

extension WatchPublisher {
    nonisolated func session(_ session: WCSession, didReceiveMessageData data: Data,
                             replyHandler: @escaping (Data) -> Void) {
        Task { @MainActor in
            let encoder = JSONEncoder()
            func reply(_ result: WatchChat.Response) {
                if let bytes = try? encoder.encode(result), bytes.count < 60_000 {
                    replyHandler(bytes)
                } else {
                    replyHandler((try? encoder.encode(WatchChat.Response.failure("Open this chat on iPhone."))) ?? Data())
                }
            }
            guard let query = try? JSONDecoder().decode(WatchChat.Query.self, from: data),
                  let store = self.store else { reply(.failure("Open Wisp on iPhone.")); return }
            // A message from the Watch can cold-launch the phone app.
            for _ in 0..<80 {
                if store.isLoaded { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard store.isLoaded else { reply(.failure("Wisp is starting. Try again.")); return }
            reply(store.watchResponse(to: query))
        }
    }
}
