import SwiftUI
import Combine
import PencilKit
import PhotosUI
import UniformTypeIdentifiers

private enum ToolbarDockEdge: Equatable {
    case top
    case bottom
    case left
    case right
    case floating(CGPoint)

    var isVertical: Bool {
        self == .left || self == .right
    }

    var penRotationDegrees: Double {
        switch self {
        case .left: return -90
        case .right: return 90
        case .bottom: return 180
        case .top, .floating: return 0
        }
    }

    var previewLabel: String {
        switch self {
        case .left: return "左侧竖排"
        case .right: return "右侧竖排"
        case .top: return "顶部横排"
        case .bottom: return "底部横排"
        case .floating: return "自由悬浮"
        }
    }

    var inspectorAnchor: UnitPoint {
        switch self {
        case .left: return .leading
        case .right: return .trailing
        case .bottom: return .bottom
        case .top, .floating: return .top
        }
    }
}

private struct CanvasLongPressContext: Equatable {
    let screenPoint: CGPoint
    let canvasPoint: CGPoint
}

struct CanvasWorkspaceView: View {
    @EnvironmentObject private var store: DraftStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Namespace private var glassMorphNamespace
    let draftId: UUID
    let onBack: () -> Void

    @State private var drawing: PKDrawing = PKDrawing()
    @State private var drawingRevision: Int = 0
    @State private var activeTool: CanvasToolKind = .pen
    @State private var previousPenTool: CanvasToolKind = .pen
    @State private var selectedColorHex: String = "#007AFF"
    @State private var strokeWidth: CGFloat = 3.5
    @State private var highlighterOpacity: Double = 0.38
    @State private var isCanvasLocked: Bool = false

    // Fluid Long-Press-to-Drag & 4-Edge Magnetic Docking (Top/Bottom Horizontal, Left/Right Vertical)
    @State private var leftDockEdge: ToolbarDockEdge = .top
    @State private var isLeftBarCollapsed: Bool = false
    @State private var isLeftBarHolding: Bool = false
    @State private var isDraggingLeftBar: Bool = false
    @State private var leftDragLocation: CGPoint? = nil
    @State private var leftHoverEdge: ToolbarDockEdge? = nil
    @State private var leftBarMeasuredSize: CGSize = CGSize(width: 470, height: 58)
    @GestureState private var isLeftBarLongPressActive: Bool = false
    @GestureState private var isLeftBarCollapsedDragActive: Bool = false

    @State private var rightDockEdge: ToolbarDockEdge = .top
    @State private var isRightBarCollapsed: Bool = false
    @State private var isRightBarHolding: Bool = false
    @State private var isDraggingRightBar: Bool = false
    @State private var rightDragLocation: CGPoint? = nil
    @State private var rightHoverEdge: ToolbarDockEdge? = nil
    @State private var rightBarMeasuredSize: CGSize = CGSize(width: 590, height: 58)
    @GestureState private var isRightBarLongPressActive: Bool = false
    @GestureState private var isRightBarCollapsedDragActive: Bool = false

    // Long-press Pen & Eraser Inspector + Quick Wheel + Handwriting Micro-Toast
    @State private var inspectingTool: CanvasToolKind? = nil
    @State private var showQuickWheel: Bool = false
    @State private var quickWheelAnchor: CGPoint? = nil
    @State private var handwritingFeedbackToast: String? = nil
    @State private var toastDismissTask: Task<Void, Never>? = nil
    @State private var lassoAIContextText: String? = nil
    @State private var lassoAISnapshotImage: UIImage? = nil
    @State private var lassoSnapshotId: UUID? = nil
    @State private var lastLassoWorldRect: CGRect? = nil
    @State private var hasDirtyDrawing: Bool = false
    @State private var isZenMode: Bool = false
    @State private var showZoomPopover: Bool = false

    // Floating overlays
    @State private var showCalculator = false
    @State private var showTimer = false
    @State private var showAudioPopover = false
    @State private var isPPTMode = false
    @State private var currentPPTSlideIndex = 0
    @State private var showAIAssistant = false
    @State private var hasActivatedAIAssistant = false
    @State private var showMindMapPopover = false
    @State private var showStickerPopover = false
    @State private var showTemplatePopover = false
    @State private var showBookmarksPopover = false
    @State private var showSearchPopover = false
    @State private var showSettingsModal = false
    @State private var settingsInitialSection: SettingsModalView.SettingsDestination? = nil

    // Direct PDF / Word / Office file importer onto current canvas
    @State private var isShowingCanvasFileImporter = false
    @State private var isPastingFile = false
    @State private var pendingCanvasImportFile: IncomingSharedFile? = nil
    @State private var pendingCanvasImportPoint: CGPoint? = nil

    // Finger Long-Press Canvas Context Menu + Target Insertion Point
    @State private var canvasLongPressContext: CanvasLongPressContext? = nil
    @State private var longPressHasClipboard: Bool = false
    @State private var pendingInsertCanvasPoint: CGPoint? = nil
    @State private var isShowingLongPressPhotoPicker = false
    @State private var renamingBookmark: DraftBookmark? = nil
    @State private var bookmarkRenameInput: String = ""
    @State private var pptDrawerSwipeOffsetY: CGFloat = 0
    @State private var topToastSwipeOffsetY: CGFloat = 0
    @GestureState private var isPPTDrawerDragActive: Bool = false
    @GestureState private var isTopToastDragActive: Bool = false
    @State private var previewingImage: UIImage? = nil
    @State private var hasAlreadyExitedWorkspace: Bool = false
    @State private var activeWorkspaceTasks: [UUID: Task<Void, Never>] = [:]

    @State private var isPromptingWebURL = false
    @State private var webURLInput = "https://zh.wikipedia.org"
    @State private var showFormulaInputSheet = false

    @StateObject private var audioService = AudioRecorderService()
    @StateObject private var eraserAnimController = EraserAnimationController()
    @StateObject private var focusTimer = FocusTimerController()

    // Unified Timeline Undo/Redo Engine for Canvas Objects + Deferred Asset Cleanup (100% lossless object undo!)
    private enum UndoTimelineKind { case drawing, objects }
    private struct CanvasObjectsSnapshot: Equatable {
        var textItems: [CanvasTextItem]
        var imageItems: [CanvasImageItem]
        var fileCardItems: [CanvasFileCardItem]
        var tapeItems: [CanvasTapeItem]
        var shapeItems: [CanvasShapeItem]
        var tableItems: [CanvasTableItem]
        var stickerItems: [CanvasStickerItem]
        var webCardItems: [CanvasWebCardItem]
        var formulaItems: [CanvasFormulaItem]
        var mindMaps: [MindMapCanvasItem]

        init(from d: Draft) {
            self.textItems = d.textItems
            self.imageItems = d.imageItems
            self.fileCardItems = d.fileCardItems
            self.tapeItems = d.tapeItems
            self.shapeItems = d.shapeItems
            self.tableItems = d.tableItems
            self.stickerItems = d.stickerItems
            self.webCardItems = d.webCardItems
            self.formulaItems = d.formulaItems
            self.mindMaps = d.mindMaps
        }

        func apply(to d: inout Draft) {
            d.textItems = textItems
            d.imageItems = imageItems
            d.fileCardItems = fileCardItems
            d.tapeItems = tapeItems
            d.shapeItems = shapeItems
            d.tableItems = tableItems
            d.stickerItems = stickerItems
            d.webCardItems = webCardItems
            d.formulaItems = formulaItems
            d.mindMaps = mindMaps
        }
    }
    @State private var objectUndoStack: [CanvasObjectsSnapshot] = []
    @State private var objectRedoStack: [CanvasObjectsSnapshot] = []
    @State private var undoTimeline: [UndoTimelineKind] = []
    @State private var redoTimeline: [UndoTimelineKind] = []
    @State private var isReplayingObjectHistory: Bool = false
    @State private var programmaticDrawingChangeDepth: Int = 0
    @State private var deferredMediaCleanups: Set<String> = []
    @State private var deferredFileCardCleanups: Set<String> = []

    private var canPerformUnifiedUndo: Bool {
        !objectUndoStack.isEmpty || canvasController.canUndo
    }

    private var canPerformUnifiedRedo: Bool {
        !objectRedoStack.isEmpty || canvasController.canRedo
    }

    private func recordObjectUndoBefore(_ before: Draft, after: Draft) {
        guard !isReplayingObjectHistory else { return }
        let beforeSnap = CanvasObjectsSnapshot(from: before)
        let afterSnap = CanvasObjectsSnapshot(from: after)
        guard beforeSnap != afterSnap else { return }
        objectUndoStack.append(beforeSnap)
        if objectUndoStack.count > 45 {
            objectUndoStack.removeFirst(objectUndoStack.count - 45)
        }
        objectRedoStack.removeAll()
        undoTimeline.append(.objects)
        if undoTimeline.count > 90 {
            undoTimeline.removeFirst(undoTimeline.count - 90)
        }
        redoTimeline.removeAll()
    }

    private func mutateDraftWithUndo(id targetId: UUID? = nil, _ mutate: (inout Draft) -> Void) {
        let resolvedId = targetId ?? draftId
        guard resolvedId == draftId, let before = store.draft(for: resolvedId) else {
            store.mutateDraft(id: resolvedId, mutate)
            return
        }
        store.mutateDraft(id: resolvedId, mutate)
        if let after = store.draft(for: resolvedId) {
            recordObjectUndoBefore(before, after: after)
        }
    }

    private func performUnifiedUndo() {
        let preferObjects: Bool = {
            if let last = undoTimeline.last {
                if last == .objects && !objectUndoStack.isEmpty { return true }
                if last == .drawing && canvasController.canUndo { return false }
            }
            if activeTool == .select && !objectUndoStack.isEmpty { return true }
            if canvasController.canUndo { return false }
            return !objectUndoStack.isEmpty
        }()

        if preferObjects, let previous = objectUndoStack.popLast() {
            if let lastIdx = undoTimeline.lastIndex(of: .objects) {
                undoTimeline.remove(at: lastIdx)
            }
            let currentSnap = CanvasObjectsSnapshot(from: currentDraft)
            objectRedoStack.append(currentSnap)
            redoTimeline.append(.objects)
            isReplayingObjectHistory = true
            store.mutateDraft(id: draftId) { d in
                previous.apply(to: &d)
            }
            isReplayingObjectHistory = false
            triggerLightHaptic()
            showHandwritingToast("已撤销对象操作")
        } else if canvasController.canUndo {
            if let lastIdx = undoTimeline.lastIndex(of: .drawing) {
                undoTimeline.remove(at: lastIdx)
            }
            redoTimeline.append(.drawing)
            programmaticDrawingChangeDepth += 1
            canvasController.undo()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                programmaticDrawingChangeDepth = max(0, programmaticDrawingChangeDepth - 1)
            }
            triggerLightHaptic()
        }
    }

    private func performUnifiedRedo() {
        let preferObjects: Bool = {
            if let last = redoTimeline.last {
                if last == .objects && !objectRedoStack.isEmpty { return true }
                if last == .drawing && canvasController.canRedo { return false }
            }
            if activeTool == .select && !objectRedoStack.isEmpty { return true }
            if canvasController.canRedo { return false }
            return !objectRedoStack.isEmpty
        }()

        if preferObjects, let nextSnap = objectRedoStack.popLast() {
            if let lastIdx = redoTimeline.lastIndex(of: .objects) {
                redoTimeline.remove(at: lastIdx)
            }
            let currentSnap = CanvasObjectsSnapshot(from: currentDraft)
            objectUndoStack.append(currentSnap)
            undoTimeline.append(.objects)
            isReplayingObjectHistory = true
            store.mutateDraft(id: draftId) { d in
                nextSnap.apply(to: &d)
            }
            isReplayingObjectHistory = false
            triggerLightHaptic()
            showHandwritingToast("已重做对象操作")
        } else if canvasController.canRedo {
            if let lastIdx = redoTimeline.lastIndex(of: .drawing) {
                redoTimeline.remove(at: lastIdx)
            }
            undoTimeline.append(.drawing)
            programmaticDrawingChangeDepth += 1
            canvasController.redo()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                programmaticDrawingChangeDepth = max(0, programmaticDrawingChangeDepth - 1)
            }
            triggerLightHaptic()
        }
    }

    private func flushDeferredAssetCleanups() {
        for mediaName in deferredMediaCleanups {
            store.cleanupMediaFileIfUnreferenced(mediaName)
        }
        deferredMediaCleanups.removeAll()
        for cardName in deferredFileCardCleanups {
            store.cleanupFileCardIfUnreferenced(cardName)
        }
        deferredFileCardCleanups.removeAll()
    }

    private func clearUnifiedHistory() {
        objectUndoStack.removeAll()
        objectRedoStack.removeAll()
        undoTimeline.removeAll()
        redoTimeline.removeAll()
    }

    // Search & OCR
    @State private var canvasSearchQuery = ""
    @State private var ocrStatusText: String?

    // Photo picker, Rename, Export
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var shareFile: ShareableFile?
    @State private var isConfirmingClear = false
    @State private var isRenamingDraft = false
    @State private var renameInput = ""
    @State private var newBookmarkName = ""
    @State private var alertMessage: String?

    @StateObject private var canvasController = InfiniteCanvasController()

    private var currentDraft: Draft {
        store.draft(for: draftId) ?? Draft(id: draftId)
    }

    private var workspaceWithLifecycle: some View {
        workspaceRootZStack
            .background(iPadKeyboardShortcutsLayer)
            .onAppear {
                handleWorkspaceAppear()
            }
            .onChange(of: draftId) { oldId, newId in
                handleDraftSwitched(from: oldId, to: newId)
            }
            .onChange(of: showAIAssistant) { _, visible in
                if visible && !hasActivatedAIAssistant {
                    hasActivatedAIAssistant = true
                }
                if visible {
                    DiagnosticsService.log(.feature, level: .info, source: "CanvasWorkspace", "打开 AI 助手面板 (模式: \(store.settings.preferredAIMode.rawValue))")
                }
            }
            .onReceive(PowerSavingState.shared.$isActive.dropFirst().removeDuplicates()) { active in
                if active {
                    showHandwritingToast("已启用冷静省电模式，降低光效与渲染负载")
                }
            }
            .onDisappear {
                handleWorkspaceDisappear()
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .inactive || newPhase == .background {
                    resetTransientDragStates()
                    flushViewportAndDrawingNow(for: draftId)
                } else if newPhase == .active {
                    focusTimer.syncWallClock()
                }
            }
            .onChange(of: store.settings.showRulerTool) { _, active in
                canvasController.setSystemRulerActive(active)
            }
            .onChange(of: isZenMode) { _, zen in
                if zen {
                    closeAllTopPopovers()
                    showBookmarksPopover = false
                    showZoomPopover = false
                    canvasLongPressContext = nil
                }
            }
            .onChange(of: isPPTMode) { _, active in
                if active, !currentDraft.bookmarks.isEmpty {
                    let safeIdx = min(max(0, currentPPTSlideIndex), currentDraft.bookmarks.count - 1)
                    currentPPTSlideIndex = safeIdx
                    canvasController.zoomTo(bookmark: currentDraft.bookmarks[safeIdx])
                }
            }
            .onChange(of: isLeftBarLongPressActive || isLeftBarCollapsedDragActive) { _, active in
                if !active && (isLeftBarHolding || isDraggingLeftBar || leftDragLocation != nil || leftHoverEdge != nil) {
                    withAnimation(InkMotion.adaptive(InkMotion.momentumSnap, reduceMotion: reduceMotion)) {
                        isLeftBarHolding = false
                        isDraggingLeftBar = false
                        leftDragLocation = nil
                        leftHoverEdge = nil
                    }
                }
            }
            .onChange(of: isRightBarLongPressActive || isRightBarCollapsedDragActive) { _, active in
                if !active && (isRightBarHolding || isDraggingRightBar || rightDragLocation != nil || rightHoverEdge != nil) {
                    withAnimation(InkMotion.adaptive(InkMotion.momentumSnap, reduceMotion: reduceMotion)) {
                        isRightBarHolding = false
                        isDraggingRightBar = false
                        rightDragLocation = nil
                        rightHoverEdge = nil
                    }
                }
            }
            .onChange(of: isTopToastDragActive) { _, active in
                if !active && topToastSwipeOffsetY != 0 {
                    withAnimation(InkMotion.adaptive(InkMotion.momentumSnap, reduceMotion: reduceMotion)) {
                        topToastSwipeOffsetY = 0
                    }
                }
            }
            .onChange(of: isPPTDrawerDragActive) { _, active in
                if !active && pptDrawerSwipeOffsetY != 0 {
                    withAnimation(InkMotion.adaptive(InkMotion.momentumSnap, reduceMotion: reduceMotion)) {
                        pptDrawerSwipeOffsetY = 0
                    }
                }
            }
    }

    private var workspaceWithPickersAndSheets: some View {
        workspaceWithLifecycle
            .background {
                Color.clear
                    .sheet(isPresented: $isShowingCanvasFileImporter) {
                        NativeDocumentPickerSheet(
                            onPicked: { url in
                                isShowingCanvasFileImporter = false
                                handlePickedCanvasFile(url)
                            },
                            onCancelled: {
                                isShowingCanvasFileImporter = false
                                pendingInsertCanvasPoint = nil
                            }
                        )
                    }
            }
            .photosPicker(isPresented: $isShowingLongPressPhotoPicker, selection: $selectedPhotoItem, matching: .images)
            .onChange(of: selectedPhotoItem) { _, newItem in
                handleSelectedPhotoChange(newItem)
            }
            .sheet(isPresented: $showSettingsModal, onDismiss: {
                settingsInitialSection = nil
            }) {
                SettingsModalView(initialSection: settingsInitialSection)
                    .environmentObject(store)
                    .presentationBackground(.clear)
                    .presentationCornerRadius(34)
            }
            .sheet(item: $shareFile) { file in
                ActivityShareSheet(url: file.url)
            }
            .sheet(isPresented: $showFormulaInputSheet, onDismiss: {
                pendingInsertCanvasPoint = nil
            }) {
                FormulaInputSheetView(
                    isDarkCanvas: currentDraft.canvasTheme.isDark,
                    onInsert: { formula, accentHex, fontSize in
                        let pt = pendingInsertCanvasPoint
                        pendingInsertCanvasPoint = nil
                        showFormulaInputSheet = false
                        insertFormulaItem(formula: formula, accentHex: accentHex, fontSize: fontSize, autoPrettify: false, at: pt)
                    },
                    onCancel: {
                        pendingInsertCanvasPoint = nil
                        showFormulaInputSheet = false
                    }
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
            }
    }

    var body: some View {
        workspaceWithPickersAndSheets
            .confirmationDialog("确定清空本页所有手写笔迹吗？", isPresented: $isConfirmingClear, titleVisibility: .visible) {
                Button("清空手写", role: .destructive) {
                    canvasController.clearDrawing { empty in
                        drawing = empty
                        hasDirtyDrawing = true
                        store.saveDrawing(empty, for: draftId)
                    }
                }
                Button("取消", role: .cancel) {}
            }
            .alert("重命名草稿", isPresented: $isRenamingDraft) {
                TextField("草稿标题", text: $renameInput)
                Button("取消", role: .cancel) {}
                Button("保存") {
                    store.renameDraft(draftId: draftId, newTitle: renameInput)
                }
            }
            .alert("重命名 PPT 视图", isPresented: Binding(
                get: { renamingBookmark != nil },
                set: { if !$0 { renamingBookmark = nil } }
            )) {
                TextField("视图名称", text: $bookmarkRenameInput)
                Button("取消", role: .cancel) {}
                Button("保存") {
                    if let target = renamingBookmark {
                        let clean = bookmarkRenameInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        store.mutateDraft(id: draftId, bumpDate: false) { copy in
                            if let idx = copy.bookmarks.firstIndex(where: { $0.id == target.id }) {
                                copy.bookmarks[idx].name = clean.isEmpty ? target.name : clean
                            }
                        }
                    }
                    renamingBookmark = nil
                }
            }
            .alert("插入网页卡片", isPresented: $isPromptingWebURL) {
                TextField("输入网址（如 https://zh.wikipedia.org）", text: $webURLInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("取消", role: .cancel) {
                    pendingInsertCanvasPoint = nil
                }
                Button("插入画布") {
                    let pt = pendingInsertCanvasPoint
                    pendingInsertCanvasPoint = nil
                    insertWebCardItem(urlString: webURLInput, at: pt)
                }
            }
            .alert("提示", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("确定", role: .cancel) {}
            } message: {
                Text(alertMessage ?? "")
            }
            .statusBarHidden(!store.settings.showStatusBar)
    }

    private func trackWorkspaceTask(_ operation: @escaping @MainActor () async -> Void) {
        let taskId = UUID()
        let task = Task { @MainActor in
            await operation()
            activeWorkspaceTasks.removeValue(forKey: taskId)
        }
        activeWorkspaceTasks[taskId] = task
    }

    private func cancelAllWorkspaceTasks() {
        for task in activeWorkspaceTasks.values {
            task.cancel()
        }
        activeWorkspaceTasks.removeAll()
        toastDismissTask?.cancel()
        toastDismissTask = nil
    }

    private func resetTransientDragStates() {
        isLeftBarHolding = false
        isDraggingLeftBar = false
        leftDragLocation = nil
        leftHoverEdge = nil
        isRightBarHolding = false
        isDraggingRightBar = false
        rightDragLocation = nil
        rightHoverEdge = nil
        pptDrawerSwipeOffsetY = 0
        topToastSwipeOffsetY = 0
    }

    private func stopAndPersistAudioIfNeeded(for targetDraftId: UUID) {
        if let item = audioService.stopRecording() {
            store.mutateDraft(id: targetDraftId) { copy in
                copy.recordings.insert(item, at: 0)
            }
        }
        audioService.stopPlayback()
    }

    private func installAudioAutoStopHandler(for targetDraftId: UUID) {
        audioService.onRecordingAutoStopped = { item in
            store.mutateDraft(id: targetDraftId) { copy in
                copy.recordings.insert(item, at: 0)
            }
            showHandwritingToast("系统音频中断，已自动保存当前录音")
        }
    }

    private func handleWorkspaceAppear() {
        hasAlreadyExitedWorkspace = false
        hasDirtyDrawing = false
        focusTimer.syncWallClock()
        installAudioAutoStopHandler(for: draftId)
        drawing = store.loadDrawing(for: draftId)
        drawingRevision += 1
        syncActiveToolFromConfig(.pen)
        if currentDraft.canvasTheme.isDark && selectedColorHex.uppercased() == "#1C1C1E" {
            selectedColorHex = "#5AC8FA"
        }
        canvasController.onViewportCenterChanged = { pt in
            store.activeViewportCenter = pt
        }
        store.activeWorkspaceReferencedFilesProvider = {
            var refs = Set<String>()
            for snap in objectUndoStack {
                for img in snap.imageItems { refs.insert(img.fileName) }
                for card in snap.fileCardItems { refs.insert(card.fileName) }
            }
            for snap in objectRedoStack {
                for img in snap.imageItems { refs.insert(img.fileName) }
                for card in snap.fileCardItems { refs.insert(card.fileName) }
            }
            return refs
        }
        let shouldShowRuler = store.settings.showRulerTool
        DispatchQueue.main.async {
            canvasController.setSystemRulerActive(shouldShowRuler)
        }
        DiagnosticsService.shared.setActiveContext("画布:\(currentDraft.displayTitle)")
        DiagnosticsService.log(
            .feature,
            level: .info,
            source: "CanvasWorkspace",
            "打开画布「\(currentDraft.displayTitle)」(\(currentDraft.kind.rawValue), \(Int(currentDraft.canvasWidth))×\(Int(currentDraft.canvasHeight)), 笔画 \(drawing.strokes.count))"
        )
    }

    private func handleDraftSwitched(from oldId: UUID, to newId: UUID) {
        guard oldId != newId else { return }
        cancelAllWorkspaceTasks()
        stopAndPersistAudioIfNeeded(for: oldId)
        flushViewportAndDrawingNow(for: oldId)
        flushDeferredAssetCleanups()
        clearUnifiedHistory()

        // Reset session-scoped overlays & reload the newly selected draft's strokes
        hasAlreadyExitedWorkspace = false
        hasDirtyDrawing = false
        closeAllTopPopovers()
        showBookmarksPopover = false
        canvasLongPressContext = nil
        pendingInsertCanvasPoint = nil
        if let pending = pendingCanvasImportFile {
            store.cleanupFileCardIfUnreferenced(pending.fileName)
        }
        pendingCanvasImportFile = nil
        pendingCanvasImportPoint = nil
        isPastingFile = false
        lassoAIContextText = nil
        lassoAISnapshotImage = nil
        lassoSnapshotId = nil
        lastLassoWorldRect = nil
        previewingImage = nil
        showQuickWheel = false
        quickWheelAnchor = nil
        showFormulaInputSheet = false
        isPromptingWebURL = false
        showCalculator = false
        showTimer = false
        isCanvasLocked = false
        isZenMode = false
        canvasSearchQuery = ""
        ocrStatusText = nil
        renamingBookmark = nil
        showZoomPopover = false
        currentPPTSlideIndex = 0
        isPPTMode = false

        installAudioAutoStopHandler(for: newId)
        drawing = store.loadDrawing(for: newId)
        drawingRevision += 1
        if currentDraft.canvasTheme.isDark && selectedColorHex.uppercased() == "#1C1C1E" {
            selectedColorHex = "#5AC8FA"
        }
        DiagnosticsService.shared.setActiveContext("画布:\(currentDraft.displayTitle)")
        DiagnosticsService.log(.feature, level: .info, source: "CanvasWorkspace", "切换画布「\(currentDraft.displayTitle)」")
    }

    private func handleWorkspaceDisappear() {
        cancelAllWorkspaceTasks()
        resetTransientDragStates()
        focusTimer.invalidateTickTimer()
        audioService.onRecordingAutoStopped = nil
        canvasController.setSystemRulerActive(false)
        stopAndPersistAudioIfNeeded(for: draftId)
        flushDeferredAssetCleanups()
        clearUnifiedHistory()
        store.activeWorkspaceReferencedFilesProvider = nil
        DiagnosticsService.shared.setActiveContext("首页")
        if !hasAlreadyExitedWorkspace {
            flushViewportAndDrawingNow(for: draftId)
        }
        store.activeViewportCenter = nil
    }

    private func flushViewportAndDrawingNow(for targetDraftId: UUID? = nil) {
        let resolvedId = targetDraftId ?? draftId
        if let vp = canvasController.validViewportState() {
            store.saveViewportState(
                for: resolvedId,
                center: vp.center,
                zoomScale: vp.zoomScale,
                immediate: true
            )
        }
        let liveDrawing = (resolvedId == draftId) ? (canvasController.canvasView?.drawing ?? drawing) : drawing
        if resolvedId == draftId && hasDirtyDrawing {
            drawing = liveDrawing
        }
        store.flushPendingSaves(
            for: resolvedId,
            latestDrawing: hasDirtyDrawing ? liveDrawing : nil,
            isDrawingDirty: hasDirtyDrawing,
            synchronous: true
        )
        if resolvedId == draftId {
            hasDirtyDrawing = false
        }
    }

    private func handleSelectedPhotoChange(_ newItem: PhotosPickerItem?) {
        guard let newItem else { return }
        let targetCenter = pendingInsertCanvasPoint ?? canvasController.currentViewportCenter()
        let targetDraftId = draftId
        let shouldCompress = currentDraft.kind == .infinite ? store.settings.compressImagesInfinite : store.settings.compressImagesNotes
        pendingInsertCanvasPoint = nil
        trackWorkspaceTask {
            if let data = try? await newItem.loadTransferable(type: Data.self),
               !Task.isCancelled,
               let saved = await store.saveMediaImageDataAsync(data, compressed: shouldCompress),
               !Task.isCancelled {
                let aspect = max(0.3, min(2.5, saved.pixelSize.height / max(1, saved.pixelSize.width)))
                mutateDraftWithUndo(id: targetDraftId) { updated in
                    updated.imageItems.append(
                        CanvasImageItem(
                            fileName: saved.fileName,
                            x: Double(targetCenter.x - 180),
                            y: Double(targetCenter.y - 120),
                            width: 360,
                            height: Double(360 * aspect)
                        )
                    )
                }
                if draftId == targetDraftId {
                    selectTool(.select)
                }
            }
            selectedPhotoItem = nil
        }
    }

    private var workspaceRootZStack: some View {
        ZStack {
            // Fullscreen Zoomable Infinite / Standard Paper Canvas (shares exact fullscreen coordinates with SmartLasso)
            InfiniteCanvasView(
                draft: currentDraft,
                settings: store.settings,
                drawing: $drawing,
                drawingRevision: drawingRevision,
                activeTool: activeTool,
                strokeColor: UIColor(hex: selectedColorHex),
                strokeWidth: strokeWidth,
                highlighterOpacity: highlighterOpacity,
                eraserMode: store.settings.eraserMode,
                eraserWidth: CGFloat(store.settings.eraserWidth),
                eraserAnimationEnabled: store.settings.eraserAnimationEnabled,
                stylusMode: store.settings.stylusInputMode,
                isCanvasLocked: isCanvasLocked,
                twoFingerUndo: store.settings.twoFingerUndo,
                controller: canvasController,
                eraserAnimController: eraserAnimController,
                loadImage: { store.loadMediaImage(named: $0) },
                resolveFileURL: { store.fileURL(named: $0) },
                onRasterizeFileCard: { card in
                    rasterizeFileCardOntoCanvas(card)
                },
                onUpdateDraft: { updated in
                    let before = currentDraft
                    store.updateDraft(updated)
                    recordObjectUndoBefore(before, after: updated)
                },
                onDrawingChanged: { updatedDrawing in
                    hasDirtyDrawing = true
                    if programmaticDrawingChangeDepth == 0 {
                        undoTimeline.append(.drawing)
                        if undoTimeline.count > 90 { undoTimeline.removeFirst(undoTimeline.count - 90) }
                        redoTimeline.removeAll()
                    }
                    store.saveDrawing(updatedDrawing, for: draftId)
                },
                onViewportStateChanged: { center, scale in
                    store.saveViewportState(for: draftId, center: center, zoomScale: scale)
                },
                onDidEndStroke: {
                    if activeTool == .eraser && store.settings.eraserAutoDeselect {
                        selectTool(previousPenTool)
                    }
                },
                onHandwritingFeedback: { message in
                    showHandwritingToast(message)
                },
                onPencilDoubleTap: {
                    triggerLightHaptic()
                    if activeTool == .eraser {
                        selectTool(previousPenTool)
                        showHandwritingToast("已切回\(previousPenTool.displayName)")
                    } else {
                        selectTool(.eraser)
                        showHandwritingToast("已切换为橡皮擦")
                    }
                },
                onPencilSqueeze: {
                    triggerMediumHaptic()
                    if store.settings.squeezeTempErase {
                        if activeTool == .eraser {
                            selectTool(previousPenTool)
                            showHandwritingToast("已切回\(previousPenTool.displayName)")
                        } else {
                            selectTool(.eraser)
                            showHandwritingToast("轻捏切换为临时橡皮擦")
                        }
                    } else {
                        quickWheelAnchor = nil
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                            closeAllTopPopovers()
                            showQuickWheel.toggle()
                        }
                    }
                },
                onCanvasLongPress: { screenPt, canvasPt in
                    longPressHasClipboard = UIPasteboard.general.hasImages || UIPasteboard.general.hasStrings
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.80)) {
                        closeAllTopPopovers()
                        showBookmarksPopover = false
                        canvasLongPressContext = CanvasLongPressContext(screenPoint: screenPt, canvasPoint: canvasPt)
                    }
                },
                onCanvasExpanded: { updatedDraft, shiftedDrawing, shiftDelta in
                    if shiftDelta.x != 0 || shiftDelta.y != 0 {
                        store.shiftPersistedViewport(for: draftId, dx: Double(shiftDelta.x), dy: Double(shiftDelta.y))
                        if let activeCenter = store.activeViewportCenter {
                            store.activeViewportCenter = CGPoint(x: activeCenter.x + shiftDelta.x, y: activeCenter.y + shiftDelta.y)
                        }
                        if let lassoRect = lastLassoWorldRect {
                            lastLassoWorldRect = lassoRect.offsetBy(dx: shiftDelta.x, dy: shiftDelta.y)
                        }
                    }
                    store.updateDraft(updatedDraft, bumpDate: false, preserveViewport: false)
                    if let shiftedDrawing {
                        // Origin shifted left/up: clear old unshifted object snapshots to prevent coordinate mismatch on Undo
                        clearUnifiedHistory()
                        drawing = shiftedDrawing
                        hasDirtyDrawing = true
                        store.saveDrawing(shiftedDrawing, for: draftId)
                    }
                },
                onAskAIWithText: { quoted in
                    lassoAISnapshotImage = nil
                    lassoAIContextText = quoted.trimmingCharacters(in: .whitespacesAndNewlines)
                    withAnimation(InkMotion.adaptive(InkMotion.popover, reduceMotion: reduceMotion)) {
                        closeAllTopPopovers()
                        showAIAssistant = true
                    }
                },
                onAskAIWithImage: { imageItem in
                    askAIForCanvasImage(imageItem)
                },
                onPreviewImage: { img in
                    withAnimation(InkMotion.adaptive(InkMotion.popover, reduceMotion: reduceMotion)) {
                        previewingImage = img
                    }
                },
                onConvertImageToMindMap: { imageItem in
                    convertImageToMindMap(imageItem)
                },
                onPencilSqueezeAt: { hoverLocation in
                    triggerMediumHaptic()
                    if store.settings.squeezeTempErase {
                        if activeTool == .eraser {
                            selectTool(previousPenTool)
                            showHandwritingToast("已切回\(previousPenTool.displayName)")
                        } else {
                            selectTool(.eraser)
                            showHandwritingToast("轻捏切换为临时橡皮擦")
                        }
                    } else {
                        quickWheelAnchor = hoverLocation
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                            closeAllTopPopovers()
                            showQuickWheel.toggle()
                        }
                    }
                },
                onMutateDraft: { mutate in
                    mutateDraftWithUndo(id: draftId, mutate)
                },
                cachedImage: { fileName in
                    store.cachedMediaImage(named: fileName)
                },
                loadImageAsync: { fileName, maxPx in
                    await store.loadMediaImageDownsampledAsync(named: fileName, maxPixelDimension: maxPx)
                },
                onCleanupMediaFile: { fileName in
                    // Defer physical removal until exit/switch so Undo can restore deleted images 100% losslessly!
                    deferredMediaCleanups.insert(fileName)
                },
                onCleanupFileCard: { fileName in
                    deferredFileCardCleanups.insert(fileName)
                }
            )
            .ignoresSafeArea()

            // Screen-space Animated Eraser & Hold-to-Snap Overlay (uses ~4MB VRAM regardless of infinite canvas size!)
            EraserAnimationOverlayView(
                controller: eraserAnimController,
                canvasController: canvasController,
                isDarkCanvas: currentDraft.canvasTheme.isDark
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .zIndex(5)

            // Smart Freeform Lasso Overlay (sits BELOW zIndex(20) Navigation Bars so user can ALWAYS switch pens/tools!)
            if activeTool == .lasso {
                SmartLassoOverlayView(
                    drawing: drawing,
                    canvasController: canvasController,
                    isDarkCanvas: currentDraft.canvasTheme.isDark,
                    draftId: draftId,
                    onMoveStrokes: { indices, canvasDelta in
                        applyLassoMove(indices: indices, delta: canvasDelta)
                    },
                    onScaleStrokes: { indices, factor, anchor in
                        applyLassoScale(indices: indices, factor: factor, anchor: anchor)
                    },
                    onRecolorStrokes: { indices, newHex in
                        applyLassoRecolor(indices: indices, hex: newHex)
                    },
                    onConvertToText: { subDrawing, bounds, indices in
                        convertLassoToText(subDrawing: subDrawing, bounds: bounds, indices: indices)
                    },
                    onAskAI: { subDrawing, bounds in
                        sendLassoSelectionToAI(subDrawing: subDrawing, bounds: bounds)
                    },
                    onDuplicateStrokes: { indices in
                        applyLassoDuplicate(indices: indices)
                    },
                    onRasterizeToImage: { subDrawing, bounds in
                        rasterizeLassoToImage(subDrawing: subDrawing, bounds: bounds)
                    },
                    onCopySnapshot: { subDrawing, bounds in
                        copyLassoSnapshotToClipboard(subDrawing: subDrawing, bounds: bounds)
                    },
                    onDeleteStrokes: { indices in
                        applyLassoDelete(indices: indices)
                    }
                )
                .ignoresSafeArea()
                .zIndex(9)
            }

            // Disappearing Laser Pointer presentation overlay (sits BELOW zIndex(20) Navigation Bars!)
            if activeTool == .laser {
                LaserPointerOverlayView(laserColor: Color(hex: selectedColorHex == "#1C1C1E" ? "#FF3B30" : selectedColorHex))
                    .ignoresSafeArea()
                    .zIndex(8)
            }

            // Safe-Area Aware UI Chrome, Draggable Toolbars & Floating Popovers
            GeometryReader { geo in
                let aiDockReservedW = activeAISideDockReservedWidth(for: geo.size)
                let chromeSize = CGSize(
                    width: max(320, geo.size.width - aiDockReservedW),
                    height: geo.size.height
                )
                let topPopoverInset: CGFloat = (barsShareHorizontalEdge(.top) && !horizontalBarsFitSideBySide(in: chromeSize)) ? 142 : 84
                let rightPopoverTrail: CGFloat = 20 + aiDockReservedW + ((rightDockEdge == .right && !isRightBarCollapsed) ? (rightBarMeasuredSize.width + 14) : 0)
                ZStack {

                    // Apple Pencil Pro Squeeze / Quick Floating Radial Wheel
                    if showQuickWheel {
                        PencilQuickWheelOverlayView(
                            activeTool: activeTool,
                            activeColorHex: selectedColorHex,
                            canUndo: canPerformUnifiedUndo,
                            canRedo: canPerformUnifiedRedo,
                            anchorPoint: quickWheelAnchor,
                            containerSize: chromeSize,
                            safeAreaInsets: geo.safeAreaInsets,
                            onSelectTool: { tool in
                                selectTool(tool)
                                showHandwritingToast("已切换为\(tool.displayName)")
                            },
                            onSelectColor: { hex in
                                let target: CanvasToolKind = [.pen, .fountainPen, .pencil, .highlighter].contains(activeTool) ? activeTool : previousPenTool
                                updateToolConfig(for: target) { $0.colorHex = hex }
                                selectTool(target)
                            },
                            onUndo: {
                                performUnifiedUndo()
                                showHandwritingToast("已撤销")
                            },
                            onRedo: {
                                performUnifiedRedo()
                                showHandwritingToast("已重做")
                            },
                            onDismiss: {
                                withAnimation(.snappy) {
                                    showQuickWheel = false
                                    quickWheelAnchor = nil
                                }
                            }
                        )
                        .zIndex(35)
                    }

                    // Subtle Top-Center Handwriting Feedback Micro-Toast (Liquid Glass Toaster + swipe-up elastic dismiss)
                    if let feedback = handwritingFeedbackToast {
                        VStack {
                            LiquidGlassToastPill(
                                icon: "sparkles",
                                message: feedback,
                                tint: .accentColor
                            )
                            .offset(y: topToastSwipeOffsetY)
                            .gesture(
                                DragGesture(minimumDistance: 4, coordinateSpace: .global)
                                    .updating($isTopToastDragActive) { _, state, _ in
                                        state = true
                                    }
                                    .onChanged { val in
                                        let dy = val.translation.height
                                        topToastSwipeOffsetY = dy <= 0 ? dy : InkPhysics.rubberBand(overshoot: dy, dimension: 70)
                                    }
                                    .onEnded { val in
                                        if val.translation.height < -28 || val.predictedEndTranslation.height < -70 {
                                            withAnimation(InkMotion.adaptive(InkMotion.toast, reduceMotion: reduceMotion)) {
                                                handwritingFeedbackToast = nil
                                                topToastSwipeOffsetY = 0
                                            }
                                        } else {
                                            withAnimation(InkMotion.adaptive(InkMotion.momentumSnap, reduceMotion: reduceMotion)) {
                                                topToastSwipeOffsetY = 0
                                            }
                                        }
                                    }
                            )
                            .padding(.top, 82)
                            Spacer()
                        }
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                        .zIndex(38)
                    }

                    // Bottom Floating Corner Pills + Optional PPT Presenter Bar (or subtle Zen restore pill)
                    VStack {
                        Spacer()
                        if isZenMode {
                            HStack(alignment: .bottom) {
                                Button {
                                    withAnimation(InkMotion.adaptive(InkMotion.drawer, reduceMotion: reduceMotion)) {
                                        isZenMode = false
                                    }
                                    triggerLightHaptic()
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                                            .font(.caption.bold())
                                        Text("退出专注")
                                            .font(.caption.weight(.semibold))
                                    }
                                    .foregroundStyle(.primary.opacity(0.85))
                                    .padding(.horizontal, 12)
                                    .frame(height: 34)
                                    .liquidGlassPill(interactive: true)
                                }
                                .buttonStyle(.plain)
                                Spacer()
                                if isPPTMode && store.settings.enablePPTView {
                                    PPTPresentationOverlayView(
                                        slides: currentDraft.bookmarks,
                                        currentSlideIndex: $currentPPTSlideIndex,
                                        isLaserActive: activeTool == .laser,
                                        disableBareShortcuts: isTextInputModalOpen || isAnyTextInputFirstResponder,
                                        onGoToSlide: { idx in
                                            if idx >= 0 && idx < currentDraft.bookmarks.count {
                                                canvasController.zoomTo(bookmark: currentDraft.bookmarks[idx])
                                            }
                                        },
                                        onCaptureSlide: {
                                            let bm = canvasController.currentBookmark(name: "视图 \(currentDraft.bookmarks.count + 1)")
                                            store.mutateDraft(id: draftId, bumpDate: false) { copy in
                                                copy.bookmarks.append(bm)
                                            }
                                            currentPPTSlideIndex = max(0, currentDraft.bookmarks.count - 1)
                                        },
                                        onToggleLaser: {
                                            selectTool(activeTool == .laser ? previousPenTool : .laser)
                                        },
                                        onToggleQuickPen: {
                                            selectTool(previousPenTool)
                                        },
                                        onExit: {
                                            withAnimation(.snappy) { isPPTMode = false }
                                            if activeTool == .laser { selectTool(previousPenTool) }
                                        }
                                    )
                                }
                                Spacer()
                            }
                            .padding(.leading, 20)
                            .padding(.trailing, 20 + aiDockReservedW)
                            .padding(.bottom, 18)
                        } else {
                            LiquidGlassContainer(spacing: 16) {
                                HStack(alignment: .bottom) {
                                    if store.settings.showZoomBadge {
                                        zoomAndLockPill
                                    } else if isCanvasLocked {
                                        Button {
                                            withAnimation(.snappy) { isCanvasLocked = false }
                                        } label: {
                                            HStack(spacing: 6) {
                                                Image(systemName: "lock.fill")
                                                    .foregroundStyle(.orange)
                                                Text("已锁定 · 点击解锁")
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(.primary)
                                            }
                                            .padding(.horizontal, 12)
                                            .frame(height: 36)
                                            .liquidGlassPill(interactive: true)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    Spacer()
                                    if isPPTMode && store.settings.enablePPTView {
                                        PPTPresentationOverlayView(
                                            slides: currentDraft.bookmarks,
                                            currentSlideIndex: $currentPPTSlideIndex,
                                            isLaserActive: activeTool == .laser,
                                            disableBareShortcuts: isTextInputModalOpen || isAnyTextInputFirstResponder,
                                            onGoToSlide: { idx in
                                                if idx >= 0 && idx < currentDraft.bookmarks.count {
                                                    canvasController.zoomTo(bookmark: currentDraft.bookmarks[idx])
                                                }
                                            },
                                            onCaptureSlide: {
                                                let bm = canvasController.currentBookmark(name: "视图 \(currentDraft.bookmarks.count + 1)")
                                                store.mutateDraft(id: draftId, bumpDate: false) { copy in
                                                    copy.bookmarks.append(bm)
                                                }
                                                currentPPTSlideIndex = max(0, currentDraft.bookmarks.count - 1)
                                            },
                                            onToggleLaser: {
                                                selectTool(activeTool == .laser ? previousPenTool : .laser)
                                            },
                                            onToggleQuickPen: {
                                                selectTool(previousPenTool)
                                            },
                                            onExit: {
                                                withAnimation(.snappy) { isPPTMode = false }
                                                if activeTool == .laser { selectTool(previousPenTool) }
                                            }
                                        )
                                    }
                                    Spacer()
                                    if store.settings.enablePPTView {
                                        bookmarksCornerButton
                                    }
                                }
                            }
                            .padding(.leading, 20)
                            .padding(.trailing, 20 + aiDockReservedW)
                            .padding(.bottom, 18)
                        }
                    }
                    .zIndex(isPPTMode ? 24 : 15)

                    // Quick Zoom & Canvas Navigation Popover (above bottom-left Zoom pill)
                    if showZoomPopover && !isZenMode {
                        ZStack {
                            Color.black.opacity(0.001)
                                .ignoresSafeArea()
                                .onTapGesture {
                                    withAnimation(.snappy) { showZoomPopover = false }
                                }
                            VStack {
                                Spacer()
                                HStack {
                                    zoomQuickPopoverCard
                                        .padding(.leading, 20)
                                        .padding(.bottom, 64)
                                    Spacer()
                                }
                            }
                        }
                        .transition(.inkMaterialize(anchor: .bottomLeading, reduceMotion: reduceMotion))
                        .zIndex(29)
                    }

                    // Magnetic Edge Docking Ghost Preview (shows vertical preview on Left/Right, horizontal on Top/Bottom)
                    if !isZenMode, let previewEdge = (isDraggingLeftBar ? leftHoverEdge : (isDraggingRightBar ? rightHoverEdge : nil)) {
                        dockEdgeGhostPreview(for: previewEdge, in: chromeSize)
                            .allowsHitTesting(false)
                            .transition(.scale(scale: 0.92).combined(with: .opacity))
                            .zIndex(19)
                    }

                    // Floating Left Pen Navigation Bar (Two-Phase Physics + Side-Dock Split-Aware!)
                    if !isZenMode && store.settings.showPenBox {
                        let leftPos = resolvedLeftBarCenter(in: chromeSize)
                        leftFloatingNavigationView(in: chromeSize)
                            .position(x: leftPos.x, y: leftPos.y)
                            .animation(
                                isDraggingLeftBar ? nil : InkMotion.adaptive(InkMotion.momentumSnap, reduceMotion: reduceMotion),
                                value: leftPos
                            )
                            .zIndex(isDraggingLeftBar ? 28 : 20)
                    }

                    // Floating Right Action Navigation Bar (Two-Phase Physics + Side-Dock Split-Aware!)
                    if !isZenMode {
                        let rightPos = resolvedRightBarCenter(in: chromeSize)
                        rightFloatingNavigationView(in: chromeSize)
                            .position(x: rightPos.x, y: rightPos.y)
                            .animation(
                                isDraggingRightBar ? nil : InkMotion.adaptive(InkMotion.momentumSnap, reduceMotion: reduceMotion),
                                value: rightPos
                            )
                            .zIndex(isDraggingRightBar ? 28 : 21)
                    }

                    // Bottom-Right Floating Liquid Glass PPT Views Drawer (origin-aware + swipe-down-to-dismiss!)
                    if showBookmarksPopover && store.settings.enablePPTView {
                        ZStack {
                            Color.black.opacity(0.001)
                                .ignoresSafeArea()
                                .onTapGesture {
                                    withAnimation(InkMotion.adaptive(InkMotion.drawer, reduceMotion: reduceMotion)) {
                                        showBookmarksPopover = false
                                        pptDrawerSwipeOffsetY = 0
                                    }
                                }

                            VStack {
                                Spacer()
                                HStack {
                                    Spacer()
                                    pptViewsDrawerCard
                                        .offset(y: pptDrawerSwipeOffsetY)
                                        .gesture(
                                            DragGesture(minimumDistance: 6, coordinateSpace: .named("WorkspaceSpace"))
                                                .updating($isPPTDrawerDragActive) { _, state, _ in
                                                    state = true
                                                }
                                                .onChanged { val in
                                                    let dy = val.translation.height
                                                    pptDrawerSwipeOffsetY = dy >= 0 ? dy : InkPhysics.rubberBand(overshoot: dy, dimension: 120)
                                                }
                                                .onEnded { val in
                                                    if val.translation.height > 68 || val.predictedEndTranslation.height > 130 {
                                                        withAnimation(InkMotion.adaptive(InkMotion.drawer, reduceMotion: reduceMotion)) {
                                                            showBookmarksPopover = false
                                                            pptDrawerSwipeOffsetY = 0
                                                        }
                                                    } else {
                                                        withAnimation(InkMotion.adaptive(InkMotion.momentumSnap, reduceMotion: reduceMotion)) {
                                                            pptDrawerSwipeOffsetY = 0
                                                        }
                                                    }
                                                }
                                        )
                                        .padding(.trailing, 20 + aiDockReservedW)
                                        .padding(.bottom, 76)
                                }
                            }
                        }
                        .transition(.inkMaterialize(anchor: .bottomTrailing, reduceMotion: reduceMotion))
                        .zIndex(29)
                    }

                    // Finger Long-Press Canvas Context Menu (origin-aware materialization at press point)
                    if let ctx = canvasLongPressContext {
                        let localPressPt = CGPoint(
                            x: ctx.screenPoint.x - geo.safeAreaInsets.leading,
                            y: ctx.screenPoint.y - geo.safeAreaInsets.top
                        )
                        ZStack {
                            Color.black.opacity(0.001)
                                .ignoresSafeArea()
                                .onTapGesture {
                                    withAnimation(InkMotion.adaptive(InkMotion.popover, reduceMotion: reduceMotion)) {
                                        canvasLongPressContext = nil
                                    }
                                }

                            // Subtle target reticle at press location
                            Circle()
                                .stroke(Color.accentColor.opacity(0.75), lineWidth: 2)
                                .background(Circle().fill(Color.accentColor.opacity(0.16)))
                                .frame(width: 16, height: 16)
                                .position(localPressPt)
                                .allowsHitTesting(false)

                            canvasLongPressMenuCard(context: ctx, in: geo.size)
                                .position(resolvedLongPressMenuCenter(for: localPressPt, in: geo.size))
                        }
                        .transition(.inkMaterialize(anchor: .center, reduceMotion: reduceMotion))
                        .zIndex(34)
                    }

                    // Long-Press Pen & Eraser Color/Thickness/Animation Inspector Floating Card (smart 4-edge placement)
                    if let inspected = inspectingTool {
                        let cardPos = resolvedPenInspectorCenter(in: chromeSize)

                        ZStack {
                            Color.black.opacity(0.001)
                                .ignoresSafeArea()
                                .onTapGesture {
                                    withAnimation(.snappy) { inspectingTool = nil }
                                }

                            PenInspectorPopoverView(
                                tool: inspected,
                                colorHex: Binding(
                                    get: { colorHexForTool(inspected) },
                                    set: { newHex in
                                        updateToolConfig(for: inspected) { $0.colorHex = newHex }
                                        if activeTool == inspected { selectedColorHex = newHex }
                                    }
                                ),
                                strokeWidth: Binding(
                                    get: { CGFloat(widthForTool(inspected)) },
                                    set: { newW in
                                        updateToolConfig(for: inspected) { $0.width = Double(newW) }
                                        if activeTool == inspected { strokeWidth = newW }
                                    }
                                ),
                                highlighterOpacity: Binding(
                                    get: { opacityForTool(.highlighter) },
                                    set: { newOp in
                                        updateToolConfig(for: .highlighter) { $0.opacity = newOp }
                                        highlighterOpacity = newOp
                                    }
                                ),
                                eraserMode: Binding(
                                    get: { store.settings.eraserMode },
                                    set: {
                                        store.settings.eraserMode = $0
                                        store.saveSettings()
                                    }
                                ),
                                eraserWidth: Binding(
                                    get: { CGFloat(store.settings.eraserWidth) },
                                    set: {
                                        store.settings.eraserWidth = Double($0)
                                        store.saveSettings()
                                    }
                                ),
                                eraserAnimationEnabled: Binding(
                                    get: { store.settings.eraserAnimationEnabled },
                                    set: {
                                        store.settings.eraserAnimationEnabled = $0
                                        store.saveSettings()
                                    }
                                ),
                                favoritePresets: store.settings.favoritePenPresets,
                                persistedRecentColors: store.settings.recentCustomPenColors,
                                onAddRecentColor: { hex in
                                    store.settings.recentCustomPenColors.removeAll { $0.caseInsensitiveCompare(hex) == .orderedSame }
                                    store.settings.recentCustomPenColors.insert(hex, at: 0)
                                    if store.settings.recentCustomPenColors.count > 6 {
                                        store.settings.recentCustomPenColors.removeLast()
                                    }
                                    store.saveSettings()
                                },
                                onSaveFavoritePreset: { preset in
                                    if store.settings.favoritePenPresets.count < 4 {
                                        store.settings.favoritePenPresets.append(preset)
                                        store.saveSettings()
                                        showHandwritingToast("已收藏常用笔")
                                    }
                                },
                                onDeleteFavoritePreset: { presetId in
                                    store.settings.favoritePenPresets.removeAll { $0.id == presetId }
                                    store.saveSettings()
                                },
                                onApplyFavoritePreset: { preset in
                                    let targetTool = CanvasToolKind(rawValue: preset.toolRaw) ?? inspected
                                    updateToolConfig(for: targetTool) {
                                        $0.colorHex = preset.colorHex
                                        $0.width = preset.width
                                        $0.opacity = preset.opacity
                                    }
                                    selectTool(targetTool)
                                    inspectingTool = targetTool
                                },
                                onClose: {
                                    withAnimation(.snappy) { inspectingTool = nil }
                                }
                            )
                            .position(x: cardPos.x, y: cardPos.y)
                        }
                        .transition(.inkMaterialize(anchor: leftDockEdge.inspectorAnchor, reduceMotion: reduceMotion))
                        .zIndex(30)
                    }

                    // Pasting File Progress Pill
                    if isPastingFile {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在解析并贴入当前画布...")
                                .font(.subheadline.weight(.medium))
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .liquidGlassPill(interactive: false)
                        .zIndex(40)
                    }

            // Floating Calculator Overlay (left side, draggable)
            if showCalculator {
                VStack {
                    HStack {
                        FloatingCalculatorView(
                            containerSize: geo.size,
                            originInset: CGSize(width: 22, height: topPopoverInset),
                            onRecognizeHandwrittenMath: {
                                await recognizeHandwrittenMathOnCanvas()
                            },
                            onInsertToCanvas: { text in
                                insertTextItem(text: text, isSticky: true, stickyColorHex: "#FFF3B0")
                            },
                            onClose: {
                                withAnimation(.snappy) { showCalculator = false }
                            }
                        )
                        .padding(.leading, 22)
                        .padding(.top, topPopoverInset)
                        Spacer()
                    }
                    Spacer()
                }
                .transition(.inkMaterialize(anchor: .topLeading, reduceMotion: reduceMotion))
                .zIndex(24)
            }

            // Floating Timer Overlay (Stopwatch & Pomodoro Countdown — staggered away from Calculator!)
            if showTimer {
                let timerOriginX: CGFloat = showCalculator ? min(360, max(22, geo.size.width * 0.34)) : 22
                let timerOriginY: CGFloat = showCalculator ? (topPopoverInset + 28) : topPopoverInset
                VStack {
                    HStack {
                        FloatingTimerView(
                            controller: focusTimer,
                            containerSize: geo.size,
                            originInset: CGSize(width: timerOriginX, height: timerOriginY)
                        ) {
                            withAnimation(InkMotion.adaptive(InkMotion.popover, reduceMotion: reduceMotion)) { showTimer = false }
                        }
                        .padding(.leading, timerOriginX)
                        .padding(.top, timerOriginY)
                        Spacer()
                    }
                    Spacer()
                }
                .transition(.inkMaterialize(anchor: .topLeading, reduceMotion: reduceMotion))
                .zIndex(25)
            }

            // Floating Audio Recorder Popover
            if showAudioPopover {
                ZStack {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(.snappy) { showAudioPopover = false }
                        }
                    VStack {
                        HStack {
                            Spacer()
                            AudioRecorderPopoverView(
                                audioService: audioService,
                                recordings: currentDraft.recordings,
                                onStartRecording: {
                                    let pair = store.newAudioRecordingURL()
                                    audioService.startRecording(targetURL: pair.url, fileName: pair.fileName)
                                },
                                onStopRecording: {
                                    if let item = audioService.stopRecording() {
                                        store.mutateDraft(id: draftId) { copy in
                                            copy.recordings.insert(item, at: 0)
                                        }
                                    }
                                },
                                onTogglePlay: { rec in
                                    audioService.togglePlayback(recording: rec, fileURL: store.audioURL(named: rec.fileName))
                                },
                                onRename: { rec, newTitle in
                                    store.mutateDraft(id: draftId) { copy in
                                        if let idx = copy.recordings.firstIndex(where: { $0.id == rec.id }) {
                                            copy.recordings[idx].title = newTitle
                                        }
                                    }
                                },
                                onDelete: { rec in
                                    audioService.stopPlayback()
                                    store.deleteAudioFile(named: rec.fileName)
                                    store.mutateDraft(id: draftId) { copy in
                                        copy.recordings.removeAll { $0.id == rec.id }
                                    }
                                },
                                onClose: { withAnimation(.snappy) { showAudioPopover = false } }
                            )
                            .padding(.trailing, rightPopoverTrail)
                            .padding(.top, topPopoverInset)
                        }
                        Spacer()
                    }
                }
                .transition(.inkMaterialize(anchor: .topTrailing, reduceMotion: reduceMotion))
                .zIndex(27)
            }

            // Persistent Floating AI Assistant Popover (kept alive after first open -> ZERO WebView reload on hide/reopen!)
            if hasActivatedAIAssistant || showAIAssistant {
                VStack {
                    HStack {
                        Spacer()
                        AIAssistantPopoverView(
                            settings: store.settings,
                            aiMode: Binding(
                                get: { store.settings.preferredAIMode },
                                set: { store.settings.preferredAIMode = $0 }
                            ),
                            doubaoCustomPrompt: Binding(
                                get: { store.settings.doubaoCustomPrompt },
                                set: { store.settings.doubaoCustomPrompt = $0 }
                            ),
                            doubaoUseDesktopUA: Binding(
                                get: { store.settings.doubaoUseDesktopUA },
                                set: { store.settings.doubaoUseDesktopUA = $0 }
                            ),
                            containerSize: geo.size,
                            isPanelVisible: showAIAssistant,
                            externalLayoutMode: Binding(
                                get: { store.settings.aiDefaultLayoutMode },
                                set: { store.settings.aiDefaultLayoutMode = $0 }
                            ),
                            externalSideDockWidth: Binding(
                                get: { store.settings.aiSideDockWidth },
                                set: { store.settings.aiSideDockWidth = $0 }
                            ),
                            draftSyncId: draftId,
                            persistedMessages: currentDraft.aiChatHistory,
                            onMessagesChanged: { updated in
                                store.updateAIChatHistory(updated, for: draftId)
                            },
                            persistedDoubaoMessages: currentDraft.doubaoChatHistory,
                            onDoubaoMessagesChanged: { updated in
                                store.updateDoubaoChatHistory(updated, for: draftId)
                            },
                            doubaoController: .shared,
                            canvasContextProvider: {
                                await buildCanvasContextForAI()
                            },
                            fullCanvasContextProvider: {
                                await buildCanvasContextForAI(ignoreLassoSelection: true)
                            },
                            canvasSnapshotProvider: {
                                canvasController.captureVisibleViewportImage()
                            },
                            lassoSnapshotImage: lassoAISnapshotImage,
                            lassoSnapshotId: lassoSnapshotId,
                            selectionBanner: lassoAIContextText,
                            onClearSelection: {
                                lassoAIContextText = nil
                                lassoAISnapshotImage = nil
                                lassoSnapshotId = nil
                                lastLassoWorldRect = nil
                            },
                            onInsertTextToCanvas: { text in
                                insertTextItem(text: text, isSticky: true, stickyColorHex: "#FFFFFF")
                            },
                            onInsertStickyToCanvas: { text in
                                insertTextItem(text: text, isSticky: true, stickyColorHex: "#FFF3B0")
                            },
                            onInsertMindMapToCanvas: { md in
                                insertMindMapFromMarkdown(md)
                            },
                            onInsertFormulaToCanvas: { formula in
                                insertFormulaItem(formula: formula)
                            },
                            onInsertTableToCanvas: { title, rows in
                                insertTableItem(title: title, rows: rows)
                            },
                            onInsertStudyCardToCanvas: { card in
                                insertStudyCards([card])
                            },
                            onInsertStudyCardsDeckToCanvas: { cards in
                                insertStudyCards(cards)
                            },
                            onOpenAISettings: {
                                settingsInitialSection = .ai
                                showSettingsModal = true
                            },
                            onSettingsChanged: {
                                store.saveSettings()
                            },
                            onClose: {
                                lassoAIContextText = nil
                                lassoAISnapshotImage = nil
                                withAnimation(.snappy) { showAIAssistant = false }
                            }
                        )
                        .padding(.trailing, 14)
                        .padding(.top, 14)
                    }
                    Spacer()
                }
                .opacity(showAIAssistant ? 1 : 0)
                .scaleEffect(showAIAssistant ? 1.0 : 0.96, anchor: .topTrailing)
                .allowsHitTesting(showAIAssistant)
                .animation(InkMotion.adaptive(InkMotion.popover, reduceMotion: reduceMotion), value: showAIAssistant)
                .zIndex(26)
            }

            // Multi-Page PDF / Word Layout Direction Picker Overlay
            if let stagedImport = pendingCanvasImportFile {
                let isVerticalCanvas = (currentDraft.sizePreset == .verticalInfinite || currentDraft.kind == .vertical)
                Color.black.opacity(0.24)
                    .ignoresSafeArea()
                    .onTapGesture {
                        store.cleanupFileCardIfUnreferenced(stagedImport.fileName)
                        pendingCanvasImportFile = nil
                        pendingCanvasImportPoint = nil
                    }
                    .zIndex(54)

                ImportLayoutPickerView(
                    fileName: stagedImport.displayName,
                    fileExtension: stagedImport.fileExtension,
                    initialDirection: isVerticalCanvas ? .vertical : store.settings.scanLayoutDirection,
                    showPDFNotebookOption: false,
                    isVerticalInfiniteCanvas: isVerticalCanvas,
                    onConfirm: { direction, setAsDefault, _ in
                        let targetCenter = pendingCanvasImportPoint ?? canvasController.currentViewportCenter()
                        pendingCanvasImportFile = nil
                        pendingCanvasImportPoint = nil
                        if !isVerticalCanvas || direction == .vertical {
                            store.settings.scanLayoutDirection = direction
                        }
                        if setAsDefault {
                            store.settings.askImportLayoutDirection = false
                        }
                        store.saveSettings()
                        executePasteStagedFile(stagedImport, at: targetCenter, layoutDirection: direction)
                    },
                    onCancel: {
                        store.cleanupFileCardIfUnreferenced(stagedImport.fileName)
                        pendingCanvasImportFile = nil
                        pendingCanvasImportPoint = nil
                    }
                )
                .transition(.inkMaterialize(anchor: .center, reduceMotion: reduceMotion))
                .zIndex(55)
            }

            // Floating Mind Map Popover (top-right)
            if showMindMapPopover {
                ZStack {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(.snappy) { showMindMapPopover = false }
                        }
                    VStack {
                        HStack {
                            Spacer()
                            MindMapPopoverView(
                                onCreateOnCanvas: {
                                    insertDefaultMindMap()
                                },
                                onImportMarkdownText: { md in
                                    insertMindMapFromMarkdown(md)
                                },
                                onClose: {
                                    withAnimation(.snappy) { showMindMapPopover = false }
                                }
                            )
                            .padding(.trailing, rightPopoverTrail)
                            .padding(.top, topPopoverInset)
                        }
                        Spacer()
                    }
                }
                .transition(.inkMaterialize(anchor: .topTrailing, reduceMotion: reduceMotion))
                .zIndex(27)
            }

                    if showStickerPopover {
                        ZStack {
                            Color.black.opacity(0.001)
                                .ignoresSafeArea()
                                .onTapGesture {
                                    pendingInsertCanvasPoint = nil
                                    withAnimation(.snappy) { showStickerPopover = false }
                                }
                            VStack {
                                HStack {
                                    Spacer()
                                    StickerLibraryPopoverView(
                                        onSelectSticker: { text, symbol, colorHex, isBadge in
                                            let pt = pendingInsertCanvasPoint
                                            pendingInsertCanvasPoint = nil
                                            insertStickerItem(text: text, symbol: symbol, colorHex: colorHex, isBadge: isBadge, at: pt)
                                        },
                                        onClose: {
                                            pendingInsertCanvasPoint = nil
                                            withAnimation(.snappy) { showStickerPopover = false }
                                        }
                                    )
                                    .environmentObject(store)
                                    .padding(.trailing, rightPopoverTrail)
                                    .padding(.top, topPopoverInset)
                                }
                                Spacer()
                            }
                        }
                        .transition(.inkMaterialize(anchor: .topTrailing, reduceMotion: reduceMotion))
                        .zIndex(27)
                    }

            // Floating Visual Paper Template & Theme Picker
            if showTemplatePopover {
                ZStack {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(.snappy) { showTemplatePopover = false }
                        }
                    VStack {
                        HStack {
                            Spacer()
                            PaperTemplatePickerView(
                                currentTheme: currentDraft.canvasTheme,
                                currentStyle: currentDraft.paperStyle,
                                onSelectTheme: { theme in
                                    store.mutateDraft(id: draftId) { copy in
                                        copy.canvasTheme = theme
                                    }
                                    if theme.isDark && selectedColorHex.uppercased() == "#1C1C1E" {
                                        selectedColorHex = "#5AC8FA"
                                    }
                                    store.regenerateThumbnail(for: currentDraft, drawing: drawing)
                                },
                                onSelectStyle: { style in
                                    store.mutateDraft(id: draftId) { copy in
                                        copy.paperStyle = style
                                    }
                                },
                                onClose: {
                                    withAnimation(.snappy) { showTemplatePopover = false }
                                }
                            )
                            .environmentObject(store)
                            .padding(.trailing, rightPopoverTrail)
                            .padding(.top, topPopoverInset)
                        }
                        Spacer()
                    }
                }
                .transition(.inkMaterialize(anchor: .topTrailing, reduceMotion: reduceMotion))
                .zIndex(27)
            }

            // Floating Search / OCR Popover
            if showSearchPopover {
                ZStack {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(.snappy) { showSearchPopover = false }
                        }
                    VStack {
                        HStack {
                            Spacer()
                            searchOCRCard
                                .padding(.trailing, rightPopoverTrail)
                                .padding(.top, topPopoverInset)
                        }
                        Spacer()
                    }
                }
                .transition(.inkMaterialize(anchor: .topTrailing, reduceMotion: reduceMotion))
                .zIndex(27)
            }
                } // end inner ZStack
                .coordinateSpace(name: "WorkspaceSpace")
            } // end GeometryReader
            .zIndex(20)

            // Full-Screen Liquid Glass Image Preview Lightbox (triggered by Eye button on selected image)
            if let img = previewingImage {
                ZStack {
                    Color.black.opacity(0.76)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(InkMotion.adaptive(InkMotion.popover, reduceMotion: reduceMotion)) {
                                previewingImage = nil
                            }
                        }

                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: .black.opacity(0.4), radius: 24, y: 12)
                        .padding(44)

                    VStack {
                        HStack {
                            Spacer()
                            Button {
                                withAnimation(InkMotion.adaptive(InkMotion.popover, reduceMotion: reduceMotion)) {
                                    previewingImage = nil
                                }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.headline.bold())
                                    .foregroundStyle(.white)
                                    .frame(width: 44, height: 44)
                                    .background(Color.white.opacity(0.18), in: Circle())
                            }
                            .buttonStyle(.tactile(0.90))
                            .padding(24)
                        }
                        Spacer()
                    }
                }
                .transition(.inkMaterialize(anchor: .center, reduceMotion: reduceMotion))
                .zIndex(90)
            }
        } // end root ZStack
    }

    // MARK: - Fluid Long-Press-to-Drag & 4-Edge Magnetic Docking Navigation Bars

    private var toolbarCornerRadius: CGFloat {
        store.settings.toolbarCornerStyle == .capsule ? 30 : 16
    }

    private func toolButtonSide(for containerSize: CGSize, isVertical: Bool, isRightBar: Bool) -> CGFloat {
        if isVertical {
            let itemCount: CGFloat = isRightBar ? 15.6 : 11.4
            let available = max(320, containerSize.height - 150)
            let maxSide: CGFloat = isRightBar ? 40 : 42
            return min(maxSide, max(30, floor(available / itemCount)))
        } else {
            if containerSize.width >= 1180 { return 42 }
            if containerSize.width >= 1020 { return 37 }
            if containerSize.width >= 880 { return 34 }
            if containerSize.width >= 760 { return 32 }
            return 30
        }
    }

    private func detectMagneticEdge(at point: CGPoint, in size: CGSize) -> ToolbarDockEdge? {
        let sideThreshold: CGFloat = min(130, size.width * 0.14)
        let verticalThreshold: CGFloat = min(115, size.height * 0.14)

        let distLeft = point.x
        let distRight = size.width - point.x
        let distTop = point.y
        let distBottom = size.height - point.y

        var candidates: [(ToolbarDockEdge, CGFloat)] = []
        if distLeft <= sideThreshold { candidates.append((.left, distLeft)) }
        if distRight <= sideThreshold { candidates.append((.right, distRight)) }
        if distTop <= verticalThreshold { candidates.append((.top, distTop)) }
        if distBottom <= verticalThreshold { candidates.append((.bottom, distBottom)) }

        return candidates.min(by: { $0.1 < $1.1 })?.0
    }

    private func clampCenter(_ raw: CGPoint, itemSize: CGSize, in containerSize: CGSize) -> CGPoint {
        let padX: CGFloat = 14
        let padTop: CGFloat = 14
        let padBottom: CGFloat = 16
        let halfW = itemSize.width / 2
        let halfH = itemSize.height / 2
        let minX = min(containerSize.width / 2, padX + halfW)
        let maxX = max(containerSize.width / 2, containerSize.width - padX - halfW)
        let minY = min(containerSize.height / 2, padTop + halfH)
        let maxY = max(containerSize.height / 2, containerSize.height - padBottom - halfH)
        return CGPoint(
            x: min(max(raw.x, minX), maxX),
            y: min(max(raw.y, minY), maxY)
        )
    }

    private func barsShareHorizontalEdge(_ edge: ToolbarDockEdge) -> Bool {
        store.settings.showPenBox
            && leftDockEdge == edge
            && rightDockEdge == edge
            && !isLeftBarCollapsed
            && !isRightBarCollapsed
            && !isDraggingLeftBar
            && !isDraggingRightBar
    }

    private func horizontalBarsFitSideBySide(in containerSize: CGSize) -> Bool {
        let lw = leftBarMeasuredSize.width
        let rw = rightBarMeasuredSize.width
        return (lw + rw + 52) <= containerSize.width
    }

    private func resolvedLeftBarCenter(in containerSize: CGSize) -> CGPoint {
        if isDraggingLeftBar, let finger = leftDragLocation {
            return clampCenter(finger, itemSize: CGSize(width: 60, height: 60), in: containerSize)
        }
        let isCircle = isLeftBarCollapsed
        let size = isCircle ? CGSize(width: 60, height: 60) : leftBarMeasuredSize

        let raw: CGPoint
        switch leftDockEdge {
        case .top:
            if barsShareHorizontalEdge(.top) && !horizontalBarsFitSideBySide(in: containerSize) {
                raw = CGPoint(x: containerSize.width / 2, y: 106)
            } else {
                raw = CGPoint(x: 16 + size.width / 2, y: 40)
            }
        case .bottom:
            // Keep clear of the bottom-left zoom badge and bottom-right PPT views capsule
            let bottomSafeY = containerSize.height - 96
            if barsShareHorizontalEdge(.bottom) && !horizontalBarsFitSideBySide(in: containerSize) {
                raw = CGPoint(x: containerSize.width / 2, y: bottomSafeY - 64)
            } else if barsShareHorizontalEdge(.bottom) {
                raw = CGPoint(x: 16 + size.width / 2, y: bottomSafeY)
            } else if rightDockEdge == .bottom && !isDraggingRightBar {
                raw = CGPoint(x: 16 + size.width / 2, y: bottomSafeY)
            } else {
                raw = CGPoint(x: containerSize.width / 2, y: bottomSafeY)
            }
        case .left:
            raw = CGPoint(x: 16 + size.width / 2, y: containerSize.height / 2)
        case .right:
            let otherWidth: CGFloat = isRightBarCollapsed ? 60 : rightBarMeasuredSize.width
            let offsetInward: CGFloat = (rightDockEdge == .right && !isDraggingRightBar) ? (otherWidth + 12) : 0
            raw = CGPoint(x: containerSize.width - 16 - size.width / 2 - offsetInward, y: containerSize.height / 2)
        case .floating(let pt):
            raw = pt
        }
        return clampCenter(raw, itemSize: size, in: containerSize)
    }

    private func resolvedRightBarCenter(in containerSize: CGSize) -> CGPoint {
        if isDraggingRightBar, let finger = rightDragLocation {
            return clampCenter(finger, itemSize: CGSize(width: 60, height: 60), in: containerSize)
        }
        let isCircle = isRightBarCollapsed
        let size = isCircle ? CGSize(width: 60, height: 60) : rightBarMeasuredSize

        let raw: CGPoint
        switch rightDockEdge {
        case .top:
            if barsShareHorizontalEdge(.top) && !horizontalBarsFitSideBySide(in: containerSize) {
                raw = CGPoint(x: containerSize.width / 2, y: 40)
            } else {
                raw = CGPoint(x: containerSize.width - 16 - size.width / 2, y: 40)
            }
        case .bottom:
            let bottomSafeY = containerSize.height - 96
            if barsShareHorizontalEdge(.bottom) && !horizontalBarsFitSideBySide(in: containerSize) {
                raw = CGPoint(x: containerSize.width / 2, y: bottomSafeY)
            } else if barsShareHorizontalEdge(.bottom) {
                raw = CGPoint(x: containerSize.width - 16 - size.width / 2, y: bottomSafeY)
            } else if store.settings.showPenBox && leftDockEdge == .bottom && !isDraggingLeftBar {
                raw = CGPoint(x: containerSize.width - 16 - size.width / 2, y: bottomSafeY)
            } else {
                raw = CGPoint(x: containerSize.width / 2, y: bottomSafeY)
            }
        case .right:
            raw = CGPoint(x: containerSize.width - 16 - size.width / 2, y: containerSize.height / 2)
        case .left:
            let otherWidth: CGFloat = isLeftBarCollapsed ? 60 : leftBarMeasuredSize.width
            let offsetInward: CGFloat = (store.settings.showPenBox && leftDockEdge == .left && !isDraggingLeftBar) ? (otherWidth + 12) : 0
            raw = CGPoint(x: 16 + size.width / 2 + offsetInward, y: containerSize.height / 2)
        case .floating(let pt):
            raw = pt
        }
        return clampCenter(raw, itemSize: size, in: containerSize)
    }

    private func resolvedPenInspectorCenter(in containerSize: CGSize) -> CGPoint {
        let anchor = resolvedLeftBarCenter(in: containerSize)
        let cardW: CGFloat = 320
        let cardH: CGFloat = 390
        let raw: CGPoint
        switch leftDockEdge {
        case .left:
            raw = CGPoint(x: anchor.x + leftBarMeasuredSize.width / 2 + cardW / 2 + 16, y: anchor.y)
        case .right:
            raw = CGPoint(x: anchor.x - leftBarMeasuredSize.width / 2 - cardW / 2 - 16, y: anchor.y)
        case .bottom:
            raw = CGPoint(x: anchor.x, y: anchor.y - leftBarMeasuredSize.height / 2 - cardH / 2 - 16)
        case .top, .floating:
            let preferBelow = anchor.y + leftBarMeasuredSize.height / 2 + cardH / 2 + 14
            let y = preferBelow < containerSize.height - 16 ? preferBelow : max(cardH / 2 + 16, anchor.y - leftBarMeasuredSize.height / 2 - cardH / 2 - 14)
            raw = CGPoint(x: anchor.x, y: y)
        }
        return clampCenter(raw, itemSize: CGSize(width: cardW, height: cardH), in: containerSize)
    }

    // MARK: - Magnetic Edge Dock Ghost Preview

    @ViewBuilder
    private func dockEdgeGhostPreview(for edge: ToolbarDockEdge, in containerSize: CGSize) -> some View {
        let isVertical = edge.isVertical
        let previewW: CGFloat = isVertical ? 60 : min(440, containerSize.width * 0.42)
        let previewH: CGFloat = isVertical ? min(440, containerSize.height * 0.56) : 58

        let pos: CGPoint = {
            switch edge {
            case .left: return CGPoint(x: 16 + previewW / 2, y: containerSize.height / 2)
            case .right: return CGPoint(x: containerSize.width - 16 - previewW / 2, y: containerSize.height / 2)
            case .top: return CGPoint(x: containerSize.width / 2, y: 40)
            case .bottom: return CGPoint(x: containerSize.width / 2, y: containerSize.height - 96)
            case .floating(let p): return p
            }
        }()

        ZStack {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(Color.accentColor.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .strokeBorder(
                            Color.accentColor.opacity(0.65),
                            style: StrokeStyle(lineWidth: 2, dash: [7, 5])
                        )
                )
                .frame(width: previewW, height: previewH)

            Text(edge.previewLabel)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .liquidGlassPill(interactive: false)
                .offset(
                    x: edge == .left ? 82 : (edge == .right ? -82 : 0),
                    y: edge == .top ? 50 : (edge == .bottom ? -50 : 0)
                )
        }
        .position(pos)
    }

    // MARK: - Persistent Morphing Left Pen Navigation Bar

    private func leftFloatingNavigationView(in containerSize: CGSize) -> some View {
        let showCircle = isLeftBarCollapsed || isDraggingLeftBar
        let isVertical = leftDockEdge.isVertical

        return ZStack {
            if showCircle {
                ZStack {
                    if [.pen, .fountainPen, .pencil, .highlighter, .eraser].contains(activeTool) {
                        RealisticPenGraphicView(
                            tool: activeTool,
                            accentColor: Color(hex: colorHexForTool(activeTool)),
                            isSelected: false,
                            sizeScale: 1.12,
                            rotationDegrees: 0
                        )
                        .frame(width: 34, height: 38)
                    } else {
                        Image(systemName: activeTool.systemImage)
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .frame(width: 60, height: 60)
                .overlay(alignment: .bottomTrailing) {
                    Circle()
                        .fill(activeTool == .eraser ? Color.pink : Color(hex: selectedColorHex))
                        .frame(width: 15, height: 15)
                        .overlay(Circle().stroke(Color.white, lineWidth: 2))
                        .offset(x: -5, y: -5)
                }
                .transition(.inkMaterialize(anchor: .center, reduceMotion: reduceMotion))
            } else {
                leftToolCapsuleContent(in: containerSize, isVertical: isVertical)
                    .transition(.inkMaterialize(anchor: .center, reduceMotion: reduceMotion))
            }
        }
        .liquidGlass(
            in: RoundedRectangle(cornerRadius: showCircle ? 30 : toolbarCornerRadius, style: .continuous),
            interactive: false
        )
        .liquidGlassMorphID("leftToolbarMorph", in: glassMorphNamespace)
        .scaleEffect(isDraggingLeftBar ? 1.08 : (isLeftBarHolding ? 0.96 : 1.0))
        .animation(InkMotion.adaptive(InkMotion.drawer, reduceMotion: reduceMotion), value: showCircle)
        .animation(InkMotion.adaptive(InkMotion.popover, reduceMotion: reduceMotion), value: isDraggingLeftBar)
        .animation(InkMotion.tactilePress, value: isLeftBarHolding)
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.30, maximumDistance: 14)
                .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("WorkspaceSpace")))
                .updating($isLeftBarLongPressActive) { _, state, _ in
                    state = true
                }
                .onChanged { value in
                    guard !isLeftBarCollapsed else { return }
                    switch value {
                    case .first(true):
                        if inspectingTool == nil {
                            isLeftBarHolding = true
                        }
                    case .second(true, let drag):
                        // If user long-pressed an individual pen to open Color/Thickness Inspector, skip bar drag!
                        guard inspectingTool == nil else {
                            isLeftBarHolding = false
                            return
                        }
                        if !isDraggingLeftBar {
                            triggerMediumHaptic()
                            closeAllTopPopovers()
                            isLeftBarHolding = false
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.75)) {
                                isDraggingLeftBar = true
                            }
                        }
                        if let drag {
                            leftDragLocation = drag.location
                            let hovered = detectMagneticEdge(at: drag.location, in: containerSize)
                            if hovered != leftHoverEdge {
                                if hovered != nil {
                                    UISelectionFeedbackGenerator().selectionChanged()
                                }
                                withAnimation(.spring(response: 0.26, dampingFraction: 0.80)) {
                                    leftHoverEdge = hovered
                                }
                            }
                        }
                    default:
                        break
                    }
                }
                .onEnded { value in
                    isLeftBarHolding = false
                    guard isDraggingLeftBar else { return }
                    if case .second(true, let drag) = value {
                        let dropPt = drag?.location ?? leftDragLocation ?? resolvedLeftBarCenter(in: containerSize)
                        let predictedPt = drag?.predictedEndLocation ?? dropPt
                        let moved = drag.map { hypot($0.translation.width, $0.translation.height) } ?? 0
                        commitLeftBarDrop(at: dropPt, predicted: predictedPt, movedDistance: moved, in: containerSize)
                    } else {
                        withAnimation(InkMotion.adaptive(InkMotion.momentumSnap, reduceMotion: reduceMotion)) {
                            isDraggingLeftBar = false
                            leftDragLocation = nil
                            leftHoverEdge = nil
                        }
                    }
                }
        )
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("WorkspaceSpace"))
                .updating($isLeftBarCollapsedDragActive) { _, state, _ in
                    state = true
                }
                .onChanged { value in
                    guard isLeftBarCollapsed else { return }
                    let dist = hypot(value.translation.width, value.translation.height)
                    if dist > 4 {
                        if !isDraggingLeftBar {
                            triggerLightHaptic()
                            withAnimation(InkMotion.adaptive(InkMotion.popover, reduceMotion: reduceMotion)) {
                                isDraggingLeftBar = true
                            }
                        }
                        leftDragLocation = value.location
                        let hovered = detectMagneticEdge(at: value.location, in: containerSize)
                        if hovered != leftHoverEdge {
                            if hovered != nil { UISelectionFeedbackGenerator().selectionChanged() }
                            withAnimation(InkMotion.adaptive(InkMotion.popover, reduceMotion: reduceMotion)) {
                                leftHoverEdge = hovered
                            }
                        }
                    }
                }
                .onEnded { value in
                    guard isLeftBarCollapsed else { return }
                    let dist = hypot(value.translation.width, value.translation.height)
                    if dist < 6 && !isDraggingLeftBar {
                        triggerLightHaptic()
                        withAnimation(InkMotion.adaptive(InkMotion.drawer, reduceMotion: reduceMotion)) {
                            isLeftBarCollapsed = false
                        }
                    } else {
                        commitLeftBarDrop(at: value.location, predicted: value.predictedEndLocation, movedDistance: dist, in: containerSize)
                    }
                },
            including: isLeftBarCollapsed ? .all : .subviews
        )
    }

    private func commitLeftBarDrop(at dropPt: CGPoint, predicted: CGPoint, movedDistance: CGFloat, in containerSize: CGSize) {
        let wasDockedEdge: Bool
        if case .floating = leftDockEdge { wasDockedEdge = false } else { wasDockedEdge = true }
        let wasCollapsed = isLeftBarCollapsed
        let projectedPt = InkPhysics.blendedDropPoint(current: dropPt, predicted: predicted)
        let snapped = detectMagneticEdge(at: projectedPt, in: containerSize) ?? detectMagneticEdge(at: dropPt, in: containerSize)
        withAnimation(InkMotion.adaptive(InkMotion.momentumSnap, reduceMotion: reduceMotion)) {
            isDraggingLeftBar = false
            leftDragLocation = nil
            leftHoverEdge = nil
            if let snapped {
                leftDockEdge = snapped
                isLeftBarCollapsed = false
                triggerLightHaptic()
            } else if wasDockedEdge && !wasCollapsed && movedDistance <= 14 {
                // Ignore tiny hand jitter when already docked on a screen edge
                isLeftBarCollapsed = false
            } else if movedDistance > 20 {
                leftDockEdge = .floating(dropPt)
                isLeftBarCollapsed = false
            } else {
                leftDockEdge = .floating(dropPt)
                isLeftBarCollapsed = true
            }
        }
    }

    // MARK: - Persistent Morphing Right Action Navigation Bar

    private func rightFloatingNavigationView(in containerSize: CGSize) -> some View {
        let showCircle = isRightBarCollapsed || isDraggingRightBar
        let isVertical = rightDockEdge.isVertical

        return ZStack {
            if showCircle {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 60, height: 60)
                    .transition(.inkMaterialize(anchor: .center, reduceMotion: reduceMotion))
            } else {
                rightActionCapsuleContent(in: containerSize, isVertical: isVertical)
                    .transition(.inkMaterialize(anchor: .center, reduceMotion: reduceMotion))
            }
        }
        .liquidGlass(
            in: RoundedRectangle(cornerRadius: showCircle ? 30 : toolbarCornerRadius, style: .continuous),
            interactive: false
        )
        .liquidGlassMorphID("rightToolbarMorph", in: glassMorphNamespace)
        .scaleEffect(isDraggingRightBar ? 1.08 : (isRightBarHolding ? 0.96 : 1.0))
        .animation(InkMotion.adaptive(InkMotion.drawer, reduceMotion: reduceMotion), value: showCircle)
        .animation(InkMotion.adaptive(InkMotion.popover, reduceMotion: reduceMotion), value: isDraggingRightBar)
        .animation(InkMotion.tactilePress, value: isRightBarHolding)
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.28, maximumDistance: 14)
                .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("WorkspaceSpace")))
                .updating($isRightBarLongPressActive) { _, state, _ in
                    state = true
                }
                .onChanged { value in
                    guard !isRightBarCollapsed else { return }
                    switch value {
                    case .first(true):
                        isRightBarHolding = true
                    case .second(true, let drag):
                        if !isDraggingRightBar {
                            triggerMediumHaptic()
                            closeAllTopPopovers()
                            isRightBarHolding = false
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.75)) {
                                isDraggingRightBar = true
                            }
                        }
                        if let drag {
                            rightDragLocation = drag.location
                            let hovered = detectMagneticEdge(at: drag.location, in: containerSize)
                            if hovered != rightHoverEdge {
                                if hovered != nil {
                                    UISelectionFeedbackGenerator().selectionChanged()
                                }
                                withAnimation(.spring(response: 0.26, dampingFraction: 0.80)) {
                                    rightHoverEdge = hovered
                                }
                            }
                        }
                    default:
                        break
                    }
                }
                .onEnded { value in
                    isRightBarHolding = false
                    guard isDraggingRightBar else { return }
                    if case .second(true, let drag) = value {
                        let dropPt = drag?.location ?? rightDragLocation ?? resolvedRightBarCenter(in: containerSize)
                        let predictedPt = drag?.predictedEndLocation ?? dropPt
                        let moved = drag.map { hypot($0.translation.width, $0.translation.height) } ?? 0
                        commitRightBarDrop(at: dropPt, predicted: predictedPt, movedDistance: moved, in: containerSize)
                    } else {
                        withAnimation(InkMotion.adaptive(InkMotion.momentumSnap, reduceMotion: reduceMotion)) {
                            isDraggingRightBar = false
                            rightDragLocation = nil
                            rightHoverEdge = nil
                        }
                    }
                }
        )
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("WorkspaceSpace"))
                .updating($isRightBarCollapsedDragActive) { _, state, _ in
                    state = true
                }
                .onChanged { value in
                    guard isRightBarCollapsed else { return }
                    let dist = hypot(value.translation.width, value.translation.height)
                    if dist > 4 {
                        if !isDraggingRightBar {
                            triggerLightHaptic()
                            withAnimation(InkMotion.adaptive(InkMotion.popover, reduceMotion: reduceMotion)) {
                                isDraggingRightBar = true
                            }
                        }
                        rightDragLocation = value.location
                        let hovered = detectMagneticEdge(at: value.location, in: containerSize)
                        if hovered != rightHoverEdge {
                            if hovered != nil { UISelectionFeedbackGenerator().selectionChanged() }
                            withAnimation(InkMotion.adaptive(InkMotion.popover, reduceMotion: reduceMotion)) {
                                rightHoverEdge = hovered
                            }
                        }
                    }
                }
                .onEnded { value in
                    guard isRightBarCollapsed else { return }
                    let dist = hypot(value.translation.width, value.translation.height)
                    if dist < 6 && !isDraggingRightBar {
                        triggerLightHaptic()
                        withAnimation(InkMotion.adaptive(InkMotion.drawer, reduceMotion: reduceMotion)) {
                            isRightBarCollapsed = false
                        }
                    } else {
                        commitRightBarDrop(at: value.location, predicted: value.predictedEndLocation, movedDistance: dist, in: containerSize)
                    }
                },
            including: isRightBarCollapsed ? .all : .subviews
        )
    }

    private func commitRightBarDrop(at dropPt: CGPoint, predicted: CGPoint, movedDistance: CGFloat, in containerSize: CGSize) {
        let wasDockedEdge: Bool
        if case .floating = rightDockEdge { wasDockedEdge = false } else { wasDockedEdge = true }
        let wasCollapsed = isRightBarCollapsed
        let projectedPt = InkPhysics.blendedDropPoint(current: dropPt, predicted: predicted)
        let snapped = detectMagneticEdge(at: projectedPt, in: containerSize) ?? detectMagneticEdge(at: dropPt, in: containerSize)
        withAnimation(InkMotion.adaptive(InkMotion.momentumSnap, reduceMotion: reduceMotion)) {
            isDraggingRightBar = false
            rightDragLocation = nil
            rightHoverEdge = nil
            if let snapped {
                rightDockEdge = snapped
                isRightBarCollapsed = false
                triggerLightHaptic()
            } else if wasDockedEdge && !wasCollapsed && movedDistance <= 14 {
                // Ignore tiny hand jitter when already docked on a screen edge
                isRightBarCollapsed = false
            } else if movedDistance > 20 {
                rightDockEdge = .floating(dropPt)
                isRightBarCollapsed = false
            } else {
                rightDockEdge = .floating(dropPt)
                isRightBarCollapsed = true
            }
        }
    }

    // MARK: - Left Pen Bar Adaptive Content (Horizontal on Top/Bottom, Vertical on Left/Right!)

    private func leftToolCapsuleContent(in containerSize: CGSize, isVertical: Bool) -> some View {
        let isRealistic = (store.settings.penBoxStyle == .realistic)
        let btnSide = toolButtonSide(for: containerSize, isVertical: isVertical, isRightBar: false)
        let penScale: CGFloat = btnSide >= 40 ? 1.14 : 1.00
        let iconFontSize: CGFloat = btnSide >= 40 ? 18 : 16.5
        let spacing: CGFloat = btnSide >= 40 ? 4 : 2
        let layout = isVertical ? AnyLayout(VStackLayout(spacing: spacing)) : AnyLayout(HStackLayout(spacing: spacing))

        let content = layout {
            // Subtle Visual Drag Handle Indicator (Tap to collapse into compact floating orb; long-press to dock!)
            Button {
                triggerLightHaptic()
                withAnimation(InkMotion.adaptive(InkMotion.drawer, reduceMotion: reduceMotion)) {
                    closeAllTopPopovers()
                    isLeftBarCollapsed = true
                }
            } label: {
                Image(systemName: isVertical ? "ellipsis" : "circle.grid.2x3.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary.opacity(0.75))
                    .frame(width: isVertical ? btnSide : 24, height: isVertical ? 22 : btnSide)
                    .background(Color.primary.opacity(0.05), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("轻点收起为悬浮球；长按拖到屏幕四边或任意位置")

            ForEach(CanvasToolKind.allCases) { tool in
                let isAdjustable = [.pen, .fountainPen, .pencil, .highlighter, .eraser].contains(tool)
                let toolColor = Color(hex: colorHexForTool(tool))

                Group {
                    if isRealistic && isAdjustable {
                        RealisticPenGraphicView(
                            tool: tool,
                            accentColor: toolColor,
                            isSelected: activeTool == tool,
                            sizeScale: penScale,
                            rotationDegrees: leftDockEdge.penRotationDegrees
                        )
                        .frame(
                            width: isVertical ? btnSide + 4 : btnSide - 4,
                            height: isVertical ? btnSide - 4 : btnSide + 4
                        )
                    } else {
                        Image(systemName: tool.systemImage)
                            .font(.system(size: iconFontSize, weight: .semibold))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(activeTool == tool ? Color.accentColor : Color.primary)
                            .frame(width: btnSide, height: btnSide)
                            .background {
                                if activeTool == tool {
                                    Circle()
                                        .fill(Color.accentColor.opacity(0.16))
                                        .overlay(
                                            Circle().strokeBorder(Color.accentColor.opacity(0.32), lineWidth: 0.9)
                                        )
                                        .matchedGeometryEffect(id: "ActiveToolLens", in: glassMorphNamespace)
                                }
                            }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    if activeTool == tool && isAdjustable {
                        withAnimation(.snappy) {
                            inspectingTool = (inspectingTool == tool) ? nil : tool
                        }
                    } else {
                        selectTool(tool)
                        if inspectingTool != nil && isAdjustable {
                            withAnimation(.snappy) { inspectingTool = tool }
                        } else {
                            withAnimation(.snappy) { inspectingTool = nil }
                        }
                    }
                }
                .onLongPressGesture(minimumDuration: 0.24) {
                    if isAdjustable {
                        triggerLightHaptic()
                        selectTool(tool)
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            closeAllTopPopovers()
                            inspectingTool = tool
                        }
                    }
                }
                .help(isAdjustable ? "\(tool.displayName)（长按调节颜色与粗细）" : "\(tool.displayName)（长按并拖动可移动笔盒）")
            }

            if isVertical {
                Divider().frame(width: 22).padding(.vertical, 1)
            } else {
                Divider().frame(height: 22).padding(.horizontal, 1)
            }

            // Quick 1-Tap Favorite Ink Color Dots (wide horizontal OR tall vertical side-dock!)
            if (!isVertical && containerSize.width >= 1080) || (isVertical && containerSize.height >= 640) {
                let isHighlighterActive = (activeTool == .highlighter)
                let quickLimit = isVertical ? 3 : 4
                let quickColors: [String] = isHighlighterActive
                    ? Array(["#FFCC00", "#FF9500", "#34C759", "#5AC8FA"].prefix(quickLimit))
                    : Array((store.settings.favoriteInkColors.isEmpty
                        ? ["#1C1C1E", "#007AFF", "#FF3B30", "#34C759"]
                        : store.settings.favoriteInkColors).prefix(quickLimit))
                let colorLayout = isVertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))

                colorLayout {
                    ForEach(quickColors, id: \.self) { hex in
                        let isSelectedColor = (selectedColorHex.uppercased() == hex.uppercased())
                        Button {
                            let target: CanvasToolKind = [.pen, .fountainPen, .pencil, .highlighter].contains(activeTool)
                                ? activeTool
                                : previousPenTool
                            updateToolConfig(for: target) { $0.colorHex = hex }
                            selectedColorHex = hex
                            selectTool(target)
                            triggerLightHaptic()
                        } label: {
                            LiquidGlassInkBead(
                                color: Color(hex: hex),
                                size: isSelectedColor ? 19 : 16,
                                isSelected: isSelectedColor
                            )
                            .frame(width: isVertical ? btnSide : 26, height: isVertical ? 26 : btnSide)
                            .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("一键切换常用笔色")
                    }
                }
                .padding(.horizontal, isVertical ? 0 : 2)
                .padding(.vertical, isVertical ? 2 : 0)
            }

            // Active Color Swatch Button (Crystal Glass Ink Bead)
            Button {
                let target: CanvasToolKind = [.pen, .fountainPen, .pencil, .highlighter].contains(activeTool) ? activeTool : previousPenTool
                selectTool(target)
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    closeAllTopPopovers()
                    inspectingTool = (inspectingTool == target) ? nil : target
                }
            } label: {
                LiquidGlassInkBead(
                    color: Color(hex: selectedColorHex),
                    size: 21,
                    isSelected: inspectingTool != nil && inspectingTool != .eraser
                )
                .frame(width: btnSide, height: btnSide)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("调节笔墨颜色与粗细")

            // Native Apple PencilKit full floating palette toggle
            Button {
                if activeTool == .select || activeTool == .lasso || activeTool == .laser {
                    selectTool(previousPenTool)
                }
                canvasController.toggleNativeToolPicker()
            } label: {
                Image(systemName: "paintpalette.fill")
                    .font(.system(size: iconFontSize, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(canvasController.isNativeToolPickerVisible ? Color.accentColor : Color.primary)
                    .frame(width: btnSide, height: btnSide)
                    .contentShape(Circle())
                    .background(
                        Circle().fill(canvasController.isNativeToolPickerVisible ? Color.accentColor.opacity(0.16) : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            .help("展开/收起 Apple 原生笔刷盘")
        }
        .padding(.horizontal, isVertical ? 6 : (containerSize.width >= 1180 ? 12 : 8))
        .padding(.vertical, isVertical ? 10 : 6)

        return Group {
            if !isVertical && containerSize.width < 520 {
                ScrollView(.horizontal, showsIndicators: false) {
                    content
                }
                .frame(maxWidth: max(220, containerSize.width - 28))
            } else {
                content
            }
        }
        .background(
            GeometryReader { barGeo in
                Color.clear
                    .onAppear { leftBarMeasuredSize = barGeo.size }
                    .onChange(of: barGeo.size) { _, newSize in
                        if newSize.width > 40 && newSize.height > 40 { leftBarMeasuredSize = newSize }
                    }
            }
        )
    }

    // MARK: - Right Action Bar Adaptive Content (Horizontal on Top/Bottom, Vertical on Left/Right!)

    private func rightActionCapsuleContent(in containerSize: CGSize, isVertical: Bool) -> some View {
        let btnSide = toolButtonSide(for: containerSize, isVertical: isVertical, isRightBar: true)
        let iconFontSize: CGFloat = btnSide >= 38 ? 17.5 : (btnSide >= 34 ? 16 : 14.5)
        let spacing: CGFloat = isVertical ? 2 : (containerSize.width >= 1180 ? 3 : 1.5)
        let layout = isVertical ? AnyLayout(VStackLayout(spacing: spacing)) : AnyLayout(HStackLayout(spacing: spacing))

        let content = layout {
            // Subtle Visual Drag Handle Indicator (Tap to collapse into floating orb; long-press to dock!)
            Button {
                triggerLightHaptic()
                withAnimation(InkMotion.adaptive(InkMotion.drawer, reduceMotion: reduceMotion)) {
                    closeAllTopPopovers()
                    isRightBarCollapsed = true
                }
            } label: {
                Image(systemName: isVertical ? "ellipsis" : "circle.grid.2x3.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary.opacity(0.75))
                    .frame(width: isVertical ? btnSide : 24, height: isVertical ? 20 : btnSide)
                    .background(Color.primary.opacity(0.05), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("轻点收起为悬浮球；长按拖到屏幕四边或任意位置")

            // Back to Home Gallery
            capsuleIconButton(icon: "chevron.left", isActive: false, size: btnSide, fontSize: iconFontSize, help: "返回草稿库") {
                exitWorkspace()
            }

            // Quick toggle between Drawing & Select/Text Edit
            let isNonInkMode = (activeTool == .select || activeTool == .lasso || activeTool == .laser)
            capsuleIconButton(
                icon: isNonInkMode ? "cursorarrow" : "pencil.tip",
                isActive: !isNonInkMode,
                size: btnSide,
                fontSize: iconFontSize,
                help: isNonInkMode ? "当前：非手写模式（点击切回画笔）" : "当前：手写模式（点击切至对象选择）"
            ) {
                selectTool(isNonInkMode ? previousPenTool : .select)
            }

            // AI Assistant (Signature iridescent optical sparkle emblem)
            Button {
                withAnimation(.snappy) {
                    let target = !showAIAssistant
                    closeAllTopPopovers()
                    if target {
                        lassoAIContextText = nil
                        lassoAISnapshotImage = nil
                    }
                    showAIAssistant = target
                }
            } label: {
                Image(systemName: "sparkles")
                    .font(.system(size: iconFontSize, weight: .bold))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [
                                Color(red: 0.12, green: 0.70, blue: 1.0),
                                Color(red: 0.42, green: 0.36, blue: 0.98),
                                Color(red: 0.84, green: 0.32, blue: 0.94)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: btnSide, height: btnSide)
                    .contentShape(Circle())
                    .background(
                        Circle()
                            .fill(
                                showAIAssistant
                                    ? LinearGradient(
                                        colors: [Color.indigo.opacity(0.24), Color.cyan.opacity(0.18)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                    : LinearGradient(colors: [Color.clear, Color.clear], startPoint: .top, endPoint: .bottom)
                            )
                            .overlay(
                                Circle().strokeBorder(
                                    showAIAssistant ? Color.indigo.opacity(0.45) : Color.clear,
                                    lineWidth: 0.95
                                )
                            )
                    )
            }
            .buttonStyle(.liquidGlassPress)
            .help("AI 助手（API & 豆包）")

            // Floating Calculator
            capsuleIconButton(icon: "plus.forwardslash.minus", isActive: showCalculator, size: btnSide, fontSize: iconFontSize, help: "悬浮 AI 计算器") {
                withAnimation(.snappy) { showCalculator.toggle() }
            }

            // Floating Focus Timer (shows live orange dot / active readout even while minimized)
            focusTimerToolbarButton(isVertical: isVertical, btnSide: btnSide, iconFontSize: iconFontSize)

            // Classroom Audio Recorder (adapts cleanly to vertical or horizontal)
            Button {
                withAnimation(.snappy) {
                    let target = !showAudioPopover
                    closeAllTopPopovers()
                    showAudioPopover = target
                }
            } label: {
                Group {
                    if isVertical {
                        VStack(spacing: 1) {
                            Image(systemName: audioService.isRecording ? "waveform.circle.fill" : "mic.fill")
                                .font(.system(size: iconFontSize, weight: .semibold))
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(audioService.isRecording ? Color.red : (showAudioPopover ? Color.accentColor : Color.primary))
                            if audioService.isRecording {
                                Text(AudioRecorderService.formatDuration(audioService.recordingElapsed))
                                    .font(.system(size: 8, weight: .bold).monospacedDigit())
                                    .foregroundStyle(.red)
                            }
                        }
                        .frame(width: btnSide, height: btnSide)
                    } else {
                        HStack(spacing: 4) {
                            Image(systemName: audioService.isRecording ? "waveform.circle.fill" : "mic.fill")
                                .font(.system(size: iconFontSize, weight: .semibold))
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(audioService.isRecording ? Color.red : (showAudioPopover ? Color.accentColor : Color.primary))
                            if audioService.isRecording {
                                Text(AudioRecorderService.formatDuration(audioService.recordingElapsed))
                                    .font(.caption2.bold().monospacedDigit())
                                    .foregroundStyle(.red)
                            }
                        }
                        .padding(.horizontal, audioService.isRecording ? 8 : 0)
                        .frame(minWidth: btnSide, minHeight: btnSide)
                    }
                }
                .contentShape(Capsule())
                .background(
                    Capsule().fill(audioService.isRecording ? Color.red.opacity(0.14) : (showAudioPopover ? Color.accentColor.opacity(0.16) : Color.clear))
                )
            }
            .buttonStyle(.plain)
            .help("课堂录音与倍速回放")

            // Mind Map
            capsuleIconButton(icon: "point.3.connected.trianglepath.dotted", isActive: showMindMapPopover, size: btnSide, fontSize: iconFontSize, help: "思维导图") {
                withAnimation(.snappy) {
                    let target = !showMindMapPopover
                    closeAllTopPopovers()
                    showMindMapPopover = target
                }
            }

            // Stickers & Stamps Library
            capsuleIconButton(icon: "face.smiling", isActive: showStickerPopover, size: btnSide, fontSize: iconFontSize, help: "贴纸与学科素材库") {
                withAnimation(.snappy) {
                    let target = !showStickerPopover
                    closeAllTopPopovers()
                    showStickerPopover = target
                }
            }

            // PhotosPicker Insert Image
            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: iconFontSize, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.primary)
                    .frame(width: btnSide, height: btnSide)
                    .contentShape(Circle())
            }
            .help("插入图片到画布")

            // Unified Undo / Redo (Handwriting + Canvas Objects!)
            capsuleIconButton(icon: "arrow.uturn.backward", isActive: false, size: btnSide, fontSize: iconFontSize, help: "撤销") {
                performUnifiedUndo()
            }
            .disabled(!canPerformUnifiedUndo)
            .opacity(canPerformUnifiedUndo ? 1 : 0.35)

            capsuleIconButton(icon: "arrow.uturn.forward", isActive: false, size: btnSide, fontSize: iconFontSize, help: "重做") {
                performUnifiedRedo()
            }
            .disabled(!canPerformUnifiedRedo)
            .opacity(canPerformUnifiedRedo ? 1 : 0.35)

            // Search / OCR
            capsuleIconButton(icon: "magnifyingglass", isActive: showSearchPopover, size: btnSide, fontSize: iconFontSize, help: "搜索与手写识别") {
                withAnimation(.snappy) {
                    let target = !showSearchPopover
                    closeAllTopPopovers()
                    showSearchPopover = target
                }
            }

            // Quick Insert (+)
            Menu {
                Button {
                    isShowingCanvasFileImporter = true
                } label: {
                    Label("贴入 PDF / Word / Office 文档...", systemImage: "doc.badge.plus")
                }

                Divider()

                Button {
                    insertTextItem(text: "", isSticky: false, stickyColorHex: "#FFFFFF")
                } label: {
                    Label("插入文本框", systemImage: "textformat")
                }

                Button {
                    insertTextItem(text: "便利贴内容...", isSticky: true, stickyColorHex: "#FFF3B0")
                } label: {
                    Label("插入便利贴", systemImage: "note.text")
                }

                Button {
                    insertTapeItem()
                } label: {
                    Label("插入遮挡胶带（背题复习）", systemImage: "rectangle.fill.on.rectangle.fill")
                }

                Button {
                    withAnimation(.snappy) {
                        closeAllTopPopovers()
                        showStickerPopover = true
                    }
                } label: {
                    Label("插入贴纸与学科素材...", systemImage: "face.smiling")
                }

                Button {
                    pendingInsertCanvasPoint = nil
                    showFormulaInputSheet = true
                } label: {
                    Label("插入数学公式卡片", systemImage: "function")
                }

                Button {
                    webURLInput = "https://zh.wikipedia.org"
                    isPromptingWebURL = true
                } label: {
                    Label("插入网页卡片 (Web)...", systemImage: "globe")
                }

                Button {
                    insertTableItem()
                } label: {
                    Label("插入画布表格", systemImage: "tablecells")
                }

                Menu("插入几何形状") {
                    ForEach(CanvasShapeKind.allCases) { kind in
                        Button {
                            insertShapeItem(kind: kind)
                        } label: {
                            Label(kind.displayName, systemImage: kind.systemImage)
                        }
                    }
                }

                Button {
                    insertDefaultMindMap()
                } label: {
                    Label("插入思维导图", systemImage: "point.3.connected.trianglepath.dotted")
                }

                Button {
                    let bm = canvasController.currentBookmark(name: "大头针 \(currentDraft.bookmarks.count + 1)")
                    store.mutateDraft(id: draftId, bumpDate: false) { copy in
                        copy.bookmarks.append(bm)
                    }
                } label: {
                    Label("在当前位置插大头针", systemImage: "mappin.and.ellipse")
                }

                Divider()

                Button {
                    renameInput = currentDraft.title
                    isRenamingDraft = true
                } label: {
                    Label("重命名草稿", systemImage: "pencil")
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: iconFontSize + 1, weight: .bold))
                    .foregroundStyle(.primary)
                    .frame(width: btnSide, height: btnSide)
                    .contentShape(Circle())
            }

            // More & Settings (...)
            Menu {
                Button {
                    withAnimation(.snappy) {
                        closeAllTopPopovers()
                        showTemplatePopover = true
                    }
                } label: {
                    Label("画布配色与学科模板（预览）...", systemImage: "square.grid.2x2")
                }

                Menu("快速切换纸张纹理") {
                    ForEach(PaperStyle.allCases) { style in
                        Button {
                            store.mutateDraft(id: draftId) { copy in
                                copy.paperStyle = style
                            }
                        } label: {
                            Label(
                                style.displayName,
                                systemImage: currentDraft.paperStyle == style ? "checkmark" : style.systemImage
                            )
                        }
                    }
                }

                if !currentDraft.tapeItems.isEmpty {
                    Menu("遮挡胶带控制 (\(currentDraft.tapeItems.count))") {
                        Button {
                            setAllTapes(revealed: true)
                        } label: {
                            Label("全部揭示答案", systemImage: "eye")
                        }
                        Button {
                            setAllTapes(revealed: false)
                        } label: {
                            Label("全部重新遮挡", systemImage: "eye.slash")
                        }
                        Button(role: .destructive) {
                            mutateDraftWithUndo(id: draftId) { copy in
                                copy.tapeItems.removeAll()
                            }
                        } label: {
                            Label("移除所有胶带", systemImage: "trash")
                        }
                    }
                }

                Divider()

                Button {
                    exportPDF()
                } label: {
                    Label("导出高清 PDF", systemImage: "doc.richtext")
                }

                Button {
                    exportPNG()
                } label: {
                    Label("导出高清 PNG 长图", systemImage: "photo")
                }

                Button {
                    exportMarkdown()
                } label: {
                    Label("导出 Markdown (.md)", systemImage: "doc.plaintext")
                }

                Divider()

                Button {
                    store.settings.showRulerTool.toggle()
                    store.saveSettings()
                    let active = store.settings.showRulerTool
                    if active && [.select, .lasso, .laser].contains(activeTool) {
                        selectTool(previousPenTool)
                    }
                    canvasController.setSystemRulerActive(active)
                } label: {
                    Label(store.settings.showRulerTool ? "隐藏标尺" : "显示画布标尺", systemImage: "ruler")
                }

                if store.settings.enablePPTView {
                    Button {
                        withAnimation(.snappy) { isPPTMode.toggle() }
                    } label: {
                        Label(isPPTMode ? "退出 PPT 视图" : "进入 PPT 演示视图", systemImage: "play.rectangle")
                    }
                }

                Button {
                    withAnimation(.snappy) { isCanvasLocked.toggle() }
                    showHandwritingToast(isCanvasLocked ? "已锁定画布缩放与拖动" : "已解锁画布缩放与拖动")
                } label: {
                    Label(isCanvasLocked ? "解锁画布缩放与拖动" : "锁定画布缩放与拖动", systemImage: isCanvasLocked ? "lock.open" : "lock.fill")
                }

                Button {
                    resetTransientDragStates()
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
                        leftDockEdge = .top
                        rightDockEdge = .top
                        isLeftBarCollapsed = false
                        isRightBarCollapsed = false
                    }
                    showHandwritingToast("已重置导航栏至顶部")
                } label: {
                    Label("重置导航栏位置", systemImage: "arrow.counterclockwise")
                }

                Divider()

                Menu {
                    ForEach(StylusInputMode.allCases) { mode in
                        Button {
                            store.settings.stylusInputMode = mode
                            store.saveSettings()
                            showHandwritingToast("已切换：\(mode.rawValue)")
                        } label: {
                            Label(
                                mode.rawValue,
                                systemImage: store.settings.stylusInputMode == mode ? "checkmark" : mode.systemImage
                            )
                        }
                    }
                } label: {
                    Label("手写笔模式：\(store.settings.stylusInputMode.shortTitle)", systemImage: store.settings.stylusInputMode.systemImage)
                }

                Button {
                    settingsInitialSection = nil
                    showSettingsModal = true
                } label: {
                    Label("设置", systemImage: "gearshape")
                }

                Button(role: .destructive) {
                    isConfirmingClear = true
                } label: {
                    Label("清空手写笔迹", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: iconFontSize + 1, weight: .bold))
                    .foregroundStyle(.primary)
                    .frame(width: btnSide, height: btnSide)
                    .contentShape(Circle())
            }
        }
        .padding(.horizontal, isVertical ? 6 : (containerSize.width >= 1180 ? 12 : 8))
        .padding(.vertical, isVertical ? 10 : 6)

        return Group {
            if !isVertical && containerSize.width < 560 {
                ScrollView(.horizontal, showsIndicators: false) {
                    content
                }
                .frame(maxWidth: max(220, containerSize.width - 28))
            } else {
                content
            }
        }
        .background(
            GeometryReader { barGeo in
                Color.clear
                    .onAppear { rightBarMeasuredSize = barGeo.size }
                    .onChange(of: barGeo.size) { _, newSize in
                        if newSize.width > 40 && newSize.height > 40 { rightBarMeasuredSize = newSize }
                    }
            }
        )
    }

    private func closeAllTopPopovers() {
        showAIAssistant = false
        showMindMapPopover = false
        showStickerPopover = false
        showTemplatePopover = false
        showSearchPopover = false
        showAudioPopover = false
        inspectingTool = nil
    }

    private func focusTimerToolbarButton(isVertical: Bool, btnSide: CGFloat, iconFontSize: CGFloat) -> some View {
        let timerAlerting = focusTimer.isAnyRunning || focusTimer.didFinishCountdown
        let compactReadout = showTimer ? nil : focusTimer.activeCompactReadout
        return Button {
            withAnimation(.snappy) { showTimer.toggle() }
        } label: {
            Group {
                if isVertical {
                    VStack(spacing: 1) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "timer")
                                .font(.system(size: iconFontSize, weight: .semibold))
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(timerAlerting ? Color.orange : (showTimer ? Color.accentColor : Color.primary))
                            if timerAlerting {
                                Circle()
                                    .fill(Color.orange)
                                    .frame(width: 6, height: 6)
                                    .offset(x: 2, y: -2)
                            }
                        }
                        if let compactReadout {
                            Text(compactReadout)
                                .font(.system(size: 8, weight: .bold).monospacedDigit())
                                .foregroundStyle(.orange)
                                .lineLimit(1)
                        }
                    }
                    .frame(width: btnSide, height: btnSide)
                } else {
                    HStack(spacing: 4) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "timer")
                                .font(.system(size: iconFontSize, weight: .semibold))
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(timerAlerting ? Color.orange : (showTimer ? Color.accentColor : Color.primary))
                            if timerAlerting {
                                Circle()
                                    .fill(Color.orange)
                                    .frame(width: 6, height: 6)
                                    .offset(x: 2, y: -2)
                            }
                        }
                        if let compactReadout {
                            Text(compactReadout)
                                .font(.caption2.bold().monospacedDigit())
                                .foregroundStyle(.orange)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, compactReadout != nil ? 8 : 0)
                    .frame(minWidth: btnSide, minHeight: btnSide)
                }
            }
            .contentShape(Capsule())
            .background(
                Capsule()
                    .fill(timerAlerting ? Color.orange.opacity(0.15) : (showTimer ? Color.accentColor.opacity(0.16) : Color.clear))
                    .overlay(
                        Capsule().strokeBorder(timerAlerting ? Color.orange.opacity(0.32) : (showTimer ? Color.accentColor.opacity(0.28) : Color.clear), lineWidth: 0.85)
                    )
            )
        }
        .buttonStyle(.liquidGlassPress)
        .help("秒表与专注倒计时")
    }

    private func capsuleIconButton(
        icon: String,
        isActive: Bool,
        size: CGFloat = 42,
        fontSize: CGFloat = 18,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: fontSize, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(isActive ? Color.accentColor : Color.primary)
                .frame(width: size, height: size)
                .contentShape(Circle())
                .background(
                    Circle()
                        .fill(
                            isActive
                                ? LinearGradient(
                                    colors: [Color.accentColor.opacity(0.24), Color.accentColor.opacity(0.12)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                : LinearGradient(colors: [Color.clear, Color.clear], startPoint: .top, endPoint: .bottom)
                        )
                        .overlay(
                            Circle().strokeBorder(
                                LinearGradient(
                                    colors: isActive
                                        ? [Color.white.opacity(0.55), Color.accentColor.opacity(0.35)]
                                        : [Color.clear, Color.clear],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.9
                            )
                        )
                        .shadow(color: isActive ? Color.accentColor.opacity(0.22) : .clear, radius: 5, y: 1.5)
                )
        }
        .buttonStyle(.liquidGlassPress)
        .help(help)
    }

    // MARK: - Per-Tool Brush Config Helpers

    private func selectTool(_ tool: CanvasToolKind) {
        if canvasController.isNativeToolPickerVisible {
            canvasController.hideNativeToolPicker()
        }
        if [.pen, .fountainPen, .pencil, .highlighter].contains(tool) {
            previousPenTool = tool
            syncActiveToolFromConfig(tool)
        }
        activeTool = tool
    }

    private func syncActiveToolFromConfig(_ tool: CanvasToolKind) {
        selectedColorHex = colorHexForTool(tool)
        strokeWidth = CGFloat(widthForTool(tool))
        highlighterOpacity = opacityForTool(.highlighter)
    }

    private func defaultConfig(for tool: CanvasToolKind) -> ToolBrushConfig {
        switch tool {
        case .pen: return ToolBrushConfig(colorHex: "#007AFF", width: 3.5, opacity: 1.0)
        case .fountainPen: return ToolBrushConfig(colorHex: currentDraft.canvasTheme.isDark ? "#5AC8FA" : "#1C1C1E", width: 4.5, opacity: 1.0)
        case .pencil: return ToolBrushConfig(colorHex: currentDraft.canvasTheme.isDark ? "#E5E5EA" : "#48484A", width: 5.0, opacity: 1.0)
        case .highlighter: return ToolBrushConfig(colorHex: "#FFCC00", width: 16.0, opacity: 0.38)
        default: return ToolBrushConfig(colorHex: "#007AFF", width: 3.5, opacity: 1.0)
        }
    }

    private func colorHexForTool(_ tool: CanvasToolKind) -> String {
        store.settings.toolConfigs[tool.rawValue]?.colorHex ?? defaultConfig(for: tool).colorHex
    }

    private func widthForTool(_ tool: CanvasToolKind) -> Double {
        store.settings.toolConfigs[tool.rawValue]?.width ?? defaultConfig(for: tool).width
    }

    private func opacityForTool(_ tool: CanvasToolKind) -> Double {
        store.settings.toolConfigs[tool.rawValue]?.opacity ?? defaultConfig(for: tool).opacity
    }

    private func updateToolConfig(for tool: CanvasToolKind, mutate: (inout ToolBrushConfig) -> Void) {
        var cfg = store.settings.toolConfigs[tool.rawValue] ?? defaultConfig(for: tool)
        mutate(&cfg)
        store.settings.toolConfigs[tool.rawValue] = cfg
        store.saveSettings()
    }

    private func rasterizeFileCardOntoCanvas(_ card: CanvasFileCardItem) {
        let url = store.fileURL(named: card.fileName)
        let incoming = IncomingSharedFile(
            stagedURL: url,
            fileName: card.fileName,
            displayName: card.displayName,
            fileExtension: card.fileExtension
        )
        let targetDraftId = draftId
        let existingImageIds = Set(currentDraft.imageItems.map(\.id))
        isPastingFile = true
        trackWorkspaceTask {
            let msg = await store.pasteFileOntoCanvas(
                incoming,
                draftId: targetDraftId,
                at: CGPoint(x: card.x + card.width / 2, y: card.y + card.height / 2),
                asInteractiveCard: false
            )
            guard !Task.isCancelled else {
                isPastingFile = false
                return
            }
            var didInsertRasterPages = false
            mutateDraftWithUndo(id: targetDraftId) { copy in
                if copy.imageItems.contains(where: { !existingImageIds.contains($0.id) }) {
                    didInsertRasterPages = true
                    copy.fileCardItems.removeAll { $0.id == card.id }
                }
            }
            if didInsertRasterPages {
                deferredFileCardCleanups.insert(card.fileName)
            }
            isPastingFile = false
            showHandwritingToast(msg)
        }
    }

    private func triggerLightHaptic() {
        let gen = UIImpactFeedbackGenerator(style: .light)
        gen.impactOccurred()
    }

    private func triggerMediumHaptic() {
        let gen = UIImpactFeedbackGenerator(style: .medium)
        gen.impactOccurred()
    }

    private func showHandwritingToast(_ text: String) {
        toastDismissTask?.cancel()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            handwritingFeedbackToast = text
        }
        toastDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            if handwritingFeedbackToast == text {
                withAnimation(.easeOut(duration: 0.22)) {
                    handwritingFeedbackToast = nil
                }
            }
        }
    }

    // MARK: - Smart Lasso Operations (Move / Scale / Recolor / OCR / Ask AI / Duplicate / Rasterize / Delete)

    private func commitDrawingUpdate(_ updated: PKDrawing) {
        canvasController.replaceDrawing(updated) { committed in
            drawing = committed
            hasDirtyDrawing = true
            store.saveDrawing(committed, for: draftId)
        }
    }

    private func applyLassoMove(indices: Set<Int>, delta: CGSize) {
        var strokes = drawing.strokes
        let translate = CGAffineTransform(translationX: delta.width, y: delta.height)
        for idx in indices where idx < strokes.count {
            strokes[idx].transform = strokes[idx].transform.concatenating(translate)
        }
        commitDrawingUpdate(PKDrawing(strokes: strokes))
    }

    private func applyLassoScale(indices: Set<Int>, factor: CGFloat, anchor: CGPoint) {
        var strokes = drawing.strokes
        let transform = CGAffineTransform(translationX: -anchor.x, y: -anchor.y)
            .concatenating(CGAffineTransform(scaleX: factor, y: factor))
            .concatenating(CGAffineTransform(translationX: anchor.x, y: anchor.y))
        for idx in indices where idx < strokes.count {
            strokes[idx].transform = strokes[idx].transform.concatenating(transform)
        }
        commitDrawingUpdate(PKDrawing(strokes: strokes))
    }

    private func applyLassoRecolor(indices: Set<Int>, hex: String) {
        var strokes = drawing.strokes
        let newColor = UIColor(hex: hex)
        for idx in indices where idx < strokes.count {
            let old = strokes[idx]
            let alpha = old.ink.color.cgColor.alpha
            let recoloredInk = PKInk(old.ink.inkType, color: newColor.withAlphaComponent(alpha))
            strokes[idx] = PKStroke(ink: recoloredInk, path: old.path, transform: old.transform, mask: old.mask)
        }
        commitDrawingUpdate(PKDrawing(strokes: strokes))
        showHandwritingToast("已更改选中笔迹颜色")
    }

    private func applyLassoDuplicate(indices: Set<Int>) {
        var strokes = drawing.strokes
        let shift = CGAffineTransform(translationX: 36, y: 36)
        for idx in indices.sorted() where idx < strokes.count {
            var copy = strokes[idx]
            copy.transform = copy.transform.concatenating(shift)
            strokes.append(copy)
        }
        commitDrawingUpdate(PKDrawing(strokes: strokes))
        showHandwritingToast("已复制选中笔迹")
    }

    private func applyLassoDelete(indices: Set<Int>) {
        let all = drawing.strokes
        let removed = indices.sorted().compactMap { $0 < all.count ? all[$0] : nil }
        let kept = all.enumerated().compactMap { indices.contains($0.offset) ? nil : $0.element }
        if store.settings.eraserAnimationEnabled && !removed.isEmpty {
            eraserAnimController.animateErasedStrokes(removed)
        }
        triggerMediumHaptic()
        commitDrawingUpdate(PKDrawing(strokes: kept))
        showHandwritingToast("已删除选中笔迹")
    }

    private func convertLassoToText(subDrawing: PKDrawing, bounds: CGRect, indices: Set<Int>) {
        showHandwritingToast("正在识别选中手写文字...")
        let targetDraftId = draftId
        let startRev = drawingRevision
        let startCount = drawing.strokes.count
        let isDark = currentDraft.canvasTheme.isDark
        let textColorHex = currentDraft.canvasTheme.defaultTextColorHex
        let defaultFontSize = store.settings.defaultFontSize
        trackWorkspaceTask {
            let text = await HandwritingOCRService.recognizeText(from: subDrawing, darkCanvas: isDark)
            guard !Task.isCancelled, draftId == targetDraftId else { return }
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else {
                showHandwritingToast("未识别到文字内容")
                return
            }
            mutateDraftWithUndo(id: targetDraftId) { copy in
                copy.textItems.append(
                    CanvasTextItem(
                        text: clean,
                        x: Double(bounds.minX),
                        y: Double(bounds.minY),
                        width: max(220, min(520, Double(bounds.width) + 60)),
                        fontSize: defaultFontSize,
                        colorHex: textColorHex,
                        isSticky: false,
                        stickyColorHex: "#FFFFFF"
                    )
                )
            }
            // Remove original handwritten strokes only if the canvas was not modified during async OCR
            if drawingRevision == startRev && drawing.strokes.count == startCount {
                applyLassoDelete(indices: indices)
            }
            selectTool(.select)
            showHandwritingToast("已转换为文本")
        }
    }

    private func askAIForCanvasImage(_ imageItem: CanvasImageItem) {
        let targetDraftId = draftId
        trackWorkspaceTask {
            let loaded = await store.loadMediaImageDownsampledAsync(named: imageItem.fileName, maxPixelDimension: 2048)
            guard !Task.isCancelled, draftId == targetDraftId else { return }
            guard let img = loaded else {
                showHandwritingToast("无法读取图片内容")
                return
            }
            lassoAISnapshotImage = img
            lassoSnapshotId = UUID()
            lastLassoWorldRect = CGRect(x: imageItem.x, y: imageItem.y, width: imageItem.width, height: imageItem.height)
            // Never pollute AI requests with inaccurate local OCR text — send the crisp image directly!
            lassoAIContextText = nil
            showHandwritingToast("已附带图片原图，可直接以图片发给 AI")
            withAnimation(InkMotion.adaptive(InkMotion.popover, reduceMotion: reduceMotion)) {
                closeAllTopPopovers()
                showAIAssistant = true
            }
        }
    }

    private func convertImageToMindMap(_ imageItem: CanvasImageItem) {
        showHandwritingToast("正在从图片生成思维导图...")
        let targetDraftId = draftId
        trackWorkspaceTask {
            guard let img = await store.loadMediaImageDownsampledAsync(named: imageItem.fileName, maxPixelDimension: 2048),
                  !Task.isCancelled else { return }
            let text = await HandwritingOCRService.recognizeText(from: img)
            guard !Task.isCancelled, draftId == targetDraftId else { return }
            let targetX = imageItem.x + imageItem.width + 48
            let targetY = imageItem.y
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let newMap = clean.isEmpty
                ? MindMapCanvasItem.defaultMap(at: targetX, y: targetY)
                : MindMapCanvasItem.fromMarkdown(clean, at: targetX, y: targetY)
            mutateDraftWithUndo(id: targetDraftId) { copy in
                copy.mindMaps.append(newMap)
            }
            selectTool(.select)
            showHandwritingToast("已生成思维导图")
        }
    }

    private func sendLassoSelectionToAI(subDrawing: PKDrawing, bounds: CGRect) {
        let compositeImg = canvasController.captureCanvasRegionImage(
            bounds,
            fallbackDrawing: subDrawing,
            backgroundColor: currentDraft.canvasTheme.uiColor
        )
        let preferOCRText = (store.settings.aiLassoReferenceMode == .ocrText)
            || (!store.settings.aiVisionEnabled && store.settings.preferredAIMode == .api)
        if preferOCRText {
            let isDark = currentDraft.canvasTheme.isDark
            let targetDraftId = draftId
            showHandwritingToast("正在识别套索区域文字...")
            trackWorkspaceTask {
                var recognized = ""
                if !subDrawing.strokes.isEmpty {
                    recognized = await HandwritingOCRService.recognizeText(from: subDrawing, darkCanvas: isDark)
                }
                if recognized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let img = compositeImg {
                    recognized = await HandwritingOCRService.recognizeText(from: img)
                }
                guard !Task.isCancelled, draftId == targetDraftId else { return }
                let clean = recognized.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    lassoAISnapshotImage = nil
                    lassoSnapshotId = UUID()
                    lassoAIContextText = clean
                    lastLassoWorldRect = bounds
                    showHandwritingToast("已将套索识别文字带入 AI 对话")
                } else if let img = compositeImg, store.settings.aiVisionEnabled || store.settings.preferredAIMode == .doubaoWeb {
                    lassoAISnapshotImage = img
                    lassoSnapshotId = UUID()
                    lassoAIContextText = nil
                    lastLassoWorldRect = bounds
                    showHandwritingToast("未识别到文字，已自动回退附带选区高清原图")
                } else {
                    showHandwritingToast("未识别到可引用文字，请在设置中开启视觉识图后重试")
                    return
                }
                withAnimation(InkMotion.adaptive(InkMotion.popover, reduceMotion: reduceMotion)) {
                    closeAllTopPopovers()
                    showAIAssistant = true
                }
            }
            return
        }

        guard let compositeImg else {
            showHandwritingToast("未能截取套索区域画面，请重新圈选")
            return
        }
        // Pure image-first AI workflow: send the crisp lasso region screenshot directly without error-prone OCR text!
        lassoAISnapshotImage = compositeImg
        lassoSnapshotId = UUID()
        lastLassoWorldRect = bounds
        lassoAIContextText = nil
        showHandwritingToast("已截取套索区域高清原图，直接以图片发给 AI")
        withAnimation(InkMotion.adaptive(InkMotion.popover, reduceMotion: reduceMotion)) {
            closeAllTopPopovers()
            showAIAssistant = true
        }
    }

    private func rasterizeLassoToImage(subDrawing: PKDrawing, bounds: CGRect) {
        let padded = bounds.insetBy(dx: -16, dy: -16)
        guard padded.width > 8 && padded.height > 8 && padded.width.isFinite && padded.height.isFinite else { return }
        let img: UIImage
        if subDrawing.strokes.isEmpty,
           let regionShot = canvasController.captureCanvasRegionImage(
               bounds,
               fallbackDrawing: subDrawing,
               backgroundColor: currentDraft.canvasTheme.uiColor
           ) {
            img = regionShot
        } else {
            let safeScale = max(0.25, min(2.0, 2048.0 / max(padded.width, padded.height, 1.0)))
            img = subDrawing.image(from: padded, scale: safeScale)
        }
        let targetDraftId = draftId
        trackWorkspaceTask {
            guard let fileName = await store.saveMediaImageAsync(img, compressed: false),
                  !Task.isCancelled, draftId == targetDraftId else { return }
            mutateDraftWithUndo(id: targetDraftId) { copy in
                copy.imageItems.append(
                    CanvasImageItem(
                        fileName: fileName,
                        x: Double(padded.minX + 24),
                        y: Double(padded.minY + 24),
                        width: Double(padded.width),
                        height: Double(padded.height)
                    )
                )
            }
            selectTool(.select)
            showHandwritingToast("已转为图片贴纸")
        }
    }

    // MARK: - Bottom Corner Controls (Zoom/Lock Left + One-Tap PPT Views Right)

    private var zoomAndLockPill: some View {
        LiquidGlassButtonGroup(size: .md, material: .clear, spacing: 6) {
            if currentDraft.sizePreset.isFixedPaper {
                Text(currentDraft.sizePreset.displayName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                    .padding(.leading, 4)
            }

            Button {
                withAnimation(InkMotion.adaptive(InkMotion.popover, reduceMotion: reduceMotion)) {
                    showZoomPopover.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Text("\(Int((canvasController.zoomScale * 100).rounded()))%")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                    Image(systemName: showZoomPopover ? "chevron.down" : "chevron.up")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .contentShape(Capsule())
            }
            .buttonStyle(.liquidGlassGroupItem)
            .simultaneousGesture(
                TapGesture(count: 2).onEnded {
                    showZoomPopover = false
                    canvasController.resetZoom()
                    triggerLightHaptic()
                }
            )
            .help("单击打开缩放与内容导航（双击快速回到 100%）")

            LiquidGlassButtonGroupSeparator(length: 18)

            Button {
                withAnimation(.snappy) { isCanvasLocked.toggle() }
            } label: {
                Image(systemName: isCanvasLocked ? "lock.fill" : "lock.open")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isCanvasLocked ? Color.orange : Color.primary)
                    .frame(width: 34, height: 32)
                    .contentShape(Capsule())
            }
            .buttonStyle(.liquidGlassGroupItem)
            .help(isCanvasLocked ? "已锁定画布缩放与拖动" : "点击锁定画布")
        }
        .liquidGlassGelPull(isSmall: false)
    }

    private var zoomQuickPopoverCard: some View {
        let presets: [CGFloat] = [0.5, 0.75, 1.0, 1.5, 2.0]
        let currentPct = Int((canvasController.zoomScale * 100).rounded())

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(presets, id: \.self) { scale in
                    let pct = Int((scale * 100).rounded())
                    let isCurrent = abs(currentPct - pct) <= 3
                    Button {
                        canvasController.setZoomScale(scale, animated: true)
                        withAnimation(.snappy) { showZoomPopover = false }
                        triggerLightHaptic()
                    } label: {
                        Text("\(pct)%")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(isCurrent ? Color.white : Color.primary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(
                                isCurrent ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(Color.primary.opacity(0.07)),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider().opacity(0.35)

            HStack(spacing: 8) {
                Button {
                    withAnimation(.snappy) { showZoomPopover = false }
                    fitAllCanvasContent()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "viewfinder")
                            .font(.caption.bold())
                        Text("适配全部内容")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(Color.accentColor)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(InkMotion.adaptive(InkMotion.drawer, reduceMotion: reduceMotion)) {
                        showZoomPopover = false
                        isZenMode.toggle()
                    }
                    triggerLightHaptic()
                    showHandwritingToast(isZenMode ? "已进入专注书写模式（⌘. 可随时退出）" : "已恢复工具栏")
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles.rectangle.stack")
                            .font(.caption.bold())
                        Text("专注全屏")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.indigo)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Color.indigo.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(width: 300)
        .liquidGlassCard(cornerRadius: 22, interactive: false)
    }

    private func activeAISideDockReservedWidth(for fullSize: CGSize) -> CGFloat {
        guard showAIAssistant,
              store.settings.aiDefaultLayoutMode == .sideDock,
              fullSize.width >= 760 else { return 0 }
        let preferred = CGFloat(store.settings.aiSideDockWidth)
        let clamped = max(330, min(min(680, fullSize.width * 0.56), preferred))
        return clamped + 20
    }

    private func computeAllCanvasContentBounds() -> CGRect? {
        var unionRect: CGRect? = nil
        func include(_ rect: CGRect) {
            guard !rect.isNull, !rect.isEmpty, rect.width.isFinite, rect.height.isFinite else { return }
            unionRect = unionRect.map { $0.union(rect) } ?? rect
        }

        if !drawing.strokes.isEmpty {
            include(drawing.bounds)
        }
        for item in currentDraft.textItems {
            let w: Double = max(120.0, item.width)
            let h: Double = max(80.0, item.height ?? 140.0)
            include(CGRect(x: item.x, y: item.y, width: w, height: h))
        }
        for item in currentDraft.imageItems {
            include(CGRect(x: item.x, y: item.y, width: item.width, height: item.height))
        }
        for item in currentDraft.fileCardItems {
            include(CGRect(x: item.x, y: item.y, width: item.width, height: item.height))
        }
        for item in currentDraft.tapeItems {
            include(CGRect(x: item.x, y: item.y, width: item.width, height: item.height))
        }
        for item in currentDraft.shapeItems {
            include(CGRect(x: item.x, y: item.y, width: item.width, height: item.height))
        }
        for item in currentDraft.tableItems {
            let cols = max(2, item.rows.map(\.count).max() ?? 3)
            let rows = max(2, item.rows.count)
            let tblW: Double = Double(cols) * item.columnWidth
            let tblH: Double = Double(rows) * (item.rowHeight ?? 44.0) + 46.0
            include(CGRect(x: item.x, y: item.y, width: tblW, height: tblH))
        }
        for item in currentDraft.stickerItems {
            let sx: Double = item.x - 60.0
            let sy: Double = item.y - 40.0
            include(CGRect(x: sx, y: sy, width: 120.0, height: 80.0))
        }
        for item in currentDraft.webCardItems {
            include(CGRect(x: item.x, y: item.y, width: item.width, height: item.height))
        }
        for item in currentDraft.formulaItems {
            let fw: Double = item.width ?? 360.0
            let fh: Double = item.height ?? 140.0
            let fx: Double = item.x - fw * 0.5
            let fy: Double = item.y - fh * 0.5
            include(CGRect(x: fx, y: fy, width: fw, height: fh))
        }
        for map in currentDraft.mindMaps {
            include(CGRect(x: map.x, y: map.y, width: 460.0, height: 260.0))
        }
        return unionRect?.insetBy(dx: -40, dy: -40)
    }

    private func fitAllCanvasContent() {
        if let bounds = computeAllCanvasContentBounds() {
            canvasController.fitCanvasRect(bounds, animated: true)
            triggerLightHaptic()
            showHandwritingToast("已定位并适配全部画布内容")
        } else {
            canvasController.resetZoom()
            showHandwritingToast("画布尚无内容，已重置缩放为 100%")
        }
    }

    private var isTextInputModalOpen: Bool {
        isRenamingDraft
            || renamingBookmark != nil
            || isPromptingWebURL
            || showFormulaInputSheet
            || showSettingsModal
            || showSearchPopover
            || showBookmarksPopover
            || showMindMapPopover
            || showAIAssistant
    }

    /// Detects whether any UIKit text input (`UITextField` / `UITextView`, excluding `PKCanvasView`) currently owns keyboard focus.
    private var isAnyTextInputFirstResponder: Bool {
        func findFirstResponder(in view: UIView) -> UIView? {
            if view.isFirstResponder { return view }
            for sub in view.subviews {
                if let found = findFirstResponder(in: sub) { return found }
            }
            return nil
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            for window in scene.windows where window.isKeyWindow {
                if let responder = findFirstResponder(in: window),
                   !(responder is PKCanvasView),
                   (responder is UITextField || responder is UITextView || responder is UITextInput) {
                    return true
                }
            }
        }
        return false
    }

    private func copyLassoSnapshotToClipboard(subDrawing: PKDrawing, bounds: CGRect) {
        let img = canvasController.captureCanvasRegionImage(
            bounds,
            fallbackDrawing: subDrawing,
            backgroundColor: currentDraft.canvasTheme.uiColor
        )
        guard let img else {
            showHandwritingToast("无法截取选中区域")
            return
        }
        UIPasteboard.general.image = img
        triggerLightHaptic()
        showHandwritingToast("已拷贝高清截图到剪贴板")
    }

    /// Invisible native iPad hardware keyboard command layer (Magic Keyboard / Smart Keyboard Folio).
    private var iPadKeyboardShortcutsLayer: some View {
        ZStack {
            if !isTextInputModalOpen {
                Button("") {
                    guard !isAnyTextInputFirstResponder, canPerformUnifiedUndo else { return }
                    performUnifiedUndo()
                }
                .keyboardShortcut("z", modifiers: .command)
                Button("") {
                    guard !isAnyTextInputFirstResponder, canPerformUnifiedRedo else { return }
                    performUnifiedRedo()
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
            }
            Button("") {
                withAnimation(.snappy) {
                    let target = !showAIAssistant
                    closeAllTopPopovers()
                    showAIAssistant = target
                }
            }
            .keyboardShortcut("k", modifiers: .command)
            Button("") {
                withAnimation(.snappy) {
                    let target = !showSearchPopover
                    closeAllTopPopovers()
                    showSearchPopover = target
                }
            }
            .keyboardShortcut("f", modifiers: .command)
            Button("") { canvasController.resetZoom(); showHandwritingToast("已重置缩放 100%") }
                .keyboardShortcut("0", modifiers: .command)
            Button("") { fitAllCanvasContent() }
                .keyboardShortcut("9", modifiers: .command)
            Button("") { canvasController.zoomIn() }
                .keyboardShortcut("=", modifiers: .command)
            Button("") { canvasController.zoomOut() }
                .keyboardShortcut("-", modifiers: .command)
            Button("") {
                withAnimation(InkMotion.adaptive(InkMotion.drawer, reduceMotion: reduceMotion)) {
                    isZenMode.toggle()
                }
            }
            .keyboardShortcut(".", modifiers: .command)
            Button("") { selectTool(.select) }.keyboardShortcut("1", modifiers: .command)
            Button("") { selectTool(.pen) }.keyboardShortcut("2", modifiers: .command)
            Button("") { selectTool(.fountainPen) }.keyboardShortcut("3", modifiers: .command)
            Button("") { selectTool(.pencil) }.keyboardShortcut("4", modifiers: .command)
            Button("") { selectTool(.highlighter) }.keyboardShortcut("5", modifiers: .command)
            Button("") { selectTool(.eraser) }.keyboardShortcut("6", modifiers: .command)
            Button("") { selectTool(.lasso) }.keyboardShortcut("7", modifiers: .command)
        }
        .opacity(0.001)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var bookmarksCornerButton: some View {
        let views = currentDraft.bookmarks
        return LiquidGlassButtonGroup(size: .md, material: .clear, spacing: 4) {
            if !views.isEmpty {
                Button {
                    let prev = (currentPPTSlideIndex - 1 + views.count) % views.count
                    currentPPTSlideIndex = prev
                    canvasController.zoomTo(bookmark: views[prev])
                    triggerLightHaptic()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.caption.bold())
                        .foregroundStyle(.primary)
                        .frame(width: 30, height: 32)
                        .contentShape(Capsule())
                }
                .buttonStyle(.liquidGlassGroupItem)
                .help("上一个 PPT 视图")

                Button {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.80)) {
                        closeAllTopPopovers()
                        canvasLongPressContext = nil
                        showBookmarksPopover.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "play.rectangle.on.rectangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(Color.accentColor)
                        Text("\(min(currentPPTSlideIndex + 1, views.count))/\(views.count)")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 32)
                    .background(Color.accentColor.opacity(showBookmarksPopover ? 0.18 : 0.10), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.liquidGlassGroupItem)
                .help("展开 PPT 视图列表（点击直达）")

                Button {
                    let next = (currentPPTSlideIndex + 1) % views.count
                    currentPPTSlideIndex = next
                    canvasController.zoomTo(bookmark: views[next])
                    triggerLightHaptic()
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.bold())
                        .foregroundStyle(.primary)
                        .frame(width: 30, height: 32)
                        .contentShape(Capsule())
                }
                .buttonStyle(.liquidGlassGroupItem)
                .help("下一个 PPT 视图")
            } else {
                Button {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.80)) {
                        closeAllTopPopovers()
                        canvasLongPressContext = nil
                        showBookmarksPopover.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: currentDraft.isFavorite ? "star.square.fill" : "star.square")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(currentDraft.isFavorite ? Color.orange : Color.primary)
                        Text("视图")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .contentShape(Capsule())
                }
                .buttonStyle(.liquidGlassGroupItem)
                .help("打开视图与收藏面板")
            }

            LiquidGlassButtonGroupSeparator(length: 18)

            // Direct one-tap '+' button to add a PPT View at the current canvas position!
            Button {
                addPPTViewAtCurrentViewport()
            } label: {
                Image(systemName: "plus")
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Color.accentColor.gradient, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.liquidGlassGroupItem)
            .help("在当前位置添加 PPT 视图")
        }
        .liquidGlassGelPull(isSmall: false)
    }

    private var pptViewsDrawerCard: some View {
        let views = currentDraft.bookmarks
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "play.rectangle.on.rectangle.fill")
                    .font(.subheadline.bold())
                    .foregroundStyle(Color.accentColor)
                Text("PPT 视图与定位")
                    .font(.headline)

                Spacer()

                Button {
                    store.toggleFavorite(draftId: draftId)
                } label: {
                    Image(systemName: currentDraft.isFavorite ? "star.fill" : "star")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(currentDraft.isFavorite ? Color.orange : Color.secondary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .help(currentDraft.isFavorite ? "取消收藏草稿" : "收藏此草稿")

                if !views.isEmpty {
                    Button {
                        withAnimation(.snappy) {
                            showBookmarksPopover = false
                            isPPTMode.toggle()
                        }
                    } label: {
                        Label(isPPTMode ? "退出演示" : "演示", systemImage: "play.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.accentColor.gradient, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    withAnimation(.snappy) { showBookmarksPopover = false }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
            }

            // Quick add row with optional custom name
            HStack(spacing: 8) {
                TextField("自定义视图名称（留空自动编号）", text: $newBookmarkName)
                    .font(.subheadline)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Button {
                    let custom = newBookmarkName.trimmingCharacters(in: .whitespacesAndNewlines)
                    addPPTViewAtCurrentViewport(customName: custom.isEmpty ? nil : custom)
                    newBookmarkName = ""
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                        Text("添加视图")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.accentColor.gradient, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if views.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "viewfinder.circle")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("点击右下角「+」即可将当前画布位置保存为 PPT 视图，随时一键直达。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 8) {
                        ForEach(Array(views.enumerated()), id: \.element.id) { idx, bm in
                            let isCurrent = (idx == currentPPTSlideIndex)
                            HStack(spacing: 10) {
                                Button {
                                    currentPPTSlideIndex = idx
                                    canvasController.zoomTo(bookmark: bm)
                                    triggerLightHaptic()
                                } label: {
                                    HStack(spacing: 10) {
                                        Text("\(idx + 1)")
                                            .font(.caption.bold().monospacedDigit())
                                            .foregroundStyle(.white)
                                            .frame(width: 24, height: 24)
                                            .background((isCurrent ? Color.accentColor : Color(hex: bm.colorHex)).gradient, in: Circle())

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(bm.name)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Text("缩放 \(Int((bm.zoomScale * 100).rounded()))% · 点击直达")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    renamingBookmark = bm
                                    bookmarkRenameInput = bm.name
                                } label: {
                                    Image(systemName: "pencil")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .frame(width: 28, height: 28)
                                }
                                .buttonStyle(.plain)
                                .help("重命名视图")

                                Button {
                                    // Update this view's saved viewport to the current screen position
                                    let updatedBm = canvasController.currentBookmark(name: bm.name, colorHex: bm.colorHex)
                                    var didUpdate = false
                                    store.mutateDraft(id: draftId, bumpDate: false) { copy in
                                        if let targetIdx = copy.bookmarks.firstIndex(where: { $0.id == bm.id }) {
                                            copy.bookmarks[targetIdx].pinX = updatedBm.pinX
                                            copy.bookmarks[targetIdx].pinY = updatedBm.pinY
                                            copy.bookmarks[targetIdx].offsetX = updatedBm.offsetX
                                            copy.bookmarks[targetIdx].offsetY = updatedBm.offsetY
                                            copy.bookmarks[targetIdx].zoomScale = updatedBm.zoomScale
                                            didUpdate = true
                                        }
                                    }
                                    if didUpdate {
                                        showHandwritingToast("已更新「\(bm.name)」为当前位置")
                                    }
                                } label: {
                                    Image(systemName: "scope")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .frame(width: 28, height: 28)
                                }
                                .buttonStyle(.plain)
                                .help("更新为当前画布位置")

                                Button(role: .destructive) {
                                    var remainingCount = 0
                                    store.mutateDraft(id: draftId, bumpDate: false) { copy in
                                        copy.bookmarks.removeAll { $0.id == bm.id }
                                        remainingCount = copy.bookmarks.count
                                    }
                                    if currentPPTSlideIndex >= remainingCount {
                                        currentPPTSlideIndex = max(0, remainingCount - 1)
                                    }
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                        .foregroundStyle(.red.opacity(0.85))
                                        .frame(width: 28, height: 28)
                                }
                                .buttonStyle(.plain)
                                .help("删除视图")
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(isCurrent ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(isCurrent ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.06), lineWidth: 1)
                            )
                        }
                    }
                }
                .frame(maxHeight: 270)
            }
        }
        .padding(16)
        .frame(width: 344)
        .liquidGlassCard(cornerRadius: 26, interactive: false)
    }

    // MARK: - Finger Long-Press Canvas Quick Context Menu

    private func resolvedLongPressMenuCenter(for screenPt: CGPoint, in containerSize: CGSize) -> CGPoint {
        let menuW: CGFloat = 330
        let menuH: CGFloat = 254
        let preferY = screenPt.y - menuH / 2 - 22
        let y = (preferY > 80) ? preferY : min(containerSize.height - menuH / 2 - 24, screenPt.y + menuH / 2 + 22)
        return clampCenter(CGPoint(x: screenPt.x, y: y), itemSize: CGSize(width: menuW, height: menuH), in: containerSize)
    }

    private func canvasLongPressMenuCard(context: CanvasLongPressContext, in containerSize: CGSize) -> some View {
        let pt = context.canvasPoint
        let hasClipboard = longPressHasClipboard

        return VStack(alignment: .leading, spacing: 10) {
            // Top bar: Paste + Primary Insert actions
            HStack(spacing: 8) {
                longPressActionTile(
                    icon: "doc.on.clipboard",
                    title: hasClipboard ? "粘贴" : "粘贴",
                    tint: hasClipboard ? .accentColor : .secondary
                ) {
                    canvasLongPressContext = nil
                    pasteFromClipboard(at: pt)
                }

                longPressActionTile(icon: "textformat", title: "文本框", tint: .blue) {
                    canvasLongPressContext = nil
                    insertTextItem(text: "", isSticky: false, stickyColorHex: "#FFFFFF", at: pt)
                }

                longPressActionTile(icon: "note.text", title: "便利贴", tint: .orange) {
                    canvasLongPressContext = nil
                    insertTextItem(text: "便利贴...", isSticky: true, stickyColorHex: "#FFF3B0", at: pt)
                }

                longPressActionTile(icon: "photo.on.rectangle", title: "图片", tint: .purple) {
                    canvasLongPressContext = nil
                    pendingInsertCanvasPoint = pt
                    isShowingLongPressPhotoPicker = true
                }
            }

            Divider().opacity(0.35)

            // Secondary rich canvas objects grid (2 rows x 4)
            HStack(spacing: 8) {
                longPressActionTile(icon: "doc.badge.plus", title: "导入文件", tint: .red) {
                    canvasLongPressContext = nil
                    pendingInsertCanvasPoint = pt
                    isShowingCanvasFileImporter = true
                }

                longPressActionTile(icon: "rectangle.fill.on.rectangle.fill", title: "遮挡胶带", tint: .yellow) {
                    canvasLongPressContext = nil
                    insertTapeItem(at: pt)
                }

                longPressActionTile(icon: "point.3.connected.trianglepath.dotted", title: "思维导图", tint: .green) {
                    canvasLongPressContext = nil
                    insertDefaultMindMap(at: pt)
                }

                longPressActionTile(icon: "face.smiling", title: "贴纸", tint: .pink) {
                    canvasLongPressContext = nil
                    pendingInsertCanvasPoint = pt
                    withAnimation(.snappy) { showStickerPopover = true }
                }
            }

            HStack(spacing: 8) {
                longPressActionTile(icon: "app", title: "形状", tint: .cyan) {
                    canvasLongPressContext = nil
                    insertShapeItem(kind: .roundedRect, at: pt)
                }

                longPressActionTile(icon: "tablecells", title: "表格", tint: .teal) {
                    canvasLongPressContext = nil
                    insertTableItem(at: pt)
                }

                longPressActionTile(icon: "function", title: "公式", tint: .indigo) {
                    canvasLongPressContext = nil
                    pendingInsertCanvasPoint = pt
                    showFormulaInputSheet = true
                }

                longPressActionTile(icon: "globe", title: "网页", tint: .blue) {
                    canvasLongPressContext = nil
                    pendingInsertCanvasPoint = pt
                    webURLInput = "https://zh.wikipedia.org"
                    isPromptingWebURL = true
                }
            }

            Divider().opacity(0.35)

            // Bottom quick PPT view & Pin row
            HStack(spacing: 8) {
                Button {
                    canvasLongPressContext = nil
                    addPPTViewAtCurrentViewport(customPoint: pt)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.viewfinder")
                            .font(.caption.bold())
                        Text("在此添加 PPT 视图")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(Color.accentColor)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    canvasLongPressContext = nil
                    addPPTViewAtCurrentViewport(customName: "大头针 \(currentDraft.bookmarks.count + 1)", customPoint: pt)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.caption.bold())
                        Text("插大头针")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(width: 330)
        .liquidGlassCard(cornerRadius: 24, interactive: false)
    }

    private func longPressActionTile(icon: String, title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                LiquidGlassIconBadge(
                    systemName: icon,
                    tint: tint,
                    size: 32,
                    iconScale: 0.46,
                    cornerRadius: 9.5
                )
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.32), Color.primary.opacity(0.06)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.7
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.liquidGlassPress(cornerRadius: 14))
    }

    private func addPPTViewAtCurrentViewport(customName: String? = nil, customPoint: CGPoint? = nil) {
        let nextNum = currentDraft.bookmarks.count + 1
        let palette = ["#007AFF", "#FF9500", "#34C759", "#AF52DE", "#FF3B30", "#5AC8FA"]
        let colorHex = palette[(nextNum - 1) % palette.count]
        var bm = canvasController.currentBookmark(
            name: customName ?? "PPT 视图 \(nextNum)",
            colorHex: colorHex
        )
        if let customPoint {
            bm.pinX = Double(customPoint.x)
            bm.pinY = Double(customPoint.y)
            let scale = max(0.1, CGFloat(bm.zoomScale))
            if let sv = canvasController.scrollView, sv.bounds.width > 10, sv.bounds.height > 10 {
                bm.offsetX = Double(customPoint.x * scale - sv.bounds.width * 0.5)
                bm.offsetY = Double(customPoint.y * scale - sv.bounds.height * 0.5)
            }
        }
        var finalCount = 0
        store.mutateDraft(id: draftId, bumpDate: false) { copy in
            copy.bookmarks.append(bm)
            finalCount = copy.bookmarks.count
        }
        currentPPTSlideIndex = max(0, finalCount - 1)
        triggerLightHaptic()
        showHandwritingToast("已添加「\(bm.name)」，点击右下角即可直达")
    }

    private func pasteFromClipboard(at canvasPoint: CGPoint) {
        if let pastedImage = UIPasteboard.general.image {
            let shouldCompress = currentDraft.kind == .infinite ? store.settings.compressImagesInfinite : store.settings.compressImagesNotes
            let targetDraftId = draftId
            let aspect = max(0.3, min(2.5, pastedImage.size.height / max(1, pastedImage.size.width)))
            let w: Double = 360
            let h = w * aspect
            trackWorkspaceTask {
                guard let fileName = await store.saveMediaImageAsync(pastedImage, compressed: shouldCompress),
                      !Task.isCancelled, draftId == targetDraftId else { return }
                mutateDraftWithUndo(id: targetDraftId) { updated in
                    updated.imageItems.append(
                        CanvasImageItem(
                            fileName: fileName,
                            x: Double(canvasPoint.x) - w / 2,
                            y: Double(canvasPoint.y) - h / 2,
                            width: w,
                            height: h
                        )
                    )
                }
                selectTool(.select)
                showHandwritingToast("已粘贴图片到画布")
            }
        } else if let str = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty {
            if str.lowercased().hasPrefix("http://") || str.lowercased().hasPrefix("https://") {
                insertWebCardItem(urlString: str, at: canvasPoint)
                showHandwritingToast("已粘贴网页卡片")
            } else {
                insertTextItem(text: str, isSticky: false, stickyColorHex: "#FFFFFF", at: canvasPoint)
                showHandwritingToast("已粘贴文本到画布")
            }
        } else {
            showHandwritingToast("剪贴板暂无可粘贴的文字或图片")
        }
    }

    private func handlePickedCanvasFile(_ url: URL) {
        guard let staged = store.stageFileToSandbox(url) else {
            pendingInsertCanvasPoint = nil
            alertMessage = store.incomingErrorMessage ?? "无法读取所选文件"
            return
        }
        let targetCenter = pendingInsertCanvasPoint ?? canvasController.currentViewportCenter()
        pendingInsertCanvasPoint = nil

        if (staged.isPDF || staged.isOfficeOrRichDoc) && store.settings.askImportLayoutDirection {
            pendingCanvasImportPoint = targetCenter
            withAnimation(InkMotion.adaptive(InkMotion.popover, reduceMotion: reduceMotion)) {
                pendingCanvasImportFile = staged
            }
            return
        }

        executePasteStagedFile(staged, at: targetCenter, layoutDirection: store.settings.scanLayoutDirection)
    }

    private func executePasteStagedFile(_ staged: IncomingSharedFile, at targetCenter: CGPoint, layoutDirection: ScanLayoutDirection) {
        isPastingFile = true
        let targetDraftId = draftId
        DiagnosticsService.log(.feature, level: .info, source: "CanvasImport", "开始导入文件到画布: \(staged.displayName) (排布: \(layoutDirection.rawValue))")
        trackWorkspaceTask {
            let msg = await DiagnosticsService.measure(.perf, source: "CanvasImport", label: "导入 \(staged.displayName)") {
                await store.pasteFileOntoCanvas(
                    staged,
                    draftId: targetDraftId,
                    at: targetCenter,
                    asInteractiveCard: false,
                    layoutDirection: layoutDirection
                )
            }
            isPastingFile = false
            guard !Task.isCancelled, draftId == targetDraftId else { return }
            showHandwritingToast(msg)
        }
    }

    // MARK: - Search & OCR Popover Card

    private var searchOCRCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("手写识别与内容搜索")
                    .font(.headline)
                Spacer()
                Button {
                    withAnimation { showSearchPopover = false }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                }
                .buttonStyle(.plain)
            }

            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索本页文字或手写内容...", text: $canvasSearchQuery)
                    .font(.subheadline)
            }
            .padding(10)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))

            Button {
                ocrStatusText = "正在使用 Vision 识别手写..."
                let targetDraftId = draftId
                let capturedDrawing = drawing
                let isDark = currentDraft.canvasTheme.isDark
                trackWorkspaceTask {
                    let text = await HandwritingOCRService.recognizeText(from: capturedDrawing, darkCanvas: isDark)
                    guard !Task.isCancelled else { return }
                    store.updateRecognizedText(text, for: targetDraftId)
                    if draftId == targetDraftId {
                        ocrStatusText = text.isEmpty ? "未检测到可识别的手写文字。" : "识别完成！"
                    }
                }
            } label: {
                Label("重新识别本页手写 (Vision OCR)", systemImage: "text.viewfinder")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)

            if let ocrStatusText {
                Text(ocrStatusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !currentDraft.recognizedText.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("已识别手写文本：")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ScrollView {
                        Text(currentDraft.recognizedText)
                            .font(.caption)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 130)
                    .padding(8)
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                }
            }

            if !canvasSearchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                let q = canvasSearchQuery.trimmingCharacters(in: .whitespaces)
                let matchedText = currentDraft.textItems.filter { $0.text.localizedCaseInsensitiveContains(q) }.count
                let matchedHandwriting = currentDraft.recognizedText.localizedCaseInsensitiveContains(q)
                Text("匹配结果：文本框 \(matchedText) 处 · 手写内容 \(matchedHandwriting ? "已命中" : "未命中")")
                    .font(.caption)
                    .foregroundStyle(matchedText > 0 || matchedHandwriting ? Color.accentColor : .secondary)
            }
        }
        .padding(18)
        .frame(width: 330)
        .liquidGlassCard(cornerRadius: 26)
    }

    // MARK: - Helper Actions

    private func exitWorkspace() {
        hasAlreadyExitedWorkspace = true
        cancelAllWorkspaceTasks()
        resetTransientDragStates()
        stopAndPersistAudioIfNeeded(for: draftId)
        canvasController.hideNativeToolPicker()
        canvasController.setSystemRulerActive(false)
        if let vp = canvasController.validViewportState() {
            store.saveViewportState(
                for: draftId,
                center: vp.center,
                zoomScale: vp.zoomScale,
                immediate: true
            )
        }
        let liveDrawing = canvasController.canvasView?.drawing ?? drawing
        if hasDirtyDrawing {
            drawing = liveDrawing
            store.saveDrawing(liveDrawing, for: draftId)
        }
        let expectedGen = store.currentDrawingGeneration(for: draftId)
        store.flushPendingSaves(
            for: draftId,
            latestDrawing: hasDirtyDrawing ? liveDrawing : nil,
            isDrawingDirty: hasDirtyDrawing,
            synchronous: true
        )
        hasDirtyDrawing = false
        let shouldAutoOCR = (currentDraft.kind == .infinite) ? store.settings.ocrInfiniteEnabled : store.settings.ocrNotesEnabled
        if shouldAutoOCR && !liveDrawing.strokes.isEmpty {
            let capturedDrawing = liveDrawing
            let capturedDraftId = draftId
            let isDark = currentDraft.canvasTheme.isDark
            Task {
                let recognized = await HandwritingOCRService.recognizeText(from: capturedDrawing, darkCanvas: isDark)
                await MainActor.run {
                    store.updateRecognizedText(recognized, for: capturedDraftId, expectedGeneration: expectedGen)
                }
            }
        }
        onBack()
    }

    private func insertTextItem(text: String, isSticky: Bool, stickyColorHex: String, at point: CGPoint? = nil) {
        let center = point ?? canvasController.currentViewportCenter()
        let lines = text.components(separatedBy: .newlines)
        let longestLine = lines.map(\.count).max() ?? text.count
        let smartWidth: Double
        if text.count > 160 || lines.count >= 4 || longestLine > 28 {
            smartWidth = min(560.0, max(380.0, Double(longestLine) * 11.5 + 56.0))
        } else {
            smartWidth = 340.0
        }
        let approxCharsPerLine = max(16.0, (smartWidth - 40.0) / max(11.0, store.settings.defaultFontSize * 0.72))
        let visualLines = lines.reduce(0) { acc, line in
            acc + max(1, Int(ceil(Double(max(1, line.count)) / approxCharsPerLine)))
        }
        let smartHeight: Double? = (visualLines >= 3 || text.count > 60)
            ? max(120.0, min(460.0, Double(visualLines) * (store.settings.defaultFontSize * 1.48) + 44.0))
            : nil

        var txn = Transaction()
        txn.disablesAnimations = true
        withTransaction(txn) {
            selectTool(.select)
            mutateDraftWithUndo(id: draftId) { copy in
                copy.textItems.append(
                    CanvasTextItem(
                        text: text,
                        x: Double(center.x - CGFloat(smartWidth * 0.5)),
                        y: Double(center.y - CGFloat((smartHeight ?? 120.0) * 0.45)),
                        width: smartWidth,
                        height: smartHeight,
                        fontSize: store.settings.defaultFontSize,
                        colorHex: isSticky ? "#1C1C1E" : copy.canvasTheme.defaultTextColorHex,
                        isSticky: isSticky,
                        stickyColorHex: stickyColorHex
                    )
                )
            }
        }
    }

    /// Inserts one or a structured deck of color-coded AI visual learning cards onto the canvas,
    /// anchored smartly right beneath/beside the lassoed problem (if nearby in viewport) or centered cleanly.
    private func insertStudyCards(_ cards: [AIStudyCardPayload]) {
        guard !cards.isEmpty else { return }
        let viewCenter = canvasController.currentViewportCenter()
        let baseFontSize = max(16.0, min(22.0, store.settings.defaultFontSize))
        let colGap: Double = 22.0
        let rowGap: Double = 18.0
        let cardWidth: Double = cards.count == 1 ? 420.0 : 356.0
        let useTwoCols = cards.count >= 3

        func estimateCardHeight(_ card: AIStudyCardPayload, width: Double) -> Double {
            let lines = card.body.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            let charsPerLine = max(14.0, (width - 52.0) / max(11.0, baseFontSize * 0.70))
            var visualLines = 0
            var mathBoost = 0.0
            for line in lines {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("$$") {
                    mathBoost += 48.0
                } else {
                    visualLines += max(1, Int(ceil(Double(max(1, t.count)) / charsPerLine)))
                }
            }
            let bodyH = Double(max(1, visualLines)) * (baseFontSize * 1.46) + mathBoost
            return max(124.0, min(520.0, 56.0 + bodyH + 26.0))
        }

        // Prefer placing right below the lassoed question if it is still near the active viewport
        let totalDeckWidth = useTwoCols ? (cardWidth * 2.0 + colGap) : cardWidth
        let originX: Double
        let originY: Double
        if let anchor = lastLassoWorldRect,
           hypot(Double(anchor.midX - viewCenter.x), Double(anchor.midY - viewCenter.y)) < 900.0 {
            originX = max(40.0, Double(anchor.minX))
            originY = Double(anchor.maxY) + 32.0
        } else {
            originX = max(40.0, Double(viewCenter.x) - totalDeckWidth * 0.5)
            originY = max(40.0, Double(viewCenter.y) - 180.0)
        }

        var colBottomY: [Double] = useTwoCols ? [originY, originY] : [originY]
        var newItems: [CanvasTextItem] = []

        for card in cards {
            let h = estimateCardHeight(card, width: cardWidth)
            let targetCol: Int
            if useTwoCols {
                targetCol = (colBottomY[0] <= colBottomY[1]) ? 0 : 1
            } else {
                targetCol = 0
            }
            let itemX = originX + Double(targetCol) * (cardWidth + colGap)
            let itemY = colBottomY[targetCol]
            colBottomY[targetCol] = itemY + h + rowGap

            newItems.append(
                CanvasTextItem(
                    text: card.body,
                    x: itemX,
                    y: itemY,
                    width: cardWidth,
                    height: h,
                    fontSize: baseFontSize,
                    colorHex: "#1C1C1E",
                    isBold: false,
                    isUnderlined: false,
                    isSticky: true,
                    stickyColorHex: card.stickyTintHex,
                    rotationDegrees: 0,
                    cardTitle: card.title,
                    cardAccentHex: card.accentHex,
                    cardIconName: card.iconName
                )
            )
        }

        var txn = Transaction()
        txn.disablesAnimations = true
        withTransaction(txn) {
            selectTool(.select)
            mutateDraftWithUndo(id: draftId) { copy in
                copy.textItems.append(contentsOf: newItems)
            }
        }
        DiagnosticsService.log(
            .feature,
            level: .info,
            source: "AIStudyCards",
            "已将 \(newItems.count) 张 AI 结构化学习卡片排布贴入画布"
        )
    }

    private func insertDefaultMindMap(at point: CGPoint? = nil) {
        let center = point ?? canvasController.currentViewportCenter()
        var txn = Transaction()
        txn.disablesAnimations = true
        withTransaction(txn) {
            selectTool(.select)
            mutateDraftWithUndo(id: draftId) { copy in
                copy.mindMaps.append(MindMapCanvasItem.defaultMap(at: Double(center.x - 220), y: Double(center.y - 120)))
            }
        }
    }

    private func insertMindMapFromMarkdown(_ markdown: String, at point: CGPoint? = nil) {
        let center = point ?? canvasController.currentViewportCenter()
        let targetX = Double(center.x - 220)
        let targetY = Double(center.y - 120)
        let targetDraftId = currentDraft.id

        trackWorkspaceTask {
            let start = CFAbsoluteTimeGetCurrent()
            let builtMap = await Task.detached(priority: .userInitiated) {
                MindMapCanvasItem.fromMarkdown(markdown, at: targetX, y: targetY)
            }.value
            guard !Task.isCancelled, currentDraft.id == targetDraftId else { return }
            var txn = Transaction()
            txn.disablesAnimations = true
            withTransaction(txn) {
                selectTool(.select)
                mutateDraftWithUndo(id: targetDraftId) { copy in
                    copy.mindMaps.append(builtMap)
                }
            }
            let elapsedMs = Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded())
            DiagnosticsService.log(
                .feature,
                level: .info,
                source: "MindMap",
                "异步构建并插入思维导图 | 原文 \(markdown.count) 字 | 主分支 \(builtMap.root.children.count) 个 | 耗时 \(elapsedMs)ms"
            )
        }
    }

    private func insertTapeItem(at point: CGPoint? = nil) {
        let center = point ?? canvasController.currentViewportCenter()
        let palette = ["#FFCC00", "#FF9500", "#5AC8FA", "#A7F3D0", "#FBCFE8"]
        mutateDraftWithUndo(id: draftId) { copy in
            let color = palette[copy.tapeItems.count % palette.count]
            copy.tapeItems.append(
                CanvasTapeItem(
                    x: Double(center.x - 110),
                    y: Double(center.y - 23),
                    width: 220,
                    height: 46,
                    colorHex: color,
                    label: "轻点揭示"
                )
            )
        }
        selectTool(.select)
    }

    private func setAllTapes(revealed: Bool) {
        mutateDraftWithUndo(id: draftId) { copy in
            for idx in copy.tapeItems.indices {
                copy.tapeItems[idx].isRevealed = revealed
            }
        }
    }

    private func insertShapeItem(kind: CanvasShapeKind, at point: CGPoint? = nil) {
        let center = point ?? canvasController.currentViewportCenter()
        mutateDraftWithUndo(id: draftId) { copy in
            copy.shapeItems.append(
                CanvasShapeItem(
                    kind: kind,
                    x: Double(center.x - 90),
                    y: Double(center.y - 55),
                    width: 180,
                    height: kind == .arrowRight ? 48 : 110,
                    strokeColorHex: selectedColorHex
                )
            )
        }
        selectTool(.select)
    }

    private func insertTableItem(
        title: String? = nil,
        rows: [[String]]? = nil,
        at point: CGPoint? = nil
    ) {
        let center = point ?? canvasController.currentViewportCenter()
        let resolvedTitle = (title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? title!.trimmingCharacters(in: .whitespacesAndNewlines)
            : "对比表格"
        let resolvedRows = (rows?.count ?? 0) >= 2 ? rows! : [
            ["项目", "要点", "备注"],
            ["概念 A", "", ""],
            ["概念 B", "", ""]
        ]
        let colCount = max(2, resolvedRows.map(\.count).max() ?? 3)
        let smartColW: Double = colCount >= 5 ? 128 : (colCount == 4 ? 142 : 156)
        let totalW = Double(colCount) * smartColW
        mutateDraftWithUndo(id: draftId) { copy in
            copy.tableItems.append(
                CanvasTableItem(
                    x: Double(center.x) - totalW * 0.5,
                    y: Double(center.y) - 90,
                    title: resolvedTitle,
                    rows: resolvedRows,
                    columnWidth: smartColW
                )
            )
        }
        selectTool(.select)
    }

    private func insertStickerItem(text: String, symbol: String?, colorHex: String, isBadge: Bool, at point: CGPoint? = nil) {
        let center = point ?? canvasController.currentViewportCenter()
        mutateDraftWithUndo(id: draftId) { copy in
            copy.stickerItems.append(
                CanvasStickerItem(
                    text: text,
                    symbolName: symbol,
                    colorHex: colorHex,
                    isBadge: isBadge,
                    x: Double(center.x),
                    y: Double(center.y)
                )
            )
        }
        selectTool(.select)
    }

    private func insertWebCardItem(urlString: String, at point: CGPoint? = nil) {
        let center = point ?? canvasController.currentViewportCenter()
        let clean = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        mutateDraftWithUndo(id: draftId) { copy in
            copy.webCardItems.append(
                CanvasWebCardItem(
                    title: clean.replacingOccurrences(of: "https://", with: ""),
                    urlString: clean,
                    x: Double(center.x - 230),
                    y: Double(center.y - 180)
                )
            )
        }
        selectTool(.select)
    }

    private func insertFormulaItem(
        formula: String = "∫₀^∞ e^(-x²) dx = √π / 2",
        accentHex: String = "#5856D6",
        fontSize: Double = 26,
        autoPrettify: Bool = true,
        at point: CGPoint? = nil
    ) {
        let center = point ?? canvasController.currentViewportCenter()
        let cleaned = formula.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved: String
        if cleaned.isEmpty {
            resolved = "\\int_{0}^{\\infty} e^{-x^2}\\,dx = \\frac{\\sqrt{\\pi}}{2}"
        } else {
            // Preserve genuine LaTeX constructs for our native vector math engine instead of flattening \frac into (a)/(b)!
            let hasNativeLaTeX = cleaned.contains("\\frac") || cleaned.contains("\\dfrac")
                || cleaned.contains("\\sqrt") || cleaned.contains("\\sum")
                || cleaned.contains("\\int") || cleaned.contains("\\begin{")
                || cleaned.contains("^{") || cleaned.contains("_{")
                || cleaned.contains("\\lim") || cleaned.contains("\\vec")
            resolved = (autoPrettify && !hasNativeLaTeX) ? AIFormulaExtractor.prettifyLaTeX(cleaned) : cleaned
        }
        let lines = resolved.components(separatedBy: .newlines)
        let maxChars = lines.map(\.count).max() ?? resolved.count
        let estimatedW = max(340.0, min(560.0, Double(maxChars) * (fontSize * 0.66) + 96.0))
        let charsPerLine = max(14.0, (estimatedW - 44.0) / max(12.0, fontSize * 0.62))
        let visualLines = lines.reduce(0) { acc, line in
            acc + max(1, Int(ceil(Double(max(1, line.count)) / charsPerLine)))
        }
        let estimatedH = max(120.0, min(360.0, Double(max(1, visualLines)) * (fontSize * 1.62) + 72.0))
        var txn = Transaction()
        txn.disablesAnimations = true
        withTransaction(txn) {
            selectTool(.select)
            mutateDraftWithUndo(id: draftId) { copy in
                copy.formulaItems.append(
                    CanvasFormulaItem(
                        formula: resolved,
                        x: Double(center.x),
                        y: Double(center.y),
                        width: estimatedW,
                        height: estimatedH,
                        fontSize: fontSize,
                        accentHex: accentHex
                    )
                )
            }
        }
        DiagnosticsService.log(
            .feature,
            level: .info,
            source: "Formula",
            "插入数学公式卡片 (\(Int(estimatedW))×\(Int(estimatedH))): \(String(resolved.prefix(64)))"
        )
    }

    private func recognizeHandwrittenMathOnCanvas() async -> (formula: String, result: String?) {
        let isDark = currentDraft.canvasTheme.isDark
        let visibleRect = canvasController.visibleCanvasRect()

        func evaluateLines(_ text: String) -> (match: (String, String)?, lastLine: String?) {
            let lines = text
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            for line in lines.reversed() {
                if let value = MathEvaluator.evaluate(line) {
                    return ((MathEvaluator.normalizeExpression(line), MathEvaluator.formatNumber(value)), lines.last)
                }
            }
            return (nil, lines.last)
        }

        var viewportFallback: String? = nil
        if let visibleRect {
            let viewportText = await HandwritingOCRService.recognizeText(
                from: drawing,
                visibleRect: visibleRect,
                darkCanvas: isDark
            )
            let eval = evaluateLines(viewportText)
            if let match = eval.match {
                return (match.0, match.1)
            }
            viewportFallback = eval.lastLine
        }

        let fullText = await HandwritingOCRService.recognizeText(from: drawing, darkCanvas: isDark)
        let fullEval = evaluateLines(fullText)
        if let match = fullEval.match {
            return (match.0, match.1)
        }

        return (viewportFallback ?? fullEval.lastLine ?? "", nil)
    }

    @MainActor
    private func buildCanvasContextForAI(ignoreLassoSelection: Bool = false) async -> String {
        let draftTitle = currentDraft.displayTitle
        if !ignoreLassoSelection && lassoAISnapshotImage != nil {
            return "用户已通过套索/选图附加了一张画布选区的高清原始截图（所属草稿：\(draftTitle)）。请直接以截图中的手写笔迹、印刷题目、公式与图文为准进行识别、推导与解答，切勿编造图片之外的文字。"
        }
        if !ignoreLassoSelection,
           let selected = lassoAIContextText,
           !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "用户重点引用的内容：\n\(selected)\n\n（所属草稿：\(draftTitle)）"
        }

        let capturedDraftId = currentDraft.id
        let capturedTexts = currentDraft.textItems
            .map(\.text)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let capturedFormulas = currentDraft.formulaItems
            .map(\.formula)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let capturedMindMaps = currentDraft.mindMaps.map { map -> String in
            let branches = map.root.children.prefix(8).map(\.title).filter { !$0.isEmpty }
            return branches.isEmpty ? map.root.title : "\(map.root.title)：\(branches.joined(separator: " / "))"
        }.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let capturedTables = currentDraft.tableItems.compactMap { tbl -> String? in
            guard !tbl.rows.isEmpty else { return nil }
            let renderedRows = tbl.rows.prefix(12).map { "| " + $0.joined(separator: " | ") + " |" }
            return "表格「\(tbl.title)」：\n" + renderedRows.joined(separator: "\n")
        }
        let capturedDrawing = drawing
        let isDark = currentDraft.canvasTheme.isDark

        var parts: [String] = ["草稿标题：\(draftTitle)"]

        if !capturedTexts.isEmpty {
            parts.append("画布文本：\n" + capturedTexts.joined(separator: "\n---\n"))
        }

        if !capturedFormulas.isEmpty {
            parts.append("画布公式：\n" + capturedFormulas.joined(separator: "\n"))
        }

        if !capturedMindMaps.isEmpty {
            parts.append("画布思维导图：\n" + capturedMindMaps.joined(separator: "\n"))
        }

        if !capturedTables.isEmpty {
            parts.append("画布表格：\n" + capturedTables.joined(separator: "\n\n"))
        }

        if !capturedDrawing.strokes.isEmpty {
            let recognized = await HandwritingOCRService.recognizeText(from: capturedDrawing, darkCanvas: isDark)
            if !recognized.isEmpty {
                parts.append("手写识别内容：\n" + recognized)
                store.updateRecognizedText(recognized, for: capturedDraftId)
            }
        }

        return parts.joined(separator: "\n\n")
    }

    private func exportPDF() {
        let snapshot = currentDraft
        let liveDrawing = canvasController.canvasView?.drawing ?? drawing
        let targetDraftId = draftId
        var mediaURLMap: [String: URL] = [:]
        for item in snapshot.imageItems {
            mediaURLMap[item.fileName] = store.mediaURL(named: item.fileName)
        }
        let frozenURLMap = mediaURLMap
        showHandwritingToast("正在生成高清 PDF...")
        trackWorkspaceTask {
            do {
                let url = try await ExportService.exportPDFAsync(
                    draft: snapshot,
                    drawing: liveDrawing,
                    loadImage: { fileName in
                        guard let fileURL = frozenURLMap[fileName],
                              let data = try? Data(contentsOf: fileURL) else { return nil }
                        return UIImage(data: data)
                    }
                )
                guard !Task.isCancelled, draftId == targetDraftId else { return }
                DiagnosticsService.log(.feature, level: .info, source: "CanvasExport", "导出 PDF 成功: \(url.lastPathComponent)")
                shareFile = ShareableFile(url: url)
            } catch {
                guard !Task.isCancelled, draftId == targetDraftId else { return }
                DiagnosticsService.log(.error, level: .error, source: "CanvasExport", "导出 PDF 失败: \(error.localizedDescription)")
                alertMessage = "导出 PDF 失败：\(error.localizedDescription)"
            }
        }
    }

    private func exportPNG() {
        let snapshot = currentDraft
        let liveDrawing = canvasController.canvasView?.drawing ?? drawing
        let targetDraftId = draftId
        var mediaURLMap: [String: URL] = [:]
        for item in snapshot.imageItems {
            mediaURLMap[item.fileName] = store.mediaURL(named: item.fileName)
        }
        let frozenURLMap = mediaURLMap
        showHandwritingToast("正在生成高清 PNG 长图...")
        trackWorkspaceTask {
            do {
                let url = try await ExportService.exportPNGAsync(
                    draft: snapshot,
                    drawing: liveDrawing,
                    loadImage: { fileName in
                        guard let fileURL = frozenURLMap[fileName],
                              let data = try? Data(contentsOf: fileURL) else { return nil }
                        return UIImage(data: data)
                    }
                )
                guard !Task.isCancelled, draftId == targetDraftId else { return }
                DiagnosticsService.log(.feature, level: .info, source: "CanvasExport", "导出 PNG 成功: \(url.lastPathComponent)")
                shareFile = ShareableFile(url: url)
            } catch {
                guard !Task.isCancelled, draftId == targetDraftId else { return }
                DiagnosticsService.log(.error, level: .error, source: "CanvasExport", "导出 PNG 失败: \(error.localizedDescription)")
                alertMessage = "导出 PNG 失败：\(error.localizedDescription)"
            }
        }
    }

    private func exportMarkdown() {
        let snapshot = currentDraft
        let targetDraftId = draftId
        trackWorkspaceTask {
            do {
                let url = try await Task.detached(priority: .userInitiated) {
                    try ExportService.exportMarkdown(draft: snapshot)
                }.value
                guard !Task.isCancelled, draftId == targetDraftId else { return }
                DiagnosticsService.log(.feature, level: .info, source: "CanvasExport", "导出 Markdown 成功: \(url.lastPathComponent)")
                shareFile = ShareableFile(url: url)
            } catch {
                guard !Task.isCancelled, draftId == targetDraftId else { return }
                DiagnosticsService.log(.error, level: .error, source: "CanvasExport", "导出 Markdown 失败: \(error.localizedDescription)")
                alertMessage = "导出 Markdown 失败：\(error.localizedDescription)"
            }
        }
    }
}
