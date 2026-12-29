import SwiftUI

@MainActor
private final class LaserPointerTrailBuffer: ObservableObject {
    struct TrailPoint {
        let point: CGPoint
        let time: Date
        let strokeId: UUID
    }

    /// Only `isRunning` is published so 120-240Hz pointer movement triggers ZERO SwiftUI view diffs!
    @Published private(set) var isRunning: Bool = false

    private(set) var points: [TrailPoint] = []
    private(set) var headPoint: CGPoint? = nil
    private var currentStrokeId = UUID()
    private var idleStopTask: Task<Void, Never>? = nil
    let fadeDuration: TimeInterval = 1.15

    func addPoint(_ location: CGPoint) {
        idleStopTask?.cancel()
        idleStopTask = nil
        if !isRunning { isRunning = true }
        headPoint = location
        let now = Date()
        if let last = points.last, last.strokeId == currentStrokeId {
            let d = hypot(location.x - last.point.x, location.y - last.point.y)
            if d < 2.5 { return }
        }
        points.append(TrailPoint(point: location, time: now, strokeId: currentStrokeId))
        if points.count > 260 {
            points.removeAll { now.timeIntervalSince($0.time) > fadeDuration }
            if points.count > 260 {
                points.removeFirst(points.count - 260)
            }
        }
    }

    func finishStroke() {
        headPoint = nil
        currentStrokeId = UUID()
        scheduleFadeCompletion()
    }

    func reset() {
        idleStopTask?.cancel()
        idleStopTask = nil
        headPoint = nil
        points.removeAll()
        if isRunning { isRunning = false }
    }

    private func scheduleFadeCompletion() {
        idleStopTask?.cancel()
        let now = Date()
        let maxRemaining = points.map { fadeDuration - now.timeIntervalSince($0.time) }.max() ?? 0
        let waitSec = max(0.10, maxRemaining + 0.06)
        let delayNs = UInt64(waitSec * 1_000_000_000)
        idleStopTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard let self, !Task.isCancelled else { return }
            let checkNow = Date()
            self.points.removeAll { checkNow.timeIntervalSince($0.time) >= self.fadeDuration }
            if self.headPoint == nil {
                if self.points.isEmpty {
                    if self.isRunning { self.isRunning = false }
                } else {
                    self.scheduleFadeCompletion()
                }
            }
        }
    }
}

struct LaserPointerOverlayView: View {
    var laserColor: Color = .red
    @StateObject private var buffer = LaserPointerTrailBuffer()
    @GestureState private var isDraggingLaser: Bool = false

    var body: some View {
        TimelineView(.animation(paused: !buffer.isRunning)) { timeline in
            let now = timeline.date
            let pts = buffer.points
            let fadeDuration = buffer.fadeDuration
            Canvas { context, _ in
                // Bucket segments into 6 alpha tiers so draw calls stay <= 12 instead of 480/frame
                let bucketCount = 6
                if pts.count >= 2 {
                    var buckets = Array(repeating: Path(), count: bucketCount)
                    var hasAnyInBucket = Array(repeating: false, count: bucketCount)
                    var lastPointInBucket = Array<CGPoint?>(repeating: nil, count: bucketCount)
                    var lastStrokeInBucket = Array<UUID?>(repeating: nil, count: bucketCount)
                    for i in 1..<pts.count {
                        let p0 = pts[i - 1]
                        let p1 = pts[i]
                        guard p0.strokeId == p1.strokeId else { continue }
                        let age = now.timeIntervalSince(p1.time)
                        guard age >= 0 && age < fadeDuration else { continue }
                        let progress = max(0, min(0.999, 1.0 - age / fadeDuration))
                        let b = Int(progress * Double(bucketCount))
                        if lastStrokeInBucket[b] == p0.strokeId, let prevPt = lastPointInBucket[b],
                           abs(prevPt.x - p0.point.x) < 0.1 && abs(prevPt.y - p0.point.y) < 0.1 {
                            buckets[b].addLine(to: p1.point)
                        } else {
                            buckets[b].move(to: p0.point)
                            buckets[b].addLine(to: p1.point)
                        }
                        lastPointInBucket[b] = p1.point
                        lastStrokeInBucket[b] = p0.strokeId
                        hasAnyInBucket[b] = true
                    }
                    for b in 0..<bucketCount where hasAnyInBucket[b] {
                        let progress = (Double(b) + 0.5) / Double(bucketCount)
                        let path = buckets[b]
                        context.stroke(
                            path,
                            with: .color(laserColor.opacity(progress * 0.46)),
                            style: StrokeStyle(lineWidth: 12 * progress + 3, lineCap: .round, lineJoin: .round)
                        )
                        context.stroke(
                            path,
                            with: .color(Color.white.opacity(progress * 0.90)),
                            style: StrokeStyle(lineWidth: 4 * progress + 1, lineCap: .round, lineJoin: .round)
                        )
                    }
                }

                if let head = buffer.headPoint {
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
                        buffer.addPoint(value.location)
                    }
                    .onEnded { _ in
                        buffer.finishStroke()
                    }
            )
        }
        .onChange(of: isDraggingLaser) { _, active in
            if !active && buffer.headPoint != nil {
                buffer.finishStroke()
            }
        }
        .onDisappear {
            buffer.reset()
        }
    }
}
