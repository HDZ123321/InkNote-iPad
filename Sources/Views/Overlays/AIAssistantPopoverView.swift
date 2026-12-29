import SwiftUI
import UIKit

struct AIAssistantPopoverView: View {
    let settings: AppSettings
    @Binding var aiMode: AIAssistantMode
    @Binding var doubaoCustomPrompt: String
    @Binding var doubaoUseDesktopUA: Bool
    var containerSize: CGSize = CGSize(width: 1194, height: 834)
    var isPanelVisible: Bool = true
    var externalLayoutMode: Binding<AIPanelLayoutMode>? = nil
    var externalSideDockWidth: Binding<Double>? = nil
    var draftSyncId: UUID? = nil
    var persistedMessages: [AIMessage] = []
    var onMessagesChanged: (([AIMessage]) -> Void)? = nil
    var persistedDoubaoMessages: [AIMessage] = []
    var onDoubaoMessagesChanged: (([AIMessage]) -> Void)? = nil
    @ObservedObject var doubaoController: DoubaoWebController
    let canvasContextProvider: @MainActor () async -> String
    var fullCanvasContextProvider: (@MainActor () async -> String)? = nil
    var canvasSnapshotProvider: (@MainActor () async -> UIImage?)? = nil
    var lassoSnapshotImage: UIImage? = nil
    var lassoSnapshotId: UUID? = nil
    var selectionBanner: String? = nil
    var onClearSelection: (() -> Void)? = nil
    let onInsertTextToCanvas: (String) -> Void
    var onInsertStickyToCanvas: ((String) -> Void)? = nil
    let onInsertMindMapToCanvas: (String) -> Void
    var onInsertFormulaToCanvas: ((String) -> Void)? = nil
    var onInsertTableToCanvas: ((String, [[String]]) -> Void)? = nil
    var onInsertStudyCardToCanvas: ((AIStudyCardPayload) -> Void)? = nil
    var onInsertStudyCardsDeckToCanvas: (([AIStudyCardPayload]) -> Void)? = nil
    let onOpenAISettings: () -> Void
    let onSettingsChanged: () -> Void
    let onClose: () -> Void

    private struct FlashcardDeckPresentation: Identifiable {
        let id = UUID()
        let cards: [LearnFlashcard]
    }

    @Environment(\.colorScheme) private var colorScheme
    @State private var messages: [AIMessage] = []
    @State private var parsedFlashcardsCache: [UUID: [LearnFlashcard]] = [:]
    @State private var extractedFormulaCache: [UUID: String] = [:]
    @State private var extractedFormulaCountCache: [UUID: Int] = [:]
    @State private var extractedTableCache: [UUID: AIMarkdownTableExtractor.ParsedTable] = [:]
    @State private var studyCardsCache: [UUID: [AIStudyCardPayload]] = [:]
    @State private var expandedReasoningIds: Set<UUID> = []
    @State private var inputText: String = ""
    @FocusState private var isInputFocused: Bool
    @State private var isLoading: Bool = false
    @State private var streamingMessageId: UUID? = nil
    @State private var activeRequestTask: Task<Void, Never>? = nil
    @State private var sessionEpoch: Int = 0
    @State private var showDoubaoRawWeb: Bool = false
    @State private var doubaoLiveStatusHint: String? = nil
    @State private var errorNeedsDoubaoWeb: Bool = false
    @State private var isSyncingDoubaoWeb: Bool = false
    @State private var isTogglingDoubaoFeature: Bool = false
    @State private var includeCanvasContext: Bool = true
    @State private var useFullCanvasContext: Bool = false
    @State private var manualAttachedImage: UIImage? = nil
    @State private var manualAttachedImageHint: String? = nil
    @State private var dismissAutoLassoImage: Bool = false
    @State private var isCapturingSnapshot: Bool = false
    @State private var localLayoutMode: AIPanelLayoutMode = .floating
    @State private var localSideDockWidth: Double = 420
    @State private var resizeStartWidth: Double? = nil
    @State private var isResizingDock: Bool = false
    @GestureState private var isResizeGestureActive: Bool = false
    @State private var hasMountedDoubao: Bool = false
    @State private var hasHydratedHistory: Bool = false
    @State private var loadedDraftId: UUID? = nil
    @State private var keyboardHeight: CGFloat = 0
    @State private var lastTurnAttachedImage: (image: UIImage, hint: String)? = nil
    @State private var errorMessage: String?
    @State private var copiedMessageId: UUID? = nil
    @State private var statusToastMessage: String? = nil
    @State private var statusToastTask: Task<Void, Never>? = nil
    @State private var activeFlashcardDeck: FlashcardDeckPresentation? = nil
    @State private var panelOffset: CGSize = CGSize(width: 0, height: 64)
    @State private var dragStartOffset: CGSize? = nil
    @State private var isDraggingPanel: Bool = false
    @GestureState private var isDragGestureActive: Bool = false
    @State private var isPinnedToBottom: Bool = true
    @State private var lastAutoScrollTime: CFTimeInterval = 0

    private var activeLayoutMode: AIPanelLayoutMode {
        externalLayoutMode?.wrappedValue ?? localLayoutMode
    }

    private func setLayoutMode(_ mode: AIPanelLayoutMode) {
        if let binding = externalLayoutMode {
            binding.wrappedValue = mode
        } else {
            localLayoutMode = mode
        }
    }

    private var activeSideDockWidth: Double {
        externalSideDockWidth?.wrappedValue ?? localSideDockWidth
    }

    private func setSideDockWidth(_ width: Double) {
        let minW: Double = 330
        let maxW: Double = max(360, min(680, Double(containerSize.width) * 0.56))
        let clamped = min(max(width, minW), maxW)
        if let binding = externalSideDockWidth {
            binding.wrappedValue = clamped
        } else {
            localSideDockWidth = clamped
        }
    }

    private var effectiveAttachedImage: (image: UIImage, hint: String, isManual: Bool)? {
        if let manual = manualAttachedImage {
            return (manual, manualAttachedImageHint ?? "当前画布视野截图", true)
        }
        if !dismissAutoLassoImage,
           let lassoImg = lassoSnapshotImage {
            return (lassoImg, "套索选区高清原图", false)
        }
        return nil
    }

    private var primaryActions: [AIQuickAction] {
        [AIQuickAction.translate, .explainConcept, .summarize, .solveProblem]
            .filter { !settings.aiDisabledActions.contains($0.rawValue) }
    }
    private var studyActions: [AIQuickAction] {
        [AIQuickAction.dictation, .quiz, .flashcards, .mindMap, .makeTable, .extractFormulas]
            .filter { !settings.aiDisabledActions.contains($0.rawValue) }
    }

    private var resolvedPanelSize: CGSize {
        let effectiveContainerH = max(280, containerSize.height - keyboardHeight)
        let maxW = max(280, containerSize.width - 24)
        let maxH = max(260, effectiveContainerH - 28)
        let isRawWeb = isShowingRawDoubaoWeb
        switch activeLayoutMode {
        case .floating:
            if isRawWeb {
                let targetW = max(320, min(512, containerSize.width * 0.45))
                let targetH = max(300, min(effectiveContainerH - 86, 736))
                return CGSize(width: min(maxW, targetW), height: min(maxH, targetH))
            } else {
                let targetW = max(336, min(484, containerSize.width * 0.42))
                let targetH = max(300, min(effectiveContainerH - 82, 712))
                return CGSize(width: min(maxW, targetW), height: min(maxH, targetH))
            }
        case .sideDock:
            let preferredW = CGFloat(activeSideDockWidth)
            let targetW = max(330, min(min(680, containerSize.width * 0.56), preferredW))
            return CGSize(width: min(maxW, targetW), height: maxH)
        case .widescreen:
            let targetW = max(380, min(isRawWeb ? 940 : 680, containerSize.width * (isRawWeb ? 0.84 : 0.64)))
            return CGSize(width: min(maxW, targetW), height: maxH)
        }
    }

    private var dragBounds: (minX: CGFloat, maxX: CGFloat, minY: CGFloat, maxY: CGFloat) {
        let size = resolvedPanelSize
        let effectiveContainerH = max(280, containerSize.height - keyboardHeight)
        let leftRoom = max(12, containerSize.width - size.width - 28)
        let bottomRoom = max(0, effectiveContainerH - size.height - 28)
        return (-leftRoom, 8, 0, bottomRoom)
    }

    private var defaultOffsetForCurrentMode: CGSize {
        switch activeLayoutMode {
        case .floating:
            let b = dragBounds
            return CGSize(width: 0, height: min(64, b.maxY))
        case .sideDock, .widescreen:
            return .zero
        }
    }

    private var panelDragGesture: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($isDragGestureActive) { _, state, _ in
                state = true
            }
            .onChanged { value in
                guard activeLayoutMode == .floating else { return }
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
        if activeLayoutMode != .floating {
            if panelOffset != .zero {
                withAnimation(InkMotion.drawer) { panelOffset = .zero }
            }
            return
        }
        let b = dragBounds
        let cx = min(max(panelOffset.width, b.minX), b.maxX)
        let cy = min(max(panelOffset.height, b.minY), b.maxY)
        if cx != panelOffset.width || cy != panelOffset.height {
            withAnimation(InkMotion.momentumSnap) {
                panelOffset = CGSize(width: cx, height: cy)
            }
        }
    }

    private var isDoubaoMode: Bool {
        aiMode == .doubaoWeb
    }

    private var isShowingRawDoubaoWeb: Bool {
        isDoubaoMode && showDoubaoRawWeb
    }

    private var isDoubaoNativeMode: Bool {
        isDoubaoMode && !showDoubaoRawWeb
    }

    private var activeMessages: [AIMessage] {
        isDoubaoMode ? doubaoController.bridgeMessages : messages
    }

    var body: some View {
        let size: CGSize = resolvedPanelSize

        ZStack(alignment: .leading) {
            VStack(spacing: 0) {
                panelHeaderBar
                selectionBannerView
                panelContentLayer
            }
            .frame(width: size.width, height: size.height)
            .liquidGlassCard(cornerRadius: activeLayoutMode == .sideDock ? 24 : 28, interactive: false)

            // Interactive Left-Edge Resize Handle in Side-Dock Split Mode on iPad
            if activeLayoutMode == .sideDock && containerSize.width >= 760 {
                sideDockResizeHandle
            }
        }
        .offset(x: panelOffset.width, y: panelOffset.height)
        .transaction { txn in
            if isDraggingPanel || isResizingDock { txn.animation = nil }
        }
        .onAppear {
            if externalLayoutMode == nil {
                localLayoutMode = settings.aiDefaultLayoutMode
            }
            if externalSideDockWidth == nil {
                localSideDockWidth = settings.aiSideDockWidth
            }
            showDoubaoRawWeb = !settings.doubaoNativeUIMode
            if aiMode == .doubaoWeb {
                hasMountedDoubao = true
            }
            if !hasHydratedHistory {
                loadedDraftId = draftSyncId
                hydrateHistory(from: persistedMessages)
                hydrateDoubaoHistory(from: persistedDoubaoMessages, draftId: draftSyncId)
                hasHydratedHistory = true
            }
            panelOffset = defaultOffsetForCurrentMode
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let screenH = UIScreen.main.bounds.height
            let overlap = max(0, screenH - frame.minY)
            let clamped = (overlap > 80) ? min(overlap, containerSize.height * 0.52) : 0
            if abs(keyboardHeight - clamped) > 4 {
                withAnimation(.easeOut(duration: 0.22)) {
                    keyboardHeight = clamped
                    finishPanelDrag()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            if keyboardHeight > 0 {
                withAnimation(.easeOut(duration: 0.22)) {
                    keyboardHeight = 0
                    finishPanelDrag()
                }
            }
        }
        .onChange(of: draftSyncId) { _, newDraftId in
            cancelActiveRequest(persistPartial: false)
            loadedDraftId = newDraftId
            manualAttachedImage = nil
            manualAttachedImageHint = nil
            lastTurnAttachedImage = nil
            dismissAutoLassoImage = false
            errorMessage = nil
            errorNeedsDoubaoWeb = false
            parsedFlashcardsCache.removeAll()
            extractedFormulaCache.removeAll()
            extractedFormulaCountCache.removeAll()
            extractedTableCache.removeAll()
            studyCardsCache.removeAll()
            expandedReasoningIds.removeAll()
            isPinnedToBottom = true
            hydrateHistory(from: persistedMessages)
            hydrateDoubaoHistory(from: persistedDoubaoMessages, draftId: newDraftId)
        }
        .onChange(of: lassoSnapshotImage != nil) { _, hasLassoImg in
            if hasLassoImg {
                dismissAutoLassoImage = false
            }
        }
        .onChange(of: lassoSnapshotId) { _, _ in
            if lassoSnapshotImage != nil {
                dismissAutoLassoImage = false
            }
        }
        .onChange(of: activeLayoutMode) { _, _ in
            withAnimation(InkMotion.drawer) {
                panelOffset = defaultOffsetForCurrentMode
            }
        }
        .onChange(of: containerSize) { _, _ in
            finishPanelDrag()
        }
        .onChange(of: isPanelVisible) { _, visible in
            if !visible {
                isInputFocused = false
                clearStatusToast()
            } else if isDoubaoMode {
                doubaoController.refreshBackendStatus()
            }
        }
        .onChange(of: settings.doubaoNativeUIMode) { _, useNative in
            withAnimation(InkMotion.drawer) {
                showDoubaoRawWeb = !useNative
                finishPanelDrag()
            }
        }
        .onDisappear {
            cancelActiveRequest(persistPartial: false)
            clearStatusToast()
        }
        .onChange(of: isDragGestureActive) { _, active in
            if !active && isDraggingPanel {
                finishPanelDrag()
            }
        }
        .onChange(of: isResizeGestureActive) { _, active in
            if !active && isResizingDock {
                resizeStartWidth = nil
                isResizingDock = false
                onSettingsChanged()
            }
        }
        .sheet(item: $activeFlashcardDeck) { deck in
            LearnFlashcardsView(cards: deck.cards)
        }
    }

    private var sideDockResizeHandle: some View {
        ZStack {
            Color.clear
                .frame(width: 20, height: 110)
            Capsule()
                .fill(isResizingDock ? Color.accentColor : Color.primary.opacity(0.24))
                .frame(width: isResizingDock ? 5 : 4, height: isResizingDock ? 56 : 42)
        }
        .contentShape(Rectangle())
        .offset(x: -7)
        .gesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .updating($isResizeGestureActive) { _, state, _ in
                    state = true
                }
                .onChanged { val in
                    if resizeStartWidth == nil {
                        resizeStartWidth = activeSideDockWidth
                        isResizingDock = true
                    }
                    if let startW = resizeStartWidth {
                        // Panel is anchored on the right, so dragging left (negative width) increases panel width.
                        setSideDockWidth(startW - Double(val.translation.width))
                    }
                }
                .onEnded { _ in
                    resizeStartWidth = nil
                    isResizingDock = false
                    onSettingsChanged()
                }
        )
        .help("左右拖动调节分屏宽度")
    }

    private var panelHeaderBar: some View {
        VStack(spacing: 2) {
            panelDragGrip
            panelHeaderToolbar
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var panelDragGrip: some View {
        let gripOpacity: Double = isDraggingPanel ? 0.38 : 0.18
        return ZStack {
            Color.clear
            Capsule()
                .fill(Color.primary.opacity(gripOpacity))
                .frame(width: 44, height: 4)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 14)
        .contentShape(Rectangle())
        .gesture(panelDragGesture)
        .onTapGesture(count: 2) {
            withAnimation(InkMotion.drawer) {
                setLayoutMode(activeLayoutMode.next)
                panelOffset = defaultOffsetForCurrentMode
                onSettingsChanged()
            }
        }
    }

    private var panelHeaderToolbar: some View {
        HStack(spacing: 8) {
            if !isShowingRawDoubaoWeb {
                clearConversationButton
            }

            modeSwitcherTabs

            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .contentShape(Rectangle())
                .gesture(panelDragGesture)

            openAISettingsButton

            if !isShowingRawDoubaoWeb {
                headerContextScopeButton
            }

            layoutModeToggleButton
            closePanelButton
        }
        .foregroundStyle(.primary)
        .frame(height: 36)
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }

    private var clearConversationButton: some View {
        Button {
            cancelActiveRequest()
            errorMessage = nil
            errorNeedsDoubaoWeb = false
            if isDoubaoMode {
                doubaoController.startFreshWebSession()
                onDoubaoMessagesChanged?([])
                showStatusToast("已开启新的豆包对话")
            } else {
                messages.removeAll()
                parsedFlashcardsCache.removeAll()
                extractedFormulaCache.removeAll()
                extractedFormulaCountCache.removeAll()
                extractedTableCache.removeAll()
                studyCardsCache.removeAll()
                expandedReasoningIds.removeAll()
                onMessagesChanged?([])
                showStatusToast("已清空当前草稿对话")
            }
        } label: {
            Image(systemName: isDoubaoMode ? "square.and.pencil" : "clock.arrow.circlepath")
                .font(.subheadline.weight(.medium))
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(0.06), in: Circle())
        }
        .buttonStyle(.liquidGlassPress)
        .help(isDoubaoMode ? "开启新的豆包对话" : "清空当前对话")
    }

    private var modeSwitcherTabs: some View {
        LiquidGlassTravellingTabs(
            items: AIAssistantMode.allCases,
            selection: $aiMode,
            title: \.rawValue,
            compact: true,
            embeddedInGlass: true
        )
        .fixedSize(horizontal: true, vertical: true)
        .onChange(of: aiMode) { _, newMode in
            cancelActiveRequest()
            errorMessage = nil
            errorNeedsDoubaoWeb = false
            if newMode == .doubaoWeb {
                hasMountedDoubao = true
                showDoubaoRawWeb = !settings.doubaoNativeUIMode
                clearStatusToast()
                doubaoController.refreshBackendStatus()
            }
            withAnimation(InkMotion.drawer) {
                finishPanelDrag()
            }
            onSettingsChanged()
        }
    }

    private var openAISettingsButton: some View {
        Button(action: onOpenAISettings) {
            Image(systemName: "ellipsis")
                .font(.subheadline.weight(.semibold))
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(0.06), in: Circle())
        }
        .buttonStyle(.liquidGlassPress)
        .help("AI 接口与豆包提示词设置")
    }

    private var headerContextScopeButton: some View {
        let iconName: String
        if !includeCanvasContext {
            iconName = "graduationcap"
        } else if useFullCanvasContext {
            iconName = "doc.richtext"
        } else if effectiveAttachedImage != nil {
            iconName = "camera.viewfinder"
        } else if selectionBanner != nil {
            iconName = "lasso"
        } else {
            iconName = "scope"
        }
        let iconColor: Color = includeCanvasContext
            ? (useFullCanvasContext ? Color.accentColor : Color.indigo)
            : Color.secondary
        let bgColor: Color = includeCanvasContext
            ? (useFullCanvasContext ? Color.accentColor.opacity(0.14) : Color.indigo.opacity(0.14))
            : Color.primary.opacity(0.06)
        let material: LiquidGlassMaterialMode = includeCanvasContext ? .tinted : .clear
        let helpText: String = includeCanvasContext
            ? "当前：\(activeContextModeLabel)（点击切换）"
            : "已关闭画布上下文（点击开启）"

        return Button {
            if !includeCanvasContext {
                includeCanvasContext = true
                useFullCanvasContext = false
                showStatusToast("已开启：\(activeContextModeLabel)")
            } else if !useFullCanvasContext && fullCanvasContextProvider != nil {
                useFullCanvasContext = true
                showStatusToast("已切换：\(activeContextModeLabel)")
            } else {
                includeCanvasContext = false
                useFullCanvasContext = false
                showStatusToast("已关闭画布上下文")
            }
        } label: {
            Image(systemName: iconName)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(iconColor)
                .frame(width: 28, height: 28)
                .background(bgColor, in: Circle())
        }
        .buttonStyle(.liquidGlassPress(material: material))
        .help(helpText)
    }

    private var layoutModeToggleButton: some View {
        Button {
            withAnimation(InkMotion.drawer) {
                let next = activeLayoutMode.next
                setLayoutMode(next)
                panelOffset = defaultOffsetForCurrentMode
                onSettingsChanged()
                showStatusToast("已切换布局：\(next.rawValue)")
            }
        } label: {
            Image(systemName: activeLayoutMode.systemImage)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(activeLayoutMode == .sideDock ? Color.accentColor : Color.primary)
                .frame(width: 28, height: 28)
                .background(
                    (activeLayoutMode == .sideDock ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06)),
                    in: Circle()
                )
        }
        .buttonStyle(.liquidGlassPress)
        .help(activeLayoutMode.nextHelpText)
    }

    private var closePanelButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(.subheadline.weight(.semibold))
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(0.06), in: Circle())
        }
        .buttonStyle(.liquidGlassPress)
    }

    @ViewBuilder
    private var selectionBannerView: some View {
        // Image lasso previews are rendered inside each mode's dedicated action bar (never duplicated twice!)
        if lassoSnapshotImage == nil || dismissAutoLassoImage,
           let selectionText = selectionBanner, !selectionText.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "lasso")
                    .font(.caption.bold())
                    .foregroundStyle(Color.indigo)
                Text("已引用选区：\(selectionText)")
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
            .padding(.vertical, 7)
            .background(Color.indigo.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 14)
            .padding(.bottom, 6)
        }
    }

    private var panelContentLayer: some View {
        ZStack {
            doubaoLayerView
            apiModeBodyView
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var doubaoLayerView: some View {
        if hasMountedDoubao || isDoubaoMode {
            DoubaoWebAssistantView(
                controller: doubaoController,
                customPrompt: $doubaoCustomPrompt,
                useDesktopUA: $doubaoUseDesktopUA,
                isExpanded: activeLayoutMode == .widescreen,
                isActive: isPanelVisible && isDoubaoMode,
                headlessBackendOnly: !isShowingRawDoubaoWeb,
                canvasContextProvider: canvasContextProvider,
                fullCanvasContextProvider: fullCanvasContextProvider,
                canvasSnapshotProvider: canvasSnapshotProvider,
                lassoSnapshotImage: dismissAutoLassoImage ? nil : lassoSnapshotImage,
                selectionBanner: selectionBanner,
                onClearLassoSelection: {
                    if let onClearSelection {
                        onClearSelection()
                    } else {
                        withAnimation(.snappy) { dismissAutoLassoImage = true }
                    }
                },
                onSwitchToNativeUI: {
                    switchToDoubaoNativeUI()
                },
                onInsertTextToCanvas: onInsertTextToCanvas,
                onInsertStickyToCanvas: onInsertStickyToCanvas,
                onInsertMindMapToCanvas: onInsertMindMapToCanvas,
                onInsertFormulaToCanvas: onInsertFormulaToCanvas,
                onInsertTableToCanvas: onInsertTableToCanvas,
                onOpenFlashcards: { cards in
                    guard !cards.isEmpty else { return }
                    activeFlashcardDeck = FlashcardDeckPresentation(cards: cards)
                },
                onSettingsChanged: onSettingsChanged
            )
            // Keep alpha=0.005 when acting as live headless web backend so WebKit never suspends layout/rAF/getBoundingClientRect
            .opacity(isShowingRawDoubaoWeb ? 1 : (isDoubaoMode ? 0.005 : 0))
            .allowsHitTesting(isShowingRawDoubaoWeb)
            .accessibilityHidden(!isShowingRawDoubaoWeb)
            .zIndex(isShowingRawDoubaoWeb ? 2 : 0)
        }
    }

    private var apiModeBodyView: some View {
        VStack(spacing: 0) {
            if isDoubaoNativeMode {
                doubaoBackendBridgeBar
            }
            apiMessagesStageView
            apiErrorBannerView
            apiFollowUpChipsView
            apiBottomInputSection
        }
        .opacity(isShowingRawDoubaoWeb ? 0 : 1)
        .allowsHitTesting(!isShowingRawDoubaoWeb)
        .zIndex(isShowingRawDoubaoWeb ? 0 : 2)
    }

    private var doubaoBackendBridgeBar: some View {
        let status = doubaoController.backendStatus
        let needsIntervention = status.needsWebIntervention
        let dotColor: Color = {
            switch status {
            case .ready: return .green
            case .loading, .idle: return .blue
            case .sending, .generating: return .indigo
            case .loginRequired, .captchaRequired: return .orange
            case .error: return .red
            }
        }()
        let compactStatusText: String = {
            switch status {
            case .ready: return "已就绪"
            case .loading: return "加载中"
            case .idle: return "待连接"
            case .sending: return "发送中"
            case .generating: return "生成中"
            case .loginRequired: return "需扫码登录"
            case .captchaRequired: return "需安全验证"
            case .error: return "连接异常"
            }
        }()

        return Group {
            if needsIntervention {
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(dotColor)
                            .frame(width: 7, height: 7)
                        Text(status.badgeText)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(dotColor)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button {
                            openDoubaoRawWebView()
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "qrcode.viewfinder")
                                    .font(.system(size: 10, weight: .bold))
                                Text(status == .loginRequired ? "去扫码登录" : (status == .captchaRequired ? "去验证" : "打开网页"))
                                    .font(.system(size: 10.5, weight: .bold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .background(Color.orange.gradient, in: Capsule())
                        }
                        .buttonStyle(.liquidGlassPress(material: .tinted))
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.orange.opacity(0.09))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.24), lineWidth: 0.7)
                )
            } else {
                // Sleek single-row status & Doubao feature control bar (frees ~30pt vertical space for study cards!)
                HStack(spacing: 5) {
                    HStack(spacing: 4) {
                        switch status {
                        case .loading, .sending, .generating:
                            ProgressView()
                                .controlSize(.mini)
                                .tint(dotColor)
                        default:
                            Circle()
                                .fill(dotColor)
                                .frame(width: 6.5, height: 6.5)
                        }
                        Text(compactStatusText)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.trailing, 2)

                    doubaoFeatureToggleChip(
                        feature: .deepThink,
                        icon: "brain.head.profile",
                        isOn: doubaoController.isDeepThinkEnabled,
                        tint: .indigo
                    )
                    doubaoFeatureToggleChip(
                        feature: .webSearch,
                        icon: "globe",
                        isOn: doubaoController.isWebSearchEnabled,
                        tint: .teal
                    )

                    Spacer(minLength: 2)

                    Button {
                        syncFromDoubaoWebIntoNative(showEmptyToast: true)
                    } label: {
                        HStack(spacing: 2.5) {
                            if isSyncingDoubaoWeb {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 9.5, weight: .bold))
                            }
                            Text("同步")
                                .font(.system(size: 10, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                    .buttonStyle(.liquidGlassPress)
                    .disabled(isSyncingDoubaoWeb || isLoading)
                    .help("从豆包网页同步当前会话记录到原生界面")

                    Button {
                        openDoubaoRawWebView()
                    } label: {
                        HStack(spacing: 2.5) {
                            Image(systemName: "safari")
                                .font(.system(size: 9.5, weight: .bold))
                            Text("网页")
                                .font(.system(size: 10, weight: .bold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(Color.indigo)
                        .padding(.horizontal, 7.5)
                        .frame(height: 22)
                        .background(Color.indigo.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.liquidGlassPress(material: .tinted))
                    .help("展开底层豆包网页（可用于扫码登录、切换模型或核对原文）")
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.7)
                )
            }
        }
        .padding(.horizontal, 13)
        .padding(.bottom, 5)
    }

    private func doubaoFeatureToggleChip(
        feature: DoubaoWebFeature,
        icon: String,
        isOn: Bool,
        tint: Color
    ) -> some View {
        Button {
            guard !isTogglingDoubaoFeature && !isLoading else { return }
            isTogglingDoubaoFeature = true
            Task { @MainActor in
                defer { isTogglingDoubaoFeature = false }
                let res = await doubaoController.toggleDoubaoFeature(feature)
                if res.found {
                    showStatusToast("豆包「\(feature.displayName)」已\(res.active ? "开启" : "关闭")")
                } else {
                    showStatusToast("当前豆包页面未检测到「\(feature.displayName)」按钮，可点右侧「网页」确认")
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .bold))
                Text(feature.displayName)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isOn ? Color.white : Color.primary.opacity(0.75))
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(
                isOn
                ? AnyShapeStyle(tint.gradient)
                : AnyShapeStyle(Color.primary.opacity(0.06)),
                in: Capsule()
            )
        }
        .buttonStyle(.liquidGlassPress(material: isOn ? .tinted : .clear))
        .disabled(isTogglingDoubaoFeature || isLoading)
    }

    private var apiMessagesStageView: some View {
        ZStack(alignment: .bottom) {
            if activeMessages.isEmpty && !isLoading {
                welcomeQuickActionsView
            } else {
                chatScrollView
            }

            if let toast = statusToastMessage {
                Text(toast)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.78), in: Capsule())
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var apiErrorBannerView: some View {
        if let err = errorMessage {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                Spacer()
                if isDoubaoMode {
                    Button(doubaoController.backendStatus == .loginRequired ? "去扫码登录" : "查看网页") {
                        openDoubaoRawWebView()
                    }
                    .font(.caption.bold())
                } else {
                    Button("去设置") {
                        onOpenAISettings()
                    }
                    .font(.caption.bold())
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    @ViewBuilder
    private var apiFollowUpChipsView: some View {
        if !activeMessages.isEmpty && !isLoading {
            VStack(spacing: 4) {
                Divider()
                    .opacity(0.28)
                    .padding(.horizontal, 14)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        apiQuickChip("总结要点", icon: "list.bullet.rectangle") {
                            sendPrompt("请用简洁要点总结上面的核心内容，方便贴入画布笔记。", isMindMap: false)
                        }
                        apiQuickChip("转导图", icon: "point.3.connected.trianglepath.dotted") {
                            sendPrompt("请将上述内容整理为纯 Markdown 思维导图（仅用 # / ## / - 层级）。", isMindMap: true)
                        }
                        if onInsertTableToCanvas != nil {
                            apiQuickChip("转表格", icon: "tablecells") {
                                sendPrompt("请把上述核心内容整理为一个标准 Markdown 对比表格（`| 维度 | ... |`，3–5 列），方便一键生成画布表格。", isMindMap: false)
                            }
                        }
                        apiQuickChip("出闪卡", icon: "rectangle.on.rectangle.angled") {
                            sendPrompt("请根据上述内容生成 5 张复习抽背闪卡，严格按 Q: 问题 换行 A: 答案 格式输出。", isMindMap: false)
                        }
                        apiQuickChip("输出公式", icon: "function") {
                            sendPrompt("请把上面的核心数学/物理/化学公式单独整理出来，使用标准 LaTeX（`$$...$$`，分数用 `\\frac{a}{b}`）逐条列出。", isMindMap: false)
                        }
                        apiQuickChip("通俗举例", icon: "lightbulb") {
                            sendPrompt("请用一个通俗易懂的例子再解释一遍关键概念。", isMindMap: false)
                        }
                        if let lastUser = activeMessages.last(where: { $0.isUser }) {
                            apiQuickChip("重新生成", icon: "arrow.clockwise") {
                                let wasMindMap = (activeMessages.last?.isUser == false) ? (activeMessages.last?.canImportAsMindMap ?? false) : false
                                removeLastActiveMessageIfAssistant()
                                sendPrompt(lastUser.content, isMindMap: wasMindMap, appendUserBubble: false)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                }
                .frame(height: 30)
            }
            .padding(.bottom, 5)
        }
    }

    private var apiBottomInputSection: some View {
        let containerFill: Color = colorScheme == .dark
            ? Color.white.opacity(0.08)
            : Color.black.opacity(0.045)
        let borderStroke: Color = colorScheme == .dark
            ? Color.white.opacity(0.14)
            : Color.black.opacity(0.08)
        let hasAttachment = effectiveAttachedImage != nil

        return VStack(spacing: 8) {
            if let attachment = effectiveAttachedImage {
                VStack(spacing: 6) {
                    HStack(spacing: 8) {
                        Image(uiImage: attachment.image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 44, height: 32)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.indigo.opacity(0.40), lineWidth: 0.9)
                            )

                        VStack(alignment: .leading, spacing: 1) {
                            Text(attachment.hint)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text("点快捷指令或直接输入问题识图")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        Button {
                            withAnimation(.snappy) {
                                if attachment.isManual {
                                    manualAttachedImage = nil
                                    manualAttachedImageHint = nil
                                } else if let onClearSelection {
                                    onClearSelection()
                                } else {
                                    dismissAutoLassoImage = true
                                }
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    if !isLoading {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                imageIntentPill("解题推导", icon: "function", tint: .indigo) {
                                    let q = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
                                    let resolvedPrompt = q.isEmpty
                                        ? "请识别并详细讲解这张画布截图中的核心内容或题目，严格按 `## 题目识别`、`## 思路拆解`、`## 关键步骤`（用 1. 2. 编号）、`## 最终结论`、`## 易错提醒` 分块输出；所有分数必须用 `\\frac{分子}{分母}`、定积分用 `\\int_{下限}^{上限}`、所有变量幂次公式用标准 LaTeX `$...$` 或独立行 `$$...$$` 包裹。"
                                        : q
                                    inputText = ""
                                    sendPrompt(resolvedPrompt, isMindMap: false)
                                }
                                imageIntentPill("批改纠错", icon: "checkmark.seal", tint: .orange) {
                                    inputText = ""
                                    sendPrompt("请仔细核对这张画布截图中的解题过程与手写步骤，逐行批改并指出错因，给出正确的修正推导与最终答案，按 `## 批改结论`、`## 错误定位`、`## 正确推导`、`## 易错提醒` 输出，所有公式使用标准 LaTeX。", isMindMap: false)
                                }
                                imageIntentPill("手写转公式", icon: "textformat.abc", tint: .blue) {
                                    inputText = ""
                                    sendPrompt("请精准识别图片中的所有手写/印刷数学公式与推导过程，转换为干净、无错漏的标准 LaTeX（每条核心公式独立一行 `$$...$$`），并附简明符号说明。", isMindMap: false)
                                }
                                imageIntentPill("表格/导图", icon: "point.3.connected.trianglepath.dotted", tint: .teal) {
                                    inputText = ""
                                    sendPrompt("请提炼这张画布截图的核心知识点，先输出标准 Markdown 思维导图层级（`# 主题` / `## 分支` / `- 要点`），如适合对比请附一张精炼的 Markdown 对比表格。", isMindMap: true)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.indigo.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.indigo.opacity(0.20), lineWidth: 0.75)
                )
            }

            TextField(
                hasAttachment
                    ? (isDoubaoMode ? "输入想问的问题，或直接点「发送」传图给豆包（⌘↵）" : "输入想问的问题，或直接点「发送」识图（⌘↵）")
                    : (isDoubaoMode ? "发消息给豆包网页引擎（⌘↵ 发送）" : "想知道什么，尽管问（⌘↵ 发送）"),
                text: $inputText,
                axis: .vertical
            )
            .font(.subheadline)
            .lineLimit(1...4)
            .focused($isInputFocused)
            .padding(.horizontal, 4)

            apiInputControlsRow
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(containerFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(borderStroke, lineWidth: 0.75)
        )
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .fixedSize(horizontal: false, vertical: true)
        .layoutPriority(2)
    }

    private var apiInputControlsRow: some View {
        HStack(spacing: 8) {
            // Left context/snapshot chips sit inside a horizontal ScrollView so they can NEVER
            // push or clip the trailing Send button off-screen on narrow iPad widths!
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    apiIncludeContextButton

                    if includeCanvasContext && fullCanvasContextProvider != nil {
                        apiContextScopeToggleButton
                    }

                    if canvasSnapshotProvider != nil {
                        apiAttachSnapshotButton
                    }

                    if effectiveAttachedImage == nil, let cached = lastTurnAttachedImage {
                        Button {
                            withAnimation(.snappy) {
                                manualAttachedImage = cached.image
                                manualAttachedImageHint = cached.hint
                            }
                            showStatusToast("已重新附回上一轮截图")
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.uturn.backward.circle")
                                    .font(.system(size: 10, weight: .bold))
                                Text("复用上图")
                                    .font(.caption2.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(.indigo)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.indigo.opacity(0.11), in: Capsule())
                            .fixedSize()
                        }
                        .buttonStyle(.liquidGlassPress)
                        .disabled(isLoading)
                    }
                }
                .padding(.vertical, 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            apiSendOrStopButton
                .fixedSize(horizontal: true, vertical: true)
                .layoutPriority(10)
        }
        .frame(minHeight: 34)
    }

    private var apiAttachSnapshotButton: some View {
        let hasAttachment = effectiveAttachedImage != nil
        return Button {
            captureViewportSnapshotForAPI()
        } label: {
            HStack(spacing: 4) {
                if isCapturingSnapshot {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 10.5, weight: .bold))
                }
                Text(hasAttachment ? "重拍" : "拍视野")
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(hasAttachment ? Color.pink : Color.primary.opacity(0.8))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                hasAttachment ? Color.pink.opacity(0.13) : Color.primary.opacity(0.06),
                in: Capsule()
            )
            .fixedSize()
        }
        .buttonStyle(.liquidGlassPress(material: hasAttachment ? .tinted : .clear))
        .disabled(isCapturingSnapshot || isLoading)
        .help("截取当前画布视野图片，发送给多模态 AI 识图解题")
    }

    private var apiIncludeContextButton: some View {
        let iconName: String = includeCanvasContext ? "checkmark.circle.fill" : "plus.circle"
        let labelText: String = includeCanvasContext ? "已附带" : "附带画布"
        let tintColor: Color = includeCanvasContext ? Color.accentColor : Color.secondary
        let bgColor: Color = includeCanvasContext
            ? Color.accentColor.opacity(0.11)
            : Color.primary.opacity(0.05)
        let material: LiquidGlassMaterialMode = includeCanvasContext ? .tinted : .clear

        return Button {
            includeCanvasContext.toggle()
            showStatusToast(includeCanvasContext ? "已开启：\(activeContextModeLabel)" : "已关闭画布上下文")
        } label: {
            HStack(spacing: 4) {
                Image(systemName: iconName)
                    .font(.system(size: 10.5, weight: .bold))
                Text(labelText)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(tintColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(bgColor, in: Capsule())
            .fixedSize()
        }
        .buttonStyle(.liquidGlassPress(material: material))
    }

    private var apiContextScopeToggleButton: some View {
        let hasImg = effectiveAttachedImage != nil
        let iconName: String = useFullCanvasContext
            ? "doc.richtext"
            : (hasImg ? "camera.viewfinder" : (selectionBanner != nil ? "lasso" : "scope"))
        let labelText: String = useFullCanvasContext
            ? "全文"
            : (hasImg ? "选区图" : (selectionBanner != nil ? "套索" : "焦点"))
        let tintColor: Color = useFullCanvasContext ? Color.accentColor : Color.indigo
        let bgColor: Color = tintColor.opacity(0.12)
        let borderColor: Color = tintColor.opacity(0.24)

        return Button {
            useFullCanvasContext.toggle()
            showStatusToast("已切换：\(activeContextModeLabel)")
        } label: {
            HStack(spacing: 4) {
                Image(systemName: iconName)
                    .font(.system(size: 10, weight: .bold))
                Text(labelText)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(tintColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(bgColor, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(borderColor, lineWidth: 0.7)
            )
            .fixedSize()
        }
        .buttonStyle(.liquidGlassPress(material: .tinted))
        .help("点击切换「画布全文上下文」与「当前焦点/选区图上下文」")
    }

    private var apiSendOrStopButton: some View {
        Group {
            if isLoading {
                Button {
                    stopActiveGenerationKeepingPartial()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text("停止")
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .frame(height: 32)
                    .background(Capsule().fill(Color.red.gradient))
                }
                .buttonStyle(.liquidGlassPress(material: .tinted))
                .help("停止生成")
            } else {
                let trimmed: String = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
                let canSendWithImageOnly = effectiveAttachedImage != nil
                let isDisabled: Bool = trimmed.isEmpty && !canSendWithImageOnly
                let allowShortcut: Bool = isPanelVisible && !isShowingRawDoubaoWeb && !isDisabled

                Button {
                    let q = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
                    let resolvedPrompt = q.isEmpty
                        ? "请识别并详细讲解这张画布截图中的核心内容或题目，严格按 `## 题目识别`、`## 思路拆解`、`## 关键步骤`（用 1. 2. 编号）、`## 最终结论`、`## 易错提醒` 分块输出；所有分数必须用 `\\frac{分子}{分母}`、定积分用 `\\int_{下限}^{上限}`、所有变量幂次公式用标准 LaTeX `$...$` 或独立行 `$$...$$` 包裹。"
                        : q
                    inputText = ""
                    sendPrompt(resolvedPrompt, isMindMap: false)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 11.5, weight: .bold))
                        Text("发送")
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(
                        Capsule().fill(
                            isDisabled
                            ? AnyShapeStyle(Color.gray.opacity(0.36))
                            : AnyShapeStyle(Color.accentColor.gradient)
                        )
                    )
                }
                .buttonStyle(.liquidGlassPress(material: .tinted))
                .keyboardShortcut(allowShortcut ? KeyEquivalent.return : KeyEquivalent("\u{0}"), modifiers: allowShortcut ? .command : [])
                .disabled(isDisabled)
                .help(canSendWithImageOnly && trimmed.isEmpty ? "直接发送套索原图给 AI 识图讲解" : "发送提问（⌘↵）")
            }
        }
    }

    private var welcomeQuickActionsView: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: 14) {
                Image(systemName: "sparkle")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color(hex: "#5856D6"), Color(hex: "#007AFF")],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .padding(.top, 8)

                Text(isDoubaoMode ? "豆包引擎 · InkNote 原生助手" : "想让 InkNote AI 做点什么？")
                    .font(.headline)

                if isDoubaoMode && (doubaoController.backendStatus == .loginRequired || doubaoController.backendStatus == .captchaRequired) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "qrcode.viewfinder")
                                .font(.subheadline.bold())
                                .foregroundStyle(.orange)
                            Text(doubaoController.backendStatus == .captchaRequired ? "需完成豆包安全验证" : "请先登录豆包网页版")
                                .font(.subheadline.weight(.bold))
                            Spacer()
                        }
                        Text("登录态会自动保存在本机，扫码完成后点左上角「返回原生对话」即可直接聊天、识图解题与一键贴回画布。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button {
                            openDoubaoRawWebView()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "safari.fill")
                                    .font(.caption.bold())
                                Text(doubaoController.backendStatus == .captchaRequired ? "打开豆包网页完成验证" : "打开豆包网页扫码登录")
                                    .font(.caption.weight(.bold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(Color.orange.gradient, in: Capsule())
                        }
                        .buttonStyle(.liquidGlassPress(material: .tinted))
                    }
                    .padding(12)
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.orange.opacity(0.25), lineWidth: 0.8)
                    )
                }

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 9) {
                    ForEach(primaryActions) { action in
                        quickActionButton(action)
                    }
                }

                Text("画布学习工具")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 9) {
                    ForEach(studyActions) { action in
                        quickActionButton(action)
                    }
                }

                if isDoubaoMode {
                    Button {
                        openDoubaoRawWebView()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "globe")
                            Text("后端：豆包网页版（免 Key · 流式回传）· 打开网页切换深度思考")
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(Color.indigo)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                } else {
                    Button(action: onOpenAISettings) {
                        HStack(spacing: 6) {
                            Image(systemName: "graduationcap.fill")
                            Text(settings.aiAPIKey.isEmpty ? "配置你的 AI 接口（支持 OpenAI / DeepSeek / Gemini）" : "当前模型：\(settings.aiModel)\(settings.aiStreamingEnabled ? " · 流式" : "")")
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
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
                    .foregroundStyle(action.isStudyTool ? Color.indigo : .secondary)
                    .frame(width: 20)
                Text(action.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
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
        .buttonStyle(.liquidGlassPress(cornerRadius: 14, material: .tinted))
    }

    private var chatScrollView: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(activeMessages) { msg in
                            messageBubbleRow(msg)
                        }

                        if isLoading && streamingMessageId == nil {
                            chatLoadingIndicatorView
                        }

                        Color.clear
                            .frame(height: 1)
                            .id("chat-bottom-anchor")
                    }
                    .padding(.horizontal, 13)
                    .padding(.top, 10)
                    .padding(.bottom, 16)
                }
                .modifier(StreamScrollPinModifier(isPinnedToBottom: $isPinnedToBottom))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onChange(of: activeMessages.count) { _, _ in
                    isPinnedToBottom = true
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
                    }
                }
                .onChange(of: activeMessages.last?.content.count ?? 0) { _, _ in
                    scrollToBottomIfPinned(proxy: proxy)
                }
                .onChange(of: activeMessages.last?.reasoningSummary?.count ?? 0) { _, _ in
                    scrollToBottomIfPinned(proxy: proxy)
                }

                if !isPinnedToBottom && activeMessages.count >= 2 {
                    Button {
                        isPinnedToBottom = true
                        withAnimation(.easeOut(duration: 0.22)) {
                            proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
                        }
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.primary)
                            .frame(width: 30, height: 30)
                            .liquidGlassPill(interactive: true)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 14)
                    .padding(.bottom, 10)
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                    .help("回到底部最新回复")
                }
            }
        }
    }

    private func scrollToBottomIfPinned(proxy: ScrollViewProxy) {
        guard isLoading && isPinnedToBottom else { return }
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastAutoScrollTime >= 0.12 else { return }
        lastAutoScrollTime = now
        proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
    }

    private var chatLoadingIndicatorView: some View {
        let statusText: String
        if isDoubaoMode, let liveHint = doubaoLiveStatusHint, !liveHint.isEmpty {
            statusText = liveHint
        } else {
            statusText = includeCanvasContext
                ? (useFullCanvasContext ? "正在读取画布全文并思考..." : "正在读取当前焦点/套索并思考...")
                : "正在思考..."
        }

        return HStack(spacing: 8) {
            ProgressView()
                .scaleEffect(0.85)
            Text(statusText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
        .id("loading-indicator")
    }

    private func messageBubbleRow(_ msg: AIMessage) -> some View {
        let isCurrentlyStreaming = (streamingMessageId == msg.id && isLoading)
        let bubbleFill: Color = msg.isUser
            ? Color.accentColor
            : (colorScheme == .dark ? Color.white.opacity(0.08) : Color(uiColor: .secondarySystemBackground))
        let rowAlignment: HorizontalAlignment = msg.isUser ? .trailing : .leading
        let frameAlignment: Alignment = msg.isUser ? .trailing : .leading

        return VStack(alignment: rowAlignment, spacing: 6) {
            if msg.isUser {
                VStack(alignment: .trailing, spacing: 4) {
                    if let imgHint = msg.attachedImageHint, !imgHint.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "photo.fill")
                                .font(.system(size: 10))
                            Text(imgHint)
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.18), in: Capsule())
                    }
                    Text(msg.content)
                        .font(.subheadline)
                        .textSelection(.enabled)
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(bubbleFill)
                )

                if !isLoading {
                    HStack(spacing: 8) {
                        Button {
                            inputText = msg.content
                            isInputFocused = true
                            showStatusToast("已填入输入框，修改后可直接重发")
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "pencil")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text("编辑重发")
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)

                        Button {
                            UIPasteboard.general.string = msg.content
                            showStatusToast("已复制提问")
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text("复制")
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.trailing, 4)
                }
            } else {
                let usesBorderlessCardDeck = !msg.content.isEmpty && AIVisualResponseView.hasStructuredCards(msg.content)

                VStack(alignment: .leading, spacing: 8) {
                    // Collapsible Reasoning Process Pill (for DeepSeek-R1 / QwQ / Doubao Deep Think)
                    if let reasoning = msg.reasoningSummary, !reasoning.isEmpty {
                        let expanded = expandedReasoningIds.contains(msg.id)
                        VStack(alignment: .leading, spacing: 4) {
                            Button {
                                withAnimation(.snappy) {
                                    if expanded {
                                        expandedReasoningIds.remove(msg.id)
                                    } else {
                                        expandedReasoningIds.insert(msg.id)
                                    }
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "brain.head.profile")
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text(
                                        isCurrentlyStreaming && msg.content.isEmpty
                                            ? (isDoubaoMode ? (doubaoLiveStatusHint ?? "豆包正在深度思考...") : "深度思考中...")
                                            : "思考过程（\(reasoning.count)字）"
                                    )
                                        .font(.caption2.weight(.semibold))
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 9.5, weight: .bold))
                                }
                                .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)

                            if expanded {
                                Text(reasoning)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .padding(.top, 2)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    if msg.content.isEmpty && isCurrentlyStreaming {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.mini)
                            Text(
                                isDoubaoMode
                                    ? (msg.reasoningSummary?.isEmpty == false ? "等待豆包输出正式回答..." : (doubaoLiveStatusHint ?? "豆包网页引擎正在思考..."))
                                    : "正在生成回复..."
                            )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        AIVisualResponseView(
                            rawText: msg.content,
                            isStreaming: isCurrentlyStreaming,
                            onInsertFormula: onInsertFormulaToCanvas.map { insertFormula in
                                { formula in
                                    insertFormula(formula)
                                    showStatusToast("已将矢量公式插入为画布公式卡片")
                                }
                            },
                            onInsertTable: onInsertTableToCanvas.map { insertTable in
                                { title, rows in
                                    insertTable(title, rows)
                                    showStatusToast("已将对比表格插入画布")
                                }
                            },
                            onInsertStudyCard: onInsertStudyCardToCanvas.map { insertCard in
                                { card in
                                    insertCard(card)
                                    showStatusToast("已将「\(card.title)」卡片贴入画布")
                                }
                            }
                        )
                    }
                }
                .padding(.horizontal, usesBorderlessCardDeck ? 0 : 13)
                .padding(.vertical, usesBorderlessCardDeck ? 2 : 10)
                .background(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(usesBorderlessCardDeck ? Color.clear : bubbleFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(usesBorderlessCardDeck ? Color.clear : Color.primary.opacity(0.06), lineWidth: 0.7)
                )
            }

            if !msg.isUser && !isCurrentlyStreaming && !msg.content.isEmpty {
                assistantMessageActionsBar(for: msg)
            }
        }
        .frame(maxWidth: .infinity, alignment: frameAlignment)
        .id(msg.id)
    }

    private func assistantMessageActionsBar(for msg: AIMessage) -> some View {
        let parsedCards: [LearnFlashcard] = parsedFlashcardsCache[msg.id] ?? []
        let extractedFormula: String? = extractedFormulaCache[msg.id]
        let formulaCount: Int = extractedFormulaCountCache[msg.id] ?? 1
        let extractedTable: AIMarkdownTableExtractor.ParsedTable? = extractedTableCache[msg.id]
        let studyCards: [AIStudyCardPayload] = studyCardsCache[msg.id] ?? []
        let isCopied: Bool = copiedMessageId == msg.id

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if let onInsertStudyCardsDeckToCanvas, studyCards.count >= 2 {
                    messageActionPill(
                        title: "整套卡片贴画布(\(studyCards.count))",
                        icon: "rectangle.3.group.fill",
                        tint: .accentColor,
                        prominent: true
                    ) {
                        onInsertStudyCardsDeckToCanvas(studyCards)
                        showStatusToast("已将整套 \(studyCards.count) 张彩色学习卡片排布贴入画布")
                    }
                } else if let onInsertStudyCardToCanvas, let singleCard = studyCards.first {
                    messageActionPill(
                        title: "彩色卡片贴画布",
                        icon: "rectangle.stack.badge.plus",
                        tint: .accentColor,
                        prominent: true
                    ) {
                        onInsertStudyCardToCanvas(singleCard)
                        showStatusToast("已将「\(singleCard.title)」卡片贴入画布")
                    }
                }

                if let onInsertTableToCanvas, let table = extractedTable {
                    messageActionPill(
                        title: "转对比表格(\(table.rows.count)行)",
                        icon: "tablecells",
                        tint: .teal,
                        prominent: true
                    ) {
                        onInsertTableToCanvas(table.title, table.rows)
                        showStatusToast("已将 AI 表格转为可编辑画布对比表格")
                    }
                }

                if let onInsertFormulaToCanvas, let formula = extractedFormula {
                    messageActionPill(
                        title: formulaCount > 1 ? "转公式卡片(\(formulaCount))" : "转公式卡片",
                        icon: "function",
                        tint: .indigo,
                        prominent: true
                    ) {
                        onInsertFormulaToCanvas(formula)
                        showStatusToast("已提取数学公式并转为画布公式卡片")
                    }
                }

                messageActionPill(
                    title: "插入画布",
                    icon: "plus.rectangle.on.rectangle",
                    tint: .accentColor,
                    prominent: false
                ) {
                    onInsertTextToCanvas(msg.content)
                    showStatusToast("已插入画布文本框")
                }

                if let onInsertStickyToCanvas {
                    messageActionPill(
                        title: "便利贴",
                        icon: "note.text",
                        tint: .orange,
                        prominent: false
                    ) {
                        onInsertStickyToCanvas(msg.content)
                        showStatusToast("已插入画布便利贴卡片")
                    }
                }

                messageActionPill(
                    title: "转思维导图",
                    icon: "point.3.connected.trianglepath.dotted",
                    tint: .green,
                    prominent: msg.canImportAsMindMap
                ) {
                    onInsertMindMapToCanvas(msg.content)
                    showStatusToast("已按 Markdown 结构转为画布思维导图")
                }

                messageActionPill(
                    title: parsedCards.isEmpty ? "生成闪卡" : "闪卡练习(\(parsedCards.count))",
                    icon: "rectangle.on.rectangle.angled",
                    tint: .purple,
                    prominent: !parsedCards.isEmpty
                ) {
                    if !parsedCards.isEmpty {
                        activeFlashcardDeck = FlashcardDeckPresentation(cards: parsedCards)
                        showStatusToast("已打开 \(parsedCards.count) 张交互复习闪卡")
                    } else {
                        showStatusToast("正在基于本条回复生成复习闪卡...")
                        sendPrompt("请基于上面这条回复整理 5 张复习抽背闪卡，严格按逐组 `Q: 问题` 换行 `A: 简洁答案` 的格式输出。", isMindMap: false)
                    }
                }

                messageActionPill(
                    title: isCopied ? "已复制" : "复制",
                    icon: isCopied ? "checkmark" : "doc.on.doc",
                    tint: .secondary,
                    prominent: false
                ) {
                    UIPasteboard.general.string = msg.content
                    copiedMessageId = msg.id
                    showStatusToast("已复制 AI 回复到剪贴板")
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        if copiedMessageId == msg.id { copiedMessageId = nil }
                    }
                }

                if !isLoading, let retryPrompt = promptPrecedingAssistantMessage(msg.id) {
                    messageActionPill(
                        title: "重试",
                        icon: "arrow.clockwise",
                        tint: .secondary,
                        prominent: false
                    ) {
                        if activeMessages.last?.id == msg.id {
                            removeLastActiveMessageIfAssistant()
                            sendPrompt(retryPrompt, isMindMap: msg.canImportAsMindMap, appendUserBubble: false)
                        } else {
                            sendPrompt(retryPrompt, isMindMap: msg.canImportAsMindMap, appendUserBubble: true)
                        }
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func promptPrecedingAssistantMessage(_ assistantId: UUID) -> String? {
        let list = activeMessages
        guard let idx = list.firstIndex(where: { $0.id == assistantId }), idx > 0 else { return nil }
        for j in stride(from: idx - 1, through: 0, by: -1) {
            if list[j].isUser {
                let txt = list[j].content.trimmingCharacters(in: .whitespacesAndNewlines)
                return txt.isEmpty ? nil : txt
            }
        }
        return nil
    }

    private func messageActionPill(
        title: String,
        icon: String,
        tint: Color,
        prominent: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(prominent ? Color.white : (tint == .secondary ? Color.primary : tint))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                prominent
                ? AnyShapeStyle(tint.gradient)
                : AnyShapeStyle(tint == .secondary ? Color.primary.opacity(0.075) : tint.opacity(0.12)),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        prominent ? Color.clear : (tint == .secondary ? Color.primary.opacity(0.10) : tint.opacity(0.24)),
                        lineWidth: 0.75
                    )
            )
        }
        .buttonStyle(.liquidGlassPress(material: .tinted))
    }

    private var activeContextModeLabel: String {
        if useFullCanvasContext && fullCanvasContextProvider != nil {
            return "画布全文上下文"
        }
        if effectiveAttachedImage != nil {
            return "套索选区高清原图"
        }
        return selectionBanner != nil ? "当前套索上下文" : "当前焦点/套索上下文"
    }

    private func hydrateHistory(from saved: [AIMessage]) {
        messages = saved
        for msg in saved where !msg.isUser && !msg.content.isEmpty {
            indexAssistantArtifacts(for: msg)
        }
    }

    private func hydrateDoubaoHistory(from saved: [AIMessage], draftId: UUID?) {
        let isSwitchingDraft = (draftId != nil && doubaoController.activeBridgeDraftId != draftId)
        if isSwitchingDraft || (doubaoController.bridgeMessages.isEmpty && !saved.isEmpty) {
            doubaoController.bridgeMessages = saved
            doubaoController.activeBridgeDraftId = draftId
            // Isolate Doubao web thread when switching to a brand-new draft with empty history so contexts never cross-pollinate!
            if isSwitchingDraft && saved.isEmpty && doubaoController.webView.window != nil {
                doubaoController.startFreshWebSession()
            }
        } else if doubaoController.activeBridgeDraftId == nil {
            doubaoController.activeBridgeDraftId = draftId
        }
        for msg in doubaoController.bridgeMessages where !msg.isUser && !msg.content.isEmpty {
            indexAssistantArtifacts(for: msg)
        }
    }

    private func indexAssistantArtifacts(for msg: AIMessage) {
        parsedFlashcardsCache[msg.id] = LearnFlashcard.parse(from: msg.content)
        let formulas = AIFormulaExtractor.extractAll(from: msg.content, maxItems: 8)
        if !formulas.isEmpty {
            extractedFormulaCache[msg.id] = formulas.joined(separator: "\n")
            extractedFormulaCountCache[msg.id] = formulas.count
        }
        if let table = AIMarkdownTableExtractor.extract(from: msg.content) {
            extractedTableCache[msg.id] = table
        }
        let cards = AIVisualResponseView.extractStudyCards(from: msg.content)
        if !cards.isEmpty {
            studyCardsCache[msg.id] = cards
        }
    }

    @MainActor
    private func captureViewportSnapshotForAPI() {
        if !isDoubaoMode && !settings.aiVisionEnabled {
            showStatusToast("已在「AI 设置」关闭视觉识图，请先开启或切至网页豆包")
            return
        }
        guard let provider = canvasSnapshotProvider, !isCapturingSnapshot else { return }
        isCapturingSnapshot = true
        Task { @MainActor in
            defer { isCapturingSnapshot = false }
            if let img = await provider() {
                withAnimation(.snappy) {
                    manualAttachedImage = img
                    manualAttachedImageHint = "当前画布视野截图"
                }
                showStatusToast("已截取当前视野，直接输入问题即可识图提问")
            } else {
                showStatusToast("当前画面暂无可截取内容")
            }
        }
    }

    private func clearStatusToast() {
        statusToastTask?.cancel()
        statusToastTask = nil
        statusToastMessage = nil
    }

    private func showStatusToast(_ text: String) {
        statusToastTask?.cancel()
        withAnimation(InkMotion.toast) {
            statusToastMessage = text
        }
        statusToastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard !Task.isCancelled else { return }
            if statusToastMessage == text {
                withAnimation(InkMotion.toast) {
                    statusToastMessage = nil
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
        .buttonStyle(.liquidGlassPress(material: .tinted))
    }

    private func openDoubaoRawWebView() {
        hasMountedDoubao = true
        withAnimation(InkMotion.drawer) {
            showDoubaoRawWeb = true
            finishPanelDrag()
        }
        doubaoController.ensureLoaded(useDesktopUA: doubaoUseDesktopUA, isExpanded: activeLayoutMode == .widescreen)
    }

    private func switchToDoubaoNativeUI() {
        withAnimation(InkMotion.drawer) {
            showDoubaoRawWeb = false
            finishPanelDrag()
        }
        errorMessage = nil
        errorNeedsDoubaoWeb = false
        doubaoController.refreshBackendStatus()
        if doubaoController.bridgeMessages.isEmpty {
            syncFromDoubaoWebIntoNative(showEmptyToast: false)
        }
    }

    private func syncFromDoubaoWebIntoNative(showEmptyToast: Bool) {
        guard !isSyncingDoubaoWeb else { return }
        isSyncingDoubaoWeb = true
        Task { @MainActor in
            defer { isSyncingDoubaoWeb = false }
            let synced = await doubaoController.syncMessagesFromWebPage()
            if !synced.isEmpty {
                doubaoController.bridgeMessages = synced
                onDoubaoMessagesChanged?(synced)
                for msg in synced where !msg.isUser && !msg.content.isEmpty {
                    indexAssistantArtifacts(for: msg)
                }
                showStatusToast("已从豆包网页同步 \(synced.count) 条消息")
            } else if showEmptyToast {
                showStatusToast("当前豆包网页暂无可同步的对话记录")
            }
            doubaoController.refreshBackendStatus()
        }
    }

    private func appendActiveMessage(_ msg: AIMessage, for mode: AIAssistantMode) {
        if mode == .doubaoWeb {
            doubaoController.bridgeMessages.append(msg)
            onDoubaoMessagesChanged?(doubaoController.bridgeMessages)
        } else {
            messages.append(msg)
            onMessagesChanged?(messages)
        }
    }

    private func updateActiveMessage(id: UUID, for mode: AIAssistantMode, _ mutate: (inout AIMessage) -> Void) -> AIMessage? {
        if mode == .doubaoWeb {
            guard let idx = doubaoController.bridgeMessages.firstIndex(where: { $0.id == id }) else { return nil }
            mutate(&doubaoController.bridgeMessages[idx])
            return doubaoController.bridgeMessages[idx]
        } else {
            guard let idx = messages.firstIndex(where: { $0.id == id }) else { return nil }
            mutate(&messages[idx])
            return messages[idx]
        }
    }

    private func removeActiveMessage(id: UUID, for mode: AIAssistantMode) {
        if mode == .doubaoWeb {
            if let idx = doubaoController.bridgeMessages.firstIndex(where: { $0.id == id }) {
                doubaoController.bridgeMessages.remove(at: idx)
            }
        } else {
            if let idx = messages.firstIndex(where: { $0.id == id }) {
                messages.remove(at: idx)
            }
        }
    }

    private func removeLastActiveMessageIfAssistant() {
        if isDoubaoMode {
            if doubaoController.bridgeMessages.last?.isUser == false {
                doubaoController.bridgeMessages.removeLast()
                onDoubaoMessagesChanged?(doubaoController.bridgeMessages)
            }
        } else {
            if messages.last?.isUser == false {
                messages.removeLast()
                onMessagesChanged?(messages)
            }
        }
    }

    private func imageIntentPill(_ title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .bold))
                Text(title)
                    .font(.system(size: 10.5, weight: .bold))
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4.5)
            .background(tint.opacity(0.14), in: Capsule())
            .fixedSize()
        }
        .buttonStyle(.liquidGlassPress(material: .tinted))
    }

    private func cancelActiveRequest(persistPartial: Bool = true) {
        let stalePlaceholderId = streamingMessageId
        let wasDoubao = (aiMode == .doubaoWeb)
        let matchesCurrentDraft = (loadedDraftId == nil || loadedDraftId == draftSyncId)
        sessionEpoch &+= 1
        activeRequestTask?.cancel()
        activeRequestTask = nil
        streamingMessageId = nil
        doubaoLiveStatusHint = nil
        isLoading = false
        if wasDoubao {
            doubaoController.cancelPendingImageInjection()
            Task { @MainActor in
                _ = await doubaoController.stopWebGeneration()
            }
        }
        if let staleId = stalePlaceholderId {
            if let idx = messages.firstIndex(where: { $0.id == staleId }) {
                if messages[idx].content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    messages.remove(at: idx)
                } else if persistPartial && matchesCurrentDraft {
                    onMessagesChanged?(messages)
                }
            }
            if let idx = doubaoController.bridgeMessages.firstIndex(where: { $0.id == staleId }) {
                if doubaoController.bridgeMessages[idx].content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    doubaoController.bridgeMessages.remove(at: idx)
                } else if persistPartial && matchesCurrentDraft {
                    onDoubaoMessagesChanged?(doubaoController.bridgeMessages)
                }
            }
        }
    }

    private func stopActiveGenerationKeepingPartial() {
        let activeId = streamingMessageId
        let currentMode = aiMode
        cancelActiveRequest()
        if currentMode == .doubaoWeb {
            Task { @MainActor in
                _ = await doubaoController.stopWebGeneration()
                doubaoController.refreshBackendStatus()
            }
        }
        if let activeId {
            let list = (currentMode == .doubaoWeb) ? doubaoController.bridgeMessages : messages
            if let idx = list.firstIndex(where: { $0.id == activeId }) {
                let content = list[idx].content.trimmingCharacters(in: .whitespacesAndNewlines)
                if content.isEmpty {
                    removeActiveMessage(id: activeId, for: currentMode)
                } else {
                    indexAssistantArtifacts(for: list[idx])
                    if currentMode == .api {
                        onMessagesChanged?(messages)
                    } else {
                        onDoubaoMessagesChanged?(doubaoController.bridgeMessages)
                    }
                }
            }
        }
        showStatusToast("已停止生成")
    }

    private func sendPrompt(_ prompt: String, isMindMap: Bool, appendUserBubble: Bool = true) {
        guard !isLoading else { return }
        errorMessage = nil
        errorNeedsDoubaoWeb = false

        let targetMode = aiMode
        if targetMode == .doubaoWeb {
            hasMountedDoubao = true
            doubaoController.ensureLoaded(useDesktopUA: doubaoUseDesktopUA, isExpanded: activeLayoutMode == .widescreen)
        }

        let attachment = effectiveAttachedImage
        if targetMode == .api && attachment != nil && !settings.aiVisionEnabled {
            errorMessage = "当前已关闭 API 视觉识图，无法发送选区图片。请前往「AI 设置」开启视觉识图，或直接切至「网页豆包」免费识图。"
            errorNeedsDoubaoWeb = false
            return
        }
        let shouldSendImage = (targetMode == .doubaoWeb) || settings.aiVisionEnabled
        let attachedImage = shouldSendImage ? attachment?.image : nil
        let attachedHint = shouldSendImage ? attachment?.hint : nil
        if let img = attachedImage {
            lastTurnAttachedImage = (img, attachedHint ?? "上一轮截图")
        }
        if let attachment {
            if attachment.isManual {
                manualAttachedImage = nil
                manualAttachedImageHint = nil
            } else {
                // Consume the one-shot lasso screenshot on send so subsequent follow-ups never re-send stale crops
                if let onClearSelection {
                    onClearSelection()
                } else {
                    dismissAutoLassoImage = true
                }
            }
        }

        var historySnapshot = (targetMode == .api) ? messages : doubaoController.bridgeMessages
        if !appendUserBubble {
            // When regenerating the previous user turn, exclude that trailing user message from history to prevent double user roles
            while let last = historySnapshot.last, last.isUser {
                historySnapshot.removeLast()
            }
        }
        isPinnedToBottom = true
        if appendUserBubble {
            appendActiveMessage(
                AIMessage(
                    isUser: true,
                    content: prompt,
                    attachedImageHint: attachedHint
                ),
                for: targetMode
            )
        }

        let assistantPlaceholder = AIMessage(isUser: false, content: "", canImportAsMindMap: isMindMap)
        let placeholderId = assistantPlaceholder.id
        if targetMode == .doubaoWeb {
            doubaoController.bridgeMessages.append(assistantPlaceholder)
        } else {
            messages.append(assistantPlaceholder)
        }
        streamingMessageId = placeholderId

        let capturedEpoch = sessionEpoch
        let shouldIncludeContext = includeCanvasContext
        let shouldUseFullContext = useFullCanvasContext
        let capturedSettings = settings
        let capturedAdaptPrompt = doubaoCustomPrompt
        isLoading = true
        doubaoLiveStatusHint = (targetMode == .doubaoWeb) ? "正在连接豆包网页引擎..." : nil

        activeRequestTask?.cancel()
        activeRequestTask = Task { @MainActor in
            defer {
                if capturedEpoch == sessionEpoch {
                    isLoading = false
                    streamingMessageId = nil
                    activeRequestTask = nil
                    doubaoLiveStatusHint = nil
                }
            }
            let context: String
            if !shouldIncludeContext {
                context = ""
            } else if shouldUseFullContext, let fullProvider = fullCanvasContextProvider {
                context = await fullProvider()
            } else {
                context = await canvasContextProvider()
            }
            guard !Task.isCancelled, capturedEpoch == sessionEpoch else { return }

            do {
                let result: AIStreamResult
                if targetMode == .doubaoWeb {
                    result = try await doubaoController.streamChatViaWebBackend(
                        userPrompt: prompt,
                        canvasContext: context,
                        adaptationPrompt: capturedAdaptPrompt,
                        attachedImage: attachedImage,
                        isMindMap: isMindMap,
                        onStatusHint: { hint in
                            guard capturedEpoch == sessionEpoch else { return }
                            doubaoLiveStatusHint = hint
                        },
                        onPartial: { partialAnswer, partialReasoning in
                            guard capturedEpoch == sessionEpoch else { return }
                            _ = updateActiveMessage(id: placeholderId, for: .doubaoWeb) { msg in
                                msg.content = partialAnswer
                                if let partialReasoning, !partialReasoning.isEmpty {
                                    msg.reasoningSummary = partialReasoning
                                }
                            }
                        }
                    )
                } else {
                    let mustUseVision = (attachedImage != nil) && (attachment?.isManual == false || context.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    result = try await AIService.streamChat(
                        history: historySnapshot,
                        userPrompt: prompt,
                        canvasContext: context,
                        attachedImage: attachedImage,
                        requireVision: mustUseVision,
                        settings: capturedSettings,
                        onPartial: { partialAnswer, partialReasoning in
                            guard capturedEpoch == sessionEpoch else { return }
                            _ = updateActiveMessage(id: placeholderId, for: .api) { msg in
                                msg.content = partialAnswer
                                if let partialReasoning, !partialReasoning.isEmpty {
                                    msg.reasoningSummary = partialReasoning
                                }
                            }
                        }
                    )
                }
                guard !Task.isCancelled, capturedEpoch == sessionEpoch else { return }
                if let updated = updateActiveMessage(id: placeholderId, for: targetMode, { msg in
                    msg.content = result.answer
                    msg.reasoningSummary = result.reasoning
                }) {
                    indexAssistantArtifacts(for: updated)
                    if targetMode == .api {
                        onMessagesChanged?(messages)
                    } else {
                        onDoubaoMessagesChanged?(doubaoController.bridgeMessages)
                    }
                }
                if result.didFallbackFromVision {
                    showStatusToast("当前模型不支持识图，已自动改用文字上下文回答")
                }
            } catch is CancellationError {
                return
            } catch let bridgeErr as DoubaoBackendError {
                if case .cancelled = bridgeErr { return }
                guard !Task.isCancelled, capturedEpoch == sessionEpoch else { return }
                // Restore failed image attachment so user never loses a lasso crop on transient login/network error!
                if let failedImg = attachedImage, manualAttachedImage == nil {
                    manualAttachedImage = failedImg
                    manualAttachedImageHint = attachedHint ?? "待重试图片"
                }
                let list = doubaoController.bridgeMessages
                if let idx = list.firstIndex(where: { $0.id == placeholderId }),
                   list[idx].content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    removeActiveMessage(id: placeholderId, for: .doubaoWeb)
                }
                errorMessage = bridgeErr.localizedDescription
                errorNeedsDoubaoWeb = bridgeErr.requiresWebViewSheet
            } catch {
                if let urlErr = error as? URLError, urlErr.code == .cancelled { return }
                guard !Task.isCancelled, capturedEpoch == sessionEpoch else { return }
                if let failedImg = attachedImage, manualAttachedImage == nil {
                    manualAttachedImage = failedImg
                    manualAttachedImageHint = attachedHint ?? "待重试图片"
                }
                let list = (targetMode == .doubaoWeb) ? doubaoController.bridgeMessages : messages
                if let idx = list.firstIndex(where: { $0.id == placeholderId }),
                   list[idx].content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    removeActiveMessage(id: placeholderId, for: targetMode)
                }
                errorMessage = error.localizedDescription
                errorNeedsDoubaoWeb = (targetMode == .doubaoWeb)
            }
        }
    }
}

/// Native iPadOS 18+/26 scroll geometry & user interaction detector that eliminates streaming scroll-lock fights:
/// dragging upward immediately releases auto-scroll pin, while scrolling back within 36pt of the bottom re-pins seamlessly.
private struct StreamScrollPinModifier: ViewModifier {
    @Binding var isPinnedToBottom: Bool
    @State private var isUserDragging: Bool = false

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .onScrollPhaseChange { _, newPhase in
                    isUserDragging = (newPhase == .interacting || newPhase == .decelerating)
                }
                .onScrollGeometryChange(for: Bool.self) { geo in
                    let bottomEdge = geo.contentOffset.y + geo.visibleRect.height
                    let remaining = geo.contentSize.height - bottomEdge
                    return remaining <= 36
                } action: { _, nearBottom in
                    if !nearBottom && isUserDragging {
                        if isPinnedToBottom { isPinnedToBottom = false }
                    } else if nearBottom {
                        if !isPinnedToBottom { isPinnedToBottom = true }
                    }
                }
        } else {
            content
        }
    }
}
