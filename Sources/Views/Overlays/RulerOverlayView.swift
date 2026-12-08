import SwiftUI

/// Interactive draggable & rotatable translucent on-canvas ruler (标尺).
struct RulerOverlayView: View {
    let onClose: () -> Void

    @State private var position: CGSize = .zero
    @State private var currentDrag: CGSize = .zero
    @State private var angleDegrees: Double = 0
    @State private var gestureRotation: Angle = .zero

    private let rulerLength: CGFloat = 520
    private let rulerHeight: CGFloat = 62

    var body: some View {
        let totalAngle = angleDegrees + gestureRotation.degrees

        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.22), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)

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
        .offset(x: position.width + currentDrag.width, y: position.height + currentDrag.height)
        .gesture(
            DragGesture()
                .onChanged { val in currentDrag = val.translation }
                .onEnded { val in
                    position.width += val.translation.width
                    position.height += val.translation.height
                    currentDrag = .zero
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
