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

    private let fadeDuration: TimeInterval = 1.15

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
            let now = timeline.date
            Canvas { context, _ in
                let active = points.filter { now.timeIntervalSince($0.time) < fadeDuration }
                let grouped = Dictionary(grouping: active, by: \.strokeId)

                for (_, strokePoints) in grouped {
                    guard strokePoints.count >= 2 else { continue }
                    for i in 1..<strokePoints.count {
                        let p0 = strokePoints[i - 1]
                        let p1 = strokePoints[i]
                        let age = now.timeIntervalSince(p1.time)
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
                    .onChanged { value in
                        headPoint = value.location
                        let nowTime = Date()
                        points.append(TrailPoint(point: value.location, time: nowTime, strokeId: currentStrokeId))
                        if points.count > 240 {
                            points.removeAll { nowTime.timeIntervalSince($0.time) > fadeDuration }
                        }
                    }
                    .onEnded { _ in
                        headPoint = nil
                        currentStrokeId = UUID()
                    }
            )
        }
    }
}
