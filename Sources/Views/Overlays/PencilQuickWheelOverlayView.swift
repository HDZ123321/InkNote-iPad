import SwiftUI

/// Floating Liquid Glass Radial Quick Wheel triggered by Apple Pencil Pro Squeeze (or quick gesture).
/// Lets users switch tools, undo, or pick colors with a single flick without moving their hand to the top bar.
struct PencilQuickWheelOverlayView: View {
    let activeTool: CanvasToolKind
    let activeColorHex: String
    let canUndo: Bool
    var anchorPoint: CGPoint? = nil
    var containerSize: CGSize? = nil
    let onSelectTool: (CanvasToolKind) -> Void
    let onSelectColor: (String) -> Void
    let onUndo: () -> Void
    let onDismiss: () -> Void

    private let wheelTools: [CanvasToolKind] = [
        .pen, .fountainPen, .pencil, .highlighter, .eraser, .lasso
    ]

    private let quickColors: [String] = [
        "#1C1C1E", "#007AFF", "#FF3B30", "#34C759", "#FF9500", "#AF52DE"
    ]

    private func clampedAnchorPosition(in size: CGSize) -> CGPoint? {
        guard let pt = anchorPoint, size.width > 300, size.height > 340 else { return nil }
        let padX: CGFloat = 148
        let padTop: CGFloat = 140
        let padBottom: CGFloat = 180
        let cx = min(max(pt.x, padX), max(padX, size.width - padX))
        let cy = min(max(pt.y, padTop), max(padTop, size.height - padBottom))
        return CGPoint(x: cx, y: cy)
    }

    var body: some View {
        ZStack {
            // Transparent dismiss backdrop
            Color.black.opacity(0.08)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)

            let wheelContent = LiquidGlassContainer(spacing: 16) {
                VStack(spacing: 16) {
                    // Radial Tool Ring
                    ZStack {
                        // Outer frosted ring
                        Circle()
                            .fill(Color.clear)
                            .frame(width: 236, height: 236)
                            .liquidGlassCircle(interactive: false)

                        // Center Undo / Close hub
                        Button {
                            if canUndo {
                                onUndo()
                            } else {
                                onDismiss()
                            }
                        } label: {
                            VStack(spacing: 3) {
                                Image(systemName: canUndo ? "arrow.uturn.backward" : "xmark")
                                    .font(.headline.weight(.bold))
                                Text(canUndo ? "撤销" : "关闭")
                                    .font(.caption2.weight(.semibold))
                            }
                            .foregroundStyle(.primary)
                            .frame(width: 68, height: 68)
                            .contentShape(Circle())
                            .background(
                                Circle()
                                    .fill(
                                        LinearGradient(
                                            colors: [Color.white.opacity(0.28), Color.primary.opacity(0.08)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                            )
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.42), lineWidth: 0.9))
                            .shadow(color: Color.black.opacity(0.12), radius: 5, y: 2)
                        }
                        .buttonStyle(.liquidGlassPress)

                        // 6 Radial Tool Buttons
                        ForEach(Array(wheelTools.enumerated()), id: \.element.id) { idx, tool in
                            let angle = (Double(idx) / Double(wheelTools.count)) * 2.0 * .pi - .pi / 2.0
                            let radius: CGFloat = 82
                            let x = cos(angle) * radius
                            let y = sin(angle) * radius
                            let isSelected = (activeTool == tool)

                            Button {
                                onSelectTool(tool)
                                onDismiss()
                            } label: {
                                VStack(spacing: 2) {
                                    Image(systemName: tool.systemImage)
                                        .font(.system(size: 18, weight: .semibold))
                                        .symbolRenderingMode(.hierarchical)
                                    Text(shortLabel(for: tool))
                                        .font(.system(size: 9, weight: .semibold))
                                }
                                .foregroundStyle(isSelected ? .white : .primary)
                                .frame(width: 54, height: 54)
                                .contentShape(Circle())
                                .background(
                                    Circle()
                                        .fill(isSelected ? Color.accentColor.gradient : Color.primary.opacity(0.06).gradient)
                                )
                                .overlay(
                                    Circle().strokeBorder(Color.white.opacity(isSelected ? 0.55 : 0.25), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.liquidGlassPress)
                            .offset(x: x, y: y)
                        }
                    }

                    // Quick Color Pill directly below the radial wheel
                    HStack(spacing: 10) {
                        ForEach(quickColors, id: \.self) { hex in
                            let selected = (activeColorHex.uppercased() == hex.uppercased())
                            Button {
                                onSelectColor(hex)
                                onDismiss()
                            } label: {
                                Circle()
                                    .fill(Color(hex: hex))
                                    .frame(width: 28, height: 28)
                                    .overlay(
                                        Circle().stroke(
                                            selected ? Color.accentColor : Color.white.opacity(0.65),
                                            lineWidth: selected ? 3 : 1.5
                                        )
                                    )
                                    .contentShape(Circle())
                                    .scaleEffect(selected ? 1.12 : 1.0)
                            }
                            .buttonStyle(.tactile(0.92))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .liquidGlassPill(interactive: false)
                }
            }
            .transition(.inkMaterialize(anchor: .center))

            if let size = containerSize, let pos = clampedAnchorPosition(in: size) {
                wheelContent
                    .position(pos)
            } else {
                wheelContent
            }
        }
    }

    private func shortLabel(for tool: CanvasToolKind) -> String {
        switch tool {
        case .pen: return "圆珠笔"
        case .fountainPen: return "钢笔"
        case .pencil: return "铅笔"
        case .highlighter: return "荧光笔"
        case .eraser: return "橡皮"
        case .lasso: return "套索"
        default: return tool.displayName
        }
    }
}
