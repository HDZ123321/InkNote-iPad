import SwiftUI

struct LearnFlashcardsView: View {
    let cards: [LearnFlashcard]
    @Environment(\.dismiss) private var dismiss

    @State private var index: Int = 0
    @State private var isFlipped: Bool = false
    @State private var masteredIds: Set<UUID> = []

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                if cards.isEmpty {
                    ContentUnavailableView(
                        "暂无可解析的闪卡",
                        systemImage: "rectangle.on.rectangle.angled",
                        description: Text("请使用 AI 助手的「制作闪卡」指令，让 AI 以「正面：... / 背面：...」格式输出即可开启互动翻转练习。")
                    )
                } else {
                    let safeIndex = min(max(0, index), cards.count - 1)
                    let current = cards[safeIndex]
                    let isMastered = masteredIds.contains(current.id)
                    let currentIds = Set(cards.map(\.id))
                    let masteredCount = masteredIds.intersection(currentIds).count
                    let masteryProgress = Double(masteredCount) / Double(max(1, cards.count))

                    VStack(spacing: 10) {
                        HStack {
                            Text("进度：\(safeIndex + 1) / \(cards.count)")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("已掌握 \(masteredCount) / \(cards.count) 张")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.green)
                        }

                        GeometryReader { barGeo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.primary.opacity(0.08))
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [Color.green.opacity(0.85), Color.mint],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .frame(width: max(0, barGeo.size.width * CGFloat(min(1.0, max(0.0, masteryProgress)))))
                                    .animation(.spring(response: 0.35, dampingFraction: 0.82), value: masteredCount)
                            }
                        }
                        .frame(height: 6)
                    }
                    .frame(maxWidth: 580)
                    .padding(.horizontal, 28)

                    // Interactive flip card
                    ZStack {
                        RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .fill(isFlipped ? Color.accentColor.opacity(0.10) : Color(uiColor: .secondarySystemBackground))
                            .overlay(
                                RoundedRectangle(cornerRadius: 26, style: .continuous)
                                    .strokeBorder(isFlipped ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: 1.5)
                            )
                            .shadow(color: .black.opacity(0.08), radius: 14, y: 6)

                        VStack(spacing: 14) {
                            Text(isFlipped ? "背面 · 答案解析" : "正面 · 问题提示")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(isFlipped ? Color.accentColor : .secondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 4)
                                .background(Color.primary.opacity(0.06), in: Capsule())

                            ScrollView {
                                Text(isFlipped ? current.back : current.front)
                                    .font(.title3.weight(.medium))
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 24)
                                    .padding(.vertical, 12)
                            }

                            Text("轻点卡片翻转查看\(isFlipped ? "问题" : "答案")")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(24)
                    }
                    .frame(maxWidth: 580, maxHeight: 340)
                    .onTapGesture {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.78)) {
                            isFlipped.toggle()
                        }
                    }

                    HStack(spacing: 14) {
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                                index = max(0, safeIndex - 1)
                                isFlipped = false
                            }
                        } label: {
                            Label("上一张", systemImage: "chevron.left")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(safeIndex == 0 ? Color.secondary.opacity(0.5) : Color.primary)
                                .frame(width: 116, height: 42)
                                .liquidGlassPill(interactive: false)
                        }
                        .buttonStyle(.liquidGlassPress)
                        .disabled(safeIndex == 0)

                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                                if isMastered {
                                    masteredIds.remove(current.id)
                                } else {
                                    masteredIds.insert(current.id)
                                }
                            }
                        } label: {
                            Label(
                                isMastered ? "已掌握" : "标记已掌握",
                                systemImage: isMastered ? "checkmark.circle.fill" : "circle"
                            )
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 20)
                            .frame(height: 42)
                            .background((isMastered ? Color.green : Color.accentColor).gradient, in: Capsule())
                        }
                        .buttonStyle(.liquidGlassPress(material: .tinted))

                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                                index = min(cards.count - 1, safeIndex + 1)
                                isFlipped = false
                            }
                        } label: {
                            Label("下一张", systemImage: "chevron.right")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(safeIndex >= cards.count - 1 ? Color.secondary.opacity(0.5) : Color.primary)
                                .frame(width: 116, height: 42)
                                .liquidGlassPill(interactive: false)
                        }
                        .buttonStyle(.liquidGlassPress)
                        .disabled(safeIndex >= cards.count - 1)
                    }
                }
            }
            .padding()
            .onChange(of: cards.map(\.id)) { _, _ in
                index = 0
                isFlipped = false
                masteredIds.removeAll()
            }
            .navigationTitle("Learn 闪卡练习")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .bold()
                }
            }
        }
    }
}
