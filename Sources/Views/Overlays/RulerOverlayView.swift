import SwiftUI

/// Interactive draggable & rotatable translucent on-canvas ruler (标尺).
struct RulerOverlayView: View {
    var containerSize: CGSize = CGSize(width: 1194, height: 834)
    let onClose: () -> Void

    @State private var position: CGSize = .zero
    @State private var dragStartPosition: CGSize? = nil
    @State private var isDragging: Bool = false
    @GestureState private var isDragGestureActive: Bool = false
    @State private var angleDegrees: Double = 0
    @GestureState private var gestureRotation: Angle = .zero

    private var rulerLength: CGFloat {
        min(520, max(280, containerSize.width - 64))
    }
    private let rulerHeight: CGFloat = 62

    private var dragBounds: (minX: CGFloat, maxX: CGFloat, minY: CGFloat, maxY: CGFloat) {
        let safeW = max(containerSize.width, 360)
        let safeH = max(containerSize.height, 420)
        let halfW = max(80, safeW * 0.5 - 64)
        let halfH = max(80, safeH * 0.5 - 76)
        return (-halfW, halfW, -halfH, halfH)
    }

    var body: some View {
        let totalAngle = normalizeDegrees(angleDegrees + gestureRotation.degrees)

        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.clear)
                .liquidGlassCard(cornerRadius: 14, clear: true)

            // Crisp measurement ticks along top & bottom edges
            Canvas { ctx, size in
                var tickPath = Path()
                let step: CGFloat = 10
                var x: CGFloat = 16
                var idx = 0
                while x <= size.width - 16 {
                    let isMajor = (idx % 5 == 0)
                    let tickH: CGFloat = isMajor ? 14 : 7
                    // Top edge tick
                    tickPath.move(to: CGPoint(x: x, y: 0))
                    tickPath.addLine(to: CGPoint(x: x, y: tickH))
                    // Bottom edge tick
                    tickPath.move(to: CGPoint(x: x, y: size.height))
                    tickPath.addLine(to: CGPoint(x: x, y: size.height - tickH))
                    x += step
                    idx += 1
                }
                ctx.stroke(tickPath, with: .color(Color.primary.opacity(0.45)), lineWidth: 1)
            }

            // Center controls (counter-rotated angle pill stays upright & readable at any angle!)
            HStack(spacing: 8) {
                Button {
                    withAnimation(.snappy) { angleDegrees = snapAngle(angleDegrees - 15) }
                } label: {
                    Image(systemName: "rotate.left")
                        .font(.caption.bold())
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .buttonStyle(.liquidGlassPress)

                Button {
                    withAnimation(.snappy) { angleDegrees = 0 }
                } label: {
                    Text("\(Int(totalAngle.rounded()))°")
                        .font(.caption.bold().monospacedDigit())
                        .padding(.horizontal, 10)
                        .frame(minHeight: 28)
                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                        .contentShape(Capsule())
                        .rotationEffect(.degrees(-totalAngle))
                }
                .buttonStyle(.liquidGlassPress)

                Button {
                    withAnimation(.snappy) { angleDegrees = snapAngle(angleDegrees + 15) }
                } label: {
                    Image(systemName: "rotate.right")
                        .font(.caption.bold())
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .buttonStyle(.liquidGlassPress)

                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .buttonStyle(.liquidGlassPress)
            }
            .foregroundStyle(.primary)
        }
        .frame(width: rulerLength, height: rulerHeight)
        .rotationEffect(.degrees(totalAngle))
        .offset(x: position.width, y: position.height)
        .transaction { txn in
            if isDragging { txn.animation = nil }
        }
        .gesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .updating($isDragGestureActive) { _, state, _ in
                    state = true
                }
                .onChanged { val in
                    if dragStartPosition == nil {
                        dragStartPosition = position
                        isDragging = true
                    }
                    if let start = dragStartPosition {
                        let b = dragBounds
                        position = CGSize(
                            width: InkPhysics.rubberBandClamp(start.width + val.translation.width, min: b.minX - 24, max: b.maxX + 24),
                            height: InkPhysics.rubberBandClamp(start.height + val.translation.height, min: b.minY - 24, max: b.maxY + 24)
                        )
                    }
                }
                .onEnded { _ in
                    finishRulerDrag()
                }
        )
        .simultaneousGesture(
            RotationGesture()
                .updating($gestureRotation) { value, state, _ in
                    state = value
                }
                .onEnded { angle in
                    angleDegrees = snapAngle(angleDegrees + angle.degrees)
                }
        )
        .onAppear {
            clampPositionToBounds(animated: false)
        }
        .onChange(of: containerSize) { _, _ in
            clampPositionToBounds(animated: false)
        }
        .onChange(of: isDragGestureActive) { _, active in
            if !active && isDragging {
                finishRulerDrag()
            }
        }
    }

    private func finishRulerDrag() {
        dragStartPosition = nil
        isDragging = false
        clampPositionToBounds(animated: true)
    }

    private func clampPositionToBounds(animated: Bool) {
        let b = dragBounds
        let cx = min(max(position.width, b.minX), b.maxX)
        let cy = min(max(position.height, b.minY), b.maxY)
        if cx != position.width || cy != position.height {
            if animated {
                withAnimation(InkMotion.momentumSnap) {
                    position = CGSize(width: cx, height: cy)
                }
            } else {
                position = CGSize(width: cx, height: cy)
            }
        }
    }

    private func normalizeDegrees(_ raw: Double) -> Double {
        var angle = raw.truncatingRemainder(dividingBy: 360.0)
        if angle > 180.0 { angle -= 360.0 }
        if angle <= -180.0 { angle += 360.0 }
        return angle
    }

    private func snapAngle(_ raw: Double) -> Double {
        let normalized = normalizeDegrees(raw)
        for snap in [-135.0, -90.0, -45.0, 0.0, 45.0, 90.0, 135.0, 180.0] {
            if abs(normalized - snap) < 4 {
                return snap
            }
        }
        if abs(normalized + 180.0) < 4 {
            return 180.0
        }
        return normalized
    }
}
