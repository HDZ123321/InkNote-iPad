import SwiftUI

struct AIAssistantPopoverView: View {
    let settings: AppSettings
    @Binding var aiMode: AIAssistantMode
    @Binding var doubaoCustomPrompt: String
    @Binding var doubaoUseDesktopUA: Bool
    let canvasContextProvider: () async -> String
    var selectionBanner: String? = nil
    var onClearSelection: (() -> Void)? = nil
    let onInsertTextToCanvas: (String) -> Void
    let onInsertMindMapToCanvas: (String) -> Void
    let onOpenAISettings: () -> Void
    let onSettingsChanged: () -> Void
    let onClose: () -> Void

    @State private var messages: [AIMessage] = []
    @State private var inputText: String = ""
    @State private var isLoading: Bool = false
    @State private var includeCanvasContext: Bool = true
    @State private var isExpanded: Bool = false
    @State private var errorMessage: String?
    @State private var activeFlashcards: [LearnFlashcard]? = nil
    @State private var panelOffset: CGSize = .zero
    @State private var dragStartOffset: CGSize? = nil
    @State private var isDraggingPanel: Bool = false
    @GestureState private var isDragGestureActive: Bool = false

    private var primaryActions: [AIQuickAction] {
        [AIQuickAction.translate, .explainConcept, .summarize, .solveProblem]
            .filter { !settings.aiDisabledActions.contains($0.rawValue) }
    }
    private var studyActions: [AIQuickAction] {
        [AIQuickAction.dictation, .quiz, .flashcards, .mindMap]
            .filter { !settings.aiDisabledActions.contains($0.rawValue) }
    }

    private var panelDragGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .updating($isDragGestureActive) { _, state, _ in
                state = true
            }
            .onChanged { value in
                if dragStartOffset == nil {
                    dragStartOffset = panelOffset
                    isDraggingPanel = true
                }
                if let start = dragStartOffset {
                    panelOffset = CGSize(
                        width: InkPhysics.rubberBandClamp(start.width + value.translation.width, min: -840, max: 60),
                        height: InkPhysics.rubberBandClamp(start.height + value.translation.height, min: -80, max: 420)
                    )
                }
            }
            .onEnded { _ in
                finishPanelDrag()
            }
    }

    private func finishPanelDrag() {
        dragStartOffset = nil
        isDraggingPanel = false
        let cx = min(max(panelOffset.width, -800), 30)
        let cy = min(max(panelOffset.height, -60), 380)
        if cx != panelOffset.width || cy != panelOffset.height {
            withAnimation(InkMotion.momentumSnap) {
                panelOffset = CGSize(width: cx, height: cy)
            }
        }
    }

    var body: some View {
        let isDoubao = (aiMode == .doubaoWeb)
        let panelWidth: CGFloat = isDoubao ? (isExpanded ? 560 : 440) : (isExpanded ? 480 : 380)
        let panelHeight: CGFloat = isDoubao ? (isExpanded ? 700 : 610) : (isExpanded ? 640 : 548)

        VStack(spacing: 0) {
            // Top Draggable Grip Bar (isolated from TravellingTabs so switching mode never drags the panel!)
            VStack(spacing: 6) {
                ZStack {
                    Color.clear
                    Capsule()
                        .fill(Color.primary.opacity(isDraggingPanel ? 0.35 : 0.18))
                        .frame(width: 48, height: 4)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 18)
                .contentShape(Rectangle())
                .gesture(panelDragGesture)

                HStack(spacing: 10) {
                    if !isDoubao {
                        Button {
                            messages.removeAll()
                            errorMessage = nil
                        } label: {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.subheadline.weight(.medium))
                        }
                        .buttonStyle(.plain)
                        .help("清空当前对话")
                    }

                    // Mode Switcher Capsule: API 助手 | 网页豆包
                    LiquidGlassTravellingTabs(
                        items: AIAssistantMode.allCases,
                        selection: $aiMode,
                        title: \.rawValue,
                        compact: true
                    )
                    .fixedSize(horizontal: true, vertical: true)
                    .onChange(of: aiMode) { _, _ in
                        onSettingsChanged()
                    }

                    // Draggable empty space between switcher and trailing buttons
                    Color.clear
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .contentShape(Rectangle())
                        .gesture(panelDragGesture)

                    Button(action: onOpenAISettings) {
                        Image(systemName: "ellipsis")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .help("AI 接口与豆包提示词设置")

                    if !isDoubao {
                        Button {
                            includeCanvasContext.toggle()
                        } label: {
                            Image(systemName: "graduationcap")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(includeCanvasContext ? Color.accentColor : Color.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(includeCanvasContext ? "已开启：自动附带画布手写与文字上下文" : "已关闭画布上下文")
                    }

                    Button {
                        withAnimation(InkMotion.drawer) { isExpanded.toggle() }
                    } label: {
                        Image(systemName: isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.tactile(0.92))

                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.tactile(0.92))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            }

            // Quoted Smart Lasso Selection Banner (shared by BOTH API & Web Doubao modes!)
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
                .padding(.horizontal, 14)
                .padding(.bottom, 6)
            }

            if isDoubao {
                DoubaoWebAssistantView(
                    customPrompt: $doubaoCustomPrompt,
                    useDesktopUA: $doubaoUseDesktopUA,
                    canvasContextProvider: canvasContextProvider,
                    selectionBanner: selectionBanner,
                    onInsertTextToCanvas: onInsertTextToCanvas,
                    onInsertMindMapToCanvas: onInsertMindMapToCanvas,
                    onOpenFlashcards: { cards in
                        activeFlashcards = cards
                    },
                    onSettingsChanged: onSettingsChanged
                )
            } else {
                // API Mode body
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
        }
        .frame(width: panelWidth, height: panelHeight)
        .liquidGlassCard(cornerRadius: 30, interactive: false)
        .compositingGroup()
        .offset(x: panelOffset.width, y: panelOffset.height)
        .transaction { txn in
            if isDraggingPanel { txn.animation = nil }
        }
        .onChange(of: isDragGestureActive) { _, active in
            if !active && isDraggingPanel {
                finishPanelDrag()
            }
        }
        .sheet(isPresented: Binding(
            get: { activeFlashcards != nil },
            set: { if !$0 { activeFlashcards = nil } }
        )) {
            LearnFlashcardsView(cards: activeFlashcards ?? [])
        }
    }

    private var welcomeQuickActionsView: some View {
        ScrollView(.vertical, showsIndicators: true) {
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.8)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.tactile(0.96))
    }

    private var chatScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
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
                        .id(msg.id)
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
                        .id("loading-indicator")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: messages.count) { _, _ in
                if let lastId = messages.last?.id {
                    withAnimation(.easeOut(duration: 0.22)) {
                        proxy.scrollTo(lastId, anchor: .bottom)
                    }
                }
            }
            .onChange(of: isLoading) { _, loading in
                if loading {
                    withAnimation(.easeOut(duration: 0.22)) {
                        proxy.scrollTo("loading-indicator", anchor: .bottom)
                    }
                }
            }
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
