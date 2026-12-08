import SwiftUI

/// Prodrafts-style illustrated realistic pen body for the floating Pen Box and Appearance Preview.
struct RealisticPenGraphicView: View {
    let tool: CanvasToolKind
    let accentColor: Color
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 0) {
            switch tool {
            case .pen:
                // White barrel ballpoint with colored collar & tip (like Prodrafts screenshot)
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(LinearGradient(colors: [Color(white: 0.96), Color(white: 0.86)], startPoint: .leading, endPoint: .trailing))
                        .frame(width: 14, height: 24)
                    Rectangle()
                        .fill(accentColor)
                        .frame(width: 14, height: 4)
                        .offset(y: -5)
                }
                TriangleTip()
                    .fill(Color(white: 0.92))
                    .frame(width: 12, height: 10)
                    .overlay(alignment: .bottom) {
                        TriangleTip()
                            .fill(accentColor)
                            .frame(width: 5, height: 4)
                    }

            case .pencil:
                // Classic ribbed graphite pencil
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.86), Color(white: 0.74)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: 14, height: 24)
                TriangleTip()
                    .fill(Color(red: 0.92, green: 0.84, blue: 0.72))
                    .frame(width: 13, height: 10)
                    .overlay(alignment: .bottom) {
                        TriangleTip()
                            .fill(Color(white: 0.25))
                            .frame(width: 5, height: 4)
                    }

            case .highlighter:
                // Flat chisel highlighter marker
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(LinearGradient(colors: [Color(white: 0.95), Color(white: 0.85)], startPoint: .leading, endPoint: .trailing))
                        .frame(width: 16, height: 24)
                    Rectangle()
                        .fill(accentColor.opacity(0.85))
                        .frame(width: 16, height: 7)
                }
                RoundedRectangle(cornerRadius: 2)
                    .fill(accentColor)
                    .frame(width: 10, height: 6)

            case .fountainPen:
                // Metallic silver fountain pen nib
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.65), Color(white: 0.42)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: 14, height: 22)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(accentColor).frame(width: 14, height: 3)
                    }
                TriangleTip()
                    .fill(LinearGradient(colors: [Color(white: 0.78), Color(white: 0.52)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: 12, height: 12)

            case .eraser:
                // Two-tone white/coral eraser block
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color(white: 0.94))
                    .frame(width: 15, height: 16)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Color(red: 0.95, green: 0.56, blue: 0.54))
                    .frame(width: 15, height: 12)

            default:
                Image(systemName: tool.systemImage)
                    .font(.subheadline.weight(.medium))
            }
        }
        .shadow(color: .black.opacity(isSelected ? 0.18 : 0.08), radius: isSelected ? 4 : 2, y: 2)
        .offset(y: isSelected ? 4 : 0)
        .scaleEffect(isSelected ? 1.12 : 0.96)
        .animation(.spring(response: 0.24, dampingFraction: 0.72), value: isSelected)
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
