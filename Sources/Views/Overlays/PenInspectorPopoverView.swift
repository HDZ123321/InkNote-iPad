import SwiftUI

/// Liquid Glass floating inspector triggered by long-pressing any Pen or Eraser in the top toolbar.
struct PenInspectorPopoverView: View {
    let tool: CanvasToolKind
    @Binding var colorHex: String
    @Binding var strokeWidth: CGFloat
    @Binding var highlighterOpacity: Double
    @Binding var eraserMode: EraserBehaviorMode
    @Binding var eraserWidth: CGFloat
    @Binding var eraserAnimationEnabled: Bool
    var favoritePresets: [SavedPenPreset] = []
    var persistedRecentColors: [String] = []
    var onAddRecentColor: ((String) -> Void)? = nil
    var onSaveFavoritePreset: ((SavedPenPreset) -> Void)? = nil
    var onDeleteFavoritePreset: ((UUID) -> Void)? = nil
    var onApplyFavoritePreset: ((SavedPenPreset) -> Void)? = nil
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var liveStrokeWidth: CGFloat = 3.5
    @State private var liveHighlighterOpacity: CGFloat = 0.35
    @State private var liveEraserWidth: CGFloat = 24.0
    @State private var localRecentCustomColors: [String] = []

    private var displayedRecentCustomColors: [String] {
        onAddRecentColor != nil ? persistedRecentColors : localRecentCustomColors
    }

    private let paletteHexes: [String] = [
        "#1C1C1E", "#007AFF", "#FF3B30", "#34C759", "#FF9500", "#AF52DE",
        "#5AC8FA", "#FF2D55", "#FFCC00", "#30B0C7", "#8E8E93", "#FFFFFF"
    ]

    private let penWidthPresets: [CGFloat] = [1.5, 3.0, 5.5, 9.5, 15.0]
    private let eraserWidthPresets: [CGFloat] = [14, 24, 36, 50]

    private var isLightInk: Bool {
        let hex = colorHex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return hex == "#FFFFFF" || hex == "#FFF" || hex == "FFFFFF"
    }

    private var sliderContrastTint: Color {
        (isLightInk && colorScheme == .light) ? Color(white: 0.34) : Color(hex: colorHex)
    }

    private var previewStrokeWidth: CGFloat {
        switch tool {
        case .highlighter:
            return min(26, max(12, liveStrokeWidth * 1.75))
        case .pencil:
            return min(18, max(3.0, liveStrokeWidth))
        default:
            return min(22, liveStrokeWidth)
        }
    }

    var body: some View {
        let headerTint: Color = tool == .eraser
            ? .pink
            : (isLightInk && colorScheme == .light ? Color(white: 0.28) : Color(hex: colorHex))

        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(headerTint.opacity(colorScheme == .dark ? 0.22 : 0.14))
                        .overlay(
                            Circle()
                                .strokeBorder(headerTint.opacity(0.32), lineWidth: 0.9)
                        )
                    RealisticPenGraphicView(
                        tool: tool,
                        accentColor: Color(hex: colorHex),
                        isSelected: false,
                        sizeScale: 0.78,
                        rotationDegrees: 22
                    )
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 1) {
                    Text("\(tool.displayName)参数")
                        .font(.subheadline.weight(.bold))
                    Text(tool == .eraser ? "调节橡皮大小与渐擦动画" : "调节颜色、粗细与透明度")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundStyle(.primary)
                        .frame(width: 28, height: 28)
                        .background(Color.primary.opacity(0.08), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.liquidGlassPress)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if tool == .eraser {
                        eraserInspectorContent
                    } else {
                        penInspectorContent
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(18)
        .frame(width: 320)
        .frame(maxHeight: 540)
        .liquidGlassCard(cornerRadius: 26, interactive: false)
        .onAppear {
            liveStrokeWidth = strokeWidth
            liveHighlighterOpacity = CGFloat(highlighterOpacity)
            liveEraserWidth = eraserWidth
        }
        .onDisappear {
            if tool == .eraser {
                if abs(eraserWidth - liveEraserWidth) > 0.1 {
                    eraserWidth = liveEraserWidth
                }
            } else {
                if abs(strokeWidth - liveStrokeWidth) > 0.05 {
                    strokeWidth = liveStrokeWidth
                }
                if tool == .highlighter && abs(highlighterOpacity - Double(liveHighlighterOpacity)) > 0.005 {
                    highlighterOpacity = Double(liveHighlighterOpacity)
                }
            }
        }
        .onChange(of: strokeWidth) { _, v in
            if abs(liveStrokeWidth - v) > 0.05 { liveStrokeWidth = v }
        }
        .onChange(of: highlighterOpacity) { _, v in
            if abs(Double(liveHighlighterOpacity) - v) > 0.005 { liveHighlighterOpacity = CGFloat(v) }
        }
        .onChange(of: eraserWidth) { _, v in
            if abs(liveEraserWidth - v) > 0.1 { liveEraserWidth = v }
        }
    }

    // MARK: - Pen Color & Thickness Controls

    @ViewBuilder
    private var penInspectorContent: some View {
        // Live Tool-Specific Stroke Preview over subtle micro-dot paper stage (clipped safely inside bounds)
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(isLightInk && colorScheme == .light ? Color(white: 0.20) : Color.primary.opacity(0.045))
                .overlay {
                    Canvas { ctx, sz in
                        let dotColor = (isLightInk && colorScheme == .light)
                            ? Color.white.opacity(0.14)
                            : Color.primary.opacity(0.08)
                        for y in stride(from: 10.0, to: sz.height, by: 12.0) {
                            for x in stride(from: 12.0, to: sz.width, by: 12.0) {
                                ctx.fill(Path(ellipseIn: CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6)), with: .color(dotColor))
                            }
                        }
                    }
                    .allowsHitTesting(false)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )
                .frame(height: 62)

            if tool == .highlighter {
                Text("Aa 重点批注示例")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(isLightInk && colorScheme == .light ? Color.white.opacity(0.82) : Color.primary.opacity(0.65))

                StrokePreviewWave()
                    .stroke(
                        Color(hex: colorHex).opacity(Double(liveHighlighterOpacity)),
                        style: StrokeStyle(lineWidth: previewStrokeWidth, lineCap: .butt, lineJoin: .miter)
                    )
                    .frame(width: 210, height: 28)
            } else if tool == .fountainPen {
                FountainTaperPreviewShape(baseWidth: previewStrokeWidth)
                    .fill(Color(hex: colorHex))
                    .shadow(color: Color(hex: colorHex).opacity(0.22), radius: 3, y: 1)
                    .frame(width: 224, height: 42)
            } else if tool == .pencil {
                ZStack {
                    StrokePreviewWave()
                        .stroke(
                            Color(hex: colorHex).opacity(0.62),
                            style: StrokeStyle(lineWidth: previewStrokeWidth, lineCap: .round, lineJoin: .round)
                        )
                    StrokePreviewWave()
                        .stroke(
                            Color(hex: colorHex).opacity(0.85),
                            style: StrokeStyle(lineWidth: max(1.2, previewStrokeWidth * 0.55), lineCap: .round, dash: [2.2, 1.8])
                        )
                }
                .frame(width: 220, height: 34)
            } else {
                StrokePreviewWave()
                    .stroke(
                        Color(hex: colorHex),
                        style: StrokeStyle(lineWidth: previewStrokeWidth, lineCap: .round, lineJoin: .round)
                    )
                    .shadow(color: Color(hex: colorHex).opacity(0.22), radius: 4, y: 1.5)
                    .frame(width: 220, height: 34)
            }
        }
        .frame(height: 62)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

        // Quick Thickness Presets + 120Hz Smooth Slider
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("笔触粗细")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(String(format: "%.1f", liveStrokeWidth)) pt")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.08), in: Capsule())
            }

            HStack(spacing: 10) {
                ForEach(penWidthPresets, id: \.self) { preset in
                    let isChosen = abs(liveStrokeWidth - preset) < 0.75
                    Button {
                        withAnimation(InkMotion.popover) {
                            liveStrokeWidth = preset
                            strokeWidth = preset
                        }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(isChosen ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
                                .frame(width: 38, height: 38)
                            Circle()
                                .fill(Color(hex: colorHex))
                                .frame(width: max(4, min(20, preset * 1.25)), height: max(4, min(20, preset * 1.25)))
                                .overlay(
                                    Circle().strokeBorder(
                                        isLightInk && colorScheme == .light ? Color.black.opacity(0.32) : Color.clear,
                                        lineWidth: 0.8
                                    )
                                )
                        }
                        .overlay(
                            Circle().stroke(isChosen ? Color.accentColor : Color.clear, lineWidth: 2)
                        )
                    }
                    .buttonStyle(.liquidGlassPress)
                }
            }
            .frame(maxWidth: .infinity)

            LiquidGlassSlider(
                value: $liveStrokeWidth,
                in: 1.0...24.0,
                step: 0.5,
                tint: sliderContrastTint,
                onEditingChanged: { editing in
                    if !editing { strokeWidth = liveStrokeWidth }
                }
            )
        }

        if tool == .highlighter {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("荧光笔透明度")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int((liveHighlighterOpacity * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                LiquidGlassSlider(
                    value: $liveHighlighterOpacity,
                    in: 0.18...0.75,
                    step: 0.02,
                    tint: sliderContrastTint,
                    onEditingChanged: { editing in
                        if !editing { highlighterOpacity = Double(liveHighlighterOpacity) }
                    }
                )
            }
        }

        // Color Swatches Grid + Native ColorPicker
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("笔墨颜色")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                ColorPicker(
                    "自定义",
                    selection: Binding(
                        get: { Color(hex: colorHex) },
                        set: { newColor in
                            let hex = UIColor(newColor).toHexString()
                            colorHex = hex
                            if !paletteHexes.contains(where: { $0.caseInsensitiveCompare(hex) == .orderedSame }) {
                                if let onAddRecentColor {
                                    onAddRecentColor(hex)
                                } else {
                                    localRecentCustomColors.removeAll { $0.caseInsensitiveCompare(hex) == .orderedSame }
                                    localRecentCustomColors.insert(hex, at: 0)
                                    if localRecentCustomColors.count > 5 { localRecentCustomColors.removeLast() }
                                }
                            }
                        }
                    ),
                    supportsOpacity: false
                )
                .labelsHidden()
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 10) {
                ForEach(paletteHexes, id: \.self) { hex in
                    let isSelected = (colorHex.uppercased() == hex.uppercased())
                    Button {
                        withAnimation(.snappy) { colorHex = hex }
                    } label: {
                        LiquidGlassInkBead(
                            color: Color(hex: hex),
                            size: 30,
                            isSelected: isSelected
                        )
                        .frame(width: 38, height: 38)
                        .contentShape(Circle())
                    }
                    .buttonStyle(.liquidGlassPress)
                }
            }

            if !displayedRecentCustomColors.isEmpty {
                HStack(spacing: 8) {
                    Text("最近")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    ForEach(displayedRecentCustomColors, id: \.self) { hex in
                        Button {
                            withAnimation(.snappy) { colorHex = hex }
                        } label: {
                            LiquidGlassInkBead(
                                color: Color(hex: hex),
                                size: 22,
                                isSelected: colorHex.uppercased() == hex.uppercased()
                            )
                            .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.liquidGlassPress)
                    }
                }
            }
        }

        // Favorite Pen Presets (up to 4 one-tap brush slots)
        if onSaveFavoritePreset != nil {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("收藏常用笔 (\(favoritePresets.count)/4)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if favoritePresets.count < 4 {
                        Button {
                            let preset = SavedPenPreset(
                                name: "\(tool.displayName) \(String(format: "%.0f", liveStrokeWidth))pt",
                                toolRaw: tool.rawValue,
                                colorHex: colorHex,
                                width: Double(liveStrokeWidth),
                                opacity: tool == .highlighter ? Double(liveHighlighterOpacity) : 1.0
                            )
                            onSaveFavoritePreset?(preset)
                        } label: {
                            Label("存为常用", systemImage: "star.badge.plus")
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(.borderless)
                    }
                }

                if !favoritePresets.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(favoritePresets) { preset in
                            Button {
                                onApplyFavoritePreset?(preset)
                            } label: {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(Color(hex: preset.colorHex))
                                        .frame(width: 11, height: 11)
                                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 0.6))
                                    Text("\(String(format: "%.0f", preset.width))pt")
                                        .font(.caption2.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(.primary)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Color.primary.opacity(0.07), in: Capsule())
                            }
                            .buttonStyle(.tactile(0.94))
                            .contextMenu {
                                Button(role: .destructive) {
                                    onDeleteFavoritePreset?(preset.id)
                                } label: {
                                    Label("删除常用笔", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Animated Eraser Controls

    @ViewBuilder
    private var eraserInspectorContent: some View {
        // Eraser Mode Switcher (Travelling Liquid Glass Lens Tabs)
        VStack(alignment: .leading, spacing: 6) {
            Text("擦除方式")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            LiquidGlassTravellingTabs(
                items: EraserBehaviorMode.allCases,
                selection: $eraserMode,
                title: \.rawValue,
                compact: false,
                embeddedInGlass: true
            )
            .frame(maxWidth: .infinity)
        }

        // Live Circular Eraser Size Preview + Expanding Lens Slider
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("橡皮擦直径")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(Int(liveEraserWidth.rounded())) pt")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.pink.opacity(0.12), in: Capsule())
            }

            HStack(spacing: 12) {
                ForEach(eraserWidthPresets, id: \.self) { size in
                    let active = abs(liveEraserWidth - size) < 4
                    Button {
                        withAnimation(InkMotion.glassPress) {
                            liveEraserWidth = size
                            eraserWidth = size
                        }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(active ? Color.pink.opacity(0.16) : Color.primary.opacity(0.05))
                                .frame(width: 44, height: 44)
                            Circle()
                                .fill(Color.pink.opacity(0.28))
                                .overlay(Circle().stroke(Color.pink, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])))
                                .frame(width: max(10, min(32, size * 0.62)), height: max(10, min(32, size * 0.62)))
                        }
                    }
                    .buttonStyle(.liquidGlassPress)
                }
            }
            .frame(maxWidth: .infinity)

            LiquidGlassSlider(
                value: $liveEraserWidth,
                in: 10...64,
                step: 2,
                tint: .pink,
                onEditingChanged: { editing in
                    if !editing { eraserWidth = liveEraserWidth }
                }
            )
        }

        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("擦除粒子与渐隐动画")
                    .font(.subheadline.weight(.medium))
                Text("擦除时显示橡皮屑、拖尾与笔迹柔和渐隐效果")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            LiquidGlassSwitch(isOn: $eraserAnimationEnabled, tint: .pink, compact: true)
        }
    }
}

private struct StrokePreviewWave: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + 6, y: rect.midY + 6))
        p.addCurve(
            to: CGPoint(x: rect.maxX - 6, y: rect.midY - 4),
            control1: CGPoint(x: rect.width * 0.34, y: rect.minY - 8),
            control2: CGPoint(x: rect.width * 0.66, y: rect.maxY + 10)
        )
        return p
    }
}

private struct FountainTaperPreviewShape: Shape {
    var baseWidth: CGFloat

    var animatableData: CGFloat {
        get { baseWidth }
        set { baseWidth = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let steps = 40
        let p0 = CGPoint(x: rect.minX + 8, y: rect.midY + 6)
        let c1 = CGPoint(x: rect.width * 0.34, y: rect.minY - 4)
        let c2 = CGPoint(x: rect.width * 0.66, y: rect.maxY + 6)
        let p3 = CGPoint(x: rect.maxX - 8, y: rect.midY - 4)

        var upper: [CGPoint] = []
        var lower: [CGPoint] = []
        upper.reserveCapacity(steps + 1)
        lower.reserveCapacity(steps + 1)

        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let mt = 1 - t
            let x = mt*mt*mt*p0.x + 3*mt*mt*t*c1.x + 3*mt*t*t*c2.x + t*t*t*p3.x
            let y = mt*mt*mt*p0.y + 3*mt*mt*t*c1.y + 3*mt*t*t*c2.y + t*t*t*p3.y
            let dx = 3*mt*mt*(c1.x - p0.x) + 6*mt*t*(c2.x - c1.x) + 3*t*t*(p3.x - c2.x)
            let dy = 3*mt*mt*(c1.y - p0.y) + 6*mt*t*(c2.y - c1.y) + 3*t*t*(p3.y - c2.y)
            let len = max(0.001, hypot(dx, dy))
            let nx = -dy / len
            let ny = dx / len
            // Natural fountain nib pressure profile: crisp fine entry/exit, bold calligraphic belly
            let profile = 0.22 + 0.78 * sin(t * .pi)
            let halfW = max(0.8, min(11, baseWidth * 0.56 * profile))
            upper.append(CGPoint(x: x + nx * halfW, y: y + ny * halfW))
            lower.append(CGPoint(x: x - nx * halfW, y: y - ny * halfW))
        }

        var path = Path()
        if let first = upper.first {
            path.move(to: first)
            for pt in upper.dropFirst() { path.addLine(to: pt) }
            for pt in lower.reversed() { path.addLine(to: pt) }
            path.closeSubpath()
        }
        return path
    }
}
