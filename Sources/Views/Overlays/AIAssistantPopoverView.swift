import SwiftUI

struct AIAssistantPopoverView: View {
    let settings: AppSettings
    let canvasContextProvider: () async -> String
    var selectionBanner: String? = nil
    var onClearSelection: (() -> Void)? = nil
    let onInsertTextToCanvas: (String) -> Void
    let onInsertMindMapToCanvas: (String) -> Void
    let onOpenAISettings: () -> Void
    let onClose: () -> Void

    @State private var messages: [AIMessage] = []
    @State private var inputText: String = ""
    @State private var isLoading: Bool = false
    @State private var includeCanvasContext: Bool = true
    @State private var isExpanded: Bool = false
    @State private var errorMessage: String?
    @State private var activeFlashcards: [LearnFlashcard]? = nil

    private var primaryActions: [AIQuickAction] {
        [AIQuickAction.translate, .explainConcept, .summarize, .solveProblem]
            .filter { !settings.aiDisabledActions.contains($0.rawValue) }
    }
    private var studyActions: [AIQuickAction] {
        [AIQuickAction.dictation, .quiz, .flashcards, .mindMap]
            .filter { !settings.aiDisabledActions.contains($0.rawValue) }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header bar (matching Prodrafts AI popover)
            HStack(spacing: 14) {
                Button {
                    messages.removeAll()
                    errorMessage = nil
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.subheadline.weight(.medium))
                }
                .help("清空当前对话")

                Spacer()

                Button(action: onOpenAISettings) {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.semibold))
                }
                .help("AI 接口设置")

                Button {
                    includeCanvasContext.toggle()
                } label: {
                    Image(systemName: "graduationcap")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(includeCanvasContext ? Color.accentColor : Color.secondary)
                }
                .help(includeCanvasContext ? "已开启：自动附带画布手写与文字上下文" : "已关闭画布上下文")

                Button {
                    withAnimation(.snappy) { isExpanded.toggle() }
                } label: {
                    Image(systemName: isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.subheadline.weight(.medium))
                }

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.semibold))
                }
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 10)

            // Quoted Smart Lasso Selection Banner (when triggered from Lasso -> 问 AI)
            if let selectionText = selectionBanner, !selectionText.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "lasso")
                        .font(.caption.bold())
                        .foregroundStyle(Color.indigo)
                    Text("已引用套索选区：\(selectionText)")
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Spacer()
                    if let onClearSelection {
                        Button(action: onClearSelection) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.indigo.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }

            // Main body
            if messages.isEmpty && !isLoading {
                welcomeQuickActionsView
            } else {
                chatScrollView
            }

            if let err = errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("去设置") {
                        onOpenAISettings()
                    }
                    .font(.caption.bold())
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }

            // Bottom input capsule
            VStack(spacing: 8) {
                TextField("想知道什么，尽管问", text: $inputText, axis: .vertical)
                    .font(.subheadline)
                    .lineLimit(1...4)
                    .padding(.horizontal, 4)

                HStack {
                    Button {
                        includeCanvasContext.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: includeCanvasContext ? "checkmark.circle.fill" : "plus.circle")
                            Text(includeCanvasContext ? "已读取画布内容" : "附带画布")
                                .font(.caption2)
                        }
                        .foregroundStyle(includeCanvasContext ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        let q = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !q.isEmpty, !isLoading else { return }
                        inputText = ""
                        sendPrompt(q, isMindMap: false)
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(
                                Circle().fill(
                                    inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLoading
                                    ? Color.gray.opacity(0.35)
                                    : Color.accentColor
                                )
                            )
                    }
                    .disabled(inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLoading)
                }
            }
            .padding(12)
            .liquidGlassCard(cornerRadius: 22, clear: true)
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .frame(width: isExpanded ? 480 : 380, height: isExpanded ? 640 : 548)
        .liquidGlassCard(cornerRadius: 30)
        .sheet(isPresented: Binding(
            get: { activeFlashcards != nil },
            set: { if !$0 { activeFlashcards = nil } }
        )) {
            LearnFlashcardsView(cards: activeFlashcards ?? [])
        }
    }

    private var welcomeQuickActionsView: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "sparkle")
                    .font(.system(size: 38, weight: .light))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color(hex: "#5856D6"), Color(hex: "#007AFF")],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .padding(.top, 10)

                Text("想让 InkNote AI 做点什么？")
                    .font(.headline)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(primaryActions) { action in
                        quickActionButton(action)
                    }
                }

                Text("or")
                    .font(.caption)
                    .foregroundStyle(.tertiary)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(studyActions) { action in
                        quickActionButton(action)
                    }
                }

                Button(action: onOpenAISettings) {
                    HStack(spacing: 6) {
                        Image(systemName: "graduationcap.fill")
                        Text(settings.aiAPIKey.isEmpty ? "配置你的 AI 接口（支持 OpenAI / DeepSeek / Gemini）" : "当前模型：\(settings.aiModel)")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 14)
        }
    }

    private func quickActionButton(_ action: AIQuickAction) -> some View {
        Button {
            sendPrompt(action.promptTemplate, isMindMap: action == .mindMap)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: action.systemImage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                Text(action.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .liquidGlass(
                in: RoundedRectangle(cornerRadius: 14, style: .continuous),
                interactive: true,
                clear: true,
                shadowRadius: 4
            )
        }
        .buttonStyle(.plain)
    }

    private var chatScrollView: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(messages) { msg in
                    VStack(alignment: msg.isUser ? .trailing : .leading, spacing: 6) {
                        Text(msg.content)
                            .font(.subheadline)
                            .textSelection(.enabled)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(msg.isUser ? Color.accentColor : Color(uiColor: .secondarySystemBackground))
                            )
                            .foregroundStyle(msg.isUser ? .white : .primary)

                        if !msg.isUser {
                            HStack(spacing: 8) {
                                Button {
                                    onInsertTextToCanvas(msg.content)
                                } label: {
                                    Label("插入画布", systemImage: "plus.rectangle.on.rectangle")
                                        .font(.caption2.weight(.medium))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)

                                Button {
                                    onInsertMindMapToCanvas(msg.content)
                                } label: {
                                    Label("生成思维导图", systemImage: "point.3.connected.trianglepath.dotted")
                                        .font(.caption2.weight(.medium))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)

                                let parsedCards = LearnFlashcard.parse(from: msg.content)
                                if !parsedCards.isEmpty {
                                    Button {
                                        activeFlashcards = parsedCards
                                    } label: {
                                        Label("Learn 闪卡(\(parsedCards.count))", systemImage: "rectangle.on.rectangle.angled")
                                            .font(.caption2.weight(.medium))
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.mini)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: msg.isUser ? .trailing : .leading)
                }

                if isLoading {
                    HStack(spacing: 8) {
                        ProgressView()
                            .scaleEffect(0.85)
                        Text("正在读取画布并思考...")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private func sendPrompt(_ prompt: String, isMindMap: Bool) {
        errorMessage = nil
        messages.append(AIMessage(isUser: true, content: prompt))
        isLoading = true

        Task {
            let context = includeCanvasContext ? await canvasContextProvider() : ""
            do {
                let reply = try await AIService.sendChat(
                    history: Array(messages.dropLast()),
                    userPrompt: prompt,
                    canvasContext: context,
                    settings: settings
                )
                await MainActor.run {
                    messages.append(AIMessage(isUser: false, content: reply, canImportAsMindMap: isMindMap))
                    isLoading = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isLoading = false
                }
            }
        }
    }
}
