import SwiftUI

@main
struct InkNoteApp: App {
    @StateObject private var store = DraftStore()
    @StateObject private var diagnostics = DiagnosticsService.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(diagnostics)
                .environment(
                    \.liquidGlassConfig,
                    LiquidGlassConfig(from: store.settings, powerSavingActive: diagnostics.isPowerSavingActive)
                )
                .preferredColorScheme(store.settings.appearanceMode.colorScheme)
                .onOpenURL { url in
                    DiagnosticsService.log(.feature, level: .info, source: "AppURL", "收到外部文件分享: \(url.lastPathComponent)")
                    store.stageIncomingSharedFile(url)
                }
                .onAppear {
                    diagnostics.start(settings: store.settings)
                    store.consumeDocumentsInboxIfNeeded()
                }
                .onChange(of: store.settings) { _, newSettings in
                    diagnostics.applySettings(newSettings)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    diagnostics.markScenePhase(newPhase)
                    if newPhase == .active {
                        store.consumeDocumentsInboxIfNeeded()
                    } else if newPhase == .inactive || newPhase == .background {
                        store.flushPendingSaves()
                    }
                }
        }
    }
}
