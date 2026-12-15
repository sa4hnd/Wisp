import Foundation
import Observation
import WatchConnectivity

@MainActor @Observable
final class WatchUsageStore: NSObject, WCSessionDelegate {
    let chat = WatchChatStore()
    private(set) var snapshot: UsageSnapshot?
    private(set) var refreshing = false
    private(set) var notice: String?
    @ObservationIgnored private var deadline: Task<Void, Never>?
    @ObservationIgnored private var lastRequest: Date?
    @ObservationIgnored private var active = false

    override init() {
        super.init()
        receive(UserDefaults.standard.data(forKey: UsageSnapshot.contextKey))
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    private func receive(_ data: Data?) {
        guard let update = UsageSnapshot.decode(data, newerThan: snapshot) else { return }
        snapshot = update
        UserDefaults.standard.set(data, forKey: UsageSnapshot.contextKey)
        finish(nil)
    }

    func setActive(_ active: Bool) {
        self.active = active
        if active { refresh() }
    }

    func refresh(force: Bool = false) {
        guard active, WCSession.isSupported(), !refreshing else { return }
        let session = WCSession.default
        guard session.activationState == .activated else {
            if force { session.activate() }
            return
        }
        guard session.isReachable else {
            finish("iPhone out of reach")
            return
        }
        if !force, let lastRequest, Date.now.timeIntervalSince(lastRequest) < 60,
           !snapshotHasExpiredWindow { return }
        lastRequest = .now
        refreshing = true
        notice = nil
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            self?.finish("Waiting for iPhone")
        }
        let request = lastRequest
        session.sendMessage(["refreshUsage": force], replyHandler: { response in
            let data = response[UsageSnapshot.contextKey] as? Data
            Task { @MainActor in self.receive(data) }
        }, errorHandler: { _ in
            Task { @MainActor in
                if self.refreshing, self.lastRequest == request { self.finish("Open Wisp on iPhone") }
            }
        })
    }

    private var snapshotHasExpiredWindow: Bool {
        snapshot?.plans.contains { plan in
            plan.windows.contains { $0.expired(at: .now) }
        } == true
    }

    private func finish(_ message: String?) {
        deadline?.cancel()
        deadline = nil
        refreshing = false
        notice = message
        if message != nil { lastRequest = nil }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard state == .activated else {
            Task { @MainActor in self.finish("Open Wisp on iPhone") }
            return
        }
        let data = session.receivedApplicationContext[UsageSnapshot.contextKey] as? Data
        Task { @MainActor in
            self.receive(data)
            self.chat.connectionChanged()
            self.refresh()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.chat.connectionChanged()
            if session.isReachable { self.refresh() }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        let data = context[UsageSnapshot.contextKey] as? Data
        Task { @MainActor in self.receive(data) }
    }

    func receiveBackgroundUpdate() async {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        // Let the session drain any pending contexts before SwiftUI completes the wake.
        for _ in 0..<40 where session.activationState != .activated || session.hasContentPending {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        if session.activationState == .activated {
            receive(session.receivedApplicationContext[UsageSnapshot.contextKey] as? Data)
        }
    }
}
