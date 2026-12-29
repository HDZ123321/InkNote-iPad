import SwiftUI
import PencilKit

// MARK: - Eraser Animation Controller (Live Scrub Ring + Trail + Crumbs + Erased Stroke Dissolve)

struct EraserTrailPoint: Identifiable {
    let id = UUID()
    let point: CGPoint
    let radius: CGFloat
    let createdAt: TimeInterval
}

struct EraserCrumbParticle: Identifiable {
    let id = UUID()
    let origin: CGPoint
    let velocity: CGVector
    let size: CGFloat
    let color: Color
    let createdAt: TimeInterval
    let lifetime: TimeInterval
}

struct ErasedStrokeGhost: Identifiable {
    let id = UUID()
    let points: [CGPoint]
    let color: Color
    let lineWidth: CGFloat
    let createdAt: TimeInterval
    let duration: TimeInterval
}

@MainActor
final class EraserAnimationController: ObservableObject {
    /// Only `isRunning` is `@Published` so 120-240Hz eraser point updates emit ZERO SwiftUI tree diffs!
    @Published private(set) var isRunning: Bool = false

    private(set) var isActive: Bool = false
    private(set) var currentPoint: CGPoint = .zero
    private(set) var eraserDiameter: CGFloat = 26.0
    private(set) var trailPoints: [EraserTrailPoint] = []
    private(set) var particles: [EraserCrumbParticle] = []
    private(set) var ghosts: [ErasedStrokeGhost] = []
    private(set) var holdSnapPoint: CGPoint? = nil
    private(set) var holdSnapTimestamp: TimeInterval = 0

    private var lastCrumbTime: TimeInterval = 0
    private var pruneWorkItem: DispatchWorkItem? = nil
    private var holdSnapClearWorkItem: DispatchWorkItem? = nil
    private var scrubWatchdogWorkItem: DispatchWorkItem? = nil

    private func refreshRunningState() {
        let shouldRun = isActive || holdSnapPoint != nil || !ghosts.isEmpty || !particles.isEmpty || !trailPoints.isEmpty
        if isRunning != shouldRun {
            isRunning = shouldRun
        }
    }

    func showHoldSnapHalo(at point: CGPoint) {
        holdSnapPoint = point
        holdSnapTimestamp = Date.timeIntervalSinceReferenceDate
        refreshRunningState()
        holdSnapClearWorkItem?.cancel()
        let clearItem = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.holdSnapPoint = nil
                self.refreshRunningState()
            }
        }
        holdSnapClearWorkItem = clearItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: clearItem)
    }

    func clearHoldSnapHalo() {
        holdSnapClearWorkItem?.cancel()
        holdSnapClearWorkItem = nil
        holdSnapPoint = nil
        refreshRunningState()
    }

    func cancelAllTimers() {
        pruneWorkItem?.cancel()
        pruneWorkItem = nil
        holdSnapClearWorkItem?.cancel()
        holdSnapClearWorkItem = nil
        scrubWatchdogWorkItem?.cancel()
        scrubWatchdogWorkItem = nil
        isActive = false
        holdSnapPoint = nil
        trailPoints.removeAll()
        particles.removeAll()
        ghosts.removeAll()
        refreshRunningState()
    }

    func shiftEffects(dx: CGFloat, dy: CGFloat) {
        guard dx != 0 || dy != 0 else { return }
        currentPoint = CGPoint(x: currentPoint.x + dx, y: currentPoint.y + dy)
        if let snap = holdSnapPoint {
            holdSnapPoint = CGPoint(x: snap.x + dx, y: snap.y + dy)
        }
        trailPoints = trailPoints.map {
            EraserTrailPoint(point: CGPoint(x: $0.point.x + dx, y: $0.point.y + dy), radius: $0.radius, createdAt: $0.createdAt)
        }
        particles = particles.map {
            EraserCrumbParticle(origin: CGPoint(x: $0.origin.x + dx, y: $0.origin.y + dy), velocity: $0.velocity, size: $0.size, color: $0.color, createdAt: $0.createdAt, lifetime: $0.lifetime)
        }
        ghosts = ghosts.map {
            ErasedStrokeGhost(points: $0.points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }, color: $0.color, lineWidth: $0.lineWidth, createdAt: $0.createdAt, duration: $0.duration)
        }
    }

    private func scheduleCleanup() {
        pruneWorkItem?.cancel()
        let now = Date.timeIntervalSinceReferenceDate
        let maxTrailLeft = trailPoints.map { 0.34 - (now - $0.createdAt) }.max() ?? 0
        let maxPartLeft = particles.map { $0.lifetime - (now - $0.createdAt) }.max() ?? 0
        let maxGhostLeft = ghosts.map { $0.duration - (now - $0.createdAt) }.max() ?? 0
        let maxRemaining = max(maxTrailLeft, max(maxPartLeft, maxGhostLeft))
        let delay = max(0.08, min(0.65, maxRemaining + 0.04))
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                let tickNow = Date.timeIntervalSinceReferenceDate
                self.prune(now: tickNow)
                self.refreshRunningState()
                if !self.isActive && (!self.trailPoints.isEmpty || !self.particles.isEmpty || !self.ghosts.isEmpty) {
                    self.scheduleCleanup()
                }
            }
        }
        pruneWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func bumpScrubWatchdog() {
        scrubWatchdogWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, self.isActive else { return }
                self.endScrub()
            }
        }
        scrubWatchdogWorkItem = item
        // Auto-terminate scrub ring if touch is interrupted by system gesture or double-tap tool switch
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: item)
    }

    func updateCursor(point: CGPoint, diameter: CGFloat, isDarkCanvas: Bool) {
        let now = Date.timeIntervalSinceReferenceDate
        isActive = true
        currentPoint = point
        eraserDiameter = max(14, diameter)
        bumpScrubWatchdog()
        trailPoints.append(EraserTrailPoint(point: point, radius: eraserDiameter * 0.52, createdAt: now))
        if trailPoints.count > 48 {
            trailPoints.removeFirst(trailPoints.count - 48)
        }

        // Emit soft rubber eraser crumbs while scrubbing
        if now - lastCrumbTime > 0.022 {
            lastCrumbTime = now
            let crumbColor = isDarkCanvas ? Color.white.opacity(0.65) : Color(red: 0.94, green: 0.56, blue: 0.54).opacity(0.75)
            for _ in 0..<2 {
                let angle = Double.random(in: 0...(2 * .pi))
                let speed = Double.random(in: 18...68)
                particles.append(
                    EraserCrumbParticle(
                        origin: CGPoint(
                            x: point.x + CGFloat.random(in: -eraserDiameter * 0.25...eraserDiameter * 0.25),
                            y: point.y + CGFloat.random(in: -eraserDiameter * 0.25...eraserDiameter * 0.25)
                        ),
                        velocity: CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed + 24),
                        size: CGFloat.random(in: 2.2...5.2),
                        color: Bool.random() ? crumbColor : Color.gray.opacity(0.45),
                        createdAt: now,
                        lifetime: Double.random(in: 0.30...0.52)
                    )
                )
            }
            prune(now: now)
        }
        refreshRunningState()
    }

    func endScrub() {
        scrubWatchdogWorkItem?.cancel()
        scrubWatchdogWorkItem = nil
        isActive = false
        prune(now: Date.timeIntervalSinceReferenceDate)
        refreshRunningState()
        scheduleCleanup()
    }

    /// Captures erased PencilKit strokes so they smoothly dissolve & scatter into ink dust instead of vanishing abruptly.
    func animateErasedStrokes(_ removedStrokes: [PKStroke]) {
        guard !removedStrokes.isEmpty else { return }
        let now = Date.timeIntervalSinceReferenceDate

        for stroke in removedStrokes.prefix(24) {
            var sampled: [CGPoint] = []
            let path = stroke.path
            let count = path.count
            guard count > 0 else { continue }
            let strideStep = max(1, count / 48)
            var idx = 0
            while idx < count {
                let pt = path[idx].location.applying(stroke.transform)
                sampled.append(pt)
                idx += strideStep
            }
            if let last = path.last {
                sampled.append(last.location.applying(stroke.transform))
            }

            let inkColor = Color(uiColor: stroke.ink.color)
            let txScale = max(0.3, hypot(stroke.transform.a, stroke.transform.b))
            let approxWidth = max(2.2, min(28.0, (path.first?.size.width ?? 3.5) * txScale))
            ghosts.append(
                ErasedStrokeGhost(
                    points: sampled,
                    color: inkColor,
                    lineWidth: approxWidth,
                    createdAt: now,
                    duration: 0.36
                )
            )

            // Scatter ink-tinted dust particles evenly along the erased stroke (including long geometric segments >24pt!)
            var particleAnchors: [CGPoint] = []
            if sampled.count >= 2 {
                for segIdx in 0..<(sampled.count - 1) {
                    let a = sampled[segIdx]
                    let b = sampled[segIdx + 1]
                    let segLen = hypot(b.x - a.x, b.y - a.y)
                    if segLen > 24.0 {
                        let subCount = min(10, Int((segLen / 22.0).rounded(.up)))
                        for s in 0..<subCount {
                            let frac = CGFloat(s) / CGFloat(subCount)
                            particleAnchors.append(CGPoint(x: a.x + (b.x - a.x) * frac, y: a.y + (b.y - a.y) * frac))
                        }
                    } else {
                        particleAnchors.append(a)
                    }
                }
                if let lastPt = sampled.last { particleAnchors.append(lastPt) }
            } else {
                particleAnchors = sampled
            }

            let particleStep = max(1, particleAnchors.count / 10)
            for pIdx in stride(from: 0, to: particleAnchors.count, by: particleStep) {
                let pt = particleAnchors[pIdx]
                let angle = Double.random(in: 0...(2 * .pi))
                let speed = Double.random(in: 20...75)
                particles.append(
                    EraserCrumbParticle(
                        origin: pt,
                        velocity: CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed - 10),
                        size: CGFloat.random(in: 2.5...5.5),
                        color: inkColor.opacity(0.75),
                        createdAt: now,
                        lifetime: Double.random(in: 0.32...0.55)
                    )
                )
            }
        }
        prune(now: now)
        refreshRunningState()
        scheduleCleanup()
    }

    func hasActiveEffects(at now: TimeInterval) -> Bool {
        if isActive { return true }
        if trailPoints.contains(where: { now - $0.createdAt < 0.28 }) { return true }
        if particles.contains(where: { now - $0.createdAt < $0.lifetime }) { return true }
        if ghosts.contains(where: { now - $0.createdAt < $0.duration }) { return true }
        return false
    }

    private func prune(now: TimeInterval) {
        trailPoints.removeAll { now - $0.createdAt > 0.32 }
        particles.removeAll { now - $0.createdAt > $0.lifetime }
        ghosts.removeAll { now - $0.createdAt > $0.duration }
        if particles.count > 220 {
            particles.removeFirst(particles.count - 220)
        }
        if ghosts.count > 36 {
            ghosts.removeFirst(ghosts.count - 36)
        }
        if holdSnapPoint != nil && now - holdSnapTimestamp > 3.0 {
            holdSnapPoint = nil
        }
    }
}

/// Transparent Screen-space overlay rendered over InfiniteCanvasView to animate erasing with zero latency & minimal VRAM.
struct EraserAnimationOverlayView: View {
    @ObservedObject var controller: EraserAnimationController
    let canvasController: InfiniteCanvasController
    let isDarkCanvas: Bool

    var body: some View {
        TimelineView(.animation(paused: !controller.isRunning)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            let zoom = max(0.15, canvasController.currentLiveZoomScale)
            Canvas { ctx, _ in
                // 0. Perfect-Shape Hold-to-Snap luminous pulse ring
                if let snapCanvasPt = controller.holdSnapPoint {
                    let snapPt = canvasController.canvasToScreen(snapCanvasPt)
                    let pulse = 0.5 + 0.5 * sin((now - controller.holdSnapTimestamp) * 8.0)
                    let r: CGFloat = 15 + CGFloat(pulse) * 6
                    let rect = CGRect(x: snapPt.x - r, y: snapPt.y - r, width: r * 2, height: r * 2)
                    ctx.fill(Path(ellipseIn: rect), with: .color(Color.accentColor.opacity(0.18)))
                    ctx.stroke(Path(ellipseIn: rect), with: .color(Color.accentColor.opacity(0.85)), lineWidth: 2.0)
                }

                // 1. Dissolving ghost strokes (fade out + gentle expansion instead of instant blink-out)
                for ghost in controller.ghosts {
                    let age = now - ghost.createdAt
                    guard age >= 0 && age < ghost.duration, ghost.points.count >= 1 else { continue }
                    let t = age / ghost.duration
                    let alpha = pow(1.0 - t, 1.6)
                    let driftY = CGFloat(t * 7.0)

                    var path = Path()
                    if ghost.points.count == 1 {
                        let p = canvasController.canvasToScreen(ghost.points[0])
                        let r = max(2.0, ghost.lineWidth * zoom) * (0.5 + CGFloat(t) * 0.4)
                        path.addEllipse(in: CGRect(x: p.x - r, y: p.y - r + driftY, width: r * 2, height: r * 2))
                        ctx.fill(path, with: .color(ghost.color.opacity(alpha * 0.85)))
                    } else {
                        let first = canvasController.canvasToScreen(ghost.points[0])
                        path.move(to: CGPoint(x: first.x, y: first.y + driftY))
                        for pt in ghost.points.dropFirst() {
                            let sp = canvasController.canvasToScreen(pt)
                            path.addLine(to: CGPoint(x: sp.x, y: sp.y + driftY))
                        }
                        ctx.stroke(
                            path,
                            with: .color(ghost.color.opacity(alpha * 0.88)),
                            style: StrokeStyle(lineWidth: max(1.5, ghost.lineWidth * zoom) * (1.0 - CGFloat(t) * 0.35), lineCap: .round, lineJoin: .round)
                        )
                    }
                }

                // 2. Soft frosted wipe trail behind eraser
                let trailColor = isDarkCanvas ? Color.white : Color(red: 0.96, green: 0.54, blue: 0.52)
                for tp in controller.trailPoints {
                    let age = now - tp.createdAt
                    guard age >= 0 && age < 0.24 else { continue }
                    let t = age / 0.24
                    let alpha = (1.0 - t) * 0.20
                    let sp = canvasController.canvasToScreen(tp.point)
                    let r = tp.radius * zoom * (1.0 - CGFloat(t) * 0.35)
                    let rect = CGRect(x: sp.x - r, y: sp.y - r, width: r * 2, height: r * 2)
                    ctx.fill(Path(ellipseIn: rect), with: .color(trailColor.opacity(alpha)))
                }

                // 3. Flying rubber crumbs & dissolved ink dust (screen-speed normalized across 0.2x..4x zoom)
                let invZoom = 1.0 / max(0.35, min(2.5, zoom))
                for p in controller.particles {
                    let age = now - p.createdAt
                    guard age >= 0 && age < p.lifetime else { continue }
                    let t = age / p.lifetime
                    let alpha = (1.0 - t)
                    let canvasX = p.origin.x + p.velocity.dx * invZoom * CGFloat(age)
                    let canvasY = p.origin.y + p.velocity.dy * invZoom * CGFloat(age) + CGFloat(0.5 * 95.0 * age * age) * invZoom
                    let sp = canvasController.canvasToScreen(CGPoint(x: canvasX, y: canvasY))
                    let s = max(2.0, min(9.0, p.size * (0.65 + 0.35 * zoom))) * (1.0 - CGFloat(t) * 0.45)
                    let rect = CGRect(x: sp.x - s / 2, y: sp.y - s / 2, width: s, height: s)
                    ctx.fill(Path(ellipseIn: rect), with: .color(p.color.opacity(alpha)))
                }

                // 4. Live translucent circular eraser ring right under the tip
                if controller.isActive {
                    let sp = canvasController.canvasToScreen(controller.currentPoint)
                    let diameter = max(14, controller.eraserDiameter * zoom)
                    let r = diameter / 2
                    let rect = CGRect(
                        x: sp.x - r,
                        y: sp.y - r,
                        width: diameter,
                        height: diameter
                    )
                    ctx.fill(
                        Path(ellipseIn: rect),
                        with: .color((isDarkCanvas ? Color.white : Color(red: 0.98, green: 0.85, blue: 0.85)).opacity(0.24))
                    )
                    ctx.stroke(
                        Path(ellipseIn: rect),
                        with: .color((isDarkCanvas ? Color.white : Color(red: 0.90, green: 0.40, blue: 0.40)).opacity(0.85)),
                        style: StrokeStyle(lineWidth: 1.8, dash: [4, 3])
                    )
                }
            }
            .allowsHitTesting(false)
        }
        .allowsHitTesting(false)
        .onDisappear {
            controller.cancelAllTimers()
        }
    }
}
