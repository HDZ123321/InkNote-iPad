import SwiftUI
import PencilKit
import PhotosUI

struct CanvasWorkspaceView: View {
    @EnvironmentObject private var store: DraftStore
    let draftId: UUID
    let onBack: () -> Void

    @State private var drawing: PKDrawing = PKDrawing()
    @State private var activeTool: CanvasToolKind = .pen
    @State private var previousPenTool: CanvasToolKind = .pen
    @State private var selectedColorHex: String = "#007AFF"
    @State private var strokeWidth: CGFloat = 3.5
    @State private var isCanvasLocked: Bool = false

    // Floating overlays
    @State private var showCalculator = false
    @State private var showTimer = false
    @State private var showAudioPopover = false
    @State private var isPPTMode = false
    @State private var currentPPTSlideIndex = 0
    @State private var touchDotLocation: CGPoint? = nil
    @State private var showAIAssistant = false
    @State private var showMindMapPopover = false
    @State private var showStickerPopover = false
    @State private var showTemplatePopover = false
    @State private var showBookmarksPopover = false
    @State private var showPenOptionsPopover = false
    @State private var showSearchPopover = false
    @State private var showSettingsModal = false
    @State private var settingsInitialSection: SettingsModalView.SettingsDestination? = nil

    @State private var isPromptingWebURL = false
    @State private var webURLInput = "https://zh.wikipedia.org"

    @StateObject private var audioService = AudioRecorderService()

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

    private let quickColors = [
        "#007AFF", "#1C1C1E", "#FF3B30", "#34C759",
        "#FF9500", "#AF52DE", "#5AC8FA", "#FFFFFF"
    ]

    private var currentDraft: Draft {
        store.draft(for: draftId) ?? Draft(id: draftId)
    }

    var body: some View {
        ZStack {
            // Fullscreen Zoomable Infinite Canvas
            InfiniteCanvasView(
                draft: currentDraft,
                settings: store.settings,
                drawing: $drawing,
                activeTool: activeTool,
                strokeColor: UIColor(hex: selectedColorHex),
                strokeWidth: strokeWidth,
                pencilOnly: store.settings.pencilOnly,
                isCanvasLocked: isCanvasLocked,
                twoFingerUndo: store.settings.twoFingerUndo,
                controller: canvasController,
                loadImage: { store.loadMediaImage(named: $0) },
                onUpdateDraft: { updated in
                    store.updateDraft(updated)
                },
                onDrawingChanged: { updatedDrawing in
                    store.saveDrawing(updatedDrawing, for: draftId)
                },
                onDidEndStroke: {
                    if activeTool == .eraser && store.settings.eraserAutoDeselect {
                        activeTool = previousPenTool
                    }
                }
            )
            .ignoresSafeArea()
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        if store.settings.presentationTouchDots {
                            touchDotLocation = val.location
                        }
                    }
                    .onEnded { _ in
                        touchDotLocation = nil
                    }
            )

            // Presentation Touch Dot indicator (演示模式触碰点)
            if store.settings.presentationTouchDots, let pt = touchDotLocation {
                Circle()
                    .fill(Color.accentColor.opacity(0.32))
                    .overlay(Circle().stroke(Color.accentColor, lineWidth: 2))
                    .frame(width: 34, height: 34)
                    .position(pt)
                    .allowsHitTesting(false)
            }

            // On-Canvas Draggable / Rotatable Ruler (标尺)
            if store.settings.showRulerTool {
                RulerOverlayView {
                    store.settings.showRulerTool = false
                    store.saveSettings()
                }
            }

            // Disappearing Laser Pointer presentation overlay
            if activeTool == .laser {
                LaserPointerOverlayView(laserColor: Color(hex: selectedColorHex == "#1C1C1E" ? "#FF3B30" : selectedColorHex))
                    .ignoresSafeArea()
            }

            // Top Floating Dual Liquid-Glass Capsules (native iPadOS 26 Liquid Glass)
            VStack {
                LiquidGlassContainer(spacing: 14) {
                    HStack(alignment: .center, spacing: 14) {
                        Spacer(minLength: 8)
                        if store.settings.showPenBox {
                            leftToolCapsule
                        }
                        Spacer(minLength: 16)
                        rightActionCapsule
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)

                Spacer()

                // Bottom Floating Corner Pills + Optional PPT Presenter Bar
                LiquidGlassContainer(spacing: 16) {
                    HStack(alignment: .bottom) {
                        if store.settings.showZoomBadge {
                            zoomAndLockPill
                        }
                        Spacer()
                        if isPPTMode {
                            PPTPresentationOverlayView(
                                slides: currentDraft.bookmarks,
                                currentSlideIndex: $currentPPTSlideIndex,
                                isLaserActive: activeTool == .laser,
                                onGoToSlide: { idx in
                                    if idx < currentDraft.bookmarks.count {
                                        canvasController.zoomTo(bookmark: currentDraft.bookmarks[idx])
                                    }
                                },
                                onCaptureSlide: {
                                    let bm = canvasController.currentBookmark(name: "视图 \(currentDraft.bookmarks.count + 1)")
                                    var copy = currentDraft
                                    copy.bookmarks.append(bm)
                                    store.updateDraft(copy, bumpDate: false)
                                    currentPPTSlideIndex = max(0, copy.bookmarks.count - 1)
                                },
                                onToggleLaser: {
                                    activeTool = (activeTool == .laser) ? .pen : .laser
                                },
                                onExit: {
                                    withAnimation(.snappy) { isPPTMode = false }
                                    if activeTool == .laser { activeTool = .pen }
                                }
                            )
                        }
                        Spacer()
                        bookmarksCornerButton
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 16)
            }

            // Floating Calculator Overlay (left side, draggable)
            if showCalculator {
                HStack {
                    FloatingCalculatorView(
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
                    .padding(.top, 64)
                    Spacer()
                }
                .transition(.scale(scale: 0.92).combined(with: .opacity))
            }

            // Floating Timer Overlay (Stopwatch & Pomodoro Countdown)
            if showTimer {
                VStack {
                    HStack {
                        FloatingTimerView {
                            withAnimation(.snappy) { showTimer = false }
                        }
                        .padding(.leading, 22)
                        .padding(.top, 64)
                        Spacer()
                    }
                    Spacer()
                }
                .transition(.scale(scale: 0.92).combined(with: .opacity))
            }

            // Floating Audio Recorder Popover
            if showAudioPopover {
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
                                    var copy = currentDraft
                                    copy.recordings.insert(item, at: 0)
                                    store.updateDraft(copy)
                                }
                            },
                            onTogglePlay: { rec in
                                audioService.togglePlayback(recording: rec, fileURL: store.audioURL(named: rec.fileName))
                            },
                            onDelete: { rec in
                                audioService.stopPlayback()
                                store.deleteAudioFile(named: rec.fileName)
                                var copy = currentDraft
                                copy.recordings.removeAll { $0.id == rec.id }
                                store.updateDraft(copy)
                            },
                            onClose: { withAnimation(.snappy) { showAudioPopover = false } }
                        )
                        .padding(.trailing, 24)
                        .padding(.top, 64)
                    }
                    Spacer()
                }
                .transition(.scale(scale: 0.95, anchor: .topTrailing).combined(with: .opacity))
            }

            // Floating AI Assistant Popover (top-right)
            if showAIAssistant {
                VStack {
                    HStack {
                        Spacer()
                        AIAssistantPopoverView(
                            settings: store.settings,
                            canvasContextProvider: {
                                await buildCanvasContextForAI()
                            },
                            onInsertTextToCanvas: { text in
                                insertTextItem(text: text, isSticky: true, stickyColorHex: "#FFFFFF")
                            },
                            onInsertMindMapToCanvas: { md in
                                insertMindMapFromMarkdown(md)
                            },
                            onOpenAISettings: {
                                settingsInitialSection = .ai
                                showSettingsModal = true
                            },
                            onClose: {
                                withAnimation(.snappy) { showAIAssistant = false }
                            }
                        )
                        .padding(.trailing, 24)
                        .padding(.top, 64)
                    }
                    Spacer()
                }
                .transition(.scale(scale: 0.95, anchor: .topTrailing).combined(with: .opacity))
            }

            // Floating Mind Map Popover (top-right)
            if showMindMapPopover {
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
                        .padding(.trailing, 24)
                        .padding(.top, 64)
                    }
                    Spacer()
                }
                .transition(.scale(scale: 0.95, anchor: .topTrailing).combined(with: .opacity))
            }

            // Floating Sticker & Asset Library Popover
            if showStickerPopover {
                VStack {
                    HStack {
                        Spacer()
                        StickerLibraryPopoverView(
                            onSelectSticker: { text, symbol, colorHex, isBadge in
                                insertStickerItem(text: text, symbol: symbol, colorHex: colorHex, isBadge: isBadge)
                            },
                            onClose: {
                                withAnimation(.snappy) { showStickerPopover = false }
                            }
                        )
                        .environmentObject(store)
                        .padding(.trailing, 24)
                        .padding(.top, 64)
                    }
                    Spacer()
                }
                .transition(.scale(scale: 0.95, anchor: .topTrailing).combined(with: .opacity))
            }

            // Floating Visual Paper Template & Theme Picker
            if showTemplatePopover {
                VStack {
                    HStack {
                        Spacer()
                        PaperTemplatePickerView(
                            currentTheme: currentDraft.canvasTheme,
                            currentStyle: currentDraft.paperStyle,
                            onSelectTheme: { theme in
                                var copy = currentDraft
                                copy.canvasTheme = theme
                                store.updateDraft(copy)
                                store.regenerateThumbnail(for: copy, drawing: drawing)
                            },
                            onSelectStyle: { style in
                                var copy = currentDraft
                                copy.paperStyle = style
                                store.updateDraft(copy)
                            },
                            onClose: {
                                withAnimation(.snappy) { showTemplatePopover = false }
                            }
                        )
                        .environmentObject(store)
                        .padding(.trailing, 24)
                        .padding(.top, 64)
                    }
                    Spacer()
                }
                .transition(.scale(scale: 0.95, anchor: .topTrailing).combined(with: .opacity))
            }

            // Floating Search / OCR Popover
            if showSearchPopover {
                VStack {
                    HStack {
                        Spacer()
                        searchOCRCard
                            .padding(.trailing, 24)
                            .padding(.top, 64)
                    }
                    Spacer()
                }
                .transition(.opacity)
            }
        }
        .onAppear {
            drawing = store.loadDrawing(for: draftId)
            if currentDraft.canvasTheme.isDark && selectedColorHex == "#1C1C1E" {
                selectedColorHex = "#5AC8FA"
            }
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self),
                   let uiImage = UIImage(data: data),
                   let fileName = store.saveMediaImage(
                       uiImage,
                       compressed: currentDraft.kind == .infinite ? store.settings.compressImagesInfinite : store.settings.compressImagesNotes
                   ) {
                    await MainActor.run {
                        let center = canvasController.currentViewportCenter()
                        let aspect = max(0.3, min(2.5, uiImage.size.height / max(1, uiImage.size.width)))
                        var updated = currentDraft
                        updated.imageItems.append(
                            CanvasImageItem(
                                fileName: fileName,
                                x: Double(center.x - 180),
                                y: Double(center.y - 120),
                                width: 360,
                                height: 360 * aspect
                            )
                        )
                        store.updateDraft(updated)
                        activeTool = .select
                    }
                }
                await MainActor.run { selectedPhotoItem = nil }
            }
        }
        .sheet(isPresented: $showSettingsModal, onDismiss: {
            settingsInitialSection = nil
        }) {
            SettingsModalView(initialSection: settingsInitialSection)
                .environmentObject(store)
                .presentationBackground(.ultraThinMaterial)
                .presentationCornerRadius(32)
        }
        .sheet(item: $shareFile) { file in
            ActivityShareSheet(url: file.url)
        }
        .confirmationDialog("确定清空本页所有手写笔迹吗？", isPresented: $isConfirmingClear, titleVisibility: .visible) {
            Button("清空手写", role: .destructive) {
                canvasController.clearDrawing { empty in
                    drawing = empty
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
        .alert("插入网页卡片", isPresented: $isPromptingWebURL) {
            TextField("输入网址（如 https://zh.wikipedia.org）", text: $webURLInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) {}
            Button("插入画布") {
                insertWebCardItem(urlString: webURLInput)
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

    // MARK: - Top-Left Drawing Tools Capsule (Supports Realistic Pens & Corner Style)

    private var toolbarCornerRadius: CGFloat {
        store.settings.toolbarCornerStyle == .capsule ? 24 : 12
    }

    private var leftToolCapsule: some View {
        let isRealistic = (store.settings.penBoxStyle == .realistic)
        return HStack(spacing: 4) {
            ForEach(CanvasToolKind.allCases) { tool in
                Button {
                    if tool != .eraser && tool != .select && tool != .laser && tool != .lasso {
                        previousPenTool = tool
                    }
                    activeTool = tool
                } label: {
                    Group {
                        if isRealistic && [.pen, .pencil, .highlighter, .fountainPen, .eraser].contains(tool) {
                            RealisticPenGraphicView(
                                tool: tool,
                                accentColor: Color(hex: selectedColorHex),
                                isSelected: activeTool == tool
                            )
                            .frame(width: 28, height: 34)
                        } else {
                            Image(systemName: tool.systemImage)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(activeTool == tool ? Color.accentColor : Color.primary)
                                .frame(width: 34, height: 34)
                                .background(
                                    Circle().fill(activeTool == tool ? Color.accentColor.opacity(0.16) : Color.clear)
                                )
                        }
                    }
                }
                .buttonStyle(.plain)
                .help(tool.displayName)
            }

            Divider()
                .frame(height: 18)
                .padding(.horizontal, 2)

            // Color & Stroke Width Popover Button
            Button {
                showPenOptionsPopover.toggle()
            } label: {
                Circle()
                    .fill(Color(hex: selectedColorHex))
                    .frame(width: 20, height: 20)
                    .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1.5))
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showPenOptionsPopover) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("墨水颜色与笔触粗细")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        ForEach(quickColors, id: \.self) { hex in
                            Button {
                                selectedColorHex = hex
                                if activeTool == .select || activeTool == .eraser || activeTool == .lasso {
                                    activeTool = .pen
                                }
                            } label: {
                                Circle()
                                    .fill(Color(hex: hex))
                                    .frame(width: 26, height: 26)
                                    .overlay(
                                        Circle().stroke(
                                            selectedColorHex == hex ? Color.accentColor : Color.primary.opacity(0.2),
                                            lineWidth: selectedColorHex == hex ? 3 : 1
                                        )
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("粗细")
                                .font(.caption)
                            Spacer()
                            Text("\(String(format: "%.1f", strokeWidth)) pt")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $strokeWidth, in: 1.0...16.0, step: 0.5)
                    }
                }
                .padding(16)
                .frame(width: 300)
            }

            // Native Apple PencilKit full floating palette toggle
            Button {
                if activeTool == .select { activeTool = .pen }
                canvasController.toggleNativeToolPicker()
            } label: {
                Image(systemName: "paintpalette")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(canvasController.isNativeToolPickerVisible ? Color.accentColor : Color.primary)
                    .frame(width: 34, height: 34)
                    .background(
                        Circle().fill(canvasController.isNativeToolPickerVisible ? Color.accentColor.opacity(0.16) : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            .help("展开/收起 Apple 原生笔刷盘")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .liquidGlass(
            in: RoundedRectangle(cornerRadius: toolbarCornerRadius, style: .continuous),
            interactive: true
        )
    }

    // MARK: - Top-Right Smart Tools & Actions Capsule

    private var rightActionCapsule: some View {
        HStack(spacing: 4) {
            // Back to Home Gallery
            capsuleIconButton(icon: "chevron.left", isActive: false, help: "返回草稿库") {
                exitWorkspace()
            }

            // Quick toggle between Drawing & Select/Text Edit
            capsuleIconButton(
                icon: activeTool == .select ? "cursorarrow" : "pencil.tip",
                isActive: activeTool != .select,
                help: activeTool == .select ? "当前：对象编辑模式" : "当前：手写模式"
            ) {
                activeTool = (activeTool == .select) ? .pen : .select
            }

            // AI Assistant
            capsuleIconButton(icon: "sparkle", isActive: showAIAssistant, help: "AI 助手") {
                withAnimation(.snappy) {
                    showAIAssistant.toggle()
                    if showAIAssistant {
                        showMindMapPopover = false
                        showSearchPopover = false
                    }
                }
            }

            // Floating Calculator
            capsuleIconButton(icon: "plus.forwardslash.minus", isActive: showCalculator, help: "悬浮 AI 计算器") {
                withAnimation(.snappy) { showCalculator.toggle() }
            }

            // Floating Focus Timer
            capsuleIconButton(icon: "timer", isActive: showTimer, help: "秒表与专注倒计时") {
                withAnimation(.snappy) { showTimer.toggle() }
            }

            // Classroom Audio Recorder
            Button {
                withAnimation(.snappy) {
                    showAudioPopover.toggle()
                    if showAudioPopover {
                        showAIAssistant = false
                        showMindMapPopover = false
                        showSearchPopover = false
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: audioService.isRecording ? "waveform.circle.fill" : "mic")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(audioService.isRecording ? Color.red : (showAudioPopover ? Color.accentColor : Color.primary))
                    if audioService.isRecording {
                        Text(AudioRecorderService.formatDuration(audioService.recordingElapsed))
                            .font(.caption2.bold().monospacedDigit())
                            .foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, audioService.isRecording ? 8 : 0)
                .frame(minWidth: 34, minHeight: 34)
                .background(
                    Capsule().fill(audioService.isRecording ? Color.red.opacity(0.14) : (showAudioPopover ? Color.accentColor.opacity(0.16) : Color.clear))
                )
            }
            .buttonStyle(.plain)
            .help("课堂录音与倍速回放")

            // Mind Map
            capsuleIconButton(icon: "point.3.connected.trianglepath.dotted", isActive: showMindMapPopover, help: "思维导图") {
                withAnimation(.snappy) {
                    showMindMapPopover.toggle()
                    if showMindMapPopover {
                        showAIAssistant = false
                        showSearchPopover = false
                    }
                }
            }

            // Stickers & Stamps Library
            capsuleIconButton(icon: "face.smiling", isActive: showStickerPopover, help: "贴纸与学科素材库") {
                withAnimation(.snappy) {
                    showStickerPopover.toggle()
                    if showStickerPopover {
                        showAIAssistant = false
                        showMindMapPopover = false
                        showTemplatePopover = false
                        showSearchPopover = false
                        showAudioPopover = false
                    }
                }
            }

            // PhotosPicker Insert Image
            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 34)
            }
            .help("插入图片到画布")

            // Undo / Redo
            capsuleIconButton(icon: "arrow.uturn.backward", isActive: false, help: "撤销") {
                canvasController.undo()
            }
            .disabled(!canvasController.canUndo)
            .opacity(canvasController.canUndo ? 1 : 0.35)

            capsuleIconButton(icon: "arrow.uturn.forward", isActive: false, help: "重做") {
                canvasController.redo()
            }
            .disabled(!canvasController.canRedo)
            .opacity(canvasController.canRedo ? 1 : 0.35)

            // Search / OCR
            capsuleIconButton(icon: "magnifyingglass", isActive: showSearchPopover, help: "搜索与手写识别") {
                withAnimation(.snappy) {
                    showSearchPopover.toggle()
                    if showSearchPopover {
                        showAIAssistant = false
                        showMindMapPopover = false
                    }
                }
            }

            // Quick Insert (+)
            Menu {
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
                    withAnimation(.snappy) { showStickerPopover = true }
                } label: {
                    Label("插入贴纸与学科素材...", systemImage: "face.smiling")
                }

                Button {
                    insertFormulaItem()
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
                    var copy = currentDraft
                    copy.bookmarks.append(bm)
                    store.updateDraft(copy, bumpDate: false)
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
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 34)
            }

            // More & Settings (...)
            Menu {
                Button {
                    withAnimation(.snappy) {
                        showTemplatePopover = true
                        showAIAssistant = false
                        showStickerPopover = false
                        showMindMapPopover = false
                    }
                } label: {
                    Label("画布配色与学科模板（预览）...", systemImage: "square.grid.2x2")
                }

                Menu("快速切换纸张纹理") {
                    ForEach(PaperStyle.allCases) { style in
                        Button {
                            var copy = currentDraft
                            copy.paperStyle = style
                            store.updateDraft(copy)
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
                            var copy = currentDraft
                            copy.tapeItems.removeAll()
                            store.updateDraft(copy)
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
                    exportMarkdown()
                } label: {
                    Label("导出 Markdown (.md)", systemImage: "doc.plaintext")
                }

                Divider()

                Button {
                    store.settings.showRulerTool.toggle()
                    store.saveSettings()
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

                Divider()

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
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 34)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .liquidGlass(
            in: RoundedRectangle(cornerRadius: toolbarCornerRadius, style: .continuous),
            interactive: true
        )
    }

    private func capsuleIconButton(icon: String, isActive: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(isActive ? Color.accentColor : Color.primary)
                .frame(width: 34, height: 34)
                .background(
                    Circle().fill(isActive ? Color.accentColor.opacity(0.16) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - Bottom Corner Controls (matching Prodrafts screenshots)

    private var zoomAndLockPill: some View {
        HStack(spacing: 12) {
            Button {
                canvasController.resetZoom()
            } label: {
                Text("\(Int((canvasController.zoomScale * 100).rounded()))%")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)
            .help("点击重置缩放为 100%")

            Button {
                withAnimation(.snappy) { isCanvasLocked.toggle() }
            } label: {
                Image(systemName: isCanvasLocked ? "lock.fill" : "lock.open")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(isCanvasLocked ? Color.orange : Color.primary)
            }
            .buttonStyle(.plain)
            .help(isCanvasLocked ? "已锁定画布缩放与拖动" : "点击锁定画布")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .liquidGlassPill(interactive: true)
    }

    private var bookmarksCornerButton: some View {
        Button {
            showBookmarksPopover.toggle()
        } label: {
            Image(systemName: currentDraft.isFavorite ? "star.square.fill" : "star.square")
                .font(.title3)
                .foregroundStyle(currentDraft.isFavorite ? Color.orange : Color.primary)
                .frame(width: 44, height: 44)
                .liquidGlassCircle(interactive: true, tint: currentDraft.isFavorite ? .orange : nil)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showBookmarksPopover) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("收藏与画布书签")
                        .font(.headline)
                    Spacer()
                    Button {
                        store.toggleFavorite(draftId: draftId)
                    } label: {
                        Label(
                            currentDraft.isFavorite ? "已收藏" : "收藏草稿",
                            systemImage: currentDraft.isFavorite ? "star.fill" : "star"
                        )
                        .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                }

                Divider()

                HStack {
                    TextField("标记当前位置名称...", text: $newBookmarkName)
                        .textFieldStyle(.roundedBorder)
                        .font(.subheadline)
                    Button("添加") {
                        let label = newBookmarkName.trimmingCharacters(in: .whitespacesAndNewlines)
                        let bm = canvasController.currentBookmark(name: label.isEmpty ? "区域 \(currentDraft.bookmarks.count + 1)" : label)
                        var copy = currentDraft
                        copy.bookmarks.append(bm)
                        store.updateDraft(copy, bumpDate: false)
                        newBookmarkName = ""
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                if currentDraft.bookmarks.isEmpty {
                    Text("在超大画布上可将重点区域保存为书签，随时一键跳转。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else {
                    ForEach(currentDraft.bookmarks) { bm in
                        HStack {
                            Button {
                                canvasController.zoomTo(bookmark: bm)
                                showBookmarksPopover = false
                            } label: {
                                HStack {
                                    Image(systemName: "mappin.circle.fill")
                                        .foregroundStyle(Color.accentColor)
                                    Text(bm.name)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Text("\(Int(bm.zoomScale * 100))%")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)

                            Button(role: .destructive) {
                                var copy = currentDraft
                                copy.bookmarks.removeAll { $0.id == bm.id }
                                store.updateDraft(copy, bumpDate: false)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(16)
            .frame(width: 300)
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
                Task {
                    let text = await HandwritingOCRService.recognizeText(from: drawing, darkCanvas: currentDraft.canvasTheme.isDark)
                    await MainActor.run {
                        var copy = currentDraft
                        copy.recognizedText = text
                        store.updateDraft(copy, bumpDate: false)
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
        if audioService.isRecording {
            if let item = audioService.stopRecording() {
                var copy = currentDraft
                copy.recordings.insert(item, at: 0)
                store.updateDraft(copy)
            }
        }
        audioService.stopPlayback()
        canvasController.hideNativeToolPicker()
        store.saveDrawing(drawing, for: draftId)
        let shouldAutoOCR = (currentDraft.kind == .infinite) ? store.settings.ocrInfiniteEnabled : store.settings.ocrNotesEnabled
        if shouldAutoOCR && !drawing.strokes.isEmpty {
            let capturedDrawing = drawing
            let draftSnapshot = currentDraft
            Task {
                let recognized = await HandwritingOCRService.recognizeText(from: capturedDrawing, darkCanvas: draftSnapshot.canvasTheme.isDark)
                await MainActor.run {
                    var updated = draftSnapshot
                    updated.recognizedText = recognized
                    store.updateDraft(updated, bumpDate: false)
                }
            }
        }
        onBack()
    }

    private func insertTextItem(text: String, isSticky: Bool, stickyColorHex: String) {
        let center = canvasController.currentViewportCenter()
        var copy = currentDraft
        copy.textItems.append(
            CanvasTextItem(
                text: text,
                x: Double(center.x - 150),
                y: Double(center.y - 60),
                width: 320,
                fontSize: store.settings.defaultFontSize,
                colorHex: isSticky ? "#1C1C1E" : copy.canvasTheme.defaultTextColorHex,
                isSticky: isSticky,
                stickyColorHex: stickyColorHex
            )
        )
        store.updateDraft(copy)
        activeTool = .select
    }

    private func insertDefaultMindMap() {
        let center = canvasController.currentViewportCenter()
        var copy = currentDraft
        copy.mindMaps.append(MindMapCanvasItem.defaultMap(at: Double(center.x - 220), y: Double(center.y - 120)))
        store.updateDraft(copy)
        activeTool = .select
    }

    private func insertMindMapFromMarkdown(_ markdown: String) {
        let center = canvasController.currentViewportCenter()
        var copy = currentDraft
        copy.mindMaps.append(MindMapCanvasItem.fromMarkdown(markdown, at: Double(center.x - 220), y: Double(center.y - 120)))
        store.updateDraft(copy)
        activeTool = .select
    }

    private func insertTapeItem() {
        let center = canvasController.currentViewportCenter()
        let palette = ["#FFCC00", "#FF9500", "#5AC8FA", "#A7F3D0", "#FBCFE8"]
        let color = palette[currentDraft.tapeItems.count % palette.count]
        var copy = currentDraft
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
        store.updateDraft(copy)
        activeTool = .select
    }

    private func setAllTapes(revealed: Bool) {
        var copy = currentDraft
        for idx in copy.tapeItems.indices {
            copy.tapeItems[idx].isRevealed = revealed
        }
        store.updateDraft(copy, bumpDate: false)
    }

    private func insertShapeItem(kind: CanvasShapeKind) {
        let center = canvasController.currentViewportCenter()
        var copy = currentDraft
        copy.shapeItems.append(
            CanvasShapeItem(
                kind: kind,
                x: Double(center.x - 90),
                y: Double(center.y - 55),
                width: kind == .arrowRight ? 180 : 180,
                height: kind == .arrowRight ? 48 : 110,
                strokeColorHex: selectedColorHex
            )
        )
        store.updateDraft(copy)
        activeTool = .select
    }

    private func insertTableItem() {
        let center = canvasController.currentViewportCenter()
        var copy = currentDraft
        copy.tableItems.append(
            CanvasTableItem(
                x: Double(center.x - 210),
                y: Double(center.y - 80)
            )
        )
        store.updateDraft(copy)
        activeTool = .select
    }

    private func insertStickerItem(text: String, symbol: String?, colorHex: String, isBadge: Bool) {
        let center = canvasController.currentViewportCenter()
        var copy = currentDraft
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
        store.updateDraft(copy)
        activeTool = .select
    }

    private func insertWebCardItem(urlString: String) {
        let center = canvasController.currentViewportCenter()
        let clean = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        var copy = currentDraft
        copy.webCardItems.append(
            CanvasWebCardItem(
                title: clean.replacingOccurrences(of: "https://", with: ""),
                urlString: clean,
                x: Double(center.x - 230),
                y: Double(center.y - 180)
            )
        )
        store.updateDraft(copy)
        activeTool = .select
    }

    private func insertFormulaItem() {
        let center = canvasController.currentViewportCenter()
        var copy = currentDraft
        copy.formulaItems.append(
            CanvasFormulaItem(
                formula: "∫₀^∞ e^(-x²) dx = √π / 2",
                x: Double(center.x),
                y: Double(center.y)
            )
        )
        store.updateDraft(copy)
        activeTool = .select
    }

    private func recognizeHandwrittenMathOnCanvas() async -> (formula: String, result: String?) {
        let text = await HandwritingOCRService.recognizeText(from: drawing, darkCanvas: currentDraft.canvasTheme.isDark)
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        // Try evaluating lines from newest/bottom to top
        for line in lines.reversed() {
            if let value = MathEvaluator.evaluate(line) {
                return (MathEvaluator.normalizeExpression(line), MathEvaluator.formatNumber(value))
            }
        }

        return (lines.last ?? "", nil)
    }

    private func buildCanvasContextForAI() async -> String {
        var parts: [String] = ["草稿标题：\(currentDraft.displayTitle)"]

        let texts = currentDraft.textItems.map(\.text).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if !texts.isEmpty {
            parts.append("画布文本：\n" + texts.joined(separator: "\n---\n"))
        }

        if !drawing.strokes.isEmpty {
            let recognized = await HandwritingOCRService.recognizeText(from: drawing, darkCanvas: currentDraft.canvasTheme.isDark)
            if !recognized.isEmpty {
                parts.append("手写识别内容：\n" + recognized)
                await MainActor.run {
                    var copy = currentDraft
                    copy.recognizedText = recognized
                    store.updateDraft(copy, bumpDate: false)
                }
            }
        }

        return parts.joined(separator: "\n\n")
    }

    private func exportPDF() {
        do {
            let url = try ExportService.exportPDF(
                draft: currentDraft,
                drawing: drawing,
                loadImage: { store.loadMediaImage(named: $0) }
            )
            shareFile = ShareableFile(url: url)
        } catch {
            alertMessage = "导出 PDF 失败：\(error.localizedDescription)"
        }
    }

    private func exportMarkdown() {
        do {
            let url = try ExportService.exportMarkdown(draft: currentDraft)
            shareFile = ShareableFile(url: url)
        } catch {
            alertMessage = "导出 Markdown 失败：\(error.localizedDescription)"
        }
    }
}
