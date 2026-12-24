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
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme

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
            return min(30, max(12, strokeWidth * 1.85))
        case .pencil:
            return max(3.0, strokeWidth)
        default:
            return strokeWidth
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

            if tool == .eraser {
                eraserInspectorContent
            } else {
                penInspectorContent
            }
        }
        .padding(18)
        .frame(width: 320)
        .liquidGlassCard(cornerRadius: 26, interactive: false)
    }

    // MARK: - Pen Color & Thickness Controls

    @ViewBuilder
    private var penInspectorContent: some View {
        // Live S-curve Stroke Preview over subtle micro-dot paper stage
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
                .frame(height: 60)

            StrokePreviewWave()
                .stroke(
                    Color(hex: colorHex).opacity(tool == .highlighter ? highlighterOpacity : 1.0),
                    style: StrokeStyle(
                        lineWidth: previewStrokeWidth,
                        lineCap: .round,
                        lineJoin: .round
                    )
                )
                .shadow(color: Color(hex: colorHex).opacity(0.22), radius: 4, y: 1.5)
                .frame(width: 220, height: 34)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

        // Quick Thickness Presets + Slider
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("笔触粗细")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(String(format: "%.1f", strokeWidth)) pt")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.08), in: Capsule())
            }

            HStack(spacing: 10) {
                ForEach(penWidthPresets, id: \.self) { preset in
                    let isChosen = abs(strokeWidth - preset) < 0.75
                    Button {
                        withAnimation(InkMotion.popover) { strokeWidth = preset }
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

            LiquidGlassSlider(value: $strokeWidth, in: 1.0...24.0, step: 0.5, tint: sliderContrastTint)
        }

        if tool == .highlighter {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("荧光笔透明度")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int((highlighterOpacity * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                LiquidGlassSlider(value: $highlighterOpacity, in: 0.18...0.75, step: 0.02, tint: sliderContrastTint)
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
                            let ui = UIColor(newColor)
                            colorHex = ui.toHexString()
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
                Text("\(Int(eraserWidth.rounded())) pt")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.pink.opacity(0.12), in: Capsule())
            }

            HStack(spacing: 12) {
                ForEach(eraserWidthPresets, id: \.self) { size in
                    let active = abs(eraserWidth - size) < 4
                    Button {
                        withAnimation(InkMotion.glassPress) { eraserWidth = size }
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

            LiquidGlassSlider(value: $eraserWidth, in: 10...64, step: 2, tint: .pink)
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
