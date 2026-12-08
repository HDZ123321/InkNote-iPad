import SwiftUI

/// Interactive draggable & rotatable translucent on-canvas ruler (标尺).
struct RulerOverlayView: View {
    let onClose: () -> Void

    @State private var position: CGSize = .zero
    @State private var dragStartPosition: CGSize? = nil
    @State private var isDragging: Bool = false
    @State private var angleDegrees: Double = 0
    @State private var gestureRotation: Angle = .zero

    private let rulerLength: CGFloat = 520
    private let rulerHeight: CGFloat = 62

    var body: some View {
        let totalAngle = angleDegrees + gestureRotation.degrees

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

            // Center controls
            HStack(spacing: 12) {
                Button {
                    withAnimation(.snappy) { angleDegrees = snapAngle(angleDegrees - 15) }
                } label: {
                    Image(systemName: "rotate.left")
                        .font(.caption.bold())
                }
                .buttonStyle(.plain)

                Text("\(Int(totalAngle.rounded()))°")
                    .font(.caption.bold().monospacedDigit())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.15), in: Capsule())
                    .onTapGesture {
                        withAnimation(.snappy) { angleDegrees = 0 }
                    }

                Button {
                    withAnimation(.snappy) { angleDegrees = snapAngle(angleDegrees + 15) }
                } label: {
                    Image(systemName: "rotate.right")
                        .font(.caption.bold())
                }
                .buttonStyle(.plain)

                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(.primary)
        }
        .frame(width: rulerLength, height: rulerHeight)
        .rotationEffect(.degrees(totalAngle))
        .compositingGroup()
        .offset(x: position.width, y: position.height)
        .transaction { txn in
            if isDragging { txn.animation = nil }
        }
        .gesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { val in
                    if dragStartPosition == nil {
                        dragStartPosition = position
                        isDragging = true
                    }
                    if let start = dragStartPosition {
                        position = CGSize(
                            width: start.width + val.translation.width,
                            height: start.height + val.translation.height
                        )
                    }
                }
                .onEnded { _ in
                    dragStartPosition = nil
                    isDragging = false
                }
        )
        .simultaneousGesture(
            RotationGesture()
                .onChanged { angle in gestureRotation = angle }
                .onEnded { angle in
                    angleDegrees = snapAngle(angleDegrees + angle.degrees)
                    gestureRotation = .zero
                }
        )
    }

    private func snapAngle(_ raw: Double) -> Double {
        let normalized = raw.truncatingRemainder(dividingBy: 360)
        for snap in [-180.0, -90.0, -45.0, 0.0, 45.0, 90.0, 180.0] {
            if abs(normalized - snap) < 4 {
                return snap
            }
        }
        return normalized
    }
}
