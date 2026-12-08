import SwiftUI

/// Upgraded realistic pen & eraser illustrations with 3D barrel highlights, collar rings,
/// and 4-edge orientation support (tips always point cleanly inward toward the canvas!).
struct RealisticPenGraphicView: View {
    let tool: CanvasToolKind
    let accentColor: Color
    let isSelected: Bool
    var sizeScale: CGFloat = 1.0
    /// Rotation angle in degrees: 0 = pointing down (Top dock), 180 = pointing up (Bottom dock),
    /// -90 = pointing right (Left dock), +90 = pointing left (Right dock).
    var rotationDegrees: Double = 0

    private var popOffset: CGSize {
        let delta: CGFloat = isSelected ? 4.5 * sizeScale : 0
        switch rotationDegrees {
        case -90: return CGSize(width: delta, height: 0)   // Left edge -> pop right toward canvas
        case 90:  return CGSize(width: -delta, height: 0)  // Right edge -> pop left toward canvas
        case 180: return CGSize(width: 0, height: -delta)  // Bottom edge -> pop up toward canvas
        default:  return CGSize(width: 0, height: delta)   // Top edge -> pop down toward canvas
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            switch tool {
            case .pen:
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 5 * sizeScale, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(white: 0.99), Color(white: 0.90), Color(white: 0.80)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: 15 * sizeScale, height: 26 * sizeScale)
                        .overlay(
                            RoundedRectangle(cornerRadius: 5 * sizeScale, style: .continuous)
                                .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.6)
                        )
                    Rectangle()
                        .fill(accentColor)
                        .frame(width: 15 * sizeScale, height: 5 * sizeScale)
                        .offset(y: -5 * sizeScale)
                }
                TriangleTip()
                    .fill(
                        LinearGradient(
                            colors: [Color(white: 0.94), Color(white: 0.82)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: 13 * sizeScale, height: 11 * sizeScale)
                    .overlay(alignment: .bottom) {
                        TriangleTip()
                            .fill(accentColor)
                            .frame(width: 5.5 * sizeScale, height: 4.5 * sizeScale)
                    }

            case .pencil:
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 3.5 * sizeScale, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(white: 0.88), Color(white: 0.78), Color(white: 0.66)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: 15 * sizeScale, height: 26 * sizeScale)
                    Rectangle()
                        .fill(accentColor.opacity(0.75))
                        .frame(width: 15 * sizeScale, height: 3 * sizeScale)
                        .offset(y: -2 * sizeScale)
                }
                TriangleTip()
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.95, green: 0.87, blue: 0.74), Color(red: 0.84, green: 0.74, blue: 0.60)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: 14 * sizeScale, height: 11 * sizeScale)
                    .overlay(alignment: .bottom) {
                        TriangleTip()
                            .fill(accentColor)
                            .frame(width: 5.5 * sizeScale, height: 4.8 * sizeScale)
                    }

            case .highlighter:
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 4.5 * sizeScale, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(white: 0.98), Color(white: 0.88), Color(white: 0.80)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: 18 * sizeScale, height: 26 * sizeScale)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4.5 * sizeScale, style: .continuous)
                                .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.6)
                        )
                    Rectangle()
                        .fill(accentColor.opacity(0.88))
                        .frame(width: 18 * sizeScale, height: 8 * sizeScale)
                }
                ChiselTip()
                    .fill(accentColor.opacity(0.95))
                    .frame(width: 11 * sizeScale, height: 7 * sizeScale)

            case .fountainPen:
                RoundedRectangle(cornerRadius: 5 * sizeScale, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(white: 0.62), Color(white: 0.34), Color(white: 0.22)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: 15 * sizeScale, height: 24 * sizeScale)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(accentColor).frame(width: 15 * sizeScale, height: 3.5 * sizeScale)
                    }
                ZStack {
                    TriangleTip()
                        .fill(
                            LinearGradient(
                                colors: [Color(white: 0.88), Color(white: 0.56)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: 13 * sizeScale, height: 13 * sizeScale)
                    Rectangle()
                        .fill(Color.black.opacity(0.45))
                        .frame(width: 1, height: 7 * sizeScale)
                        .offset(y: 2 * sizeScale)
                }

            case .eraser:
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 4.5 * sizeScale, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(white: 0.98), Color(white: 0.88)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: 17 * sizeScale, height: 17 * sizeScale)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4.5 * sizeScale, style: .continuous)
                                .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.6)
                        )
                    Rectangle()
                        .fill(Color.blue.opacity(0.55))
                        .frame(width: 17 * sizeScale, height: 2.5 * sizeScale)
                        .offset(y: 12 * sizeScale)
                }
                RoundedRectangle(cornerRadius: 4 * sizeScale, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.99, green: 0.64, blue: 0.62), Color(red: 0.92, green: 0.48, blue: 0.48)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: 17 * sizeScale, height: 14 * sizeScale)

            default:
                Image(systemName: tool.systemImage)
                    .font(.system(size: 18 * sizeScale, weight: .semibold))
            }
        }
        .rotationEffect(.degrees(rotationDegrees))
        .shadow(color: .black.opacity(isSelected ? 0.22 : 0.10), radius: isSelected ? 5 : 2.5, y: 2.5)
        .offset(popOffset)
        .scaleEffect(isSelected ? 1.12 : 0.95)
        .animation(.spring(response: 0.26, dampingFraction: 0.72), value: isSelected)
        .animation(.spring(response: 0.36, dampingFraction: 0.78), value: rotationDegrees)
    }
}

private struct TriangleTip: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

private struct ChiselTip: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - 1.5, y: rect.maxY - 2.5))
        p.addLine(to: CGPoint(x: rect.minX + 1.5, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}
