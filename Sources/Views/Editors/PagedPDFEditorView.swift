import SwiftUI
import PDFKit
import PencilKit
import UIKit

// MARK: - Single Zoomable Page (PDF or Paper + PencilKit Overlay)

@MainActor
private final class PagedCanvasController: ObservableObject {
    weak var pkCanvas: PKCanvasView?
    @Published var canUndo = false
    @Published var canRedo = false

    func refresh() {
        canUndo = pkCanvas?.undoManager?.canUndo ?? false
        canRedo = pkCanvas?.undoManager?.canRedo ?? false
    }

    func undo() {
        pkCanvas?.undoManager?.undo()
        refresh()
    }

    func redo() {
        pkCanvas?.undoManager?.redo()
        refresh()
    }
}

private final class PagedScrollDelegateProxy: NSObject, UIScrollViewDelegate {
    weak var owner: ZoomablePageCanvasView.Coordinator?

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { owner?.container }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { owner?.handleScrollDidZoom(scrollView) }
    func scrollViewDidScroll(_ scrollView: UIScrollView) { owner?.handleScrollDidScroll(scrollView) }
}

private struct ZoomablePageCanvasView: UIViewRepresentable {
    let pageId: UUID
    let drawingRevision: Int
    let pageSize: CGSize
    let pdfImage: UIImage?
    let paperStyle: PaperStyle
    let rotationDegrees: Int
    @Binding var drawing: PKDrawing
    let activeTool: CanvasToolKind
    let strokeColor: UIColor
    let strokeWidth: CGFloat
    let stylusMode: StylusInputMode
    let eraserMode: EraserBehaviorMode
    let eraserWidth: CGFloat
    let showNativeToolPicker: Bool
    let controller: PagedCanvasController
    let onDrawingChanged: (PKDrawing) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> InfiniteCanvasHostView {
        let host = InfiniteCanvasHostView()
        let scroll = host.scrollView
        let pk = host.pkCanvas
        let c = context.coordinator

        c.scrollProxy.owner = c
        scroll.delegate = c.scrollProxy
        scroll.minimumZoomScale = 0.4
        scroll.maximumZoomScale = 4.5
        scroll.bouncesZoom = true
        scroll.backgroundColor = UIColor.secondarySystemBackground
        scroll.onBoundsSizeChanged = { [weak c, weak scroll] in
            guard let c, let sv = scroll else { return }
            c.centerPageIfNeeded(in: sv)
        }

        let container = UIView(frame: CGRect(origin: .zero, size: pageSize))
        container.backgroundColor = .white
        container.layer.shadowColor = UIColor.black.cgColor
        container.layer.shadowOpacity = 0.14
        container.layer.shadowRadius = 12
        container.layer.shadowOffset = CGSize(width: 0, height: 4)

        let bgPattern = CanvasBackgroundUIView(frame: container.bounds)
        bgPattern.theme = .pureWhite
        bgPattern.paperStyle = (pdfImage == nil) ? paperStyle : .blank
        container.addSubview(bgPattern)

        let imgView = UIImageView(frame: container.bounds)
        imgView.contentMode = .scaleAspectFit
        imgView.image = pdfImage
        container.addSubview(imgView)

        scroll.addSubview(container)
        scroll.contentSize = pageSize

        // Native-zoom PKCanvasView overlay so PDF annotations stay 100% vector razor-sharp at 450% zoom!
        pk.minimumZoomScale = 0.4
        pk.maximumZoomScale = 4.5
        pk.contentSize = pageSize
        pk.isScrollEnabled = true
        pk.delegate = c
        pk.stylusMode = stylusMode
        pk.installPalmRejectionProxyIfNeeded()
        pk.drawingPolicy = (stylusMode == .applePencilOnly) ? .pencilOnly : .anyInput
        c.isUpdatingFromModel = true
        pk.drawing = drawing
        c.isUpdatingFromModel = false

        c.scrollView = scroll
        c.container = container
        c.bgPattern = bgPattern
        c.imageView = imgView
        c.pkCanvas = pk
        c.loadedPageId = pageId
        c.loadedRevision = drawingRevision
        c.toolPicker.addObserver(pk)
        controller.pkCanvas = pk
        applyTool(to: pk)

        DispatchQueue.main.async {
            c.fitAndCenterPage(in: scroll, pageSize: pageSize)
        }

        return host
    }

    func updateUIView(_ host: InfiniteCanvasHostView, context: Context) {
        let scroll = host.scrollView
        let pk = host.pkCanvas
        let c = context.coordinator
        c.parent = self

        if let container = c.container, container.bounds.size != pageSize {
            let scale = max(0.1, scroll.zoomScale)
            c.isSyncing = true
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            container.bounds = CGRect(origin: .zero, size: pageSize)
            container.center = CGPoint(x: pageSize.width * scale * 0.5, y: pageSize.height * scale * 0.5)
            c.bgPattern?.frame = container.bounds
            c.imageView?.frame = container.bounds
            scroll.contentSize = CGSize(width: pageSize.width * scale, height: pageSize.height * scale)
            pk.zoomScale = 1.0
            pk.contentSize = pageSize
            pk.zoomScale = scale
            CATransaction.commit()
            c.centerPageIfNeeded(in: scroll)
            c.syncPKFromScroll()
            c.isSyncing = false
        }

        c.bgPattern?.paperStyle = (pdfImage == nil) ? paperStyle : .blank
        c.imageView?.image = pdfImage

        controller.pkCanvas = pk
        if c.loadedPageId != pageId || c.loadedRevision != drawingRevision {
            c.loadedPageId = pageId
            c.loadedRevision = drawingRevision
            c.isUpdatingFromModel = true
            pk.drawing = drawing
            pk.undoManager?.removeAllActions()
            c.isUpdatingFromModel = false
            DispatchQueue.main.async {
                controller.refresh()
            }
        }

        pk.stylusMode = stylusMode
        pk.installPalmRejectionProxyIfNeeded()
        let isAppleOnly = (stylusMode == .applePencilOnly)
        pk.drawingPolicy = isAppleOnly ? .pencilOnly : .anyInput
        scroll.panGestureRecognizer.minimumNumberOfTouches = isAppleOnly ? 1 : 2
        pk.panGestureRecognizer.minimumNumberOfTouches = isAppleOnly ? 1 : 2

        if c.lastNativePicker != showNativeToolPicker {
            c.lastNativePicker = showNativeToolPicker
            c.toolPicker.setVisible(showNativeToolPicker, forFirstResponder: pk)
            if showNativeToolPicker {
                DispatchQueue.main.async { pk.becomeFirstResponder() }
            } else if pk.isFirstResponder {
                pk.resignFirstResponder()
            }
        }

        if !showNativeToolPicker {
            applyTool(to: pk)
        }
    }

    private func applyTool(to pk: PKCanvasView) {
        switch activeTool {
        case .pen:
            pk.tool = PKInkingTool(.pen, color: strokeColor, width: strokeWidth)
        case .fountainPen:
            pk.tool = PKInkingTool(.fountainPen, color: strokeColor, width: strokeWidth)
        case .pencil:
            pk.tool = PKInkingTool(.pencil, color: strokeColor, width: max(strokeWidth, 3))
        case .highlighter:
            pk.tool = PKInkingTool(.marker, color: strokeColor.withAlphaComponent(0.35), width: max(strokeWidth * 3.5, 18))
        case .eraser:
            switch eraserMode {
            case .pixel:
                pk.tool = PKEraserTool(.bitmap, width: max(10, eraserWidth))
            case .stroke:
                pk.tool = PKEraserTool(.vector)
            }
        case .lasso:
            pk.tool = PKLassoTool()
        case .select, .laser:
            break
        }
    }

    static func dismantleUIView(_ uiView: InfiniteCanvasHostView, coordinator: Coordinator) {
        if let pk = coordinator.pkCanvas {
            coordinator.toolPicker.setVisible(false, forFirstResponder: pk)
            coordinator.toolPicker.removeObserver(pk)
        }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: ZoomablePageCanvasView
        weak var scrollView: InfiniteScrollView?
        var container: UIView?
        var bgPattern: CanvasBackgroundUIView?
        var imageView: UIImageView?
        weak var pkCanvas: PKCanvasView?
        let scrollProxy = PagedScrollDelegateProxy()
        let toolPicker = PKToolPicker()
        var loadedPageId: UUID?
        var loadedRevision: Int = -1
        var isUpdatingFromModel = false
        var lastNativePicker = false
        var isSyncing = false

        init(parent: ZoomablePageCanvasView) {
            self.parent = parent
        }

        func syncPKFromScroll() {
            guard let sv = scrollView, let pk = pkCanvas else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if abs(pk.zoomScale - sv.zoomScale) > 0.0005 { pk.zoomScale = sv.zoomScale }
            if pk.contentInset != sv.contentInset { pk.contentInset = sv.contentInset }
            if pk.contentOffset != sv.contentOffset { pk.contentOffset = sv.contentOffset }
            CATransaction.commit()
        }

        func syncScrollFromPK() {
            guard let sv = scrollView, let pk = pkCanvas else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if abs(sv.zoomScale - pk.zoomScale) > 0.0005 { sv.zoomScale = pk.zoomScale }
            centerPageIfNeeded(in: sv)
            if pk.contentInset != sv.contentInset { pk.contentInset = sv.contentInset }
            if sv.contentOffset != pk.contentOffset { sv.contentOffset = pk.contentOffset }
            CATransaction.commit()
        }

        func handleScrollDidZoom(_ scrollView: UIScrollView) {
            guard !isSyncing else { return }
            isSyncing = true
            centerPageIfNeeded(in: scrollView)
            syncPKFromScroll()
            isSyncing = false
        }

        func handleScrollDidScroll(_ scrollView: UIScrollView) {
            guard !isSyncing else { return }
            isSyncing = true
            syncPKFromScroll()
            isSyncing = false
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            guard scrollView === pkCanvas, !isSyncing else { return }
            isSyncing = true
            syncScrollFromPK()
            isSyncing = false
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard scrollView === pkCanvas, !isSyncing else { return }
            isSyncing = true
            syncScrollFromPK()
            isSyncing = false
        }

        func centerPageIfNeeded(in scrollView: UIScrollView) {
            let boundsSize = scrollView.bounds.size
            guard boundsSize.width > 50 && boundsSize.height > 50 else { return }
            let contentSize = scrollView.contentSize
            let insetX = max(24, (boundsSize.width - contentSize.width) * 0.5)
            let insetY = max(76, (boundsSize.height - contentSize.height) * 0.5)
            let newInset = UIEdgeInsets(top: insetY, left: insetX, bottom: max(76, insetY), right: insetX)
            if scrollView.contentInset != newInset {
                scrollView.contentInset = newInset
            }
            if let pk = pkCanvas, pk.contentInset != newInset {
                pk.contentInset = newInset
            }
        }

        func fitAndCenterPage(in scrollView: UIScrollView, pageSize: CGSize) {
            let boundsSize = scrollView.bounds.size
            guard boundsSize.width > 80 && boundsSize.height > 80 else { return }
            let fit = min((boundsSize.width - 64) / max(1, pageSize.width), (boundsSize.height - 150) / max(1, pageSize.height))
            let clamped = max(scrollView.minimumZoomScale, min(1.0, fit))
            isSyncing = true
            scrollView.setZoomScale(clamped, animated: false)
            centerPageIfNeeded(in: scrollView)
            syncPKFromScroll()
            isSyncing = false
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isUpdatingFromModel else { return }
            let d = canvasView.drawing
            DispatchQueue.main.async {
                self.parent.drawing = d
                self.parent.onDrawingChanged(d)
                self.parent.controller.refresh()
            }
        }
    }
}

// MARK: - Paged / PDF Annotator Workspace

struct PagedPDFEditorView: View {
    @EnvironmentObject private var store: DraftStore
    @Environment(\.scenePhase) private var scenePhase
    let draftId: UUID
    let onBack: () -> Void

    @State private var currentPageIndex: Int = 0
    @State private var currentDrawing: PKDrawing = PKDrawing()
    @State private var drawingRevision: Int = 0
    @StateObject private var pageController = PagedCanvasController()
    @State private var pdfDocument: PDFDocument? = nil
    @State private var renderedPageImage: UIImage? = nil

    @State private var activeTool: CanvasToolKind = .pen
    @State private var selectedColorHex: String = "#FF3B30"
    @State private var strokeWidth: CGFloat = 3.5
    @State private var showNativePicker = false
    @State private var showThumbnails = true
    @State private var showSearchPopover = false
    @State private var searchQuery = ""
    @State private var searchMatches: [PDFSearchMatch] = []
    @State private var shareFile: ShareableFile?
    @State private var alertMessage: String?

    private let tools: [CanvasToolKind] = [.pen, .fountainPen, .highlighter, .eraser, .lasso]
    private let colors = ["#FF3B30", "#007AFF", "#1C1C1E", "#34C759", "#FFCC00", "#AF52DE"]

    private var draft: Draft {
        store.draft(for: draftId) ?? Draft(id: draftId, kind: .pagedPDF)
    }

    private var pages: [DraftPage] {
        draft.pages.isEmpty ? [DraftPage(paperStyle: draft.paperStyle)] : draft.pages
    }

    private var activePage: DraftPage {
        let safeIdx = max(0, min(currentPageIndex, pages.count - 1))
        return pages[safeIdx]
    }

    var body: some View {
        HStack(spacing: 0) {
            if showThumbnails {
                pageSidebar
                    .frame(width: 210)
                    .background(Color(uiColor: .systemBackground))
                Divider()
            }

            ZStack {
                ZoomablePageCanvasView(
                    pageId: activePage.id,
                    drawingRevision: drawingRevision,
                    pageSize: currentPageSize(),
                    pdfImage: renderedPageImage,
                    paperStyle: activePage.paperStyle,
                    rotationDegrees: activePage.rotationDegrees,
                    drawing: $currentDrawing,
                    activeTool: activeTool,
                    strokeColor: UIColor(hex: selectedColorHex),
                    strokeWidth: strokeWidth,
                    stylusMode: store.settings.stylusInputMode,
                    eraserMode: store.settings.eraserMode,
                    eraserWidth: CGFloat(store.settings.eraserWidth),
                    showNativeToolPicker: showNativePicker,
                    controller: pageController,
                    onDrawingChanged: { updated in
                        store.savePageDrawing(updated, draftId: draftId, pageId: activePage.id)
                    }
                )
                .ignoresSafeArea(edges: .bottom)

                // Top floating Liquid Glass toolbar
                VStack {
                    LiquidGlassContainer(spacing: 12) {
                        HStack(spacing: 12) {
                            leftToolsBar
                            Spacer()
                            rightNavBar
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)

                    Spacer()

                    // Bottom quick page switcher Liquid Glass capsule
                    HStack(spacing: 10) {
                        Button {
                            goToPage(currentPageIndex - 1)
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 36, height: 36)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.liquidGlassPress)
                        .disabled(currentPageIndex <= 0)
                        .opacity(currentPageIndex <= 0 ? 0.35 : 1)

                        Text("第 \(currentPageIndex + 1) / \(pages.count) 页")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .padding(.horizontal, 4)

                        Button {
                            goToPage(currentPageIndex + 1)
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 36, height: 36)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.liquidGlassPress)
                        .disabled(currentPageIndex >= pages.count - 1)
                        .opacity(currentPageIndex >= pages.count - 1 ? 0.35 : 1)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .liquidGlassPill(interactive: false)
                    .padding(.bottom, 16)
                }

                if showSearchPopover {
                    VStack {
                        HStack {
                            Spacer()
                            pdfSearchCard
                                .padding(.trailing, 20)
                                .padding(.top, 64)
                        }
                        Spacer()
                    }
                }
            }
        }
        .onAppear {
            DiagnosticsService.shared.setActiveContext("PDF:\(draft.displayTitle)")
            if let pdfName = draft.pdfFileName {
                pdfDocument = store.loadPDFDocument(named: pdfName)
            }
            if draft.pages.isEmpty {
                var copy = draft
                copy.pages = [DraftPage(paperStyle: draft.paperStyle)]
                store.updateDraft(copy, bumpDate: false)
            }
            loadPage(at: 0)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .inactive || phase == .background {
                saveCurrentPageDrawing()
            }
        }
        .onDisappear {
            saveCurrentPageDrawing()
            DiagnosticsService.shared.setActiveContext("首页")
        }
        .sheet(item: $shareFile) { file in
            ActivityShareSheet(url: file.url)
        }
        .alert("提示", isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
    }

    // MARK: - Toolbars

    private var leftToolsBar: some View {
        HStack(spacing: 2) {
            Button {
                saveCurrentPageDrawing()
                onBack()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.subheadline.bold())
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.liquidGlassPress)

            Button {
                withAnimation(.snappy) { showThumbnails.toggle() }
            } label: {
                Image(systemName: "sidebar.left")
                    .foregroundStyle(showThumbnails ? Color.accentColor : .primary)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.liquidGlassPress)

            Divider().frame(height: 18).padding(.horizontal, 2)

            ForEach(tools) { tool in
                Button {
                    activeTool = tool
                } label: {
                    Image(systemName: tool.systemImage)
                        .font(.subheadline)
                        .foregroundStyle(activeTool == tool ? Color.accentColor : .primary)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(activeTool == tool ? Color.accentColor.opacity(0.16) : .clear))
                        .contentShape(Circle())
                }
                .buttonStyle(.liquidGlassPress)
            }

            Divider().frame(height: 18).padding(.horizontal, 2)

            ForEach(colors, id: \.self) { hex in
                Button {
                    selectedColorHex = hex
                    if activeTool == .eraser || activeTool == .lasso { activeTool = .pen }
                } label: {
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 18, height: 18)
                        .overlay(Circle().stroke(selectedColorHex == hex ? Color.accentColor : .clear, lineWidth: 2))
                        .frame(width: 36, height: 36)
                        .contentShape(Circle())
                }
                .buttonStyle(.liquidGlassPress)
            }

            Button {
                showNativePicker.toggle()
            } label: {
                Image(systemName: "paintpalette")
                    .foregroundStyle(showNativePicker ? Color.accentColor : .primary)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.liquidGlassPress)

            Divider().frame(height: 18).padding(.horizontal, 2)

            Button {
                pageController.undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.liquidGlassPress)
            .disabled(!pageController.canUndo)
            .opacity(pageController.canUndo ? 1 : 0.35)

            Button {
                pageController.redo()
            } label: {
                Image(systemName: "arrow.uturn.forward")
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.liquidGlassPress)
            .disabled(!pageController.canRedo)
            .opacity(pageController.canRedo ? 1 : 0.35)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .liquidGlassPill(interactive: false)
    }

    private var rightNavBar: some View {
        HStack(spacing: 4) {
            Button {
                toggleCurrentPageBookmark()
            } label: {
                Image(systemName: activePage.isBookmarked ? "bookmark.fill" : "bookmark")
                    .foregroundStyle(activePage.isBookmarked ? .orange : .primary)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.liquidGlassPress)

            if pdfDocument != nil {
                Button {
                    withAnimation(.snappy) { showSearchPopover.toggle() }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(showSearchPopover ? Color.accentColor : .primary)
                        .frame(width: 36, height: 36)
                        .contentShape(Circle())
                }
                .buttonStyle(.liquidGlassPress)
            }

            Menu {
                ForEach(PaperStyle.allCases) { style in
                    Button {
                        insertBlankPage(style: style)
                    } label: {
                        Label("添加「\(style.displayName)」笔记页", systemImage: style.systemImage)
                    }
                }
            } label: {
                Image(systemName: "doc.badge.plus")
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }

            Button {
                exportAnnotatedPDF()
            } label: {
                Label("导出 PDF", systemImage: "square.and.arrow.up")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
                    .background(Color.accentColor, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.liquidGlassPress(material: .tinted))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .liquidGlassPill(interactive: false)
    }

    // MARK: - Page Sidebar

    private var pageSidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(draft.displayTitle)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)

            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(Array(pages.enumerated()), id: \.element.id) { idx, page in
                        Button {
                            goToPage(idx)
                        } label: {
                            VStack(spacing: 6) {
                                ZStack(alignment: .topTrailing) {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(Color.white)
                                        .frame(height: 120)
                                        .overlay {
                                            if let pdfIdx = page.pdfPageIndex,
                                               let thumb = pdfDocument?.page(at: pdfIdx)?.thumbnail(of: CGSize(width: 160, height: 200), for: .mediaBox) {
                                                Image(uiImage: thumb)
                                                    .resizable()
                                                    .scaledToFit()
                                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                            } else {
                                                VStack(spacing: 4) {
                                                    Image(systemName: page.paperStyle.systemImage)
                                                        .font(.title2)
                                                        .foregroundStyle(.secondary)
                                                    Text(page.paperStyle.displayName)
                                                        .font(.caption2)
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                        }
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10)
                                                .strokeBorder(idx == currentPageIndex ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: idx == currentPageIndex ? 2.5 : 1)
                                        )

                                    if page.isBookmarked {
                                        Image(systemName: "bookmark.fill")
                                            .font(.caption)
                                            .foregroundStyle(.orange)
                                            .padding(6)
                                    }
                                }

                                HStack {
                                    Text("第 \(idx + 1) 页")
                                        .font(.caption.weight(idx == currentPageIndex ? .bold : .regular))
                                        .foregroundStyle(idx == currentPageIndex ? Color.accentColor : .secondary)
                                    Spacer()
                                    if pages.count > 1 {
                                        Button(role: .destructive) {
                                            deletePage(at: idx)
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(.horizontal, 12)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    private var pdfSearchCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("搜索 PDF 原文")
                    .font(.headline)
                Spacer()
                Button { showSearchPopover = false } label: {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundStyle(.primary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.08), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.liquidGlassPress)
            }

            HStack {
                TextField("输入关键词...", text: $searchQuery)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { runPDFSearch() }
                Button("搜索") { runPDFSearch() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }

            if !searchMatches.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(searchMatches) { m in
                            Button {
                                goToPage(m.pageIndex)
                                showSearchPopover = false
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("第 \(m.pageIndex + 1) 页")
                                        .font(.caption.bold())
                                        .foregroundStyle(Color.accentColor)
                                    Text("...\(m.snippet)...")
                                        .font(.caption)
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 240)
            }
        }
        .padding(16)
        .frame(width: 320)
        .liquidGlassCard(cornerRadius: 24)
    }

    // MARK: - Actions

    private func currentPageSize() -> CGSize {
        if let pdfIdx = activePage.pdfPageIndex,
           let bounds = pdfDocument?.page(at: pdfIdx)?.bounds(for: .mediaBox) {
            let scale = 920.0 / max(bounds.width, 1)
            return CGSize(width: 920, height: max(600, bounds.height * scale))
        }
        return CGSize(width: 820, height: 1160)
    }

    private func saveCurrentPageDrawing() {
        let safePages = pages
        guard currentPageIndex >= 0 && currentPageIndex < safePages.count else { return }
        store.savePageDrawing(currentDrawing, draftId: draftId, pageId: safePages[currentPageIndex].id)
    }

    private func goToPage(_ index: Int) {
        let clamped = max(0, min(index, pages.count - 1))
        if clamped != currentPageIndex {
            saveCurrentPageDrawing()
        }
        loadPage(at: clamped)
    }

    private func loadPage(at index: Int) {
        currentPageIndex = index
        let page = pages[index]
        currentDrawing = store.loadPageDrawing(draftId: draftId, pageId: page.id)
        drawingRevision += 1
        if let pdfIdx = page.pdfPageIndex, let pdfPage = pdfDocument?.page(at: pdfIdx) {
            renderedPageImage = PDFDocumentService.renderPage(pdfPage, targetWidth: 1200)
        } else {
            renderedPageImage = nil
        }
    }

    private func insertBlankPage(style: PaperStyle) {
        var copy = draft
        let newPage = DraftPage(paperStyle: style)
        let insertAt = min(currentPageIndex + 1, copy.pages.count)
        copy.pages.insert(newPage, at: insertAt)
        store.updateDraft(copy)
        loadPage(at: insertAt)
    }

    private func deletePage(at index: Int) {
        var copy = draft
        guard copy.pages.count > 1, index < copy.pages.count else { return }
        copy.pages.remove(at: index)
        store.updateDraft(copy)
        loadPage(at: max(0, min(currentPageIndex, copy.pages.count - 1)))
    }

    private func toggleCurrentPageBookmark() {
        var copy = draft
        guard currentPageIndex < copy.pages.count else { return }
        copy.pages[currentPageIndex].isBookmarked.toggle()
        store.updateDraft(copy, bumpDate: false)
    }

    private func runPDFSearch() {
        guard let doc = pdfDocument else { return }
        searchMatches = PDFDocumentService.searchText(in: doc, query: searchQuery)
    }

    private func exportAnnotatedPDF() {
        do {
            let url = try PDFDocumentService.exportAnnotatedPDF(
                draft: draft,
                sourceDocument: pdfDocument,
                loadPageDrawing: { store.loadPageDrawing(draftId: draftId, pageId: $0) }
            )
            shareFile = ShareableFile(url: url)
        } catch {
            alertMessage = "导出 PDF 失败：\(error.localizedDescription)"
        }
    }
}
