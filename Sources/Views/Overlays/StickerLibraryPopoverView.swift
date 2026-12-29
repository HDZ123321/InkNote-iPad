import SwiftUI

/// Flagship Liquid Glass Sticker, Study Stamp, Journal Tag & Academic Symbol Library.
struct StickerLibraryPopoverView: View {
    @EnvironmentObject private var store: DraftStore
    let onSelectSticker: (_ text: String, _ symbolName: String?, _ colorHex: String, _ isBadge: Bool) -> Void
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    enum PackTab: String, CaseIterable, Identifiable {
        case study = "学习勋章"
        case journal = "手账印记"
        case math = "理工符号"
        case emoji = "表情贴纸"
        case custom = "我的贴纸"
        var id: String { rawValue }
    }

    @State private var selectedTab: PackTab = .study
    @State private var newLabel: String = ""
    @State private var newColorHex: String = "#007AFF"
    @State private var newSymbolName: String = "bookmark.fill"

    private let studyBadges: [(text: String, symbol: String, color: String)] = [
        ("重点", "star.fill", "#FF9500"),
        ("必考", "flame.fill", "#FF3B30"),
        ("易错", "exclamationmark.triangle.fill", "#FF2D55"),
        ("已掌握", "checkmark.seal.fill", "#34C759"),
        ("待复习", "clock.arrow.circlepath", "#5856D6"),
        ("思路", "lightbulb.fill", "#FFCC00"),
        ("结论", "pin.fill", "#007AFF"),
        ("公式", "function", "#AF52DE"),
        ("例题", "doc.text.magnifyingglass", "#32ADE6"),
        ("拓展", "sparkles", "#00C7BE"),
        ("核心考点", "target", "#E63946"),
        ("经典母题", "crown.fill", "#F59E0B"),
        ("高频真题", "bolt.fill", "#EC4899"),
        ("限时练", "timer", "#0EA5E9"),
        ("灵感", "wand.and.stars", "#8B5CF6"),
        ("疑问", "questionmark.circle.fill", "#64748B")
    ]

    private let journalStamps: [(text: String, symbol: String, color: String)] = [
        ("今日打卡", "checkmark.circle.fill", "#10B981"),
        ("满分通过", "rosette", "#F59E0B"),
        ("二刷巩固", "arrow.triangle.2.circlepath", "#3B82F6"),
        ("举一反三", "arrow.branch", "#8B5CF6"),
        ("思维拆解", "square.grid.3x1.below.line.grid.1x2", "#06B6D4"),
        ("注意审题", "eye.trianglebadge.exclamationmark", "#EF4444"),
        ("章节小结", "text.book.closed.fill", "#6366F1"),
        ("金句摘录", "quote.opening", "#EC4899"),
        ("对比记忆", "rectangle.split.2x1.fill", "#14B8A6"),
        ("冲刺倒计时", "hourglass", "#F97316"),
        ("课堂重点", "bell.badge.fill", "#007AFF"),
        ("课后作业", "pencil.and.list.clipboard", "#A855F7")
    ]

    private let mathSymbols = [
        "α", "β", "γ", "δ", "ε", "θ", "λ", "μ", "π", "σ",
        "φ", "ω", "Δ", "Σ", "Ω", "∞", "≈", "≠", "≤", "≥",
        "∫", "∬", "∑", "∏", "√", "∂", "∇", "→", "⇒", "⇔"
    ]

    private let emojis = [
        "⭐", "🔥", "🎯", "💡", "📌", "✅", "❌", "⚡",
        "🧠", "📚", "🏆", "🔖", "💎", "🚀", "🎨", "✨",
        "📝", "🔬", "📐", "🧪", "🎧", "⏰", "🌿", "💯"
    ]

    private let customPalette = [
        "#007AFF", "#FF3B30", "#FF9500", "#FFCC00",
        "#34C759", "#AF52DE", "#FF2D55", "#00C7BE", "#5856D6"
    ]

    private let customSymbolChoices = [
        "bookmark.fill", "star.fill", "flame.fill", "lightbulb.fill",
        "checkmark.seal.fill", "pin.fill", "flag.fill", "bolt.fill"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header with Crystal Icon Badge
            HStack(spacing: 10) {
                LiquidGlassIconBadge(
                    systemName: "sparkles",
                    tint: .pink,
                    secondaryTint: .orange,
                    size: 32,
                    iconScale: 0.48,
                    cornerRadius: 10
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text("贴纸与学习素材")
                        .font(.subheadline.weight(.bold))
                    Text("滴胶学习勋章 · 手账印记 · 理工符号")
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

            // Travelling Optical Lens Pack Selector
            ScrollView(.horizontal, showsIndicators: false) {
                LiquidGlassTravellingTabs(
                    items: PackTab.allCases,
                    selection: $selectedTab,
                    title: \.rawValue,
                    compact: true,
                    embeddedInGlass: true
                )
                .fixedSize(horizontal: true, vertical: false)
            }

            ScrollView {
                switch selectedTab {
                case .study:
                    badgeGrid(items: studyBadges)

                case .journal:
                    badgeGrid(items: journalStamps)

                case .math:
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                        ForEach(mathSymbols, id: \.self) { sym in
                            Button {
                                onSelectSticker(sym, nil, "#5856D6", false)
                                onClose()
                            } label: {
                                Text(sym)
                                    .font(.system(size: 22, weight: .medium, design: .serif))
                                    .foregroundStyle(.primary)
                                    .frame(maxWidth: .infinity, minHeight: 46)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(
                                                LinearGradient(
                                                    colors: [
                                                        Color.white.opacity(colorScheme == .dark ? 0.11 : 0.72),
                                                        Color.primary.opacity(0.04)
                                                    ],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                            )
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(
                                                LinearGradient(
                                                    colors: [
                                                        Color.white.opacity(colorScheme == .dark ? 0.28 : 0.90),
                                                        Color.primary.opacity(0.09)
                                                    ],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                ),
                                                lineWidth: 0.8
                                            )
                                    )
                            }
                            .buttonStyle(.liquidGlassPress(cornerRadius: 12))
                        }
                    }

                case .emoji:
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                        ForEach(emojis, id: \.self) { em in
                            Button {
                                onSelectSticker(em, nil, "#FF9500", false)
                                onClose()
                            } label: {
                                Text(em)
                                    .font(.system(size: 28))
                                    .frame(maxWidth: .infinity, minHeight: 50)
                                    .background(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(
                                                LinearGradient(
                                                    colors: [
                                                        Color.white.opacity(colorScheme == .dark ? 0.10 : 0.70),
                                                        Color.primary.opacity(0.04)
                                                    ],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                            )
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(
                                                LinearGradient(
                                                    colors: [
                                                        Color.white.opacity(colorScheme == .dark ? 0.25 : 0.85),
                                                        Color.primary.opacity(0.08)
                                                    ],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                ),
                                                lineWidth: 0.8
                                            )
                                    )
                            }
                            .buttonStyle(.liquidGlassPress(cornerRadius: 14))
                        }
                    }

                case .custom:
                    customStickerStudio
                }
            }
            .frame(maxHeight: 290)
        }
        .padding(18)
        .frame(maxWidth: 382)
        .liquidGlassCard(cornerRadius: 28)
    }

    // MARK: - Crystal Enamel Study / Journal Badge Grid

    private func badgeGrid(items: [(text: String, symbol: String, color: String)]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 102), spacing: 10)], spacing: 10) {
            ForEach(items, id: \.text) { badge in
                Button {
                    onSelectSticker(badge.text, badge.symbol, badge.color, true)
                    onClose()
                } label: {
                    crystalBadgePill(text: badge.text, symbol: badge.symbol, colorHex: badge.color)
                }
                .buttonStyle(.liquidGlassPress)
            }
        }
    }

    private func isLightColorHex(_ hex: String) -> Bool {
        let ui = UIColor(hex: hex)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        if ui.getRed(&r, green: &g, blue: &b, alpha: &a) {
            return (0.299 * r + 0.587 * g + 0.114 * b) > 0.72
        }
        return hex.uppercased() == "#FFCC00"
    }

    private func crystalBadgePill(text: String, symbol: String?, colorHex: String) -> some View {
        let baseColor = Color(hex: colorHex)
        let isLightBadge = isLightColorHex(colorHex)
        return HStack(spacing: 5) {
            if let symbol, !symbol.isEmpty {
                Image(systemName: symbol)
                    .font(.caption.bold())
            }
            Text(text)
                .font(.caption.bold())
                .lineLimit(1)
        }
        .foregroundStyle(isLightBadge ? Color(white: 0.14) : .white)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 10)
        .padding(.vertical, 9.5)
        .background(
            ZStack {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [baseColor, baseColor.opacity(0.82)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                // Glossy resin top meniscus highlight
                Capsule()
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(isLightBadge ? 0.50 : 0.36), location: 0.0),
                                .init(color: Color.white.opacity(0.06), location: 0.45),
                                .init(color: Color.clear, location: 0.58)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
        )
        .overlay(
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.68), Color.black.opacity(0.14)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.9
                )
        )
        .shadow(color: baseColor.opacity(0.32), radius: 5, y: 2.5)
    }

    // MARK: - Custom Sticker Studio

    private var customStickerStudio: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("制作我的滴胶贴纸")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    // Live crystal preview pill
                    crystalBadgePill(
                        text: newLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "预览效果" : newLabel,
                        symbol: newSymbolName,
                        colorHex: newColorHex
                    )
                    .fixedSize(horizontal: true, vertical: false)
                    .scaleEffect(0.88)
                }

                HStack(spacing: 8) {
                    TextField("输入标签文字（如：二刷、背诵）", text: $newLabel)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                        .submitLabel(.done)
                        .onSubmit {
                            saveCustomSticker()
                        }

                    Button("保存") {
                        saveCustomSticker()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(newLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if newLabel.count > 14 {
                    Text("保存时将自动保留前 14 个字符（当前 \(newLabel.count) 字）")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }

                // Symbol picker grid (wraps cleanly on narrow split-view widths)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 30), spacing: 6)], spacing: 6) {
                    ForEach(customSymbolChoices, id: \.self) { sym in
                        let selected = (newSymbolName == sym)
                        Button {
                            withAnimation(.snappy) { newSymbolName = sym }
                        } label: {
                            Image(systemName: sym)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(selected ? (isLightColorHex(newColorHex) ? Color(white: 0.14) : .white) : .primary)
                                .frame(width: 28, height: 28)
                                .background(
                                    selected ? Color(hex: newColorHex) : Color.primary.opacity(0.07),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Crystal ink bead color palette
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 30), spacing: 6)], spacing: 6) {
                    ForEach(customPalette, id: \.self) { hex in
                        Button {
                            withAnimation(.snappy) { newColorHex = hex }
                        } label: {
                            LiquidGlassInkBead(
                                color: Color(hex: hex),
                                size: 22,
                                isSelected: newColorHex == hex
                            )
                            .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(12)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.65), lineWidth: 0.75)
            )

            if store.settings.customStickers.isEmpty {
                Text("还没有自定义贴纸，在上方挑个颜色和图标创建一个吧！")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 10)], spacing: 10) {
                    ForEach(store.settings.customStickers) { preset in
                        let isLight = isLightColorHex(preset.colorHex)
                        HStack(spacing: 4) {
                            Button {
                                onSelectSticker(preset.text, preset.symbolName, preset.colorHex, preset.isBadge)
                                onClose()
                            } label: {
                                HStack(spacing: 4) {
                                    if let sym = preset.symbolName, !sym.isEmpty {
                                        Image(systemName: sym)
                                            .font(.caption2.bold())
                                    }
                                    Text(preset.text)
                                        .font(.caption.bold())
                                        .lineLimit(1)
                                }
                                .foregroundStyle(isLight ? Color(white: 0.14) : .white)
                            }
                            .buttonStyle(.plain)

                            Button {
                                store.settings.customStickers.removeAll { $0.id == preset.id }
                                store.saveSettings()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(isLight ? Color(white: 0.14).opacity(0.85) : .white.opacity(0.92))
                                    .frame(width: 22, height: 22)
                                    .background(Color.black.opacity(isLight ? 0.10 : 0.18), in: Circle())
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.leading, 11)
                        .padding(.trailing, 4)
                        .padding(.vertical, 5)
                        .background(
                            LinearGradient(
                                colors: [Color(hex: preset.colorHex), Color(hex: preset.colorHex).opacity(0.82)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: Capsule()
                        )
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.45), lineWidth: 0.85))
                        .shadow(color: Color(hex: preset.colorHex).opacity(0.28), radius: 4, y: 2)
                    }
                }
            }
        }
    }

    private func saveCustomSticker() {
        let trimmed = newLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let clean = String(trimmed.prefix(14))
        store.settings.customStickers.insert(
            CustomStickerPreset(text: clean, symbolName: newSymbolName, colorHex: newColorHex, isBadge: true),
            at: 0
        )
        store.saveSettings()
        newLabel = ""
    }
}
