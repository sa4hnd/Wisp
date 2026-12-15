import UserNotifications
import SwiftUI

@main
struct PrismApp: App {
    @State private var store = ChatStore()
    init() {
        InlineImages.install()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["review"])
    }
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            RootView().environment(store)
                .preferredColorScheme(.dark)
                .tint(WispTheme.accent)
                .task { WidgetShell.prewarm() }
                .onChange(of: phase) { _, p in
                    if p == .background { store.checkpointStreams() }
                    if p == .active { store.resumePaused() }
                }
        }
    }
}
