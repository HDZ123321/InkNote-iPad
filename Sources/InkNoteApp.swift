import SwiftUI
import UIKit

@main
struct InkNoteApp: App {
    @StateObject private var store = DraftStore()
    @ObservedObject private var powerSaving = PowerSavingState.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func syncMotionLight(phase: ScenePhase) {
        let shouldTrack = phase == .active
            && !powerSaving.isActive
            && !reduceMotion
            && store.settings.glassMotionTiltHighlight
            && store.settings.performanceProfile != .eco
        LiquidGlassMotionLight.shared.setEnabled(shouldTrack)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environment(
                    \.liquidGlassConfig,
                    LiquidGlassConfig(from: store.settings, powerSavingActive: powerSaving.isActive)
                )
                .preferredColorScheme(store.settings.appearanceMode.colorScheme)
                .onOpenURL { url in
                    if url.scheme?.lowercased() == "inknote" {
                        DiagnosticsService.log(.feature, level: .info, source: "AppURL", "收到应用深度链接: \(url.absoluteString)")
                        return
                    }
                    DiagnosticsService.log(.feature, level: .info, source: "AppURL", "收到外部文件分享: \(url.lastPathComponent)")
                    store.stageIncomingSharedFile(url)
                }
                .onAppear {
                    DiagnosticsService.shared.start(settings: store.settings)
                    store.consumeDocumentsInboxIfNeeded()
                    syncMotionLight(phase: scenePhase)
                }
                .onChange(of: store.settings) { _, newSettings in
                    DiagnosticsService.shared.applySettings(newSettings)
                    syncMotionLight(phase: scenePhase)
                }
                .onChange(of: powerSaving.isActive) { _, _ in
                    syncMotionLight(phase: scenePhase)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    DiagnosticsService.shared.markScenePhase(newPhase)
                    syncMotionLight(phase: newPhase)
                    if newPhase == .active {
                        store.consumeDocumentsInboxIfNeeded()
                    } else if newPhase == .inactive {
                        store.flushPendingSaves(synchronous: false)
                    } else if newPhase == .background {
                        var bgTaskID: UIBackgroundTaskIdentifier = .invalid
                        bgTaskID = UIApplication.shared.beginBackgroundTask(withName: "InkNoteBackgroundFlush") {
                            if bgTaskID != .invalid {
                                UIApplication.shared.endBackgroundTask(bgTaskID)
                                bgTaskID = .invalid
                            }
                        }
                        store.flushPendingSaves(synchronous: true)
                        if bgTaskID != .invalid {
                            UIApplication.shared.endBackgroundTask(bgTaskID)
                            bgTaskID = .invalid
                        }
                    }
                }
        }
    }
}
