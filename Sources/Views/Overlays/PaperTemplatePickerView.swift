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
            HStack {
                Label("画布主题与纸张模板", systemImage: "square.grid.2x2")
                    .font(.headline)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundStyle(.primary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.liquidGlassPress)
            }

            // Theme color circles
            VStack(alignment: .leading, spacing: 8) {
                Text("背景配色")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    ForEach(CanvasTheme.allCases) { theme in
                        Button {
                            onSelectTheme(theme)
                        } label: {
                            VStack(spacing: 4) {
                                Circle()
                                    .fill(theme.color)
                                    .frame(width: 36, height: 36)
                                    .overlay(
                                        Circle().stroke(
                                            currentTheme == theme ? Color.accentColor : Color.primary.opacity(0.18),
                                            lineWidth: currentTheme == theme ? 3 : 1
                                        )
                                    )
                                Text(theme.displayName)
                                    .font(.caption2)
                                    .foregroundStyle(currentTheme == theme ? Color.accentColor : .secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider()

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
                }
                .buttonStyle(.plain)
            }

            if displayedStyles.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "star.slash")
                        .font(.title3)
                        .foregroundStyle(.secondary)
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
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 12) {
                    ForEach(displayedStyles) { style in
                        let isSelected = (currentStyle == style)
                        let isFav = store.settings.favoritePaperStyles.contains(style)

                        VStack(spacing: 6) {
                            ZStack(alignment: .topTrailing) {
                                PaperMiniPreview(theme: currentTheme, style: style)
                                    .frame(height: 62)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.14), lineWidth: isSelected ? 2.5 : 1)
                                    )
                                    .onTapGesture {
                                        onSelectStyle(style)
                                    }

                                Button {
                                    toggleFavorite(style)
                                } label: {
                                    Image(systemName: isFav ? "star.fill" : "star")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(isFav ? .orange : .secondary)
                                        .frame(width: 24, height: 24)
                                        .background(Color.black.opacity(currentTheme.isDark ? 0.25 : 0.06), in: Circle())
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .padding(2)
                            }

                            Text(style.displayName)
                                .font(.caption2.weight(isSelected ? .bold : .regular))
                                .foregroundStyle(isSelected ? Color.accentColor : .primary)
                        }
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 390)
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

private struct PaperMiniPreview: View {
    let theme: CanvasTheme
    let style: PaperStyle

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(theme.color))
            let lineCol = theme.isDark ? Color.white.opacity(0.25) : Color.black.opacity(0.18)

            switch style {
            case .blank:
                break
            case .lined:
                var p = Path()
                for y in stride(from: 12.0, to: size.height, by: 10.0) {
                    p.move(to: CGPoint(x: 6, y: y))
                    p.addLine(to: CGPoint(x: size.width - 6, y: y))
                }
                ctx.stroke(p, with: .color(lineCol), lineWidth: 0.8)
            case .grid:
                var p = Path()
                for x in stride(from: 12.0, to: size.width, by: 12.0) {
                    p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height))
                }
                for y in stride(from: 12.0, to: size.height, by: 12.0) {
                    p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y))
                }
                ctx.stroke(p, with: .color(lineCol), lineWidth: 0.7)
            case .dotted:
                for y in stride(from: 10.0, to: size.height, by: 12.0) {
                    for x in stride(from: 10.0, to: size.width, by: 12.0) {
                        ctx.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: .color(lineCol))
                    }
                }
            case .cornell:
                var p = Path()
                for y in stride(from: 12.0, to: size.height - 14, by: 10.0) {
                    p.move(to: CGPoint(x: 4, y: y)); p.addLine(to: CGPoint(x: size.width - 4, y: y))
                }
                ctx.stroke(p, with: .color(lineCol), lineWidth: 0.6)
                var div = Path()
                div.move(to: CGPoint(x: size.width * 0.3, y: 0))
                div.addLine(to: CGPoint(x: size.width * 0.3, y: size.height))
                div.move(to: CGPoint(x: 0, y: size.height * 0.78))
                div.addLine(to: CGPoint(x: size.width, y: size.height * 0.78))
                ctx.stroke(div, with: .color(.red.opacity(0.45)), lineWidth: 1.2)
            case .coordinate:
                var p = Path()
                for x in stride(from: 10.0, to: size.width, by: 10.0) {
                    p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height))
                }
                for y in stride(from: 10.0, to: size.height, by: 10.0) {
                    p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y))
                }
                ctx.stroke(p, with: .color(lineCol), lineWidth: 0.5)
                var axes = Path()
                axes.move(to: CGPoint(x: 0, y: size.height / 2)); axes.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                axes.move(to: CGPoint(x: size.width / 2, y: 0)); axes.addLine(to: CGPoint(x: size.width / 2, y: size.height))
                ctx.stroke(axes, with: .color(theme.isDark ? .white.opacity(0.6) : .black.opacity(0.55)), lineWidth: 1.3)
            case .musicStaff:
                var p = Path()
                for base in [14.0, 38.0] {
                    for i in 0..<5 {
                        let y = base + Double(i) * 3.5
                        p.move(to: CGPoint(x: 6, y: y)); p.addLine(to: CGPoint(x: size.width - 6, y: y))
                    }
                }
                ctx.stroke(p, with: .color(lineCol), lineWidth: 0.7)
            case .todoColumns:
                var p = Path()
                p.move(to: CGPoint(x: size.width / 2, y: 4)); p.addLine(to: CGPoint(x: size.width / 2, y: size.height - 4))
                p.move(to: CGPoint(x: 4, y: size.height / 2)); p.addLine(to: CGPoint(x: size.width - 4, y: size.height / 2))
                ctx.stroke(p, with: .color(lineCol), lineWidth: 1.2)
            }
        }
    }
}
