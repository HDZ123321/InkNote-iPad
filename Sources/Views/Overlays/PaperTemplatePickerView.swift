import SwiftUI

/// Visual Liquid Glass Paper Template & Theme Picker with Favorites (收藏和管理纸张模板).
struct PaperTemplatePickerView: View {
    @EnvironmentObject private var store: DraftStore
    let currentTheme: CanvasTheme
    let currentStyle: PaperStyle
    let onSelectTheme: (CanvasTheme) -> Void
    let onSelectStyle: (PaperStyle) -> Void
    let onClose: () -> Void

    @State private var showFavoritesOnly = false

    private var displayedStyles: [PaperStyle] {
        if showFavoritesOnly {
            return PaperStyle.allCases.filter { store.settings.favoritePaperStyles.contains($0) }
        }
        return PaperStyle.allCases
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                LiquidGlassIconBadge(
                    systemName: "square.grid.2x2.fill",
                    tint: .teal,
                    secondaryTint: .blue,
                    size: 32,
                    iconScale: 0.46,
                    cornerRadius: 10
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text("画布主题与纸张模板")
                        .font(.subheadline.weight(.bold))
                    Text("护眼底色与学科精印纸纹")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundStyle(.primary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.08), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.liquidGlassPress)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
            // Theme color studio chips
            VStack(alignment: .leading, spacing: 8) {
                Text("背景配色")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 8)], spacing: 8) {
                    ForEach(CanvasTheme.allCases) { theme in
                        let active = (currentTheme == theme)
                        Button {
                            withAnimation(InkMotion.popover) {
                                onSelectTheme(theme)
                            }
                        } label: {
                            VStack(spacing: 5) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(theme.color)
                                        .frame(width: 44, height: 34)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(
                                                    LinearGradient(
                                                        colors: [Color.white.opacity(theme.isDark ? 0.14 : 0.45), Color.clear],
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    )
                                                )
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(
                                                    active ? Color.accentColor : Color.primary.opacity(0.18),
                                                    lineWidth: active ? 2.4 : 0.9
                                                )
                                        )
                                        .shadow(color: active ? Color.accentColor.opacity(0.24) : Color.black.opacity(0.08), radius: active ? 5 : 2.5, y: 1.5)

                                    if active {
                                        Image(systemName: "checkmark")
                                            .font(.caption2.bold())
                                            .foregroundStyle(theme.isDark ? .white : Color.accentColor)
                                    }
                                }
                                Text(theme.displayName)
                                    .font(.caption2.weight(active ? .semibold : .regular))
                                    .foregroundStyle(active ? Color.accentColor : .secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider().opacity(0.4)

            HStack {
                Text("学科纸张模板")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    withAnimation(.snappy) { showFavoritesOnly.toggle() }
                } label: {
                    Label(showFavoritesOnly ? "仅看收藏" : "全部模板", systemImage: showFavoritesOnly ? "star.fill" : "star")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(showFavoritesOnly ? .orange : .secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule().fill(showFavoritesOnly ? Color.orange.opacity(0.14) : Color.primary.opacity(0.06))
                        )
                }
                .buttonStyle(.plain)
            }

            if displayedStyles.isEmpty {
                VStack(spacing: 10) {
                    LiquidGlassIconBadge(systemName: "star.slash.fill", tint: .orange, size: 38, iconScale: 0.46)
                    Text("暂无收藏的纸张模板，轻点模板右上角星标即可收藏。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("查看全部模板") {
                        withAnimation(.snappy) { showFavoritesOnly = false }
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 76, maximum: 98), spacing: 10)], spacing: 12) {
                    ForEach(displayedStyles) { style in
                        let isSelected = (currentStyle == style)
                        let isFav = store.settings.favoritePaperStyles.contains(style)

                        VStack(spacing: 6) {
                            ZStack(alignment: .topTrailing) {
                                PaperStyleMiniPreview(theme: currentTheme, style: style)
                                    .frame(height: 66)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(
                                                isSelected ? Color.accentColor : Color.primary.opacity(0.14),
                                                lineWidth: isSelected ? 2.4 : 0.9
                                            )
                                    )
                                    .shadow(
                                        color: isSelected ? Color.accentColor.opacity(0.24) : Color.black.opacity(0.08),
                                        radius: isSelected ? 6 : 3,
                                        y: 2
                                    )
                                    .onTapGesture {
                                        onSelectStyle(style)
                                    }

                                Button {
                                    toggleFavorite(style)
                                } label: {
                                    Image(systemName: isFav ? "star.fill" : "star")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(isFav ? .orange : .secondary)
                                        .frame(width: 22, height: 22)
                                        .background(.ultraThinMaterial, in: Circle())
                                        .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.6))
                                        .frame(width: 34, height: 34)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .padding(-3)
                            }

                            Text(style.displayName)
                                .font(.caption2.weight(isSelected ? .bold : .medium))
                                .foregroundStyle(isSelected ? Color.accentColor : .primary)
                        }
                    }
                }
            }
                }
            }
            .frame(maxHeight: 420)
        }
        .padding(18)
        .frame(maxWidth: 404)
        .liquidGlassCard(cornerRadius: 28)
    }

    private func toggleFavorite(_ style: PaperStyle) {
        if store.settings.favoritePaperStyles.contains(style) {
            store.settings.favoritePaperStyles.removeAll { $0 == style }
        } else {
            store.settings.favoritePaperStyles.append(style)
        }
        store.saveSettings()
    }
}

/// High-craft miniature paper sheet renderer reused across `PaperTemplatePickerView` and `NewDraftSheetView`.
struct PaperStyleMiniPreview: View {
    let theme: CanvasTheme
    let style: PaperStyle

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let rect = CGRect(origin: .zero, size: size)
                ctx.fill(Path(rect), with: .color(theme.color))

                let lineCol = theme.isDark ? Color.white.opacity(0.24) : Color.black.opacity(0.17)
                let subLineCol = theme.isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.08)
                let accentRed = Color(red: 0.90, green: 0.30, blue: 0.34).opacity(theme.isDark ? 0.52 : 0.44)
                let accentBlue = Color(red: 0.16, green: 0.50, blue: 0.94).opacity(theme.isDark ? 0.56 : 0.42)

                switch style {
                case .blank:
                    // Delicate subtle corner sheet grain mark so blank reads as fine stationery
                    let dot = Path(ellipseIn: CGRect(x: size.width * 0.5 - 1.5, y: size.height * 0.5 - 1.5, width: 3, height: 3))
                    ctx.fill(dot, with: .color(subLineCol))

                case .lined:
                    // Header rule + classic notebook left margin red rule + crisp horizontal lines
                    var p = Path()
                    for y in stride(from: 14.0, to: size.height - 4, by: 9.5) {
                        p.move(to: CGPoint(x: 5, y: y))
                        p.addLine(to: CGPoint(x: size.width - 5, y: y))
                    }
                    ctx.stroke(p, with: .color(lineCol), lineWidth: 0.75)

                    var margin = Path()
                    margin.move(to: CGPoint(x: size.width * 0.20, y: 0))
                    margin.addLine(to: CGPoint(x: size.width * 0.20, y: size.height))
                    ctx.stroke(margin, with: .color(accentRed), lineWidth: 0.9)

                case .grid:
                    var minor = Path()
                    let step = 9.0
                    for x in stride(from: step, to: size.width, by: step) {
                        minor.move(to: CGPoint(x: x, y: 0)); minor.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    for y in stride(from: step, to: size.height, by: step) {
                        minor.move(to: CGPoint(x: 0, y: y)); minor.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    ctx.stroke(minor, with: .color(subLineCol), lineWidth: 0.6)

                    var major = Path()
                    for x in stride(from: step * 2, to: size.width, by: step * 2) {
                        major.move(to: CGPoint(x: x, y: 0)); major.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    for y in stride(from: step * 2, to: size.height, by: step * 2) {
                        major.move(to: CGPoint(x: 0, y: y)); major.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    ctx.stroke(major, with: .color(lineCol), lineWidth: 0.85)

                case .dotted:
                    for y in stride(from: 9.0, to: size.height - 4, by: 10.0) {
                        for x in stride(from: 9.0, to: size.width - 4, by: 10.0) {
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 1.05, y: y - 1.05, width: 2.1, height: 2.1)), with: .color(lineCol))
                        }
                    }

                case .cornell:
                    // Header zone + left cue column + right notes lines + bottom summary bar
                    var header = Path()
                    header.move(to: CGPoint(x: 0, y: 12))
                    header.addLine(to: CGPoint(x: size.width, y: 12))
                    ctx.stroke(header, with: .color(accentBlue), lineWidth: 1.0)

                    var lines = Path()
                    for y in stride(from: 20.0, to: size.height * 0.76, by: 8.5) {
                        lines.move(to: CGPoint(x: size.width * 0.34, y: y))
                        lines.addLine(to: CGPoint(x: size.width - 5, y: y))
                    }
                    ctx.stroke(lines, with: .color(lineCol), lineWidth: 0.65)

                    var div = Path()
                    div.move(to: CGPoint(x: size.width * 0.30, y: 12))
                    div.addLine(to: CGPoint(x: size.width * 0.30, y: size.height * 0.78))
                    div.move(to: CGPoint(x: 0, y: size.height * 0.78))
                    div.addLine(to: CGPoint(x: size.width, y: size.height * 0.78))
                    ctx.stroke(div, with: .color(accentRed), lineWidth: 1.15)

                case .coordinate:
                    var grid = Path()
                    for x in stride(from: 9.0, to: size.width, by: 9.0) {
                        grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    for y in stride(from: 9.0, to: size.height, by: 9.0) {
                        grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    ctx.stroke(grid, with: .color(subLineCol), lineWidth: 0.55)

                    let mx = size.width * 0.5
                    let my = size.height * 0.5
                    var axes = Path()
                    axes.move(to: CGPoint(x: 4, y: my)); axes.addLine(to: CGPoint(x: size.width - 4, y: my))
                    axes.move(to: CGPoint(x: mx, y: size.height - 4)); axes.addLine(to: CGPoint(x: mx, y: 4))
                    // Precision axis arrowheads
                    axes.move(to: CGPoint(x: size.width - 8, y: my - 3))
                    axes.addLine(to: CGPoint(x: size.width - 4, y: my))
                    axes.addLine(to: CGPoint(x: size.width - 8, y: my + 3))
                    axes.move(to: CGPoint(x: mx - 3, y: 8))
                    axes.addLine(to: CGPoint(x: mx, y: 4))
                    axes.addLine(to: CGPoint(x: mx + 3, y: 8))
                    ctx.stroke(axes, with: .color(accentBlue), lineWidth: 1.25)

                case .musicStaff:
                    var p = Path()
                    for base in [14.0, 38.0] {
                        for i in 0..<5 {
                            let y = base + Double(i) * 3.4
                            p.move(to: CGPoint(x: 7, y: y))
                            p.addLine(to: CGPoint(x: size.width - 7, y: y))
                        }
                        // Crisp barline accents
                        p.move(to: CGPoint(x: 7, y: base))
                        p.addLine(to: CGPoint(x: 7, y: base + 13.6))
                        p.move(to: CGPoint(x: size.width * 0.54, y: base))
                        p.addLine(to: CGPoint(x: size.width * 0.54, y: base + 13.6))
                        p.move(to: CGPoint(x: size.width - 7, y: base))
                        p.addLine(to: CGPoint(x: size.width - 7, y: base + 13.6))
                    }
                    ctx.stroke(p, with: .color(lineCol), lineWidth: 0.72)

                case .todoColumns:
                    let mx = size.width * 0.5
                    let my = size.height * 0.5
                    var cross = Path()
                    cross.move(to: CGPoint(x: mx, y: 5)); cross.addLine(to: CGPoint(x: mx, y: size.height - 5))
                    cross.move(to: CGPoint(x: 5, y: my)); cross.addLine(to: CGPoint(x: size.width - 5, y: my))
                    ctx.stroke(cross, with: .color(lineCol), lineWidth: 1.1)

                    // 4 subtle color-coded Eisenhower matrix quadrant badges
                    let dots: [(CGPoint, Color)] = [
                        (CGPoint(x: 11, y: 10), .red.opacity(0.75)),
                        (CGPoint(x: mx + 8, y: 10), .blue.opacity(0.75)),
                        (CGPoint(x: 11, y: my + 8), .orange.opacity(0.75)),
                        (CGPoint(x: mx + 8, y: my + 8), .green.opacity(0.75))
                    ]
                    for (pt, col) in dots {
                        ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 2.3, y: pt.y - 2.3, width: 4.6, height: 4.6)), with: .color(col))
                    }
                }
            }

            // Delicate top-leading studio paper sheen
            LinearGradient(
                colors: [Color.white.opacity(theme.isDark ? 0.08 : 0.30), Color.clear],
                startPoint: .topLeading,
                endPoint: .center
            )
            .allowsHitTesting(false)
        }
    }
}
