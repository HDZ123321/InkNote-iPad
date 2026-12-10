import SwiftUI

@main
struct InkNoteApp: App {
    @StateObject private var store = DraftStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environment(\.liquidGlassConfig, LiquidGlassConfig(from: store.settings))
                .preferredColorScheme(store.settings.appearanceMode.colorScheme)
                .onOpenURL { url in
                    store.stageIncomingSharedFile(url)
                }
                .onAppear {
                    store.consumeDocumentsInboxIfNeeded()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        store.consumeDocumentsInboxIfNeeded()
                    } else if newPhase == .inactive || newPhase == .background {
                        store.flushPendingSaves()
                    }
                }
        }
    }
}
