import SwiftUI

struct LearnFlashcardsView: View {
    let cards: [LearnFlashcard]
    @Environment(\.dismiss) private var dismiss

    @State private var index: Int = 0
    @State private var isFlipped: Bool = false
    @State private var masteredIds: Set<UUID> = []
    @State private var unmasteredOnly: Bool = false

    private var activeDeck: [LearnFlashcard] {
        if unmasteredOnly {
            return cards.filter { !masteredIds.contains($0.id) }
        }
        return cards
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                if cards.isEmpty {
                    ContentUnavailableView(
                        "暂无可解析的闪卡",
                        systemImage: "rectangle.on.rectangle.angled",
                        description: Text("请使用 AI 助手的「制作闪卡」指令，让 AI 以「正面：... / 背面：...」或「Q: ... / A: ...」格式输出即可开启互动翻转练习。")
                    )
                } else {
                    let currentIds = Set(cards.map(\.id))
                    let masteredCount = masteredIds.intersection(currentIds).count
                    let masteryProgress = Double(masteredCount) / Double(max(1, cards.count))
                    let deck = activeDeck

                    VStack(spacing: 10) {
                        HStack {
                            Text(deck.isEmpty ? "全部掌握" : "进度：\(min(index, max(0, deck.count - 1)) + 1) / \(deck.count)")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                            Spacer()
                            if masteredCount > 0 && masteredCount < cards.count {
                                Button {
                                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                        unmasteredOnly.toggle()
                                        index = 0
                                        isFlipped = false
                                    }
                                } label: {
                                    Text(unmasteredOnly ? "显示全部" : "只练未掌握 (\(cards.count - masteredCount))")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(unmasteredOnly ? .white : Color.accentColor)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(
                                            unmasteredOnly ? Color.accentColor : Color.accentColor.opacity(0.12),
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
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
                    .frame(maxWidth: 600)
                    .padding(.horizontal, 28)

                    if deck.isEmpty {
                        // All cards mastered celebration state
                        VStack(spacing: 16) {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 52))
                                .foregroundStyle(.green)
                            Text("本轮 \(cards.count) 张闪卡已全部掌握")
                                .font(.title3.weight(.bold))
                            Text("可以重新开始巩固记忆，或点击右上角完成退出。")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Button {
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                                    masteredIds.removeAll()
                                    unmasteredOnly = false
                                    index = 0
                                    isFlipped = false
                                }
                            } label: {
                                Label("重新开始练习", systemImage: "arrow.counterclockwise")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 22)
                                    .frame(height: 44)
                                    .background(Color.accentColor.gradient, in: Capsule())
                            }
                            .buttonStyle(.liquidGlassPress(material: .tinted))
                        }
                        .frame(maxWidth: 580, minHeight: 300)
                        .padding(24)
                        .liquidGlassCard(cornerRadius: 28, interactive: false)
                    } else {
                        let safeIndex = min(max(0, index), deck.count - 1)
                        let current = deck[safeIndex]
                        let isMastered = masteredIds.contains(current.id)

                        // True 3D Flip Card with Vector Math Rendering
                        ZStack {
                            flashcardFace(
                                badge: "正面 · 问题提示",
                                text: current.front,
                                isAnswerFace: false,
                                isMastered: isMastered
                            )
                            .opacity(isFlipped ? 0 : 1)
                            .accessibilityHidden(isFlipped)

                            flashcardFace(
                                badge: "背面 · 答案解析",
                                text: current.back,
                                isAnswerFace: true,
                                isMastered: isMastered
                            )
                            .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
                            .opacity(isFlipped ? 1 : 0)
                            .accessibilityHidden(!isFlipped)
                        }
                        .rotation3DEffect(
                            .degrees(isFlipped ? 180 : 0),
                            axis: (x: 0, y: 1, z: 0),
                            perspective: 0.48
                        )
                        .frame(maxWidth: 600, maxHeight: 360)
                        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                        .onTapGesture {
                            withAnimation(.spring(response: 0.42, dampingFraction: 0.80)) {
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
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                    if isMastered {
                                        masteredIds.remove(current.id)
                                    } else {
                                        masteredIds.insert(current.id)
                                        if unmasteredOnly {
                                            isFlipped = false
                                            let remaining = cards.filter { !masteredIds.contains($0.id) }.count
                                            index = min(safeIndex, max(0, remaining - 1))
                                        } else if safeIndex < deck.count - 1 {
                                            index = safeIndex + 1
                                            isFlipped = false
                                        }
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
                                    index = min(deck.count - 1, safeIndex + 1)
                                    isFlipped = false
                                }
                            } label: {
                                Label("下一张", systemImage: "chevron.right")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(safeIndex >= deck.count - 1 ? Color.secondary.opacity(0.5) : Color.primary)
                                    .frame(width: 116, height: 42)
                                    .liquidGlassPill(interactive: false)
                            }
                            .buttonStyle(.liquidGlassPress)
                            .disabled(safeIndex >= deck.count - 1)
                        }

                        if masteredCount == cards.count && !unmasteredOnly {
                            Button {
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                    masteredIds.removeAll()
                                    index = 0
                                    isFlipped = false
                                }
                            } label: {
                                Label("已全部掌握 · 重新开始一轮", systemImage: "arrow.counterclockwise")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.green)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding()
            .onChange(of: cards.map(\.id)) { _, _ in
                index = 0
                isFlipped = false
                unmasteredOnly = false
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

    private func flashcardFace(
        badge: String,
        text: String,
        isAnswerFace: Bool,
        isMastered: Bool
    ) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(isAnswerFace ? Color.accentColor.opacity(0.10) : Color(uiColor: .secondarySystemBackground))
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .strokeBorder(
                            isMastered ? Color.green.opacity(0.65) : (isAnswerFace ? Color.accentColor : Color.primary.opacity(0.1)),
                            lineWidth: 1.5
                        )
                )
                .shadow(color: .black.opacity(0.08), radius: 14, y: 6)

            VStack(spacing: 14) {
                HStack(spacing: 8) {
                    Text(badge)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(isAnswerFace ? Color.accentColor : .secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.06), in: Capsule())

                    if isMastered {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }

                ScrollView {
                    InlineMathRichTextView(
                        text: text,
                        fontSize: 19,
                        textColor: .primary
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                }

                Text("轻点卡片翻转查看\(isAnswerFace ? "问题" : "答案")")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(24)
        }
    }
}
