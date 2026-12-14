import SwiftUI

struct StickerLibraryPopoverView: View {
    @EnvironmentObject private var store: DraftStore
    let onSelectSticker: (_ text: String, _ symbolName: String?, _ colorHex: String, _ isBadge: Bool) -> Void
    let onClose: () -> Void

    enum PackTab: String, CaseIterable, Identifiable {
        case study = "学习标注"
        case math = "理工符号"
        case emoji = "表情手账"
        case custom = "我的贴纸"
        var id: String { rawValue }
    }

    @State private var selectedTab: PackTab = .study
    @State private var newLabel: String = ""
    @State private var newColorHex: String = "#007AFF"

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
        ("拓展", "sparkles", "#00C7BE")
    ]

    private let mathSymbols = [
        "α", "β", "γ", "Δ", "θ", "λ", "π", "Ω",
        "∞", "≈", "≠", "≤", "≥", "∫", "∑", "√",
        "∂", "→", "⇒", "⇔"
    ]

    private let emojis = [
        "⭐", "🔥", "🎯", "💡", "📌", "✅", "❌", "⚡",
        "🧠", "📚", "🏆", "🔖", "💎", "🚀", "🎨", "✨"
    ]

    private let customPalette = ["#007AFF", "#FF3B30", "#FF9500", "#34C759", "#AF52DE", "#FF2D55", "#00C7BE"]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("贴纸与学习素材", systemImage: "face.smiling")
                    .font(.headline)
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

            // Pack selector pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(PackTab.allCases) { tab in
                        Button {
                            withAnimation(.snappy) { selectedTab = tab }
                        } label: {
                            Text(tab.rawValue)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(selectedTab == tab ? .white : .primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule().fill(selectedTab == tab ? Color.accentColor : Color.primary.opacity(0.08))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            ScrollView {
                switch selectedTab {
                case .study:
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 10) {
                        ForEach(studyBadges, id: \.text) { badge in
                            let isLightBadge = badge.color.uppercased() == "#FFCC00"
                            Button {
                                onSelectSticker(badge.text, badge.symbol, badge.color, true)
                                onClose()
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: badge.symbol)
                                        .font(.caption.bold())
                                    Text(badge.text)
                                        .font(.caption.bold())
                                }
                                .foregroundStyle(isLightBadge ? Color(white: 0.12) : .white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(Color(hex: badge.color), in: Capsule())
                                .shadow(color: Color(hex: badge.color).opacity(0.28), radius: 5, y: 2)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                case .math:
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                        ForEach(mathSymbols, id: \.self) { sym in
                            Button {
                                onSelectSticker(sym, nil, "#5856D6", false)
                                onClose()
                            } label: {
                                Text(sym)
                                    .font(.title2.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .frame(maxWidth: .infinity, minHeight: 46)
                                    .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.7)
                                    )
                            }
                            .buttonStyle(.tactile(0.92))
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
                                    .font(.title)
                                    .frame(maxWidth: .infinity, minHeight: 50)
                                    .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.7)
                                    )
                            }
                            .buttonStyle(.tactile(0.92))
                        }
                    }

                case .custom:
                    VStack(alignment: .leading, spacing: 12) {
                        // Create custom sticker form
                        VStack(alignment: .leading, spacing: 8) {
                            Text("制作我的专属贴纸")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)

                            HStack(spacing: 8) {
                                TextField("输入标签文字（如：二刷、背诵）", text: $newLabel)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption)

                                Button("保存") {
                                    let clean = newLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard !clean.isEmpty else { return }
                                    store.settings.customStickers.insert(
                                        CustomStickerPreset(text: clean, symbolName: "bookmark.fill", colorHex: newColorHex, isBadge: true),
                                        at: 0
                                    )
                                    store.saveSettings()
                                    newLabel = ""
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }

                            HStack(spacing: 8) {
                                ForEach(customPalette, id: \.self) { hex in
                                    Button {
                                        newColorHex = hex
                                    } label: {
                                        Circle()
                                            .fill(Color(hex: hex))
                                            .frame(width: 22, height: 22)
                                            .overlay(Circle().stroke(newColorHex == hex ? Color.primary : .clear, lineWidth: 2))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(10)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))

                        if store.settings.customStickers.isEmpty {
                            Text("还没有自定义贴纸，在上方创建一个吧！")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 8)
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 10) {
                                ForEach(store.settings.customStickers) { preset in
                                    HStack(spacing: 4) {
                                        Button {
                                            onSelectSticker(preset.text, preset.symbolName, preset.colorHex, preset.isBadge)
                                            onClose()
                                        } label: {
                                            Text(preset.text)
                                                .font(.caption.bold())
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                        }
                                        .buttonStyle(.plain)

                                        Button {
                                            store.settings.customStickers.removeAll { $0.id == preset.id }
                                            store.saveSettings()
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(.white.opacity(0.9))
                                                .frame(width: 24, height: 24)
                                                .background(Color.black.opacity(0.16), in: Circle())
                                                .contentShape(Circle())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.leading, 12)
                                    .padding(.trailing, 5)
                                    .padding(.vertical, 5)
                                    .background(Color(hex: preset.colorHex), in: Capsule())
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 270)
        }
        .padding(18)
        .frame(width: 356)
        .liquidGlassCard(cornerRadius: 28)
    }
}
