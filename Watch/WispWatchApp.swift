import SwiftUI

@main
struct WispWatchApp: App {
    @State private var store = WatchUsageStore()
    @State private var page = 0
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            TabView(selection: $page) {
                NavigationStack { WatchChatView(chat: store.chat) }.tag(0)
                NavigationStack { WatchUsageView(store: store) }.tag(1)
            }
            .tabViewStyle(.page)
            .onChange(of: phase, initial: true) { _, _ in updateVisibility() }
            .onChange(of: page) { _, _ in updateVisibility() }
        }
        .backgroundTask(.watchConnectivity) {
            await store.receiveBackgroundUpdate()
        }
    }

    private func updateVisibility() {
        store.chat.setActive(phase == .active && page == 0)
        store.setActive(phase == .active && page == 1)
    }
}
