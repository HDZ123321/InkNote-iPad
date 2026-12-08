import SwiftUI
import PencilKit
import UIKit

// MARK: - Canvas Background UIView (Fast CoreGraphics Pattern)

final class CanvasBackgroundUIView: UIView {
    var theme: CanvasTheme = .eyeCareGreen {
        didSet { if oldValue != theme { setNeedsDisplay() } }
    }
    var paperStyle: PaperStyle = .blank {
        didSet { if oldValue != paperStyle { setNeedsDisplay() } }
    }

    override func draw(_ rect: CGRect) {
        guard let cg = UIGraphicsGetCurrentContext() else { return }
        theme.uiColor.setFill()
        cg.fill(rect)

        guard paperStyle != .blank else { return }

        let strokeColor = theme.patternStrokeColor
        cg.setStrokeColor(strokeColor.cgColor)
        cg.setFillColor(strokeColor.cgColor)
        cg.setLineWidth(0.8)

        switch paperStyle {
        case .blank:
            break
        case .lined:
            let step: CGFloat = 34
            var y = floor(rect.minY / step) * step
            while y <= rect.maxY {
                cg.move(to: CGPoint(x: rect.minX, y: y))
                cg.addLine(to: CGPoint(x: rect.maxX, y: y))
                y += step
            }
            cg.strokePath()
        case .grid:
            let step: CGFloat = 32
            var x = floor(rect.minX / step) * step
            while x <= rect.maxX {
                cg.move(to: CGPoint(x: x, y: rect.minY))
                cg.addLine(to: CGPoint(x: x, y: rect.maxY))
                x += step
            }
            var y = floor(rect.minY / step) * step
            while y <= rect.maxY {
                cg.move(to: CGPoint(x: rect.minX, y: y))
                cg.addLine(to: CGPoint(x: rect.maxX, y: y))
                y += step
            }
            cg.strokePath()
        case .dotted:
            let step: CGFloat = 30
            var y = floor(rect.minY / step) * step
            while y <= rect.maxY {
                var x = floor(rect.minX / step) * step
                while x <= rect.maxX {
                    cg.fillEllipse(in: CGRect(x: x - 1.2, y: y - 1.2, width: 2.4, height: 2.4))
                    x += step
                }
                y += step
            }
        case .cornell:
            // Lined main body + left cue margin + bottom summary divider
            let step: CGFloat = 34
            var y = floor(rect.minY / step) * step
            while y <= rect.maxY {
                cg.move(to: CGPoint(x: rect.minX, y: y))
                cg.addLine(to: CGPoint(x: rect.maxX, y: y))
                y += step
            }
            cg.strokePath()

            let cueColor = (theme.isDark ? UIColor.systemOrange : UIColor.systemRed).withAlphaComponent(0.35)
            cg.setStrokeColor(cueColor.cgColor)
            cg.setLineWidth(1.8)
            let cueX = bounds.width > 1600 ? 1280.0 : bounds.width * 0.28
            cg.move(to: CGPoint(x: cueX, y: rect.minY))
            cg.addLine(to: CGPoint(x: cueX, y: rect.maxY))
            let summaryY = bounds.height > 1600 ? 2200.0 : bounds.height * 0.80
            cg.move(to: CGPoint(x: rect.minX, y: summaryY))
            cg.addLine(to: CGPoint(x: rect.maxX, y: summaryY))
            cg.strokePath()

        case .coordinate:
            // Fine math grid + bold X/Y coordinate axes
            let step: CGFloat = 28
            var x = floor(rect.minX / step) * step
            while x <= rect.maxX {
                cg.move(to: CGPoint(x: x, y: rect.minY))
                cg.addLine(to: CGPoint(x: x, y: rect.maxY))
                x += step
            }
            var y = floor(rect.minY / step) * step
            while y <= rect.maxY {
                cg.move(to: CGPoint(x: rect.minX, y: y))
                cg.addLine(to: CGPoint(x: rect.maxX, y: y))
                y += step
            }
            cg.strokePath()

            let axisColor = (theme.isDark ? UIColor.white : UIColor.black).withAlphaComponent(0.38)
            cg.setStrokeColor(axisColor.cgColor)
            cg.setLineWidth(2.0)
            let midX = bounds.width > 1600 ? 1400.0 : bounds.midX
            let midY = bounds.height > 1600 ? 1400.0 : bounds.midY
            cg.move(to: CGPoint(x: rect.minX, y: midY))
            cg.addLine(to: CGPoint(x: rect.maxX, y: midY))
            cg.move(to: CGPoint(x: midX, y: rect.minY))
            cg.addLine(to: CGPoint(x: midX, y: rect.maxY))
            cg.strokePath()

        case .musicStaff:
            // Repeating 5-line music staves
            let lineGap: CGFloat = 10
            let staffGroupStep: CGFloat = 110
            var groupY = floor(rect.minY / staffGroupStep) * staffGroupStep + 40
            while groupY <= rect.maxY {
                for lineIdx in 0..<5 {
                    let ly = groupY + CGFloat(lineIdx) * lineGap
                    cg.move(to: CGPoint(x: rect.minX + 24, y: ly))
                    cg.addLine(to: CGPoint(x: rect.maxX - 24, y: ly))
                }
                groupY += staffGroupStep
            }
            cg.strokePath()

        case .todoColumns:
            // Clean 4-quadrant Eisenhower / planning grid
            let midX = bounds.width > 1600 ? 1400.0 : bounds.midX
            let midY = bounds.height > 1600 ? 1400.0 : bounds.midY
            cg.setLineWidth(1.6)
            cg.move(to: CGPoint(x: midX, y: rect.minY))
            cg.addLine(to: CGPoint(x: midX, y: rect.maxY))
            cg.move(to: CGPoint(x: rect.minX, y: midY))
            cg.addLine(to: CGPoint(x: rect.maxX, y: midY))
            cg.strokePath()
        }
    }
}

// MARK: - Controller

@MainActor
final class InfiniteCanvasController: ObservableObject {
    weak var scrollView: UIScrollView?
    weak var canvasView: PKCanvasView?
    var toolPicker: PKToolPicker?

    @Published var zoomScale: CGFloat = 1.0
    @Published var canUndo: Bool = false
    @Published var canRedo: Bool = false
    @Published var isNativeToolPickerVisible: Bool = false

    func refreshUndoState() {
        canUndo = canvasView?.undoManager?.canUndo ?? false
        canRedo = canvasView?.undoManager?.canRedo ?? false
    }

    func undo() {
        canvasView?.undoManager?.undo()
        refreshUndoState()
    }

    func redo() {
        canvasView?.undoManager?.redo()
        refreshUndoState()
    }

    func clearDrawing(onCleared: (PKDrawing) -> Void) {
        let empty = PKDrawing()
        canvasView?.drawing = empty
        onCleared(empty)
        refreshUndoState()
    }

    func resetZoom() {
        scrollView?.setZoomScale(1.0, animated: true)
    }

    func zoomTo(bookmark: DraftBookmark) {
        guard let sv = scrollView else { return }
        let clampedScale = max(sv.minimumZoomScale, min(sv.maximumZoomScale, CGFloat(bookmark.zoomScale)))
        sv.setZoomScale(clampedScale, animated: true)
        sv.setContentOffset(CGPoint(x: bookmark.offsetX, y: bookmark.offsetY), animated: true)
    }

    func currentBookmark(name: String, colorHex: String = "#FF3B30") -> DraftBookmark {
        let offset = scrollView?.contentOffset ?? CGPoint(x: 1000, y: 1000)
        let scale = scrollView?.zoomScale ?? 1.0
        let center = currentViewportCenter()
        return DraftBookmark(
            name: name,
            pinX: Double(center.x),
            pinY: Double(center.y),
            colorHex: colorHex,
            offsetX: Double(offset.x),
            offsetY: Double(offset.y),
            zoomScale: Double(scale)
        )
    }

    /// Returns the canvas coordinate currently centered in the user's screen.
    func currentViewportCenter() -> CGPoint {
        guard let sv = scrollView else { return CGPoint(x: 1200, y: 1200) }
        let scale = max(sv.zoomScale, 0.1)
        let centerX = (sv.contentOffset.x + sv.bounds.width / 2) / scale
        let centerY = (sv.contentOffset.y + sv.bounds.height / 2) / scale
        return CGPoint(x: max(120, centerX), y: max(120, centerY))
    }

    func applyTool(kind: CanvasToolKind, color: UIColor, width: CGFloat, markerBlend: Bool = true) {
        guard let canvasView else { return }
        switch kind {
        case .select, .laser:
            break
        case .pen:
            canvasView.tool = PKInkingTool(.pen, color: color, width: width)
        case .fountainPen:
            canvasView.tool = PKInkingTool(.fountainPen, color: color, width: width)
        case .pencil:
            canvasView.tool = PKInkingTool(.pencil, color: color, width: max(width, 3))
        case .highlighter:
            let alpha: CGFloat = markerBlend ? 0.36 : 0.62
            canvasView.tool = PKInkingTool(.marker, color: color.withAlphaComponent(alpha), width: max(width * 3.5, 18))
        case .eraser:
            canvasView.tool = PKEraserTool(.vector)
        case .lasso:
            canvasView.tool = PKLassoTool()
        }
    }

    func toggleNativeToolPicker() {
        guard let canvasView, let picker = toolPicker else { return }
        isNativeToolPickerVisible.toggle()
        picker.setVisible(isNativeToolPickerVisible, forFirstResponder: canvasView)
        if isNativeToolPickerVisible {
            canvasView.becomeFirstResponder()
        } else {
            canvasView.resignFirstResponder()
        }
    }

    func hideNativeToolPicker() {
        guard let canvasView, let picker = toolPicker else { return }
        isNativeToolPickerVisible = false
        picker.setVisible(false, forFirstResponder: canvasView)
        if canvasView.isFirstResponder {
            canvasView.resignFirstResponder()
        }
    }
}

// MARK: - Zoomable Infinite Canvas UIViewRepresentable

struct InfiniteCanvasView: UIViewRepresentable {
    let draft: Draft
    let settings: AppSettings
    @Binding var drawing: PKDrawing
    let drawingRevision: Int
    let activeTool: CanvasToolKind
    let strokeColor: UIColor
    let strokeWidth: CGFloat
    let pencilOnly: Bool
    let isCanvasLocked: Bool
    let twoFingerUndo: Bool
    let controller: InfiniteCanvasController
    let loadImage: (String) -> UIImage?
    let onUpdateDraft: (Draft) -> Void
    let onDrawingChanged: (PKDrawing) -> Void
    let onDidEndStroke: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 0.25
        scrollView.maximumZoomScale = 3.0
        scrollView.bouncesZoom = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.backgroundColor = draft.canvasTheme.uiColor
        scrollView.decelerationRate = .fast

        let canvasSize = CGSize(width: draft.canvasWidth, height: draft.canvasHeight)
        let container = UIView(frame: CGRect(origin: .zero, size: canvasSize))
        container.backgroundColor = .clear

        // 1. Background & pattern
        let bgView = CanvasBackgroundUIView(frame: container.bounds)
        bgView.theme = draft.canvasTheme
        bgView.paperStyle = draft.paperStyle
        container.addSubview(bgView)

        // 2. Interactive SwiftUI objects (text boxes, images, mind maps)
        let objectsRoot = CanvasObjectsLayerView(
            draft: draft,
            settings: settings,
            isInteractive: activeTool == .select,
            loadImage: loadImage,
            onUpdateDraft: onUpdateDraft
        )
        let hosting = UIHostingController(rootView: objectsRoot)
        hosting.view.backgroundColor = .clear
        hosting.view.frame = container.bounds
        container.addSubview(hosting.view)

        // 3. Native Apple PencilKit overlay
        let pkCanvas = PKCanvasView(frame: container.bounds)
        pkCanvas.backgroundColor = .clear
        pkCanvas.isOpaque = false
        pkCanvas.isScrollEnabled = false
        pkCanvas.delegate = context.coordinator
        pkCanvas.drawingPolicy = pencilOnly ? .pencilOnly : .anyInput
        pkCanvas.isUserInteractionEnabled = (activeTool != .select)

        context.coordinator.isUpdatingFromModel = true
        pkCanvas.drawing = drawing
        context.coordinator.isUpdatingFromModel = false
        container.addSubview(pkCanvas)

        scrollView.addSubview(container)
        scrollView.contentSize = canvasSize

        // Store references in coordinator & controller
        context.coordinator.scrollView = scrollView
        context.coordinator.containerView = container
        context.coordinator.bgView = bgView
        context.coordinator.objectsHost = hosting
        context.coordinator.pkCanvas = pkCanvas
        context.coordinator.loadedDraftId = draft.id
        context.coordinator.loadedRevision = drawingRevision
        context.coordinator.lastSettingsNativeBar = settings.showNativePencilBar
        context.coordinator.toolPicker.addObserver(pkCanvas)

        controller.scrollView = scrollView
        controller.canvasView = pkCanvas
        controller.toolPicker = context.coordinator.toolPicker
        controller.applyTool(kind: activeTool, color: strokeColor, width: strokeWidth, markerBlend: settings.markerBlendMode)
        if settings.showNativePencilBar && activeTool != .select {
            controller.isNativeToolPickerVisible = true
            context.coordinator.toolPicker.setVisible(true, forFirstResponder: pkCanvas)
            DispatchQueue.main.async { pkCanvas.becomeFirstResponder() }
        }

        // Two-finger tap to undo
        let twoFingerTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTwoFingerTap))
        twoFingerTap.numberOfTouchesRequired = 2
        twoFingerTap.numberOfTapsRequired = 1
        twoFingerTap.cancelsTouchesInView = false
        scrollView.addGestureRecognizer(twoFingerTap)
        context.coordinator.twoFingerTapGesture = twoFingerTap

        // Start centered near the welcome/content region for infinite canvas, or top for vertical canvas
        DispatchQueue.main.async {
            if draft.kind == .vertical {
                scrollView.setContentOffset(.zero, animated: false)
            } else {
                scrollView.setContentOffset(CGPoint(x: 1000, y: 1000), animated: false)
            }
            controller.zoomScale = scrollView.zoomScale
        }

        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        let coord = context.coordinator
        coord.parent = self

        scrollView.backgroundColor = draft.canvasTheme.uiColor
        scrollView.decelerationRate = (settings.scrollSensitivity == .slow) ? .normal : .fast
        coord.bgView?.theme = draft.canvasTheme
        coord.bgView?.paperStyle = draft.paperStyle

        // Update SwiftUI objects layer
        coord.objectsHost?.rootView = CanvasObjectsLayerView(
            draft: draft,
            settings: settings,
            isInteractive: activeTool == .select,
            loadImage: loadImage,
            onUpdateDraft: onUpdateDraft
        )

        // Switch draft or reload when drawingRevision increments (fixes onAppear load race)
        if (coord.loadedDraftId != draft.id || coord.loadedRevision != drawingRevision), let pkCanvas = coord.pkCanvas {
            coord.loadedDraftId = draft.id
            coord.loadedRevision = drawingRevision
            coord.isUpdatingFromModel = true
            pkCanvas.drawing = drawing
            pkCanvas.undoManager?.removeAllActions()
            coord.isUpdatingFromModel = false
            DispatchQueue.main.async {
                controller.refreshUndoState()
            }
        }

        // Sync live "显示原生笔" toggle from Settings
        if coord.lastSettingsNativeBar != settings.showNativePencilBar, let pkCanvas = coord.pkCanvas {
            coord.lastSettingsNativeBar = settings.showNativePencilBar
            let shouldShow = settings.showNativePencilBar && activeTool != .select && activeTool != .laser
            DispatchQueue.main.async {
                controller.isNativeToolPickerVisible = shouldShow
                coord.toolPicker.setVisible(shouldShow, forFirstResponder: pkCanvas)
                if shouldShow {
                    pkCanvas.becomeFirstResponder()
                } else if pkCanvas.isFirstResponder {
                    pkCanvas.resignFirstResponder()
                }
            }
        }

        // Update PencilKit interaction & gesture coordination
        if let pkCanvas = coord.pkCanvas {
            let desiredPolicy: PKCanvasViewDrawingPolicy = pencilOnly ? .pencilOnly : .anyInput
            if pkCanvas.drawingPolicy != desiredPolicy {
                pkCanvas.drawingPolicy = desiredPolicy
            }

            let isDrawingMode = (activeTool != .select && activeTool != .laser)
            if pkCanvas.isUserInteractionEnabled != isDrawingMode {
                pkCanvas.isUserInteractionEnabled = isDrawingMode
                if !isDrawingMode {
                    controller.hideNativeToolPicker()
                }
            }

            // Apply custom capsule tool when native picker is hidden
            if isDrawingMode && !controller.isNativeToolPickerVisible {
                controller.applyTool(kind: activeTool, color: strokeColor, width: strokeWidth, markerBlend: settings.markerBlendMode)
            }
        }

        // Pan & Zoom lock state
        let scrollAllowed = !isCanvasLocked && activeTool != .laser
        scrollView.isScrollEnabled = scrollAllowed
        scrollView.pinchGestureRecognizer?.isEnabled = scrollAllowed
        if activeTool == .select {
            scrollView.panGestureRecognizer.minimumNumberOfTouches = 1
        } else {
            scrollView.panGestureRecognizer.minimumNumberOfTouches = pencilOnly ? 1 : 2
        }

        coord.twoFingerTapGesture?.isEnabled = twoFingerUndo
    }

    static func dismantleUIView(_ uiView: UIScrollView, coordinator: Coordinator) {
        if let pk = coordinator.pkCanvas {
            coordinator.toolPicker.setVisible(false, forFirstResponder: pk)
            coordinator.toolPicker.removeObserver(pk)
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate, PKCanvasViewDelegate {
        var parent: InfiniteCanvasView
        weak var scrollView: UIScrollView?
        var containerView: UIView?
        var bgView: CanvasBackgroundUIView?
        var objectsHost: UIHostingController<CanvasObjectsLayerView>?
        var pkCanvas: PKCanvasView?
        var twoFingerTapGesture: UITapGestureRecognizer?

        let toolPicker = PKToolPicker()
        var loadedDraftId: UUID?
        var loadedRevision: Int = -1
        var lastSettingsNativeBar: Bool = false
        var isUpdatingFromModel = false

        init(parent: InfiniteCanvasView) {
            self.parent = parent
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            containerView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            let scale = scrollView.zoomScale
            DispatchQueue.main.async {
                self.parent.controller.zoomScale = scale
            }
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isUpdatingFromModel else { return }
            let updated = canvasView.drawing
            DispatchQueue.main.async {
                self.parent.drawing = updated
                self.parent.onDrawingChanged(updated)
                self.parent.controller.refreshUndoState()
            }
        }

        func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
            DispatchQueue.main.async {
                self.parent.onDidEndStroke()
            }
        }

        @objc func handleTwoFingerTap() {
            DispatchQueue.main.async {
                self.parent.controller.undo()
            }
        }
    }
}
