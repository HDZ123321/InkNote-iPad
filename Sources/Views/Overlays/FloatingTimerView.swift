import AudioToolbox
import SwiftUI
import UIKit

/// Persistent wall-clock accurate controller for both Countdown (Pomodoro) and Stopwatch modes.
/// Owned as `@StateObject` by `CanvasWorkspaceView` so hiding/reopening `FloatingTimerView`
/// never resets or interrupts an active timer.
@MainActor
final class FocusTimerController: ObservableObject {
    enum TimerMode: String, CaseIterable, Identifiable {
        case countdown = "倒计时"
        case stopwatch = "秒表"
        var id: String { rawValue }
    }

    @Published var mode: TimerMode = .countdown

    // Countdown state (independent wall-clock endDate with sub-second precision to prevent pause/resume drift)
    @Published var presetMinutes: Int = 25
    @Published var remainingSeconds: Int = 25 * 60
    @Published var isCountdownRunning: Bool = false
    @Published var didFinishCountdown: Bool = false
    private var remainingInterval: TimeInterval = 25 * 60
    private var countdownEndDate: Date? = nil

    // Stopwatch state (completely independent from countdown)
    @Published var elapsedSeconds: Int = 0
    @Published var isStopwatchRunning: Bool = false
    private var stopwatchStartDate: Date? = nil
    private var stopwatchAccumulated: TimeInterval = 0

    // Single lightweight wall-clock sync timer (only active while running)
    nonisolated(unsafe) private var tickTimer: Timer? = nil

    deinit {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    var isCurrentModeRunning: Bool {
        mode == .countdown ? isCountdownRunning : isStopwatchRunning
    }

    var isAnyRunning: Bool {
        isCountdownRunning || isStopwatchRunning
    }

    var formattedDisplay: String {
        let total = (mode == .countdown) ? remainingSeconds : elapsedSeconds
        return Self.formatSeconds(total)
    }

    /// Compact readout for the minimized toolbar indicator (prioritizes running mode).
    var activeCompactReadout: String? {
        if isCountdownRunning {
            return Self.formatSeconds(remainingSeconds)
        }
        if isStopwatchRunning {
            return Self.formatSeconds(elapsedSeconds)
        }
        if didFinishCountdown {
            return "时间到"
        }
        return nil
    }

    static func formatSeconds(_ total: Int) -> String {
        let clamped = max(0, total)
        let hrs = clamped / 3600
        let mins = (clamped % 3600) / 60
        let secs = clamped % 60
        if hrs > 0 {
            return String(format: "%d:%02d:%02d", hrs, mins, secs)
        }
        return String(format: "%02d:%02d", mins, secs)
    }

    func setPreset(minutes: Int) {
        let clamped = max(1, min(180, minutes))
        presetMinutes = clamped
        isCountdownRunning = false
        countdownEndDate = nil
        didFinishCountdown = false
        remainingInterval = TimeInterval(clamped * 60)
        remainingSeconds = clamped * 60
        updateTickTimerState()
    }

    func adjustCountdown(deltaMinutes: Int) {
        guard !isCountdownRunning else { return }
        let baseMinutes: Int
        if remainingSeconds <= 0 {
            baseMinutes = presetMinutes
        } else {
            baseMinutes = max(1, Int((Double(remainingSeconds) / 60.0).rounded()))
        }
        let nextMinutes = max(1, min(180, baseMinutes + deltaMinutes))
        presetMinutes = nextMinutes
        remainingInterval = TimeInterval(nextMinutes * 60)
        remainingSeconds = nextMinutes * 60
        didFinishCountdown = false
    }

    func toggleStartPause() {
        switch mode {
        case .countdown:
            if isCountdownRunning {
                pauseCountdown()
            } else {
                startCountdown()
            }
        case .stopwatch:
            if isStopwatchRunning {
                pauseStopwatch()
            } else {
                startStopwatch()
            }
        }
        updateTickTimerState()
    }

    func resetCurrentMode() {
        switch mode {
        case .countdown:
            isCountdownRunning = false
            countdownEndDate = nil
            didFinishCountdown = false
            remainingInterval = TimeInterval(presetMinutes * 60)
            remainingSeconds = presetMinutes * 60
        case .stopwatch:
            isStopwatchRunning = false
            stopwatchStartDate = nil
            stopwatchAccumulated = 0
            elapsedSeconds = 0
        }
        updateTickTimerState()
    }

    func dismissFinishedAndRestart() {
        didFinishCountdown = false
        remainingInterval = TimeInterval(presetMinutes * 60)
        remainingSeconds = presetMinutes * 60
        startCountdown()
        updateTickTimerState()
    }

    func dismissFinishedBadge() {
        didFinishCountdown = false
        if remainingSeconds == 0 {
            remainingInterval = TimeInterval(presetMinutes * 60)
            remainingSeconds = presetMinutes * 60
        }
    }

    func syncWallClock() {
        if isCountdownRunning, let end = countdownEndDate {
            let exactLeft = max(0, end.timeIntervalSinceNow)
            remainingInterval = exactLeft
            let left = Int(ceil(exactLeft))
            if exactLeft <= 0.05 || left == 0 {
                completeCountdown()
            } else if left != remainingSeconds {
                remainingSeconds = left
            }
        }

        if isStopwatchRunning, let start = stopwatchStartDate {
            let total = stopwatchAccumulated + max(0, Date().timeIntervalSince(start))
            let sec = Int(total.rounded(.down))
            if sec != elapsedSeconds {
                elapsedSeconds = sec
            }
        }

        updateTickTimerState()
    }

    func invalidateTickTimer() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    // MARK: - Private Mode Helpers

    private func startCountdown() {
        if remainingInterval <= 0.05 || remainingSeconds <= 0 {
            remainingInterval = TimeInterval(presetMinutes * 60)
            remainingSeconds = presetMinutes * 60
        }
        didFinishCountdown = false
        countdownEndDate = Date().addingTimeInterval(remainingInterval)
        isCountdownRunning = true
    }

    private func pauseCountdown() {
        if let end = countdownEndDate {
            let exactLeft = max(0, end.timeIntervalSinceNow)
            if exactLeft <= 0.05 {
                completeCountdown()
                return
            }
            remainingInterval = exactLeft
            remainingSeconds = Int(ceil(exactLeft))
        }
        countdownEndDate = nil
        isCountdownRunning = false
    }

    private func completeCountdown() {
        remainingInterval = 0
        remainingSeconds = 0
        isCountdownRunning = false
        countdownEndDate = nil
        didFinishCountdown = true

        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(.success)
        AudioServicesPlaySystemSound(1005)

        DiagnosticsService.log(.feature, level: .info, source: "FocusTimer", "倒计时结束 (\(presetMinutes) 分钟)")
    }

    private func startStopwatch() {
        stopwatchStartDate = Date()
        isStopwatchRunning = true
    }

    private func pauseStopwatch() {
        if let start = stopwatchStartDate {
            stopwatchAccumulated += max(0, Date().timeIntervalSince(start))
            elapsedSeconds = Int(stopwatchAccumulated.rounded(.down))
        }
        stopwatchStartDate = nil
        isStopwatchRunning = false
    }

    private func updateTickTimerState() {
        if isAnyRunning {
            guard tickTimer == nil else { return }
            let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] t in
                guard let self else {
                    t.invalidate()
                    return
                }
                Task { @MainActor [weak self] in
                    self?.syncWallClock()
                }
            }
            timer.tolerance = 0.05
            RunLoop.main.add(timer, forMode: .common)
            tickTimer = timer
        } else {
            invalidateTickTimer()
        }
    }
}

// MARK: - Floating Timer View

struct FloatingTimerView: View {
    @ObservedObject var controller: FocusTimerController
    var containerSize: CGSize = CGSize(width: 1194, height: 834)
    var originInset: CGSize = CGSize(width: 22, height: 84)
    let onClose: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    private let cardWidth: CGFloat = 296
    private let presetOptions = [5, 15, 25, 45, 60]
    private let adjustDeltas = [-5, -1, 1, 5]

    @State private var offset: CGSize = .zero
    @State private var dragStartOffset: CGSize? = nil
    @State private var isDragging: Bool = false
    @GestureState private var isWindowGestureActive: Bool = false

    private var dragBounds: (minX: CGFloat, maxX: CGFloat, minY: CGFloat, maxY: CGFloat) {
        let safeW = max(containerSize.width, 360)
        let safeH = max(containerSize.height, 420)
        let estimatedCardH: CGFloat = (controller.mode == .countdown && !controller.isCountdownRunning) ? 310 : 220
        let minX: CGFloat = 8 - originInset.width
        let maxX: CGFloat = max(minX, safeW - cardWidth - 14 - originInset.width)
        let minY: CGFloat = 16 - originInset.height
        let maxY: CGFloat = max(minY, safeH - estimatedCardH - 16 - originInset.height)
        return (minX, maxX, minY, maxY)
    }

    private var windowDragGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .updating($isWindowGestureActive) { _, state, _ in
                state = true
            }
            .onChanged { val in
                if dragStartOffset == nil {
                    dragStartOffset = offset
                    isDragging = true
                }
                if let start = dragStartOffset {
                    let b = dragBounds
                    offset = CGSize(
                        width: InkPhysics.rubberBandClamp(start.width + val.translation.width, min: b.minX - 20, max: b.maxX + 20),
                        height: InkPhysics.rubberBandClamp(start.height + val.translation.height, min: b.minY - 20, max: b.maxY + 20)
                    )
                }
            }
            .onEnded { _ in
                finishWindowDrag()
            }
    }

    private func finishWindowDrag() {
        dragStartOffset = nil
        isDragging = false
        clampOffsetToBounds(animated: true)
    }

    private func clampOffsetToBounds(animated: Bool) {
        let b = dragBounds
        let cx = min(max(offset.width, b.minX), b.maxX)
        let cy = min(max(offset.height, b.minY), b.maxY)
        if cx != offset.width || cy != offset.height {
            if animated {
                withAnimation(InkMotion.momentumSnap) {
                    offset = CGSize(width: cx, height: cy)
                }
            } else {
                offset = CGSize(width: cx, height: cy)
            }
        }
    }

    var body: some View {
        let isRunning = controller.isCurrentModeRunning

        VStack(spacing: 12) {
            // Header: Travelling Tabs stay completely free of the window drag gesture
            HStack(spacing: 8) {
                LiquidGlassTravellingTabs(
                    items: FocusTimerController.TimerMode.allCases,
                    selection: $controller.mode,
                    title: \.rawValue,
                    darkSurface: true,
                    compact: true,
                    embeddedInGlass: true
                )
                .fixedSize(horizontal: true, vertical: true)

                // Dedicated drag handle spacer between tabs and close button (strictly fixed 32pt height so Color.clear never expands!)
                ZStack {
                    Color.clear
                    Capsule()
                        .fill(Color.white.opacity(isDragging ? 0.55 : 0.28))
                        .frame(width: 24, height: 4)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .contentShape(Rectangle())
                .gesture(windowDragGesture)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.16), in: Circle())
                }
                .buttonStyle(.liquidGlassPress(material: .tinted))
            }

            // Time readout (also draggable for effortless window repositioning)
            Text(controller.formattedDisplay)
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(controller.mode == .countdown && (controller.remainingSeconds == 0 || controller.didFinishCountdown) ? .orange : .white)
                .padding(.vertical, 2)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(windowDragGesture)

            // Finished countdown glowing pill badge
            if controller.didFinishCountdown {
                Button {
                    withAnimation(.snappy) {
                        controller.dismissFinishedBadge()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bell.badge.fill")
                            .font(.caption.bold())
                        Text("时间到！")
                            .font(.caption.bold())
                        Text("轻点重置")
                            .font(.caption2.weight(.medium))
                            .opacity(0.85)
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Color.orange, in: Capsule())
                    .shadow(color: Color.orange.opacity(0.65), radius: 10, y: 2)
                }
                .buttonStyle(.liquidGlassPress(material: .tinted))
                .transition(.scale.combined(with: .opacity))
            }

            // Countdown presets & fine-tuning (only when paused in countdown mode)
            if controller.mode == .countdown && !controller.isCountdownRunning {
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        ForEach(presetOptions, id: \.self) { min in
                            let isSelected = controller.presetMinutes == min && controller.remainingSeconds == min * 60
                            Button {
                                controller.setPreset(minutes: min)
                            } label: {
                                Text("\(min)分")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(isSelected ? .black : .white)
                                    .frame(maxWidth: .infinity, minHeight: 28)
                                    .background(isSelected ? Color.orange : Color.white.opacity(0.16), in: Capsule())
                            }
                            .buttonStyle(.liquidGlassPress(material: .tinted))
                        }
                    }

                    HStack(spacing: 6) {
                        ForEach(adjustDeltas, id: \.self) { delta in
                            Button {
                                controller.adjustCountdown(deltaMinutes: delta)
                            } label: {
                                Text(delta > 0 ? "+\(delta)分" : "\(delta)分")
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.92))
                                    .frame(maxWidth: .infinity, minHeight: 26)
                                    .background(Color.white.opacity(0.11), in: Capsule())
                            }
                            .buttonStyle(.liquidGlassPress(material: .tinted))
                        }
                    }
                }
            }

            // Primary actions
            HStack(spacing: 12) {
                Button {
                    controller.resetCurrentMode()
                } label: {
                    Text("重置")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(Color.white.opacity(0.18), in: Capsule())
                }
                .buttonStyle(.liquidGlassPress(material: .tinted))

                Button {
                    controller.toggleStartPause()
                } label: {
                    Text(isRunning ? "暂停" : (controller.mode == .countdown && controller.didFinishCountdown ? "重新开始" : "开始"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(isRunning ? Color.red.opacity(0.85) : Color.orange, in: Capsule())
                }
                .buttonStyle(.liquidGlassPress(material: .tinted))
            }
        }
        .padding(16)
        .frame(width: cardWidth)
        .darkLiquidGlassCard(cornerRadius: 28)
        .offset(x: offset.width, y: offset.height)
        .transaction { txn in
            if isDragging { txn.animation = nil }
        }
        .onAppear {
            controller.syncWallClock()
            clampOffsetToBounds(animated: false)
        }
        .onChange(of: containerSize) { _, _ in
            clampOffsetToBounds(animated: false)
        }
        .onChange(of: controller.mode) { _, _ in
            clampOffsetToBounds(animated: true)
        }
        .onChange(of: controller.isCountdownRunning) { _, _ in
            clampOffsetToBounds(animated: true)
        }
        .onChange(of: controller.didFinishCountdown) { _, _ in
            clampOffsetToBounds(animated: true)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                controller.invalidateTickTimer()
            } else if phase == .active {
                controller.syncWallClock()
            }
        }
        .onChange(of: isWindowGestureActive) { _, active in
            if !active && isDragging {
                finishWindowDrag()
            }
        }
    }
}
