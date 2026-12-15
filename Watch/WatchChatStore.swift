import Foundation
import Observation
import WatchConnectivity
import WatchKit

/// Transcripts and unsent text live only in memory. A round trip is always
/// initiated by the Watch, so a request can wake the paired iPhone.
@MainActor @Observable
final class WatchChatStore {
    private(set) var library: WatchChat.Library?
    private(set) var lines: [WatchChat.Line] = []
    private(set) var title = "Wisp"
    private(set) var hasEarlier = false
    private(set) var busy = false
    private(set) var reachable = false
    private(set) var warning: String?
    private(set) var chatID = UUID()
    var draft = ""
    var model: String?
    var effort: String?

    @ObservationIgnored private var active = false
    @ObservationIgnored private var unconfirmed: [UUID: WatchChat.Turn] = [:]
    private var pending: WatchChat.Turn? {
        get { unconfirmed[chatID] }
        set { unconfirmed[chatID] = newValue }
    }
    @ObservationIgnored private var poll: Task<Void, Never>?
    @ObservationIgnored private var requestID: UUID?
    @ObservationIgnored private var timeout: Task<Void, Never>?
    @ObservationIgnored private var drafts: [UUID: String] = [:]
    @ObservationIgnored private var newID: UUID?

    var streaming: Bool { lines.last?.activity != nil }
    var ready: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var currentModel: String {
        library?.models.first { $0.id == (model ?? library?.model) }?.name ?? "iPhone settings"
    }
    var currentEffort: String? {
        library?.efforts.first { $0.id == (effort ?? library?.effort) }?.name
    }

    func setActive(_ active: Bool) {
        guard self.active != active else { return }
        self.active = active
        poll?.cancel()
        if active { connectionChanged() }
    }

    func connectionChanged() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        reachable = session.activationState == .activated && session.isReachable
        guard active, reachable, requestID == nil else { return }
        if streaming { follow() }
        else if lines.isEmpty { fetchLibrary() }
        else { request(.open(chatID, before: nil)) }
    }

    func fetchLibrary() {
        guard !busy else { return }
        request(.library)
    }

    func newChat() {
        guard !busy else { return }
        clearRequest()
        switchDraft(to: newID ?? UUID())
        title = "Wisp"
        lines = []
        hasEarlier = false
        warning = nil
    }

    func open(_ id: UUID) { request(.open(id, before: nil)) }

    func earlier() {
        guard let first = lines.first else { return }
        request(.open(chatID, before: first.id))
    }

    private func switchDraft(to id: UUID) {
        guard id != chatID else { return }
        if lines.isEmpty { newID = chatID }
        drafts[chatID] = draft.isEmpty ? nil : draft
        draft = drafts.removeValue(forKey: id) ?? ""
        chatID = id
    }

    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !streaming, !text.isEmpty else { return }
        guard text.utf8.count <= 6000 else { warning = "Shorten this message to send it."; return }
        if pending?.text != text || pending?.chat != chatID {
            pending = .init(chat: chatID, create: lines.isEmpty, id: UUID(), text: text, model: model, effort: effort)
        }
        if let pending { request(.send(pending)) }
    }

    func stop() {
        guard let last = lines.last, streaming else { return }
        request(.stop(chatID, reply: last.id))
    }

    func refresh() {
        if streaming { follow() }
        else if lines.isEmpty { fetchLibrary() }
        else { open(chatID) }
    }

    private func follow() {
        guard let last = lines.last, streaming, active else { return }
        request(.progress(chatID, reply: last.id))
    }

    private func scheduleUpdate() {
        guard streaming, active, reachable else { return }
        poll?.cancel()
        poll = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
            self?.follow()
        }
    }

    private func clearRequest() {
        timeout?.cancel()
        poll?.cancel()
        requestID = nil
        busy = false
    }

    private func request(_ query: WatchChat.Query) {
        guard !busy else { return }
        clearRequest()
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              WCSession.default.isReachable, let data = try? JSONEncoder().encode(query) else {
            reachable = false
            warning = "Open Wisp on your nearby iPhone."
            if WCSession.isSupported(), WCSession.default.activationState == .notActivated { WCSession.default.activate() }
            return
        }
        reachable = true
        warning = nil
        let id = UUID()
        requestID = id
        switch query {
        case .progress, .library: break
        default: busy = true
        }
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            self?.finish(nil, id: id, query: query)
        }
        WCSession.default.sendMessageData(data, replyHandler: { data in
            let response = try? JSONDecoder().decode(WatchChat.Response.self, from: data)
            Task { @MainActor in self.finish(response, id: id, query: query) }
        }, errorHandler: { _ in
            Task { @MainActor in self.finish(nil, id: id, query: query) }
        })
    }

    private func finish(_ response: WatchChat.Response?, id: UUID, query: WatchChat.Query) {
        guard requestID == id else { return }
        clearRequest()
        let wasStreaming = streaming
        switch response {
        case .library(let value):
            library = value
            if !value.models.contains(where: { $0.id == model }) { model = nil }
        case .page(let page):
            if case .open(_, .some) = query {
                lines.insert(contentsOf: page.lines, at: 0)
            } else {
                switchDraft(to: page.chat)
                lines = page.lines
                // A read after a lost reply can also confirm a pending send.
                if let pending, page.lines.contains(where: { $0.id == pending.id }) {
                    if draft.trimmingCharacters(in: .whitespacesAndNewlines) == pending.text { draft = "" }
                    self.pending = nil
                    if newID == page.chat { newID = nil }
                }
            }
            title = page.title
            hasEarlier = page.hasEarlier
        case .update(let line):
            guard line.id == lines.last?.id else { return }
            if lines.last != line { lines[lines.count - 1] = line }
            if wasStreaming && !streaming && active { WKInterfaceDevice.current().play(.notification) }
        case .failure(let message):
            warning = message
            if case .send = query { pending = nil }
            return
        case nil:
            warning = "No reply from iPhone. Try again."
            return
        }
        scheduleUpdate()
    }
}
