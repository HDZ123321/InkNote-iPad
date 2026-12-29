import SwiftUI

/// Floating Liquid Glass Radial Quick Wheel triggered by Apple Pencil Pro Squeeze (or quick gesture).
/// Lets users switch tools, undo, or pick colors with a single flick without moving their hand to the top bar.
struct PencilQuickWheelOverlayView: View {
    let activeTool: CanvasToolKind
    let activeColorHex: String
    let canUndo: Bool
    var canRedo: Bool = false
    var anchorPoint: CGPoint? = nil
    var containerSize: CGSize? = nil
    var safeAreaInsets: EdgeInsets = EdgeInsets()
    let onSelectTool: (CanvasToolKind) -> Void
    let onSelectColor: (String) -> Void
    let onUndo: () -> Void
    var onRedo: (() -> Void)? = nil
    let onDismiss: () -> Void

    @State private var flickHighlightedTool: CanvasToolKind? = nil
    private let selectionHaptic = UISelectionFeedbackGenerator()

    private let wheelTools: [CanvasToolKind] = [
        .pen, .fountainPen, .pencil, .highlighter, .eraser, .lasso
    ]

    private let quickColors: [String] = [
        "#1C1C1E", "#007AFF", "#FF3B30", "#34C759", "#FF9500", "#AF52DE"
    ]

    private func wheelScale(for size: CGSize?) -> CGFloat {
        guard let size else { return 1.0 }
        let minDim = min(size.width, size.height)
        return min(1.0, max(0.76, (minDim - 24) / 316.0))
    }

    private func clampedAnchorPosition(in size: CGSize) -> CGPoint? {
        guard let pt = anchorPoint, size.width > 200, size.height > 240 else { return nil }
        let sc = wheelScale(for: size)
        let halfW: CGFloat = 148 * sc
        // `anchorPoint` and `containerSize` are already in safe-area-local coordinates (no double safe-area offset!)
        let topPad: CGFloat = 20 + 126 * sc
        let bottomPad: CGFloat = 20 + 168 * sc
        let minX = min(halfW, size.width * 0.5)
        let maxX = max(minX, size.width - halfW)
        let minY = min(topPad, size.height * 0.5)
        let maxY = max(minY, size.height - bottomPad)
        let cx = min(max(pt.x, minX), maxX)
        let cy = min(max(pt.y, minY), maxY)
        return CGPoint(x: cx, y: cy)
    }

    private func toolForFlickVector(_ translation: CGSize) -> CanvasToolKind? {
        let dist = hypot(translation.width, translation.height)
        guard dist >= 26 else { return nil }
        var angle = atan2(translation.height, translation.width) + .pi / 2.0
        if angle < 0 { angle += 2.0 * .pi }
        let slice = (2.0 * .pi) / Double(wheelTools.count)
        let idx = Int(((angle + slice * 0.5).truncatingRemainder(dividingBy: 2.0 * .pi)) / slice) % wheelTools.count
        return wheelTools[idx]
    }

    var body: some View {
        let scale = wheelScale(for: containerSize)
        ZStack {
            // Transparent dismiss backdrop
            Color.black.opacity(0.08)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)

            let wheelContent = LiquidGlassContainer(spacing: 16) {
                VStack(spacing: 16) {
                    // Radial Tool Ring (supports tap OR drag-flick from center hub!)
                    ZStack {
                        // Outer frosted ring
                        Circle()
                            .fill(Color.clear)
                            .frame(width: 236, height: 236)
                            .liquidGlassCircle(interactive: false)

                        // Center Undo / Redo / Close hub
                        VStack(spacing: 4) {
                            HStack(spacing: 6) {
                                Button {
                                    if canUndo { onUndo() } else { onDismiss() }
                                } label: {
                                    Image(systemName: canUndo ? "arrow.uturn.backward" : "xmark")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(.primary)
                                        .frame(width: (canRedo && onRedo != nil) ? 30 : 54, height: 34)
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.liquidGlassPress)

                                if canRedo, let onRedo {
                                    Button {
                                        onRedo()
                                    } label: {
                                        Image(systemName: "arrow.uturn.forward")
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(.primary)
                                            .frame(width: 30, height: 34)
                                            .contentShape(Circle())
                                    }
                                    .buttonStyle(.liquidGlassPress)
                                }
                            }
                            Text(flickHighlightedTool.map(shortLabel) ?? (canUndo ? (canRedo ? "撤销/重做" : "撤销") : "关闭"))
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(flickHighlightedTool != nil ? Color.accentColor : .secondary)
                                .lineLimit(1)
                        }
                        .frame(width: 72, height: 72)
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

                        // 6 Radial Tool Buttons (with 3D miniature RealisticPenGraphicView!)
                        ForEach(Array(wheelTools.enumerated()), id: \.element.id) { idx, tool in
                            let angle = (Double(idx) / Double(wheelTools.count)) * 2.0 * .pi - .pi / 2.0
                            let radius: CGFloat = 82
                            let x = cos(angle) * radius
                            let y = sin(angle) * radius
                            let isSelected = (activeTool == tool)
                            let isFlickHovered = (flickHighlightedTool == tool)
                            let isRealisticTool = [.pen, .fountainPen, .pencil, .highlighter, .eraser].contains(tool)

                            Button {
                                onSelectTool(tool)
                                onDismiss()
                            } label: {
                                VStack(spacing: 1) {
                                    if isRealisticTool {
                                        RealisticPenGraphicView(
                                            tool: tool,
                                            accentColor: (tool == .highlighter && activeTool != .highlighter) ? Color(hex: "#FFCC00") : Color(hex: activeColorHex),
                                            isSelected: false,
                                            sizeScale: 0.62,
                                            rotationDegrees: 18
                                        )
                                        .frame(height: 28)
                                    } else {
                                        Image(systemName: tool.systemImage)
                                            .font(.system(size: 18, weight: .semibold))
                                            .symbolRenderingMode(.hierarchical)
                                            .frame(height: 28)
                                    }
                                    Text(shortLabel(for: tool))
                                        .font(.system(size: 9, weight: .semibold))
                                }
                                .foregroundStyle((isSelected || isFlickHovered) ? Color.accentColor : .primary)
                                .frame(width: 58, height: 58)
                                .contentShape(Circle())
                                .background(
                                    Circle()
                                        .fill(
                                            (isSelected || isFlickHovered)
                                                ? Color.accentColor.opacity(isFlickHovered ? 0.24 : 0.16)
                                                : Color.primary.opacity(0.065)
                                        )
                                )
                                .overlay(
                                    Circle().strokeBorder(
                                        (isSelected || isFlickHovered)
                                            ? AnyShapeStyle(Color.accentColor.opacity(isFlickHovered ? 0.92 : 0.72))
                                            : AnyShapeStyle(
                                                LinearGradient(
                                                    colors: [Color.white.opacity(0.42), Color.white.opacity(0.08)],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                            ),
                                        lineWidth: (isSelected || isFlickHovered) ? 1.8 : 1.0
                                    )
                                )
                                .scaleEffect(isFlickHovered ? 1.12 : 1.0)
                                .shadow(color: (isSelected || isFlickHovered) ? Color.accentColor.opacity(0.28) : .clear, radius: 6, y: 2)
                            }
                            .buttonStyle(.liquidGlassPress)
                            .offset(x: x, y: y)
                        }
                    }
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 16)
                            .onChanged { val in
                                let next = toolForFlickVector(val.translation)
                                if next != flickHighlightedTool {
                                    flickHighlightedTool = next
                                    if next != nil {
                                        selectionHaptic.selectionChanged()
                                    }
                                }
                            }
                            .onEnded { val in
                                let chosen = toolForFlickVector(val.translation)
                                flickHighlightedTool = nil
                                if let chosen {
                                    onSelectTool(chosen)
                                    onDismiss()
                                }
                            }
                    )

                    // Quick Color Pill directly below the radial wheel (Crystal Glass Ink Beads)
                    HStack(spacing: 10) {
                        ForEach(quickColors, id: \.self) { hex in
                            let selected = (activeColorHex.uppercased() == hex.uppercased())
                            Button {
                                onSelectColor(hex)
                                onDismiss()
                            } label: {
                                LiquidGlassInkBead(
                                    color: Color(hex: hex),
                                    size: 26,
                                    isSelected: selected
                                )
                                .frame(width: 34, height: 34)
                                .contentShape(Circle())
                            }
                            .buttonStyle(.tactile(0.92))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .liquidGlassPill(interactive: false)
                }
            }
            .scaleEffect(scale)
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
