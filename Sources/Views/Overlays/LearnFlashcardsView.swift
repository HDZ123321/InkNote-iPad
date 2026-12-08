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
                    let current = cards[index]

                    HStack {
                        Text("进度：\(index + 1) / \(cards.count)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("已掌握 \(masteredIds.count) 张")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.green)
                    }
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

                    HStack(spacing: 16) {
                        Button {
                            withAnimation {
                                index = max(0, index - 1)
                                isFlipped = false
                            }
                        } label: {
                            Label("上一张", systemImage: "chevron.left")
                                .frame(width: 110)
                        }
                        .buttonStyle(.bordered)
                        .disabled(index == 0)

                        Button {
                            if masteredIds.contains(current.id) {
                                masteredIds.remove(current.id)
                            } else {
                                masteredIds.insert(current.id)
                            }
                        } label: {
                            Label(
                                masteredIds.contains(current.id) ? "已掌握" : "标记已掌握",
                                systemImage: masteredIds.contains(current.id) ? "checkmark.circle.fill" : "circle"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(masteredIds.contains(current.id) ? .green : .accentColor)

                        Button {
                            withAnimation {
                                index = min(cards.count - 1, index + 1)
                                isFlipped = false
                            }
                        } label: {
                            Label("下一张", systemImage: "chevron.right")
                                .frame(width: 110)
                        }
                        .buttonStyle(.bordered)
                        .disabled(index >= cards.count - 1)
                    }
                }
            }
            .padding()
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
