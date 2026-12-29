import Combine
import SwiftUI
import PDFKit
import PencilKit
import UIKit

// MARK: - Asynchronous PDF Render & Thumbnail Cache (Zero Main-Thread Rasterization Stutter)

private final class PDFRenderCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

private final class PDFBackgroundRenderer: @unchecked Sendable {
    private let pageQueue = DispatchQueue(label: "com.inknote.pdf.pageRender", qos: .userInitiated)
    private let thumbQueue = DispatchQueue(label: "com.inknote.pdf.thumbRender", qos: .utility)
    private var pageLoadedURL: URL? = nil
    private var pageDocument: PDFDocument? = nil
    private var thumbLoadedURL: URL? = nil
    private var thumbDocument: PDFDocument? = nil

    func configure(url: URL?) {
        pageQueue.async { [weak self] in
            guard let self else { return }
            if self.pageLoadedURL != url {
                self.pageLoadedURL = url
                self.pageDocument = url.flatMap { PDFDocument(url: $0) }
            }
        }
        thumbQueue.async { [weak self] in
            guard let self else { return }
            if self.thumbLoadedURL != url {
                self.thumbLoadedURL = url
                self.thumbDocument = url.flatMap { PDFDocument(url: $0) }
            }
        }
    }

    /// Loads PDF metadata & per-page canonical canvas sizes off the main thread, reusing the background `pageDocument`.
    func loadDocumentMetadata(url: URL) async -> (pageCount: Int, pageSizes: [Int: CGSize]) {
        await withCheckedContinuation { continuation in
            pageQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: (0, [:]))
                    return
                }
                if self.pageLoadedURL != url {
                    self.pageLoadedURL = url
                    self.pageDocument = PDFDocument(url: url)
                }
                guard let doc = self.pageDocument else {
                    continuation.resume(returning: (0, [:]))
                    return
                }
                let count = doc.pageCount
                var sizes: [Int: CGSize] = [:]
                sizes.reserveCapacity(min(count, 400))
                for idx in 0..<count {
                    if let page = doc.page(at: idx) {
                        sizes[idx] = PDFDocumentService.editorCanvasSize(for: page)
                    }
                }
                continuation.resume(returning: (count, sizes))
            }
        }
    }

    func renderThumbnail(pageIndex: Int, size: CGSize) async -> UIImage? {
        if Task.isCancelled { return nil }
        let flag = PDFRenderCancelFlag()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                thumbQueue.async { [weak self] in
                    guard !flag.isCancelled, let self, let page = self.thumbDocument?.page(at: pageIndex) else {
                        continuation.resume(returning: nil)
                        return
                    }
                    let img: UIImage = autoreleasepool {
                        page.thumbnail(of: size, for: .cropBox)
                    }
                    continuation.resume(returning: flag.isCancelled ? nil : img)
                }
            }
        } onCancel: {
            flag.cancel()
        }
    }

    func renderPage(pageIndex: Int, targetWidth: CGFloat) async -> UIImage? {
        if Task.isCancelled { return nil }
        let flag = PDFRenderCancelFlag()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                pageQueue.async { [weak self] in
                    guard !flag.isCancelled, let self, let page = self.pageDocument?.page(at: pageIndex) else {
                        continuation.resume(returning: nil)
                        return
                    }
                    let img = PDFDocumentService.renderPage(page, targetWidth: targetWidth)
                    continuation.resume(returning: flag.isCancelled ? nil : img)
                }
            }
        } onCancel: {
            flag.cancel()
        }
    }

    func extractPageText(pageIndex: Int) async -> String {
        if Task.isCancelled { return "" }
        return await withCheckedContinuation { continuation in
            pageQueue.async { [weak self] in
                guard let self, let page = self.pageDocument?.page(at: pageIndex) else {
                    continuation.resume(returning: "")
                    return
                }
                let text = autoreleasepool {
                    page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                }
                continuation.resume(returning: text)
            }
        }
    }

    func extractAllText(maxChars: Int = 14_000) async -> String {
        if Task.isCancelled { return "" }
        let flag = PDFRenderCancelFlag()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                pageQueue.async { [weak self] in
                    guard let self, let doc = self.pageDocument else {
                        continuation.resume(returning: "")
                        return
                    }
                    var remaining = maxChars
                    var chunks: [String] = []
                    for idx in 0..<doc.pageCount where remaining > 0 {
                        if flag.isCancelled { break }
                        autoreleasepool {
                            if let raw = doc.page(at: idx)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
                                let clipped = String(raw.prefix(remaining))
                                chunks.append("--- 第 \(idx + 1) 页 ---\n\(clipped)")
                                remaining -= clipped.count
                            }
                        }
                    }
                    continuation.resume(returning: chunks.joined(separator: "\n\n"))
                }
            }
        } onCancel: {
            flag.cancel()
        }
    }

    func searchText(query: String) async -> [PDFSearchMatch] {
        if Task.isCancelled { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let flag = PDFRenderCancelFlag()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                thumbQueue.async { [weak self] in
                    guard !flag.isCancelled, let self, let doc = self.thumbDocument else {
                        continuation.resume(returning: [])
                        return
                    }
                    let matches = PDFDocumentService.searchText(in: doc, query: trimmed)
                    continuation.resume(returning: flag.isCancelled ? [] : matches)
                }
            }
        } onCancel: {
            flag.cancel()
        }
    }
}

@MainActor
private final class PDFPageRenderCache: ObservableObject {
    private let renderer = PDFBackgroundRenderer()
    private let thumbCache: NSCache<NSNumber, UIImage> = {
        let c = NSCache<NSNumber, UIImage>()
        c.countLimit = 80
        c.totalCostLimit = 24 * 1024 * 1024
        return c
    }()
    private let pageCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 8
        c.totalCostLimit = 96 * 1024 * 1024
        return c
    }()
    private var configuredURL: URL? = nil
    private var memoryWarningCancellable: AnyCancellable? = nil

    init() {
        memoryWarningCancellable = NotificationCenter.default
            .publisher(for: UIApplication.didReceiveMemoryWarningNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.clearAll()
            }
    }

    func configure(pdfURL: URL?) {
        guard configuredURL != pdfURL else { return }
        configuredURL = pdfURL
        clearAll()
        renderer.configure(url: pdfURL)
    }

    func releaseDocument() {
        configuredURL = nil
        clearAll()
        renderer.configure(url: nil)
    }

    func clearAll() {
        thumbCache.removeAllObjects()
        pageCache.removeAllObjects()
    }

    func loadDocumentMetadata(url: URL) async -> (pageCount: Int, pageSizes: [Int: CGSize]) {
        await renderer.loadDocumentMetadata(url: url)
    }

    func extractPageText(for pdfIndex: Int) async -> String {
        await renderer.extractPageText(pageIndex: pdfIndex)
    }

    func extractAllText(maxChars: Int = 14_000) async -> String {
        await renderer.extractAllText(maxChars: maxChars)
    }

    func searchText(query: String) async -> [PDFSearchMatch] {
        await renderer.searchText(query: query)
    }

    func cachedThumbnail(for pdfIndex: Int) -> UIImage? {
        thumbCache.object(forKey: NSNumber(value: pdfIndex))
    }

    private func pageCacheKey(pdfIndex: Int, widthBucket: Int) -> NSString {
        "\(pdfIndex)#\(widthBucket)" as NSString
    }

    private func widthBucket(for targetWidth: CGFloat) -> Int {
        targetWidth >= 1800 ? 2200 : 1200
    }

    func cachedPageImage(for pdfIndex: Int, preferHighRes: Bool = false) -> UIImage? {
        if let hi = pageCache.object(forKey: pageCacheKey(pdfIndex: pdfIndex, widthBucket: 2200)) {
            return hi
        }
        if preferHighRes {
            return nil
        }
        return pageCache.object(forKey: pageCacheKey(pdfIndex: pdfIndex, widthBucket: 1200))
    }

    func loadThumbnail(for pdfIndex: Int) async -> UIImage? {
        if let cached = cachedThumbnail(for: pdfIndex) {
            return cached
        }
        let targetURL = configuredURL
        guard targetURL != nil else { return nil }
        guard let img = await renderer.renderThumbnail(pageIndex: pdfIndex, size: CGSize(width: 160, height: 200)) else {
            return nil
        }
        if configuredURL == targetURL {
            thumbCache.setObject(img, forKey: NSNumber(value: pdfIndex), cost: decodedByteCost(img))
        }
        return img
    }

    func loadPageImage(for pdfIndex: Int, targetWidth: CGFloat = 1200) async -> UIImage? {
        let bucket = widthBucket(for: targetWidth)
        let key = pageCacheKey(pdfIndex: pdfIndex, widthBucket: bucket)
        if let cached = pageCache.object(forKey: key) {
            return cached
        }
        if bucket == 1200, let hi = pageCache.object(forKey: pageCacheKey(pdfIndex: pdfIndex, widthBucket: 2200)) {
            return hi
        }
        let targetURL = configuredURL
        guard targetURL != nil else { return nil }
        guard let img = await renderer.renderPage(pageIndex: pdfIndex, targetWidth: CGFloat(bucket)) else {
            return nil
        }
        if configuredURL == targetURL {
            pageCache.setObject(img, forKey: key, cost: decodedByteCost(img))
        }
        return img
    }

    private func decodedByteCost(_ image: UIImage) -> Int {
        if let cg = image.cgImage {
            return max(1, cg.bytesPerRow * cg.height)
        }
        let w = max(1, image.size.width * image.scale)
        let h = max(1, image.size.height * image.scale)
        return max(1, Int(w * h * 4))
    }
}

private struct PDFSidebarThumbnailCell: View {
    let pdfIndex: Int
    let pdfCacheToken: String
    let renderCache: PDFPageRenderCache
    var rotationDegrees: Int = 0

    @State private var thumbnail: UIImage? = nil

    var body: some View {
        Group {
            if let img = thumbnail ?? renderCache.cachedThumbnail(for: pdfIndex) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .rotationEffect(.degrees(Double(((rotationDegrees % 360) + 360) % 360)))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                VStack(spacing: 4) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("P\(pdfIndex + 1)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .task(id: "\(pdfCacheToken)#\(pdfIndex)") {
            guard !pdfCacheToken.isEmpty else { return }
            if let cached = renderCache.cachedThumbnail(for: pdfIndex) {
                thumbnail = cached
                return
            }
            let rendered = await renderCache.loadThumbnail(for: pdfIndex)
            if !Task.isCancelled {
                thumbnail = rendered
            }
        }
    }
}

// MARK: - Single Zoomable Page (PDF or Paper + PencilKit Overlay)

@MainActor
private final class PagedCanvasController: ObservableObject {
    private struct PageHistory {
        var undoStack: [PKDrawing] = []
        var redoStack: [PKDrawing] = []
        var current: PKDrawing = PKDrawing()
    }

    weak var pkCanvas: PKCanvasView?
    var activePageId: UUID? = nil
    var loadedCanvasPageId: UUID? = nil
    var onApplyProgrammaticDrawing: ((UUID, PKDrawing) -> Void)?
    @Published var canUndo = false
    @Published var canRedo = false

    private var histories: [UUID: PageHistory] = [:]
    private let maxHistoryPerPage = 32

    func activatePage(_ pageId: UUID, drawing: PKDrawing) {
        activePageId = pageId
        if var existing = histories[pageId] {
            existing.current = drawing
            histories[pageId] = existing
        } else {
            histories[pageId] = PageHistory(undoStack: [], redoStack: [], current: drawing)
        }
        refresh()
    }

    func recordDrawingChange(pageId: UUID, newDrawing: PKDrawing) {
        var hist = histories[pageId] ?? PageHistory(undoStack: [], redoStack: [], current: PKDrawing())
        hist.undoStack.append(hist.current)
        if hist.undoStack.count > maxHistoryPerPage {
            hist.undoStack.removeFirst(hist.undoStack.count - maxHistoryPerPage)
        }
        hist.redoStack.removeAll()
        hist.current = newDrawing
        histories[pageId] = hist
        if pageId == activePageId {
            refresh()
        }
    }

    func removeHistory(for pageId: UUID) {
        histories.removeValue(forKey: pageId)
        refresh()
    }

    func refresh() {
        guard let pageId = activePageId, let hist = histories[pageId] else {
            canUndo = false
            canRedo = false
            return
        }
        canUndo = !hist.undoStack.isEmpty
        canRedo = !hist.redoStack.isEmpty
    }

    func undo() {
        guard let pageId = activePageId, var hist = histories[pageId], let prev = hist.undoStack.popLast() else {
            return
        }
        hist.redoStack.append(hist.current)
        hist.current = prev
        histories[pageId] = hist
        refresh()
        onApplyProgrammaticDrawing?(pageId, prev)
    }

    func redo() {
        guard let pageId = activePageId, var hist = histories[pageId], let next = hist.redoStack.popLast() else {
            return
        }
        hist.undoStack.append(hist.current)
        hist.current = next
        histories[pageId] = hist
        refresh()
        onApplyProgrammaticDrawing?(pageId, next)
    }
}

private final class PagedScrollDelegateProxy: NSObject, UIScrollViewDelegate {
    weak var owner: ZoomablePageCanvasView.Coordinator?

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { owner?.container }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { owner?.handleScrollDidZoom(scrollView) }
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        owner?.handleScrollDidEndZooming(scrollView)
    }
    func scrollViewDidScroll(_ scrollView: UIScrollView) { owner?.handleScrollDidScroll(scrollView) }
}

private struct ZoomablePageCanvasView: UIViewRepresentable {
    let pageId: UUID
    let drawingRevision: Int
    let pageSize: CGSize
    let pdfImage: UIImage?
    let canvasTheme: CanvasTheme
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
    let onZoomScaleSettled: (CGFloat) -> Void
    let onDrawingChanged: (UUID, PKDrawing) -> Void
    var onPencilDoubleTap: (() -> Void)? = nil
    var onTwoFingerTapUndo: (() -> Void)? = nil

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
        scroll.minimumZoomScale = 0.2
        scroll.maximumZoomScale = 4.5
        scroll.bouncesZoom = false
        scroll.backgroundColor = UIColor.secondarySystemBackground
        scroll.onBoundsSizeChanged = { [weak c, weak scroll] in
            guard let c, let sv = scroll else { return }
            let newSize = sv.bounds.size
            let widthDelta = abs(newSize.width - c.lastBoundsSize.width)
            let heightDelta = abs(newSize.height - c.lastBoundsSize.height)
            c.lastBoundsSize = newSize
            if !c.hasFittedInitialPage {
                c.fitAndCenterPage(in: sv, pageSize: c.parent.pageSize)
            } else if (widthDelta > 40 || heightDelta > 40) && sv.zoomScale <= 1.15 {
                c.fitAndCenterPage(in: sv, pageSize: c.parent.pageSize)
            } else {
                c.centerPageIfNeeded(in: sv)
                c.syncPKFromScroll()
            }
        }
        host.onLayoutChanged = { [weak c, weak scroll] in
            guard let c, let sv = scroll else { return }
            if !c.hasFittedInitialPage {
                c.fitAndCenterPage(in: sv, pageSize: c.parent.pageSize)
            } else {
                c.centerPageIfNeeded(in: sv)
                c.syncPKFromScroll()
            }
        }

        let container = UIView(frame: CGRect(origin: .zero, size: pageSize))
        container.backgroundColor = (pdfImage == nil) ? canvasTheme.uiColor : .white
        container.layer.shadowColor = UIColor.black.cgColor
        container.layer.shadowOpacity = 0.14
        container.layer.shadowRadius = 12
        container.layer.shadowOffset = CGSize(width: 0, height: 4)

        let bgPattern = CanvasBackgroundUIView(frame: container.bounds)
        bgPattern.theme = (pdfImage == nil) ? canvasTheme : .pureWhite
        bgPattern.paperStyle = (pdfImage == nil) ? paperStyle : .blank
        container.addSubview(bgPattern)

        let imgView = UIImageView(frame: container.bounds)
        imgView.contentMode = .scaleAspectFit
        imgView.image = pdfImage
        container.addSubview(imgView)
        c.applyImageRotation(to: imgView, in: container.bounds, degrees: rotationDegrees)

        scroll.addSubview(container)
        scroll.contentSize = pageSize

        // Native-zoom PKCanvasView overlay so PDF annotations stay 100% vector razor-sharp at 450% zoom!
        // CRITICAL: Force `.light` ink appearance on white PDF pages so black ink stays visible in Dark Mode.
        let useLightInk = (pdfImage != nil || !canvasTheme.isDark)
        pk.overrideUserInterfaceStyle = useLightInk ? .light : .dark
        let isAppleOnly = (stylusMode == .applePencilOnly)
        pk.minimumZoomScale = 0.2
        pk.maximumZoomScale = 4.5
        pk.bouncesZoom = false
        pk.contentSize = pageSize
        pk.isScrollEnabled = true
        pk.delegate = c
        pk.stylusMode = stylusMode
        pk.installPalmRejectionProxyIfNeeded()
        pk.drawingPolicy = isAppleOnly ? .pencilOnly : .anyInput
        scroll.panGestureRecognizer.minimumNumberOfTouches = isAppleOnly ? 1 : 2
        pk.panGestureRecognizer.minimumNumberOfTouches = isAppleOnly ? 1 : 2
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
        controller.activePageId = pageId
        controller.loadedCanvasPageId = pageId

        // Apple Pencil double-tap interaction + 2-finger tap undo
        let pencilInteraction = UIPencilInteraction()
        pencilInteraction.delegate = c
        host.addInteraction(pencilInteraction)
        c.pencilInteraction = pencilInteraction

        let twoFingerTap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.handleTwoFingerTap))
        twoFingerTap.numberOfTouchesRequired = 2
        twoFingerTap.numberOfTapsRequired = 1
        twoFingerTap.cancelsTouchesInView = false
        twoFingerTap.delegate = c
        host.addGestureRecognizer(twoFingerTap)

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

        let pageChanged = (c.loadedPageId != pageId)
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

        c.container?.backgroundColor = (pdfImage == nil) ? canvasTheme.uiColor : .white
        c.bgPattern?.theme = (pdfImage == nil) ? canvasTheme : .pureWhite
        c.bgPattern?.paperStyle = (pdfImage == nil) ? paperStyle : .blank
        if let imgView = c.imageView, let container = c.container {
            imgView.image = pdfImage
            c.applyImageRotation(to: imgView, in: container.bounds, degrees: rotationDegrees)
        }
        let useLightInk = (pdfImage != nil || !canvasTheme.isDark)
        let targetStyle: UIUserInterfaceStyle = useLightInk ? .light : .dark
        if pk.overrideUserInterfaceStyle != targetStyle {
            pk.overrideUserInterfaceStyle = targetStyle
        }

        controller.pkCanvas = pk
        if pageChanged || c.loadedRevision != drawingRevision {
            c.loadedPageId = pageId
            c.loadedRevision = drawingRevision
            controller.activePageId = pageId
            c.isUpdatingFromModel = true
            pk.drawing = drawing
            c.isUpdatingFromModel = false
            controller.loadedCanvasPageId = pageId
            if pageChanged {
                c.fitAndCenterPage(in: scroll, pageSize: pageSize)
            }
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
        if let interaction = coordinator.pencilInteraction {
            uiView.removeInteraction(interaction)
        }
        if let pk = coordinator.pkCanvas {
            coordinator.toolPicker.setVisible(false, forFirstResponder: pk)
            coordinator.toolPicker.removeObserver(pk)
        }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate, UIPencilInteractionDelegate, UIGestureRecognizerDelegate {
        var parent: ZoomablePageCanvasView
        weak var scrollView: InfiniteScrollView?
        var container: UIView?
        var bgPattern: CanvasBackgroundUIView?
        var imageView: UIImageView?
        weak var pkCanvas: PKCanvasView?
        var pencilInteraction: UIPencilInteraction?
        let scrollProxy = PagedScrollDelegateProxy()
        let toolPicker = PKToolPicker()
        var loadedPageId: UUID?
        var loadedRevision: Int = -1
        var hasFittedInitialPage = false
        var lastBoundsSize: CGSize = .zero
        var lastAppliedRotation: Int = 0
        var isUpdatingFromModel = false
        var lastNativePicker = false
        var isSyncing = false

        init(parent: ZoomablePageCanvasView) {
            self.parent = parent
        }

        func applyImageRotation(to imgView: UIImageView, in containerBounds: CGRect, degrees: Int) {
            let norm = ((degrees % 360) + 360) % 360
            let isQuarter = (norm == 90 || norm == 270)
            let targetBounds = isQuarter
                ? CGRect(x: 0, y: 0, width: containerBounds.height, height: containerBounds.width)
                : containerBounds
            imgView.transform = .identity
            imgView.bounds = targetBounds
            imgView.center = CGPoint(x: containerBounds.midX, y: containerBounds.midY)
            if norm != 0 {
                imgView.transform = CGAffineTransform(rotationAngle: CGFloat(norm) * .pi / 180.0)
            }
            lastAppliedRotation = norm
        }

        func syncPKFromScroll() {
            guard let sv = scrollView, let pk = pkCanvas else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if abs(pk.zoomScale - sv.zoomScale) > 0.0005 { pk.zoomScale = sv.zoomScale }
            if !sv.isZooming && !pk.isZooming && pk.contentInset != sv.contentInset {
                pk.contentInset = sv.contentInset
            }
            if pk.contentOffset != sv.contentOffset { pk.contentOffset = sv.contentOffset }
            CATransaction.commit()
        }

        func syncScrollFromPK() {
            guard let sv = scrollView, let pk = pkCanvas else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let clamped = max(sv.minimumZoomScale, min(sv.maximumZoomScale, pk.zoomScale))
            if abs(sv.zoomScale - clamped) > 0.0005 { sv.zoomScale = clamped }
            if !pk.isZooming && !sv.isZooming {
                centerPageIfNeeded(in: sv)
                if pk.contentInset != sv.contentInset { pk.contentInset = sv.contentInset }
            }
            if sv.contentOffset != pk.contentOffset { sv.contentOffset = pk.contentOffset }
            CATransaction.commit()
        }

        func handleScrollDidZoom(_ scrollView: UIScrollView) {
            guard !isSyncing else { return }
            isSyncing = true
            syncPKFromScroll()
            isSyncing = false
        }

        func handleScrollDidEndZooming(_ scrollView: UIScrollView) {
            guard !isSyncing else { return }
            isSyncing = true
            centerPageIfNeeded(in: scrollView)
            syncPKFromScroll()
            isSyncing = false
            let settledScale = scrollView.zoomScale
            DispatchQueue.main.async { [weak self] in
                self?.parent.onZoomScaleSettled(settledScale)
            }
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

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            guard scrollView === pkCanvas, !isSyncing else { return }
            isSyncing = true
            syncScrollFromPK()
            if let sv = self.scrollView {
                centerPageIfNeeded(in: sv)
                syncPKFromScroll()
            }
            isSyncing = false
            let settledScale = self.scrollView?.zoomScale ?? scale
            DispatchQueue.main.async { [weak self] in
                self?.parent.onZoomScaleSettled(settledScale)
            }
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard scrollView === pkCanvas, !isSyncing else { return }
            isSyncing = true
            syncScrollFromPK()
            isSyncing = false
        }

        func centerPageIfNeeded(in scrollView: UIScrollView) {
            guard !scrollView.isZooming, pkCanvas?.isZooming != true else { return }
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
            hasFittedInitialPage = true
            let fit = min((boundsSize.width - 64) / max(1, pageSize.width), (boundsSize.height - 150) / max(1, pageSize.height))
            let clamped = max(scrollView.minimumZoomScale, min(1.0, fit))
            isSyncing = true
            scrollView.setZoomScale(clamped, animated: false)
            centerPageIfNeeded(in: scrollView)
            scrollView.contentOffset = CGPoint(x: -scrollView.contentInset.left, y: -scrollView.contentInset.top)
            syncPKFromScroll()
            isSyncing = false
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isUpdatingFromModel else { return }
            let d = canvasView.drawing
            let sourcePageId = loadedPageId ?? parent.pageId
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.loadedPageId == sourcePageId {
                    self.parent.drawing = d
                }
                self.parent.controller.recordDrawingChange(pageId: sourcePageId, newDrawing: d)
                self.parent.onDrawingChanged(sourcePageId, d)
            }
        }

        func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
            DispatchQueue.main.async { [weak self] in
                self?.parent.onPencilDoubleTap?()
            }
        }

        @objc func handleTwoFingerTap() {
            DispatchQueue.main.async { [weak self] in
                self?.parent.onTwoFingerTapUndo?()
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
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
    @StateObject private var renderCache = PDFPageRenderCache()
    @State private var pdfPageSizes: [Int: CGSize] = [:]
    @State private var hasPDFSource: Bool = false
    @State private var pdfCacheToken: String = ""
    @State private var renderedPageImage: UIImage? = nil
    @State private var metadataLoadTask: Task<Void, Never>? = nil
    @State private var pageRenderTask: Task<Void, Never>? = nil
    @State private var hiResUpgradeTask: Task<Void, Never>? = nil
    @State private var searchTask: Task<Void, Never>? = nil
    @State private var exportTask: Task<Void, Never>? = nil
    @State private var isExportingPDF = false
    @State private var isSearchingPDF = false
    @State private var showPageJumpPopover = false
    @State private var pageJumpInput = ""
    @State private var scrubbingPageNumber: Double? = nil

    @State private var activeTool: CanvasToolKind = .pen
    @State private var previousToolBeforeEraser: CanvasToolKind = .pen
    @State private var selectedColorHex: String = "#FF3B30"
    @State private var strokeWidth: CGFloat = 3.5
    @State private var showNativePicker = false
    @State private var showThumbnails = true
    @State private var showSearchPopover = false
    @State private var showAI = false
    @State private var hasActivatedAI = false
    @State private var showAISettings = false
    @State private var pdfToastMessage: String? = nil
    @State private var pdfToastTask: Task<Void, Never>? = nil
    @State private var searchQuery = ""
    @State private var searchMatches: [PDFSearchMatch] = []
    @State private var hasExecutedSearch = false
    @State private var pendingDeletePageIndex: Int? = nil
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

            GeometryReader { geo in
                ZStack {
                    ZoomablePageCanvasView(
                        pageId: activePage.id,
                        drawingRevision: drawingRevision,
                        pageSize: currentPageSize(),
                        pdfImage: renderedPageImage,
                        canvasTheme: draft.canvasTheme,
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
                        onZoomScaleSettled: { scale in
                            if scale >= 1.65 {
                                upgradeCurrentPageToHighRes()
                            }
                        },
                        onDrawingChanged: { sourcePageId, updated in
                            store.savePageDrawing(updated, draftId: draftId, pageId: sourcePageId)
                        },
                        onPencilDoubleTap: {
                            if activeTool == .eraser {
                                activeTool = previousToolBeforeEraser
                            } else {
                                previousToolBeforeEraser = activeTool
                                activeTool = .eraser
                            }
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        },
                        onTwoFingerTapUndo: {
                            guard pageController.canUndo else { return }
                            pageController.undo()
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            showPDFToast("已撤销上一笔")
                        }
                    )
                    .ignoresSafeArea(edges: .bottom)

                    // Top floating Liquid Glass toolbar
                    VStack {
                        LiquidGlassContainer(spacing: 12) {
                            HStack(spacing: 10) {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    leftToolsBar
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                rightNavBar
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 10)

                        if let toast = pdfToastMessage {
                            LiquidGlassToastPill(icon: "sparkles", message: toast, tint: .accentColor)
                                .padding(.top, 6)
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }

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

                            Button {
                                pageJumpInput = "\(currentPageIndex + 1)"
                                showPageJumpPopover = true
                            } label: {
                                let shownPage = scrubbingPageNumber.map { Int($0.rounded()) } ?? (currentPageIndex + 1)
                                Text("第 \(shownPage) / \(pages.count) 页")
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .popover(isPresented: $showPageJumpPopover, arrowEdge: .bottom) {
                                pageJumpPopoverContent
                            }

                            if pages.count >= 4 {
                                Slider(
                                    value: Binding(
                                        get: { scrubbingPageNumber ?? Double(currentPageIndex + 1) },
                                        set: { scrubbingPageNumber = $0 }
                                    ),
                                    in: 1...Double(pages.count),
                                    step: 1,
                                    onEditingChanged: { editing in
                                        if !editing, let targetNum = scrubbingPageNumber {
                                            let targetIdx = max(0, min(pages.count - 1, Int(targetNum.rounded()) - 1))
                                            scrubbingPageNumber = nil
                                            goToPage(targetIdx)
                                        }
                                    }
                                )
                                .tint(Color.accentColor)
                                .frame(width: min(190, max(96, geo.size.width * 0.20)))
                            }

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

                    if hasActivatedAI || showAI {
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
                                    isPanelVisible: showAI,
                                    externalLayoutMode: Binding(
                                        get: { store.settings.aiDefaultLayoutMode },
                                        set: { store.settings.aiDefaultLayoutMode = $0 }
                                    ),
                                    externalSideDockWidth: Binding(
                                        get: { store.settings.aiSideDockWidth },
                                        set: { store.settings.aiSideDockWidth = $0 }
                                    ),
                                    draftSyncId: draftId,
                                    persistedMessages: draft.aiChatHistory,
                                    onMessagesChanged: { updated in
                                        store.updateAIChatHistory(updated, for: draftId)
                                    },
                                    persistedDoubaoMessages: draft.doubaoChatHistory,
                                    onDoubaoMessagesChanged: { updated in
                                        store.updateDoubaoChatHistory(updated, for: draftId)
                                    },
                                    doubaoController: .shared,
                                    canvasContextProvider: {
                                        await buildCurrentPageAIContext()
                                    },
                                    fullCanvasContextProvider: {
                                        await buildFullPDFAIContext()
                                    },
                                    canvasSnapshotProvider: {
                                        await renderCurrentPageCompositeSnapshot()
                                    },
                                    onInsertTextToCanvas: { reply in
                                        saveAIExcerptForPDF(reply, label: "AI 笔记摘要")
                                    },
                                    onInsertStickyToCanvas: { reply in
                                        saveAIExcerptForPDF(reply, label: "AI 要点便签")
                                    },
                                    onInsertMindMapToCanvas: { md in
                                        saveAIExcerptForPDF(md, label: "AI 思维导图大纲")
                                    },
                                    onInsertFormulaToCanvas: { formula in
                                        saveAIExcerptForPDF(formula, label: "AI 数学公式")
                                    },
                                    onInsertStudyCardToCanvas: { card in
                                        saveAIExcerptForPDF("## \(card.title)\n\(card.body)", label: "AI 卡片：\(card.title)")
                                    },
                                    onInsertStudyCardsDeckToCanvas: { cards in
                                        let merged = cards.map { "## \($0.title)\n\($0.body)" }.joined(separator: "\n\n")
                                        saveAIExcerptForPDF(merged, label: "AI 学习卡片集（\(cards.count)张）")
                                    },
                                    onOpenAISettings: {
                                        showAISettings = true
                                    },
                                    onSettingsChanged: {
                                        store.saveSettings()
                                    },
                                    onClose: {
                                        withAnimation(.snappy) { showAI = false }
                                    }
                                )
                                .padding(.trailing, 14)
                                .padding(.top, 14)
                            }
                            Spacer()
                        }
                        .opacity(showAI ? 1 : 0)
                        .scaleEffect(showAI ? 1.0 : 0.96, anchor: .topTrailing)
                        .allowsHitTesting(showAI)
                        .animation(InkMotion.popover, value: showAI)
                    }
                }
            }
            .onChange(of: showAI) { _, visible in
                if visible && !hasActivatedAI {
                    hasActivatedAI = true
                }
            }
        }
        .onAppear {
            DiagnosticsService.shared.setActiveContext("PDF:\(draft.displayTitle)")
            pageController.onApplyProgrammaticDrawing = { targetPageId, restoredDrawing in
                if activePage.id == targetPageId {
                    currentDrawing = restoredDrawing
                    drawingRevision += 1
                }
                store.savePageDrawing(restoredDrawing, draftId: draftId, pageId: targetPageId)
            }
            if let pdfName = draft.pdfFileName {
                let url = store.pdfURL(named: pdfName)
                hasPDFSource = true
                renderCache.configure(pdfURL: url)
                pdfCacheToken = pdfName
                metadataLoadTask?.cancel()
                metadataLoadTask = Task {
                    let meta = await renderCache.loadDocumentMetadata(url: url)
                    guard !Task.isCancelled else { return }
                    self.pdfPageSizes = meta.pageSizes
                }
            } else {
                hasPDFSource = false
                pdfPageSizes = [:]
                renderCache.configure(pdfURL: nil)
                pdfCacheToken = ""
            }
            if draft.pages.isEmpty {
                store.mutateDraft(id: draftId, bumpDate: false) { copy in
                    if copy.pages.isEmpty {
                        copy.pages = [DraftPage(paperStyle: copy.paperStyle)]
                    }
                }
            }
            let initialPageIdx = max(0, min(draft.lastPageIndex, max(0, pages.count - 1)))
            loadPage(at: initialPageIdx)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                saveCurrentPageDrawing(flushSync: true)
            } else if phase == .inactive {
                saveCurrentPageDrawing(flushSync: false)
            }
        }
        .onDisappear {
            metadataLoadTask?.cancel()
            pageRenderTask?.cancel()
            hiResUpgradeTask?.cancel()
            searchTask?.cancel()
            exportTask?.cancel()
            pdfToastTask?.cancel()
            saveCurrentPageDrawing(flushSync: true)
            let currentDraft = draft
            if let firstPage = currentDraft.pages.first {
                let firstDrawing = store.loadPageDrawing(draftId: draftId, pageId: firstPage.id)
                store.regenerateThumbnail(for: currentDraft, drawing: firstDrawing, force: true)
            }
            if store.settings.ocrNotesEnabled && !currentDrawing.strokes.isEmpty {
                let drawingCopy = currentDrawing
                let isDark = (activePage.pdfPageIndex == nil) ? currentDraft.canvasTheme.isDark : false
                let targetId = draftId
                let storeRef = store
                let existingRecognized = currentDraft.recognizedText
                Task { @MainActor in
                    let recognized = await HandwritingOCRService.recognizeText(from: drawingCopy, darkCanvas: isDark)
                    let clean = recognized.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty && !existingRecognized.contains(clean) {
                        let merged: String
                        if existingRecognized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            merged = clean
                        } else {
                            let combined = existingRecognized + "\n" + clean
                            merged = combined.count > 16_000 ? String(combined.suffix(16_000)) : combined
                        }
                        storeRef.updateRecognizedText(merged, for: targetId)
                    }
                }
            }
            renderCache.releaseDocument()
            pdfPageSizes = [:]
            renderedPageImage = nil
            DiagnosticsService.shared.setActiveContext("首页")
        }
        .sheet(isPresented: $showAISettings) {
            SettingsModalView(initialSection: .ai)
                .environmentObject(store)
                .presentationBackground(.clear)
                .presentationCornerRadius(34)
        }
        .confirmationDialog(
            "确定删除第 \((pendingDeletePageIndex ?? 0) + 1) 页及其批注吗？",
            isPresented: Binding(
                get: { pendingDeletePageIndex != nil },
                set: { if !$0 { pendingDeletePageIndex = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let idx = pendingDeletePageIndex {
                Button("删除该页", role: .destructive) {
                    pendingDeletePageIndex = nil
                    deletePage(at: idx)
                }
            }
            Button("取消", role: .cancel) {
                pendingDeletePageIndex = nil
            }
        } message: {
            Text("删除后该页的手写批注将同时移除。")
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
                saveCurrentPageDrawing(flushSync: true)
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
                    showNativePicker = false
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
                    showNativePicker = false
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
                withAnimation(.snappy) {
                    showSearchPopover = false
                    showAI.toggle()
                }
            } label: {
                Image(systemName: "sparkles")
                    .foregroundStyle(showAI ? Color.accentColor : .primary)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(showAI ? Color.accentColor.opacity(0.16) : .clear))
                    .contentShape(Circle())
            }
            .buttonStyle(.liquidGlassPress)
            .keyboardShortcut("k", modifiers: .command)
            .help("打开 AI 阅读与解题助手（⌘K）")

            Button {
                toggleCurrentPageBookmark()
            } label: {
                Image(systemName: activePage.isBookmarked ? "bookmark.fill" : "bookmark")
                    .foregroundStyle(activePage.isBookmarked ? .orange : .primary)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.liquidGlassPress)

            Button {
                rotateCurrentPage()
            } label: {
                Image(systemName: "rotate.right")
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.liquidGlassPress)
            .help("顺时针旋转当前页 90°")

            if hasPDFSource {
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
                HStack(spacing: 6) {
                    if isExportingPDF {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(.white)
                    } else {
                        Image(systemName: "square.and.arrow.up")
                    }
                    Text(isExportingPDF ? "导出中..." : "导出 PDF")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(Color.accentColor, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.liquidGlassPress(material: .tinted))
            .disabled(isExportingPDF)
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
                        VStack(spacing: 6) {
                            Button {
                                goToPage(idx)
                            } label: {
                                ZStack(alignment: .topTrailing) {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(page.pdfPageIndex != nil ? Color.white : draft.canvasTheme.color)
                                        .frame(height: 120)
                                        .overlay {
                                            if let pdfIdx = page.pdfPageIndex {
                                                PDFSidebarThumbnailCell(
                                                    pdfIndex: pdfIdx,
                                                    pdfCacheToken: pdfCacheToken,
                                                    renderCache: renderCache,
                                                    rotationDegrees: page.rotationDegrees
                                                )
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
                            }
                            .buttonStyle(.plain)

                            HStack {
                                Button {
                                    goToPage(idx)
                                } label: {
                                    Text("第 \(idx + 1) 页")
                                        .font(.caption.weight(idx == currentPageIndex ? .bold : .regular))
                                        .foregroundStyle(idx == currentPageIndex ? Color.accentColor : .secondary)
                                }
                                .buttonStyle(.plain)
                                Spacer()
                                if pages.count > 1 {
                                    Button(role: .destructive) {
                                        pendingDeletePageIndex = idx
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .frame(width: 26, height: 24)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(.horizontal, 12)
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
                Button(isSearchingPDF ? "搜索中..." : "搜索") { runPDFSearch() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(isSearchingPDF)
            }

            if !searchMatches.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(searchMatches) { m in
                            let mappedIndex = pages.firstIndex(where: { $0.pdfPageIndex == m.pageIndex })
                            Button {
                                if let mappedIndex {
                                    goToPage(mappedIndex)
                                }
                                showSearchPopover = false
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(mappedIndex != nil ? "第 \((mappedIndex ?? m.pageIndex) + 1) 页（原 PDF P\(m.pageIndex + 1)）" : "原 PDF 第 \(m.pageIndex + 1) 页（已删除）")
                                        .font(.caption.bold())
                                        .foregroundStyle(mappedIndex != nil ? Color.accentColor : .secondary)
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
                            .disabled(mappedIndex == nil)
                        }
                    }
                }
                .frame(maxHeight: 240)
            } else if hasExecutedSearch && !isSearchingPDF {
                Text("未在 PDF 原文中找到匹配内容")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 8)
            }
        }
        .padding(16)
        .frame(width: 320)
        .liquidGlassCard(cornerRadius: 24)
    }

    private var pageJumpPopoverContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("快速跳转页码")
                .font(.headline)
            HStack(spacing: 8) {
                TextField("1 - \(pages.count)", text: $pageJumpInput)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
                    .onSubmit { commitPageJump() }
                Button("跳转") { commitPageJump() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            HStack(spacing: 8) {
                Button("首页") {
                    showPageJumpPopover = false
                    goToPage(0)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("末页 (\(pages.count))") {
                    showPageJumpPopover = false
                    goToPage(pages.count - 1)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(16)
        .frame(width: 220)
    }

    private func commitPageJump() {
        let trimmed = pageJumpInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if let target = Int(trimmed), target >= 1, target <= pages.count {
            showPageJumpPopover = false
            goToPage(target - 1)
        }
    }

    private func rotateCurrentPage() {
        saveCurrentPageDrawing()
        let oldSize = currentPageSize()
        let targetPageId = activePage.id
        let oldDrawing = currentDrawing
        if !oldDrawing.strokes.isEmpty && oldSize.width > 1 && oldSize.height > 1 {
            // Clockwise 90-degree rotation mapping (x, y) in [0..W]x[0..H] -> (H - y, x) in [0..H]x[0..W]
            let rotateCW90 = CGAffineTransform(translationX: oldSize.height, y: 0).rotated(by: .pi / 2.0)
            let transformed = oldDrawing.transformed(using: rotateCW90)
            currentDrawing = transformed
            pageController.recordDrawingChange(pageId: targetPageId, newDrawing: transformed)
            store.savePageDrawing(transformed, draftId: draftId, pageId: targetPageId)
            drawingRevision += 1
        }
        store.mutateDraft(id: draftId, bumpDate: false) { copy in
            guard currentPageIndex >= 0 && currentPageIndex < copy.pages.count else { return }
            copy.pages[currentPageIndex].rotationDegrees = (copy.pages[currentPageIndex].rotationDegrees + 90) % 360
        }
    }

    // MARK: - Actions

    private func currentPageSize() -> CGSize {
        let base: CGSize
        if let pdfIdx = activePage.pdfPageIndex,
           let cachedSize = pdfPageSizes[pdfIdx] {
            base = cachedSize
        } else {
            base = PDFDocumentService.editorCanvasSize(for: nil)
        }
        let normRot = ((activePage.rotationDegrees % 360) + 360) % 360
        if normRot == 90 || normRot == 270 {
            return CGSize(width: base.height, height: base.width)
        }
        return base
    }

    private func saveCurrentPageDrawing(flushSync: Bool = false) {
        let safePages = pages
        guard currentPageIndex >= 0 && currentPageIndex < safePages.count else { return }
        let targetPageId = safePages[currentPageIndex].id
        let latestDrawing: PKDrawing
        if let livePK = pageController.pkCanvas,
           pageController.activePageId == targetPageId,
           pageController.loadedCanvasPageId == targetPageId {
            latestDrawing = livePK.drawing
            currentDrawing = latestDrawing
        } else {
            latestDrawing = currentDrawing
        }
        store.savePageDrawing(latestDrawing, draftId: draftId, pageId: targetPageId)
        if flushSync {
            store.flushPageDrawingSaves(for: draftId, synchronous: true)
        }
    }

    private func goToPage(_ index: Int) {
        let clamped = max(0, min(index, pages.count - 1))
        if clamped != currentPageIndex {
            saveCurrentPageDrawing()
        }
        loadPage(at: clamped)
    }

    private func loadPage(at index: Int) {
        pageRenderTask?.cancel()
        hiResUpgradeTask?.cancel()
        let safePages = pages
        guard !safePages.isEmpty else { return }
        let clamped = max(0, min(index, safePages.count - 1))
        currentPageIndex = clamped
        if draft.lastPageIndex != clamped {
            store.mutateDraft(id: draftId, bumpDate: false) { copy in
                copy.lastPageIndex = clamped
            }
        }
        let page = safePages[clamped]
        let loadedDrawing = store.loadPageDrawing(draftId: draftId, pageId: page.id)
        currentDrawing = loadedDrawing
        pageController.activatePage(page.id, drawing: loadedDrawing)
        drawingRevision += 1
        if let pdfIdx = page.pdfPageIndex {
            if let cached = renderCache.cachedPageImage(for: pdfIdx) {
                renderedPageImage = cached
            } else {
                // Show cached sidebar thumbnail immediately while full-res page renders off the main thread
                renderedPageImage = renderCache.cachedThumbnail(for: pdfIdx)
                let targetPageId = page.id
                pageRenderTask = Task {
                    let fullImage = await renderCache.loadPageImage(for: pdfIdx, targetWidth: 1200)
                    guard !Task.isCancelled else { return }
                    if self.currentPageIndex == clamped && self.activePage.id == targetPageId {
                        self.renderedPageImage = fullImage
                    }
                }
            }
        } else {
            renderedPageImage = nil
        }
    }

    private func upgradeCurrentPageToHighRes() {
        guard let pdfIdx = activePage.pdfPageIndex else { return }
        if renderCache.cachedPageImage(for: pdfIdx, preferHighRes: true) != nil {
            if let hi = renderCache.cachedPageImage(for: pdfIdx, preferHighRes: true) {
                renderedPageImage = hi
            }
            return
        }
        let targetPageId = activePage.id
        let targetIdx = currentPageIndex
        hiResUpgradeTask?.cancel()
        hiResUpgradeTask = Task {
            let hiImg = await renderCache.loadPageImage(for: pdfIdx, targetWidth: 2200)
            guard !Task.isCancelled, let hiImg else { return }
            if self.currentPageIndex == targetIdx && self.activePage.id == targetPageId {
                self.renderedPageImage = hiImg
            }
        }
    }

    private func insertBlankPage(style: PaperStyle) {
        saveCurrentPageDrawing()
        let newPage = DraftPage(paperStyle: style)
        var insertAt = 0
        store.mutateDraft(id: draftId) { copy in
            insertAt = min(currentPageIndex + 1, copy.pages.count)
            copy.pages.insert(newPage, at: insertAt)
        }
        loadPage(at: insertAt)
    }

    private func deletePage(at index: Int) {
        saveCurrentPageDrawing()
        var removedPageId: UUID? = nil
        var remainingCount = pages.count
        store.mutateDraft(id: draftId) { copy in
            guard copy.pages.count > 1, index >= 0, index < copy.pages.count else { return }
            removedPageId = copy.pages.remove(at: index).id
            remainingCount = copy.pages.count
        }
        guard let removedPageId else { return }
        pageController.removeHistory(for: removedPageId)
        store.deletePageDrawing(draftId: draftId, pageId: removedPageId)
        let nextIndex: Int
        if index < currentPageIndex {
            nextIndex = max(0, currentPageIndex - 1)
        } else {
            nextIndex = max(0, min(currentPageIndex, remainingCount - 1))
        }
        loadPage(at: nextIndex)
    }

    private func toggleCurrentPageBookmark() {
        store.mutateDraft(id: draftId, bumpDate: false) { copy in
            guard currentPageIndex >= 0 && currentPageIndex < copy.pages.count else { return }
            copy.pages[currentPageIndex].isBookmarked.toggle()
        }
    }

    private func runPDFSearch() {
        searchTask?.cancel()
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hasPDFSource, !trimmed.isEmpty else {
            searchMatches = []
            hasExecutedSearch = false
            isSearchingPDF = false
            return
        }
        isSearchingPDF = true
        hasExecutedSearch = false
        searchTask = Task {
            let matches = await renderCache.searchText(query: trimmed)
            guard !Task.isCancelled else { return }
            self.searchMatches = matches
            self.hasExecutedSearch = true
            self.isSearchingPDF = false
        }
    }

    private func exportAnnotatedPDF() {
        guard !isExportingPDF else { return }
        saveCurrentPageDrawing()
        isExportingPDF = true

        let title = draft.displayTitle
        let theme = draft.canvasTheme
        let sourceURL = draft.pdfFileName.map { store.pdfURL(named: $0) }
        let specs: [PDFDocumentService.ExportPageSpec] = pages.map { pageItem in
            PDFDocumentService.ExportPageSpec(
                id: pageItem.id,
                pdfPageIndex: pageItem.pdfPageIndex,
                paperStyle: pageItem.paperStyle,
                rotationDegrees: pageItem.rotationDegrees,
                drawingURL: store.pageDrawingFileURL(draftId: draftId, pageId: pageItem.id),
                pendingDrawingData: store.pendingPageDrawingData(draftId: draftId, pageId: pageItem.id)
            )
        }

        exportTask?.cancel()
        exportTask = Task {
            do {
                let url = try await PDFDocumentService.exportAnnotatedPDFAsync(
                    displayTitle: title,
                    sourcePDFURL: sourceURL,
                    pages: specs,
                    canvasTheme: theme
                )
                guard !Task.isCancelled else { return }
                self.isExportingPDF = false
                self.shareFile = ShareableFile(url: url)
            } catch {
                guard !Task.isCancelled else { return }
                self.isExportingPDF = false
                self.alertMessage = "导出 PDF 失败：\(error.localizedDescription)"
            }
        }
    }

    // MARK: - PDF AI Assistant Context & Page Snapshot

    @MainActor
    private func buildCurrentPageAIContext() async -> String {
        var parts: [String] = ["PDF 文档：\(draft.displayTitle)（当前第 \(currentPageIndex + 1) / \(pages.count) 页）"]
        if let pdfIdx = activePage.pdfPageIndex {
            let pageText = await renderCache.extractPageText(for: pdfIdx)
            if !pageText.isEmpty {
                parts.append("本页 PDF 原文：\n\(pageText)")
            }
        }
        if !currentDrawing.strokes.isEmpty {
            let isDark = (activePage.pdfPageIndex == nil) ? draft.canvasTheme.isDark : false
            let ocr = await HandwritingOCRService.recognizeText(from: currentDrawing, darkCanvas: isDark)
            let clean = ocr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
                parts.append("本页手写批注识别：\n\(clean)")
            }
        }
        return parts.joined(separator: "\n\n")
    }

    @MainActor
    private func buildFullPDFAIContext() async -> String {
        var parts: [String] = ["PDF 文档全文：\(draft.displayTitle)（共 \(pages.count) 页，当前位于第 \(currentPageIndex + 1) 页）"]
        if hasPDFSource {
            let cachedExtracted = draft.pdfExtractedText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cachedExtracted.isEmpty {
                parts.append(String(cachedExtracted.prefix(14_000)))
            } else {
                let extractedDocText = await renderCache.extractAllText(maxChars: 14_000)
                if !extractedDocText.isEmpty {
                    parts.append(extractedDocText)
                }
            }
        }
        if !currentDrawing.strokes.isEmpty {
            let isDark = (activePage.pdfPageIndex == nil) ? draft.canvasTheme.isDark : false
            let ocr = await HandwritingOCRService.recognizeText(from: currentDrawing, darkCanvas: isDark)
            let clean = ocr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
                parts.append("当前页手写批注：\n\(clean)")
            }
        }
        return parts.joined(separator: "\n\n")
    }

    @MainActor
    private func renderCurrentPageCompositeSnapshot() async -> UIImage? {
        let size = currentPageSize()
        guard size.width > 20, size.height > 20 else { return nil }
        // Wait for crisp page image if still rendering so AI never receives a blank page
        var pageImage = renderedPageImage
        if let pdfIdx = activePage.pdfPageIndex,
           (pageImage == nil || (pageImage?.size.width ?? 0) < 400) {
            if let crisp = await renderCache.loadPageImage(for: pdfIdx, targetWidth: 1200) {
                pageImage = crisp
            }
        }
        let maxSide = max(size.width, size.height)
        let scale = min(1.5, 1400.0 / max(1, maxSide))
        let outSize = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let inkAppearance: UIUserInterfaceStyle = (pageImage != nil) ? .light : (draft.canvasTheme.isDark ? .dark : .light)
        let rotDegrees = ((activePage.rotationDegrees % 360) + 360) % 360
        return UIGraphicsImageRenderer(size: outSize, format: format).image { ctx in
            let bgColor = (pageImage != nil) ? UIColor.white : draft.canvasTheme.uiColor
            bgColor.setFill()
            ctx.fill(CGRect(origin: .zero, size: outSize))
            if let pdfImg = pageImage {
                if rotDegrees != 0 {
                    ctx.cgContext.saveGState()
                    ctx.cgContext.translateBy(x: outSize.width * 0.5, y: outSize.height * 0.5)
                    ctx.cgContext.rotate(by: CGFloat(rotDegrees) * .pi / 180.0)
                    let isQuarter = (rotDegrees == 90 || rotDegrees == 270)
                    let drawSize = isQuarter ? CGSize(width: outSize.height, height: outSize.width) : outSize
                    pdfImg.draw(in: CGRect(x: -drawSize.width * 0.5, y: -drawSize.height * 0.5, width: drawSize.width, height: drawSize.height))
                    ctx.cgContext.restoreGState()
                } else {
                    pdfImg.draw(in: CGRect(origin: .zero, size: outSize))
                }
            }
            if !currentDrawing.strokes.isEmpty {
                var inkImg: UIImage?
                UITraitCollection(userInterfaceStyle: inkAppearance).performAsCurrent {
                    inkImg = currentDrawing.image(from: CGRect(origin: .zero, size: size), scale: scale)
                }
                inkImg?.draw(in: CGRect(origin: .zero, size: outSize))
            }
        }
    }

    private func saveAIExcerptForPDF(_ text: String, label: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        UIPasteboard.general.string = clean
        let pageHeader = "### 第 \(currentPageIndex + 1) 页 · \(label)\n\(clean)"
        store.mutateDraft(id: draftId, bumpDate: true) { copy in
            if copy.documentMarkdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                copy.documentMarkdown = pageHeader
            } else {
                copy.documentMarkdown += "\n\n" + pageHeader
            }
        }
        showPDFToast("已保存「\(label)」并复制到剪贴板")
    }

    private func showPDFToast(_ message: String) {
        pdfToastTask?.cancel()
        withAnimation(InkMotion.toast) {
            pdfToastMessage = message
        }
        pdfToastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            if pdfToastMessage == message {
                withAnimation(InkMotion.toast) {
                    pdfToastMessage = nil
                }
            }
        }
    }
}
