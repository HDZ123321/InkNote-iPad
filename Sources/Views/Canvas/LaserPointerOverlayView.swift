import SwiftUI

struct LaserPointerOverlayView: View {
    struct TrailPoint: Identifiable {
        let id = UUID()
        let point: CGPoint
        let time: Date
        let strokeId: UUID
    }

    var laserColor: Color = .red
    @State private var points: [TrailPoint] = []
    @State private var currentStrokeId = UUID()
    @State private var headPoint: CGPoint? = nil
    @State private var isAnimatingFade: Bool = false
    @State private var idleStopTask: Task<Void, Never>? = nil
    @GestureState private var isDraggingLaser: Bool = false

    private let fadeDuration: TimeInterval = 1.15

    private func finishLaserStroke() {
        headPoint = nil
        currentStrokeId = UUID()
        idleStopTask?.cancel()
        let delayNs = UInt64((fadeDuration + 0.15) * 1_000_000_000)
        idleStopTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled else { return }
            let now = Date()
            points.removeAll { now.timeIntervalSince($0.time) >= fadeDuration }
            if headPoint == nil && points.isEmpty {
                isAnimatingFade = false
            }
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isAnimatingFade && headPoint == nil)) { timeline in
            let now = timeline.date
            Canvas { context, _ in
                // Draw ordered segments directly without per-frame Dictionary allocation
                if points.count >= 2 {
                    for i in 1..<points.count {
                        let p0 = points[i - 1]
                        let p1 = points[i]
                        guard p0.strokeId == p1.strokeId else { continue }
                        let age = now.timeIntervalSince(p1.time)
                        guard age >= 0 && age < fadeDuration else { continue }
                        let progress = max(0, 1.0 - age / fadeDuration)
                        var seg = Path()
                        seg.move(to: p0.point)
                        seg.addLine(to: p1.point)

                        // Outer glow
                        context.stroke(
                            seg,
                            with: .color(laserColor.opacity(progress * 0.45)),
                            style: StrokeStyle(lineWidth: 12 * progress + 3, lineCap: .round, lineJoin: .round)
                        )
                        // Bright inner core
                        context.stroke(
                            seg,
                            with: .color(Color.white.opacity(progress * 0.9)),
                            style: StrokeStyle(lineWidth: 4 * progress + 1, lineCap: .round, lineJoin: .round)
                        )
                    }
                }

                if let head = headPoint {
                    let dotRect = CGRect(x: head.x - 7, y: head.y - 7, width: 14, height: 14)
                    context.fill(Path(ellipseIn: dotRect), with: .color(laserColor))
                    let coreRect = CGRect(x: head.x - 3.5, y: head.y - 3.5, width: 7, height: 7)
                    context.fill(Path(ellipseIn: coreRect), with: .color(.white))
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isDraggingLaser) { _, state, _ in
                        state = true
                    }
                    .onChanged { value in
                        idleStopTask?.cancel()
                        idleStopTask = nil
                        if !isAnimatingFade {
                            isAnimatingFade = true
                        }
                        headPoint = value.location
                        let nowTime = Date()
                        points.append(TrailPoint(point: value.location, time: nowTime, strokeId: currentStrokeId))
                        if points.count > 240 {
                            points.removeAll { nowTime.timeIntervalSince($0.time) > fadeDuration }
                            if points.count > 240 {
                                points.removeFirst(points.count - 240)
                            }
                        }
                    }
                    .onEnded { _ in
                        finishLaserStroke()
                    }
            )
        }
        .onChange(of: isDraggingLaser) { _, active in
            if !active && headPoint != nil {
                finishLaserStroke()
            }
        }
        .onDisappear {
            idleStopTask?.cancel()
            idleStopTask = nil
            headPoint = nil
            points.removeAll()
            isAnimatingFade = false
        }
    }
}
