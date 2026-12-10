import SwiftUI

enum AIPanelLayoutMode: String, CaseIterable {
    case floating = "悬浮窗"
    case sideDock = "右侧分屏"
    case widescreen = "宽屏大视图"

    var next: AIPanelLayoutMode {
        switch self {
        case .floating: return .sideDock
        case .sideDock: return .widescreen
        case .widescreen: return .floating
        }
    }

    var systemImage: String {
        switch self {
        case .floating: return "rectangle.righthalf.inset.filled"
        case .sideDock: return "arrow.up.left.and.arrow.down.right"
        case .widescreen: return "rectangle.compress.vertical"
        }
    }

    var nextHelpText: String {
        switch self {
        case .floating: return "切换为右侧分屏（边写笔记边用 AI）"
        case .sideDock: return "展开宽屏大视图（适合桌面版与扫码）"
        case .widescreen: return "还原常规悬浮窗"
        }
    }
}

struct AIAssistantPopoverView: View {
    let settings: AppSettings
    @Binding var aiMode: AIAssistantMode
    @Binding var doubaoCustomPrompt: String
    @Binding var doubaoUseDesktopUA: Bool
    var containerSize: CGSize = CGSize(width: 1194, height: 834)
    let doubaoController: DoubaoWebController
    let canvasContextProvider: @MainActor () async -> String
    var selectionBanner: String? = nil
    var onClearSelection: (() -> Void)? = nil
    let onInsertTextToCanvas: (String) -> Void
    let onInsertMindMapToCanvas: (String) -> Void
    var onInsertFormulaToCanvas: ((String) -> Void)? = nil
    let onOpenAISettings: () -> Void
    let onSettingsChanged: () -> Void
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var messages: [AIMessage] = []
    @State private var inputText: String = ""
    @State private var isLoading: Bool = false
    @State private var includeCanvasContext: Bool = true
    @State private var layoutMode: AIPanelLayoutMode = .floating
    @State private var hasMountedDoubao: Bool = false
    @State private var errorMessage: String?
    @State private var copiedMessageId: UUID? = nil
    @State private var activeFlashcards: [LearnFlashcard]? = nil
    @State private var panelOffset: CGSize = CGSize(width: 0, height: 64)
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

    private var resolvedPanelSize: CGSize {
        let screenW = max(360, containerSize.width)
        let screenH = max(500, containerSize.height)
        let isDoubao = (aiMode == .doubaoWeb)
        switch layoutMode {
        case .floating:
            if isDoubao {
                let w = min(screenW - 24, max(360, min(500, screenW * 0.44)))
                let h = max(440, min(screenH - 96, 720))
                return CGSize(width: w, height: h)
            } else {
                let w = min(screenW - 24, max(340, min(420, screenW * 0.37)))
                let h = max(440, min(screenH - 104, 610))
                return CGSize(width: w, height: h)
            }
        case .sideDock:
            let w = min(screenW - 24, max(380, min(isDoubao ? 560 : 480, screenW * 0.46)))
            let h = max(480, screenH - 28)
            return CGSize(width: w, height: h)
        case .widescreen:
            let w = min(screenW - 24, max(440, min(isDoubao ? 940 : 660, screenW * (isDoubao ? 0.84 : 0.62))))
            let h = max(480, screenH - 28)
            return CGSize(width: w, height: h)
        }
    }

    private var dragBounds: (minX: CGFloat, maxX: CGFloat, minY: CGFloat, maxY: CGFloat) {
        let size = resolvedPanelSize
        let leftRoom = max(12, containerSize.width - size.width - 28)
        let bottomRoom = max(0, containerSize.height - size.height - 28)
        return (-leftRoom, 8, 0, bottomRoom)
    }

    private var defaultOffsetForCurrentMode: CGSize {
        switch layoutMode {
        case .floating:
            let b = dragBounds
            return CGSize(width: 0, height: min(64, b.maxY))
        case .sideDock, .widescreen:
            return .zero
        }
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
                    let b = dragBounds
                    panelOffset = CGSize(
                        width: InkPhysics.rubberBandClamp(start.width + value.translation.width, min: b.minX - 40, max: b.maxX + 30),
                        height: InkPhysics.rubberBandClamp(start.height + value.translation.height, min: b.minY - 24, max: b.maxY + 30)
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
        let b = dragBounds
        let cx = min(max(panelOffset.width, b.minX), b.maxX)
        let cy = min(max(panelOffset.height, b.minY), b.maxY)
        if cx != panelOffset.width || cy != panelOffset.height {
            withAnimation(InkMotion.momentumSnap) {
                panelOffset = CGSize(width: cx, height: cy)
            }
        }
    }

    var body: some View {
        let isDoubao = (aiMode == .doubaoWeb)
        let size = resolvedPanelSize
        let panelWidth = size.width
        let panelHeight = size.height

        VStack(spacing: 0) {
            // Compact Draggable Grip + Mode Switcher Bar (strictly bounded height — ZERO greedy blank space!)
            VStack(spacing: 2) {
                ZStack {
                    Color.clear
                    Capsule()
                        .fill(Color.primary.opacity(isDraggingPanel ? 0.35 : 0.18))
                        .frame(width: 44, height: 4)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 14)
                .contentShape(Rectangle())
                .gesture(panelDragGesture)
                .onTapGesture(count: 2) {
                    withAnimation(InkMotion.drawer) {
                        layoutMode = layoutMode.next
                        panelOffset = defaultOffsetForCurrentMode
                    }
                }

                HStack(spacing: 8) {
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
                        compact: true,
                        embeddedInGlass: true
                    )
                    .fixedSize(horizontal: true, vertical: true)
                    .onChange(of: aiMode) { _, newMode in
                        if newMode == .doubaoWeb {
                            hasMountedDoubao = true
                        }
                        withAnimation(InkMotion.drawer) {
                            finishPanelDrag()
                        }
                        onSettingsChanged()
                    }

                    // Draggable empty space between switcher and trailing buttons (explicit fixed height so it NEVER expands vertically!)
                    Color.clear
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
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
                        withAnimation(InkMotion.drawer) {
                            layoutMode = layoutMode.next
                            panelOffset = defaultOffsetForCurrentMode
                        }
                    } label: {
                        Image(systemName: layoutMode.systemImage)
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.tactile(0.92))
                    .help(layoutMode.nextHelpText)

                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.tactile(0.92))
                }
                .foregroundStyle(.primary)
                .frame(height: 36)
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
            }
            .fixedSize(horizontal: false, vertical: true)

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

            // Keep Web Doubao & API Assistant mounted in ZStack so switching tabs NEVER destroys or reloads WKWebView!
            ZStack {
                if hasMountedDoubao || isDoubao {
                    DoubaoWebAssistantView(
                        controller: doubaoController,
                        customPrompt: $doubaoCustomPrompt,
                        useDesktopUA: $doubaoUseDesktopUA,
                        isExpanded: layoutMode == .widescreen,
                        canvasContextProvider: canvasContextProvider,
                        selectionBanner: selectionBanner,
                        onInsertTextToCanvas: onInsertTextToCanvas,
                        onInsertMindMapToCanvas: onInsertMindMapToCanvas,
                        onInsertFormulaToCanvas: onInsertFormulaToCanvas,
                        onOpenFlashcards: { cards in
                            activeFlashcards = cards
                        },
                        onSettingsChanged: onSettingsChanged
                    )
                    .opacity(isDoubao ? 1 : 0)
                    .allowsHitTesting(isDoubao)
                    .zIndex(isDoubao ? 1 : 0)
                }

                VStack(spacing: 0) {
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

                    // Quick Follow-Up Chips when chatting in API Mode
                    if !messages.isEmpty && !isLoading {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                apiQuickChip("总结要点", icon: "list.bullet.rectangle") {
                                    sendPrompt("请用简洁要点总结上面的核心内容，方便贴入画布笔记。", isMindMap: false)
                                }
                                apiQuickChip("转导图", icon: "point.3.connected.trianglepath.dotted") {
                                    sendPrompt("请将上述内容整理为纯 Markdown 思维导图（仅用 # / ## / - 层级）。", isMindMap: true)
                                }
                                apiQuickChip("出闪卡", icon: "rectangle.on.rectangle.angled") {
                                    sendPrompt("请根据上述内容生成 5 张复习抽背闪卡，严格按 Q: 问题 换行 A: 答案 格式输出。", isMindMap: false)
                                }
                                apiQuickChip("通俗举例", icon: "lightbulb") {
                                    sendPrompt("请用一个通俗易懂的例子再解释一遍关键概念。", isMindMap: false)
                                }
                                if let lastUser = messages.last(where: { $0.isUser }) {
                                    apiQuickChip("重新生成", icon: "arrow.clockwise") {
                                        let wasMindMap = (messages.last?.isUser == false) ? (messages.last?.canImportAsMindMap ?? false) : false
                                        if messages.last?.isUser == false {
                                            messages.removeLast()
                                        }
                                        sendPrompt(lastUser.content, isMindMap: wasMindMap, appendUserBubble: false)
                                    }
                                }
                            }
                            .padding(.horizontal, 14)
                        }
                        .frame(height: 30)
                        .padding(.bottom, 4)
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
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.045))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(
                                colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08),
                                lineWidth: 0.75
                            )
                    )
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                }
                .opacity(isDoubao ? 0 : 1)
                .allowsHitTesting(!isDoubao)
                .zIndex(isDoubao ? 0 : 1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: panelWidth, height: panelHeight)
        .liquidGlassCard(cornerRadius: 28, interactive: false)
        .offset(x: panelOffset.width, y: panelOffset.height)
        .transaction { txn in
            if isDraggingPanel { txn.animation = nil }
        }
        .onAppear {
            if aiMode == .doubaoWeb {
                hasMountedDoubao = true
            }
            panelOffset = defaultOffsetForCurrentMode
        }
        .onChange(of: containerSize) { _, _ in
            finishPanelDrag()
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
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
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
                                            Label("生成导图", systemImage: "point.3.connected.trianglepath.dotted")
                                                .font(.caption2.weight(.medium))
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)

                                        if let onInsertFormulaToCanvas,
                                           let extractedFormula = AIFormulaExtractor.extract(from: msg.content) {
                                            Button {
                                                onInsertFormulaToCanvas(extractedFormula)
                                            } label: {
                                                Label("公式卡片", systemImage: "function")
                                                    .font(.caption2.weight(.medium))
                                            }
                                            .buttonStyle(.bordered)
                                            .controlSize(.mini)
                                        }

                                        let parsedCards = LearnFlashcard.parse(from: msg.content)
                                        if !parsedCards.isEmpty {
                                            Button {
                                                activeFlashcards = parsedCards
                                            } label: {
                                                Label("闪卡(\(parsedCards.count))", systemImage: "rectangle.on.rectangle.angled")
                                                    .font(.caption2.weight(.medium))
                                            }
                                            .buttonStyle(.borderedProminent)
                                            .controlSize(.mini)
                                        }

                                        Button {
                                            UIPasteboard.general.string = msg.content
                                            copiedMessageId = msg.id
                                            Task { @MainActor in
                                                try? await Task.sleep(nanoseconds: 1_500_000_000)
                                                if copiedMessageId == msg.id { copiedMessageId = nil }
                                            }
                                        } label: {
                                            Label(copiedMessageId == msg.id ? "已复制" : "复制", systemImage: copiedMessageId == msg.id ? "checkmark" : "doc.on.doc")
                                                .font(.caption2.weight(.medium))
                                        }
                                        .buttonStyle(.bordered)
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

    private func apiQuickChip(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(.primary.opacity(0.85))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.065), in: Capsule())
        }
        .buttonStyle(.liquidGlassPress)
    }

    private func sendPrompt(_ prompt: String, isMindMap: Bool, appendUserBubble: Bool = true) {
        guard !isLoading else { return }
        errorMessage = nil
        if appendUserBubble {
            messages.append(AIMessage(isUser: true, content: prompt))
        }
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
