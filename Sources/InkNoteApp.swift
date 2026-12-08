import SwiftUI

@main
struct InkNoteApp: App {
    @StateObject private var store = DraftStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .preferredColorScheme(store.settings.appearanceMode.colorScheme)
                .onOpenURL { url in
                    store.stageIncomingSharedFile(url)
                }
        }
    }
}
