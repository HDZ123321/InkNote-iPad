import SwiftUI

struct LearnFlashcardsView: View {
    let cards: [LearnFlashcard]
    @Environment(\.dismiss) private var dismiss

    @State private var index: Int = 0
    @State private var isFlipped: Bool = false
    @State private var masteredKeys: Set<String> = []
    @State private var masteredKeyOrder: [String] = []
    @State private var unmasteredOnly: Bool = false
    @State private var cardDragOffset: CGFloat = 0
    @GestureState private var isCardSwiping: Bool = false

    private static let persistenceKey = "inknote.flashcards.masteredKeys.v1"

    private static func cardKey(for card: LearnFlashcard) -> String {
        let f = card.front.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = card.back.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(f.prefix(80))::\(b.prefix(80))::\(f.count):\(b.count)"
    }

    private func loadPersistedMastery() {
        let stored = UserDefaults.standard.stringArray(forKey: Self.persistenceKey) ?? []
        var seen: Set<String> = []
        var deduped: [String] = []
        for k in stored where seen.insert(k).inserted {
            deduped.append(k)
        }
        masteredKeyOrder = deduped
        masteredKeys = seen
    }

    private func markMastered(_ key: String) {
        masteredKeys.insert(key)
        masteredKeyOrder.removeAll { $0 == key }
        masteredKeyOrder.append(key)
        if masteredKeyOrder.count > 800 {
            let overflow = masteredKeyOrder.count - 800
            let evicted = masteredKeyOrder.prefix(overflow)
            masteredKeyOrder.removeFirst(overflow)
            masteredKeys.subtract(evicted)
        }
        savePersistedMastery()
    }

    private func unmarkMastered(_ key: String) {
        masteredKeys.remove(key)
        masteredKeyOrder.removeAll { $0 == key }
        savePersistedMastery()
    }

    private func clearMastered(keys: Set<String>) {
        masteredKeys.subtract(keys)
        masteredKeyOrder.removeAll { keys.contains($0) }
        savePersistedMastery()
    }

    private func savePersistedMastery() {
        // Persist in chronological FIFO order (latest 800 mastered keys retained)
        let arr = Array(masteredKeyOrder.suffix(800))
        UserDefaults.standard.set(arr, forKey: Self.persistenceKey)
    }

    private var activeDeck: [LearnFlashcard] {
        if unmasteredOnly {
            return cards.filter { !masteredKeys.contains(Self.cardKey(for: $0)) }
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
                    let currentKeys = Set(cards.map { Self.cardKey(for: $0) })
                    let masteredCount = masteredKeys.intersection(currentKeys).count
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
                                    clearMastered(keys: currentKeys)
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
                        let currentKey = Self.cardKey(for: current)
                        let isMastered = masteredKeys.contains(currentKey)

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
                        .offset(x: cardDragOffset)
                        .rotationEffect(.degrees(Double(cardDragOffset) / 30.0))
                        .overlay(alignment: .topTrailing) {
                            if cardDragOffset > 36 {
                                Label("松手标记已掌握", systemImage: "checkmark.seal.fill")
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Color.green.gradient, in: Capsule())
                                    .padding(16)
                                    .transition(.opacity)
                            } else if cardDragOffset < -36 && safeIndex < deck.count - 1 {
                                Label("松手下一张", systemImage: "chevron.right")
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Color.accentColor.gradient, in: Capsule())
                                    .padding(16)
                                    .transition(.opacity)
                            }
                        }
                        .frame(maxWidth: 600, maxHeight: 360)
                        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                        .onTapGesture {
                            withAnimation(.spring(response: 0.42, dampingFraction: 0.80)) {
                                isFlipped.toggle()
                            }
                        }
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 28)
                                .updating($isCardSwiping) { _, state, _ in state = true }
                                .onChanged { val in
                                    guard abs(val.translation.width) > abs(val.translation.height) * 1.25 else { return }
                                    cardDragOffset = max(-140, min(140, val.translation.width * 0.72))
                                }
                                .onEnded { val in
                                    let dx = val.translation.width
                                    let dy = val.translation.height
                                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                        cardDragOffset = 0
                                        guard abs(dx) > abs(dy) * 1.2 else { return }
                                        if dx > 85 {
                                            markMastered(currentKey)
                                            if unmasteredOnly {
                                                isFlipped = false
                                                let remaining = cards.filter { !masteredKeys.contains(Self.cardKey(for: $0)) }.count
                                                index = min(safeIndex, max(0, remaining - 1))
                                            } else if safeIndex < deck.count - 1 {
                                                index = safeIndex + 1
                                                isFlipped = false
                                            }
                                        } else if dx < -85 && safeIndex < deck.count - 1 {
                                            index = safeIndex + 1
                                            isFlipped = false
                                        }
                                    }
                                }
                        )
                        .onChange(of: isCardSwiping) { _, active in
                            if !active && cardDragOffset != 0 {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                                    cardDragOffset = 0
                                }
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
                                    .frame(width: 106, height: 42)
                                    .liquidGlassPill(interactive: false)
                            }
                            .buttonStyle(.liquidGlassPress)
                            .disabled(safeIndex == 0)
                            .keyboardShortcut(.leftArrow, modifiers: [])

                            Button {
                                withAnimation(.spring(response: 0.42, dampingFraction: 0.80)) {
                                    isFlipped.toggle()
                                }
                            } label: {
                                Label("翻转", systemImage: "arrow.triangle.2.circlepath")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 14)
                                    .frame(height: 42)
                                    .liquidGlassPill(interactive: false)
                            }
                            .buttonStyle(.liquidGlassPress)
                            .keyboardShortcut(.space, modifiers: [])

                            Button {
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                    if isMastered {
                                        unmarkMastered(currentKey)
                                    } else {
                                        markMastered(currentKey)
                                        if unmasteredOnly {
                                            isFlipped = false
                                            let remaining = cards.filter { !masteredKeys.contains(Self.cardKey(for: $0)) }.count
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
                                .padding(.horizontal, 18)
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
                                    .frame(width: 106, height: 42)
                                    .liquidGlassPill(interactive: false)
                            }
                            .buttonStyle(.liquidGlassPress)
                            .disabled(safeIndex >= deck.count - 1)
                            .keyboardShortcut(.rightArrow, modifiers: [])
                        }

                        if masteredCount == cards.count && !unmasteredOnly {
                            Button {
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                    clearMastered(keys: currentKeys)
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
            .onAppear {
                loadPersistedMastery()
            }
            .onChange(of: cards.map(\.id)) { _, _ in
                index = 0
                isFlipped = false
                unmasteredOnly = false
                loadPersistedMastery()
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
                    if text.contains("$$") || text.contains("\\[") || text.contains("\\begin{") {
                        AIVisualResponseView(rawText: text, isStreaming: false)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                    } else {
                        InlineMathRichTextView(
                            text: text,
                            fontSize: 19,
                            textColor: .primary
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                    }
                }

                Text("轻点或空格翻转 · 右滑已掌握 · 左滑下一张")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(24)
        }
    }
}
