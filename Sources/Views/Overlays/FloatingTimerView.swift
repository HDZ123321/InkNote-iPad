import SwiftUI

struct FloatingTimerView: View {
    let onClose: () -> Void

    enum TimerMode: String, CaseIterable, Identifiable {
        case countdown = "倒计时"
        case stopwatch = "秒表"
        var id: String { rawValue }
    }

    @State private var mode: TimerMode = .countdown
    @State private var presetMinutes: Int = 25
    @State private var remainingSeconds: Int = 25 * 60
    @State private var elapsedSeconds: Int = 0
    @State private var isRunning: Bool = false

    @State private var offset: CGSize = .zero
    @State private var dragStartOffset: CGSize? = nil
    @State private var isDragging: Bool = false

    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 12) {
            // Draggable header
            HStack {
                LiquidGlassTravellingTabs(
                    items: TimerMode.allCases,
                    selection: $mode,
                    title: \.rawValue,
                    darkSurface: true,
                    compact: true
                )

                Spacer()

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.16), in: Circle())
                }
                .buttonStyle(.plain)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { val in
                        if dragStartOffset == nil {
                            dragStartOffset = offset
                            isDragging = true
                        }
                        if let start = dragStartOffset {
                            offset = CGSize(
                                width: InkPhysics.rubberBandClamp(start.width + val.translation.width, min: -40, max: 960),
                                height: InkPhysics.rubberBandClamp(start.height + val.translation.height, min: -80, max: 560)
                            )
                        }
                    }
                    .onEnded { _ in
                        dragStartOffset = nil
                        isDragging = false
                        let cx = min(max(offset.width, -20), 920)
                        let cy = min(max(offset.height, -60), 520)
                        if cx != offset.width || cy != offset.height {
                            withAnimation(InkMotion.momentumSnap) {
                                offset = CGSize(width: cx, height: cy)
                            }
                        }
                    }
            )

            // Time readout
            Text(formattedDisplay)
                .font(.system(size: 42, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(mode == .countdown && remainingSeconds == 0 ? .orange : .white)
                .padding(.vertical, 4)

            if mode == .countdown && !isRunning {
                HStack(spacing: 8) {
                    ForEach([5, 15, 25, 45], id: \.self) { min in
                        Button("\(min)分") {
                            presetMinutes = min
                            remainingSeconds = min * 60
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(presetMinutes == min ? .black : .white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(presetMinutes == min ? Color.orange : Color.white.opacity(0.16), in: Capsule())
                        .buttonStyle(.liquidGlassPress(scale: 0.93))
                    }
                }
            }

            HStack(spacing: 12) {
                Button {
                    isRunning = false
                    if mode == .countdown {
                        remainingSeconds = presetMinutes * 60
                    } else {
                        elapsedSeconds = 0
                    }
                } label: {
                    Text("重置")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(Color.white.opacity(0.18), in: Capsule())
                }
                .buttonStyle(.liquidGlassPress(scale: 0.94))

                Button {
                    if mode == .countdown && remainingSeconds == 0 {
                        remainingSeconds = presetMinutes * 60
                    }
                    isRunning.toggle()
                } label: {
                    Text(isRunning ? "暂停" : "开始")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(isRunning ? Color.red.opacity(0.85) : Color.orange, in: Capsule())
                }
                .buttonStyle(.liquidGlassPress(scale: 0.94))
            }
        }
        .padding(16)
        .frame(width: 268)
        .darkLiquidGlassCard(cornerRadius: 28)
        .compositingGroup()
        .offset(x: offset.width, y: offset.height)
        .transaction { txn in
            if isDragging { txn.animation = nil }
        }
        .onReceive(ticker) { _ in
            guard isRunning else { return }
            if mode == .countdown {
                if remainingSeconds > 0 {
                    remainingSeconds -= 1
                } else {
                    isRunning = false
                }
            } else {
                elapsedSeconds += 1
            }
        }
    }

    private var formattedDisplay: String {
        let total = (mode == .countdown) ? remainingSeconds : elapsedSeconds
        let hrs = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hrs > 0 {
            return String(format: "%d:%02d:%02d", hrs, mins, secs)
        }
        return String(format: "%02d:%02d", mins, secs)
    }
}
