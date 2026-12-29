import SwiftUI
import PencilKit
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - Zero-Overhead Canvas Object Hit-Test Registry (No @Published -> Zero Re-renders)

final class CanvasHitTestRegistry {
    /// Lightweight reactive relay ONLY for cross-layer selection mutual exclusion (objects <-> top tapes).
    final class SelectionRelay: ObservableObject {
        @Published var activeSelectedId: UUID? = nil
    }

    let selectionRelay = SelectionRelay()
    /// Measured bounding rects of dynamic canvas objects (e.g. Mind Maps, long text boxes & active toolbars) in unzoomed canvas coordinates.
    var measuredRects: [UUID: CGRect] = [:]
    var activeSelectedId: UUID? = nil {
        didSet {
            if oldValue != activeSelectedId {
                let next = activeSelectedId
                Task { @MainActor [weak self] in
                    if self?.selectionRelay.activeSelectedId != next {
                        self?.selectionRelay.activeSelectedId = next
                    }
                }
                onActiveSelectedIdChanged?(activeSelectedId)
            }
        }
    }
    var onActiveSelectedIdChanged: ((UUID?) -> Void)? = nil
    /// Immutable unzoomed canvas-world UIView (`containerView`) used by UIKit resize/rotate handles.
    weak var canvasWorldView: UIView? = nil
    /// Immutable unzoomed tape-world UIView (`tapeOverlay.stageView`) used by UIKit tape handles.
    weak var tapeWorldView: UIView? = nil

    func shiftMeasuredRects(dx: CGFloat, dy: CGFloat) {
        guard dx != 0 || dy != 0 else { return }
        for (id, rect) in measuredRects {
            measuredRects[id] = rect.offsetBy(dx: dx, dy: dy)
        }
    }
}

// MARK: - Passive Stroke & Eraser Touch Observer (Zero Interference with PencilKit)

final class PassiveEraserTrackerGesture: UIGestureRecognizer {
    var stylusMode: StylusInputMode = .applePencilOnly
    weak var referenceView: UIView?
    var onBegan: ((CGPoint) -> Void)?
    var onMove: ((CGPoint) -> Void)?
    var onEnd: (() -> Void)?
    private var isTracking = false
    private weak var trackedTouch: UITouch?

    override var isEnabled: Bool {
        didSet {
            if !isEnabled {
                endTrackingIfNeeded()
            }
        }
    }

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    private func endTrackingIfNeeded() {
        trackedTouch = nil
        if isTracking {
            isTracking = false
            onEnd?()
        }
    }

    private func validTouch(from touches: Set<UITouch>, event: UIEvent) -> UITouch? {
        let activeTouches = event.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled } ?? Array(touches)
        switch stylusMode {
        case .applePencilOnly:
            if activeTouches.count >= 2 && !activeTouches.contains(where: { $0.type == .pencil }) {
                return nil
            }
            return touches.first(where: { $0.type == .pencil })
        case .thirdPartyStylus:
            let nonPalmActive = activeTouches.filter { !StylusAwarePKCanvasView.isPalmTouch($0) }
            if nonPalmActive.count >= 2 {
                // Multi-finger gesture reserved for pan/zoom/undo; ignore for single-stroke tracking
                return nil
            }
            if let pencil = touches.first(where: { $0.type == .pencil }) {
                return pencil
            }
            return touches.first(where: { !StylusAwarePKCanvasView.isPalmTouch($0) })
        case .fingerAndStylus:
            if activeTouches.count >= 2 {
                return nil
            }
            return touches.first
        }
    }

    private func canvasLocation(for touch: UITouch) -> CGPoint? {
        if let ref = referenceView {
            return touch.location(in: ref)
        }
        if let view {
            return touch.location(in: view)
        }
        return nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if trackedTouch != nil {
            // Keep tracking existing stylus touch even if a palm lands afterward
            if stylusMode != .applePencilOnly {
                let activeTouches = event.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled } ?? Array(touches)
                let nonPalm = activeTouches.filter { !StylusAwarePKCanvasView.isPalmTouch($0) }
                if nonPalm.count >= 2 && !nonPalm.contains(where: { $0.type == .pencil }) {
                    endTrackingIfNeeded()
                }
            }
            return
        }
        if let touch = validTouch(from: touches, event: event), let pt = canvasLocation(for: touch) {
            trackedTouch = touch
            isTracking = true
            onBegan?(pt)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if let current = trackedTouch {
            guard touches.contains(current) else { return }
            if let pt = canvasLocation(for: current) {
                onMove?(pt)
            }
            return
        }
        if let touch = validTouch(from: touches, event: event), let pt = canvasLocation(for: touch) {
            trackedTouch = touch
            isTracking = true
            onBegan?(pt)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let current = trackedTouch else {
            state = .failed
            return
        }
        if touches.contains(current) {
            endTrackingIfNeeded()
            state = .failed
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let current = trackedTouch else {
            state = .failed
            return
        }
        if touches.contains(current) {
            endTrackingIfNeeded()
            state = .failed
        }
    }

    override func reset() {
        endTrackingIfNeeded()
        super.reset()
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }
}

// MARK: - Gesture-Level Palm Rejection Delegate Proxy for PKDrawingGestureRecognizer

private final class PalmRejectionGestureProxy: NSObject, UIGestureRecognizerDelegate {
    weak var canvas: StylusAwarePKCanvasView?
    weak var originalDelegate: UIGestureRecognizerDelegate?

    init(canvas: StylusAwarePKCanvasView, originalDelegate: UIGestureRecognizerDelegate?) {
        self.canvas = canvas
        self.originalDelegate = originalDelegate
        super.init()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if let canvas, canvas.stylusMode == .thirdPartyStylus {
            if StylusAwarePKCanvasView.isPalmTouch(touch) {
                canvas.recordRejectedPalmTouch(touch)
                return false
            }
        }
        return originalDelegate?.gestureRecognizer?(gestureRecognizer, shouldReceive: touch) ?? true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
        if let canvas, canvas.stylusMode == .thirdPartyStylus,
           let allTouches = event.allTouches {
            let activeNonPalm = allTouches.filter {
                $0.phase != .ended && $0.phase != .cancelled && !StylusAwarePKCanvasView.isPalmTouch($0)
            }
            // Block drawing recognizer when 2+ non-palm fingers are down so 2-finger pan/zoom wins cleanly
            if activeNonPalm.count >= 2 {
                return false
            }
        }
        return originalDelegate?.gestureRecognizer?(gestureRecognizer, shouldReceive: event) ?? true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if let canvas, canvas.stylusMode == .thirdPartyStylus {
            if gestureRecognizer.numberOfTouches >= 2 {
                return false
            }
        }
        return originalDelegate?.gestureRecognizerShouldBegin?(gestureRecognizer) ?? true
    }

    override func responds(to aSelector: Selector!) -> Bool {
        if super.responds(to: aSelector) { return true }
        return (originalDelegate as? NSObject)?.responds(to: aSelector) ?? false
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if let orig = originalDelegate as? NSObject, orig.responds(to: aSelector) {
            return orig
        }
        return super.forwardingTarget(for: aSelector)
    }
}

// MARK: - Stylus-Aware PKCanvasView (Gesture-Level + Touch-Level Software Palm Rejection for Third-Party Styluses)

final class StylusAwarePKCanvasView: PKCanvasView {
    var stylusMode: StylusInputMode = .applePencilOnly {
        didSet {
            syncPalmRejectionProxyForCurrentMode()
        }
    }
    /// Weak-object hash table prevents recycled `UITouch` memory addresses from swallowing subsequent valid touches.
    private let rejectedPalmTouches = NSHashTable<UITouch>.weakObjects()
    private var palmProxy: PalmRejectionGestureProxy?

    static func isPalmTouch(_ touch: UITouch) -> Bool {
        if touch.type == .pencil { return false }
        let radius = touch.majorRadius
        let tol = touch.majorRadiusTolerance
        if radius >= 26.0 { return true }
        if radius > 0 && (radius - tol) >= 21.0 { return true }
        return false
    }

    deinit {
        restoreOriginalDrawingDelegate()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            syncPalmRejectionProxyForCurrentMode()
        }
    }

    func syncPalmRejectionProxyForCurrentMode() {
        if stylusMode == .thirdPartyStylus {
            installPalmRejectionProxyIfNeeded()
        } else {
            rejectedPalmTouches.removeAllObjects()
            restoreOriginalDrawingDelegate()
        }
    }

    func restoreOriginalDrawingDelegate() {
        guard let proxy = palmProxy else { return }
        if drawingGestureRecognizer.delegate === proxy {
            drawingGestureRecognizer.delegate = proxy.originalDelegate
        }
        palmProxy = nil
    }

    func installPalmRejectionProxyIfNeeded() {
        guard stylusMode == .thirdPartyStylus else {
            restoreOriginalDrawingDelegate()
            return
        }
        let recognizer = drawingGestureRecognizer
        if recognizer.delegate === palmProxy, palmProxy != nil {
            return
        }
        let existing = (recognizer.delegate === palmProxy) ? palmProxy?.originalDelegate : recognizer.delegate
        let proxy = PalmRejectionGestureProxy(canvas: self, originalDelegate: existing)
        palmProxy = proxy
        recognizer.delegate = proxy
    }

    fileprivate func recordRejectedPalmTouch(_ touch: UITouch) {
        rejectedPalmTouches.add(touch)
    }

    private func isLikelyPalmTouch(_ touch: UITouch) -> Bool {
        guard stylusMode == .thirdPartyStylus else { return false }
        return Self.isPalmTouch(touch)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard stylusMode == .thirdPartyStylus else {
            super.touchesBegan(touches, with: event)
            return
        }
        var allowed: Set<UITouch> = []
        for t in touches {
            if isLikelyPalmTouch(t) {
                rejectedPalmTouches.add(t)
            } else {
                allowed.insert(t)
            }
        }
        if !allowed.isEmpty {
            super.touchesBegan(allowed, with: event)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard stylusMode == .thirdPartyStylus else {
            super.touchesMoved(touches, with: event)
            return
        }
        var allowed: Set<UITouch> = []
        var newlyRejected: Set<UITouch> = []
        for t in touches {
            if rejectedPalmTouches.contains(t) { continue }
            if isLikelyPalmTouch(t) {
                rejectedPalmTouches.add(t)
                newlyRejected.insert(t)
                continue
            }
            allowed.insert(t)
        }
        if !newlyRejected.isEmpty {
            super.touchesCancelled(newlyRejected, with: event)
        }
        if !allowed.isEmpty {
            super.touchesMoved(allowed, with: event)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard stylusMode == .thirdPartyStylus else {
            super.touchesEnded(touches, with: event)
            return
        }
        var allowed: Set<UITouch> = []
        for t in touches {
            if rejectedPalmTouches.contains(t) {
                rejectedPalmTouches.remove(t)
            } else {
                allowed.insert(t)
            }
        }
        if !allowed.isEmpty {
            super.touchesEnded(allowed, with: event)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            rejectedPalmTouches.remove(t)
        }
        super.touchesCancelled(touches, with: event)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if stylusMode == .thirdPartyStylus,
           gestureRecognizer === drawingGestureRecognizer,
           gestureRecognizer.numberOfTouches >= 2 {
            return false
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

// MARK: - Infinite ScrollView (Smart Pan Arbitration + Rotation Re-Centering)

final class InfiniteScrollView: UIScrollView {
    var onBoundsSizeChanged: (() -> Void)?
    /// Returns true if a 1-finger touch at this scrollView-local point landed on an interactive canvas object/handle/toolbar.
    var shouldBlockSingleFingerPan: ((CGPoint) -> Bool)?
    var isInBoundsTransition: Bool = false
    private var lastBoundsSize: CGSize = .zero

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastBoundsSize && bounds.size.width > 50 && bounds.size.height > 50 {
            lastBoundsSize = bounds.size
            isInBoundsTransition = true
            onBoundsSizeChanged?()
            isInBoundsTransition = false
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer,
           gestureRecognizer.numberOfTouches == 1,
           let shouldBlock = shouldBlockSingleFingerPan {
            let loc = gestureRecognizer.location(in: self)
            if shouldBlock(loc) {
                return false
            }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

// MARK: - Top-Layer Pass-Through Occlusion Tape Overlay (Renders ABOVE PKCanvasView so Tape Covers Handwriting 100%!)

final class PassThroughTapeOverlayView: UIView {
    let stageView = UIView()
    var shouldCaptureCanvasPoint: ((_ canvasPoint: CGPoint, _ isPencilTouch: Bool) -> Bool)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = true
        stageView.backgroundColor = .clear
        stageView.layer.anchorPoint = .zero
        addSubview(stageView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let shouldCapture = shouldCaptureCanvasPoint else { return nil }
        if let touches = event?.allTouches, touches.count >= 2 {
            return nil
        }
        let isPencil = event?.allTouches?.contains(where: { $0.type == .pencil }) ?? false
        let canvasPt = convert(point, to: stageView)
        guard shouldCapture(canvasPt, isPencil) else { return nil }
        return super.hitTest(point, with: event)
    }
}

// MARK: - Host Container View (Synchronizes ScrollView + Crisp Native-Zoom PKCanvasView + Top Occlusion Tape Layer)

final class InfiniteCanvasHostView: UIView {
    let scrollView = InfiniteScrollView()
    let pkCanvas = StylusAwarePKCanvasView()
    let tapeOverlay = PassThroughTapeOverlayView()
    let hoverCursorLayer = CAShapeLayer()
    var onLayoutChanged: (() -> Void)?
    private var lastSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = true

        scrollView.frame = bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(scrollView)

        pkCanvas.frame = bounds
        pkCanvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        pkCanvas.backgroundColor = .clear
        pkCanvas.isOpaque = false
        pkCanvas.showsHorizontalScrollIndicator = false
        pkCanvas.showsVerticalScrollIndicator = false
        pkCanvas.bouncesZoom = false
        addSubview(pkCanvas)

        tapeOverlay.frame = bounds
        tapeOverlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(tapeOverlay)

        // Lightweight GPU Apple Pencil Hover nib indicator (0 SwiftUI re-renders)
        hoverCursorLayer.fillColor = UIColor.clear.cgColor
        hoverCursorLayer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.7).cgColor
        hoverCursorLayer.lineWidth = 1.4
        hoverCursorLayer.isHidden = true
        layer.addSublayer(hoverCursorLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastSize && bounds.size.width > 50 && bounds.size.height > 50 {
            lastSize = bounds.size
            scrollView.frame = bounds
            pkCanvas.frame = bounds
            tapeOverlay.frame = bounds
            onLayoutChanged?()
        }
    }
}

// MARK: - Canvas Background UIView (Thread-Safe Pure-CoreGraphics CATiledLayer for Crisp Zoom up to 800%)

final class CanvasBackgroundUIView: UIView {
    override class var layerClass: AnyClass { CATiledLayer.self }

    private struct RenderSnapshot: @unchecked Sendable {
        var paperStyle: PaperStyle
        var canvasSize: CGSize
        var bgColor: CGColor
        var strokeColor: CGColor
        var cueColor: CGColor
        var axisColor: CGColor
    }

    private final class RenderStateBox: @unchecked Sendable {
        private let lock = NSLock()
        private var snapshot: RenderSnapshot

        init(_ initial: RenderSnapshot) {
            self.snapshot = initial
        }

        func read() -> RenderSnapshot {
            lock.withLock { snapshot }
        }

        @discardableResult
        func update<T>(_ body: (inout RenderSnapshot) -> T) -> T {
            lock.withLock { body(&snapshot) }
        }
    }

    private var _theme: CanvasTheme = .eyeCareGreen
    private let renderState: RenderStateBox

    private static func makeSnapshot(theme: CanvasTheme, paperStyle: PaperStyle, canvasSize: CGSize) -> RenderSnapshot {
        RenderSnapshot(
            paperStyle: paperStyle,
            canvasSize: canvasSize,
            bgColor: theme.uiColor.cgColor,
            strokeColor: theme.patternStrokeColor.cgColor,
            cueColor: (theme.isDark ? UIColor.systemOrange : UIColor.systemRed).withAlphaComponent(0.35).cgColor,
            axisColor: (theme.isDark ? UIColor.white : UIColor.black).withAlphaComponent(0.38).cgColor
        )
    }

    var theme: CanvasTheme {
        get { _theme }
        set {
            guard _theme != newValue else { return }
            _theme = newValue
            let current = renderState.read()
            let updated = Self.makeSnapshot(
                theme: newValue,
                paperStyle: current.paperStyle,
                canvasSize: current.canvasSize
            )
            renderState.update { $0 = updated }
            layer.contents = nil
            setNeedsDisplay()
        }
    }

    var paperStyle: PaperStyle {
        get { renderState.read().paperStyle }
        set {
            let changed = renderState.update { snap -> Bool in
                if snap.paperStyle == newValue { return false }
                snap.paperStyle = newValue
                return true
            }
            if changed {
                layer.contents = nil
                setNeedsDisplay()
            }
        }
    }

    override var frame: CGRect {
        didSet {
            renderState.update { $0.canvasSize = bounds.size }
        }
    }

    override var bounds: CGRect {
        didSet {
            renderState.update { $0.canvasSize = bounds.size }
        }
    }

    override init(frame: CGRect) {
        self.renderState = RenderStateBox(
            Self.makeSnapshot(
                theme: .eyeCareGreen,
                paperStyle: .blank,
                canvasSize: frame.size
            )
        )
        super.init(frame: frame)
        isOpaque = true
        contentScaleFactor = 2.0
        if let tiled = layer as? CATiledLayer {
            tiled.levelsOfDetail = 3
            tiled.levelsOfDetailBias = 2
            tiled.tileSize = CGSize(width: 512, height: 512)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let scale = window?.windowScene?.screen.scale ?? traitCollection.displayScale
        if scale > 0, abs(contentScaleFactor - scale) > 0.01 {
            contentScaleFactor = scale
            layer.contentsScale = scale
        }
    }

    /// Pure CoreGraphics `CALayerDelegate` tile rendering (100% safe on `CATiledLayer` background worker threads).
    nonisolated override func draw(_ layer: CALayer, in cg: CGContext) {
        let rect = cg.boundingBoxOfClipPath
        guard !rect.isEmpty, rect.width.isFinite, rect.height.isFinite else { return }
        let snap = renderState.read()
        let fullSize = snap.canvasSize

        cg.setFillColor(snap.bgColor)
        cg.fill(rect)

        guard snap.paperStyle != .blank else { return }

        cg.setStrokeColor(snap.strokeColor)
        cg.setFillColor(snap.strokeColor)
        cg.setLineWidth(0.8)

        switch snap.paperStyle {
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
            let step: CGFloat = 34
            var y = floor(rect.minY / step) * step
            while y <= rect.maxY {
                cg.move(to: CGPoint(x: rect.minX, y: y))
                cg.addLine(to: CGPoint(x: rect.maxX, y: y))
                y += step
            }
            cg.strokePath()

            cg.setStrokeColor(snap.cueColor)
            cg.setLineWidth(1.8)
            let cueX = fullSize.width > 2000 ? fullSize.width * 0.5 - 280.0 : fullSize.width * 0.28
            cg.move(to: CGPoint(x: cueX, y: rect.minY))
            cg.addLine(to: CGPoint(x: cueX, y: rect.maxY))
            let summaryY = fullSize.height > 2000 ? fullSize.height * 0.5 + 320.0 : fullSize.height * 0.80
            cg.move(to: CGPoint(x: rect.minX, y: summaryY))
            cg.addLine(to: CGPoint(x: rect.maxX, y: summaryY))
            cg.strokePath()

        case .coordinate:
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

            cg.setStrokeColor(snap.axisColor)
            cg.setLineWidth(2.0)
            let midX = fullSize.width * 0.5
            let midY = fullSize.height * 0.5
            cg.move(to: CGPoint(x: rect.minX, y: midY))
            cg.addLine(to: CGPoint(x: rect.maxX, y: midY))
            cg.move(to: CGPoint(x: midX, y: rect.minY))
            cg.addLine(to: CGPoint(x: midX, y: rect.maxY))
            cg.strokePath()

        case .musicStaff:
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
            let midX = fullSize.width * 0.5
            let midY = fullSize.height * 0.5
            cg.setLineWidth(1.6)
            cg.move(to: CGPoint(x: midX, y: rect.minY))
            cg.addLine(to: CGPoint(x: midX, y: rect.maxY))
            cg.move(to: CGPoint(x: rect.minX, y: midY))
            cg.addLine(to: CGPoint(x: rect.maxX, y: midY))
            cg.strokePath()
        }
    }
}

// MARK: - Dedicated Delegate Proxy for InfiniteScrollView (Keeps viewForZooming Isolated from PKCanvasView!)

final class ScrollViewDelegateProxy: NSObject, UIScrollViewDelegate {
    weak var owner: InfiniteCanvasView.Coordinator?

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        owner?.containerView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        owner?.handleScrollViewDidZoom(scrollView)
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        owner?.handleScrollViewDidEndZooming(scrollView, atScale: scale)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        owner?.handleScrollViewDidScroll(scrollView)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        owner?.handleScrollViewDidEndDragging(scrollView, willDecelerate: decelerate)
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        owner?.handleScrollViewDidEndDecelerating(scrollView)
    }
}

// MARK: - Controller

@MainActor
final class InfiniteCanvasController: ObservableObject {
    weak var scrollView: UIScrollView?
    weak var containerView: UIView?
    weak var canvasView: PKCanvasView?
    var toolPicker: PKToolPicker?
    var onSyncPreviousDrawing: ((PKDrawing) -> Void)?
    var onViewportCenterChanged: ((CGPoint) -> Void)?
    var onProgrammaticViewportChanged: ((_ scale: CGFloat) -> Void)?
    var onSyncTapeTransform: (() -> Void)?
    var onSetSyncingScroll: ((Bool) -> Void)?
    /// Set to `true` only after `InfiniteCanvasView.Coordinator` has applied initial viewport restoration on real non-zero bounds.
    var isViewportReady: Bool = false

    @Published var zoomScale: CGFloat = 1.0
    @Published var canUndo: Bool = false
    @Published var canRedo: Bool = false
    @Published var isNativeToolPickerVisible: Bool = false
    @Published var isSystemRulerActive: Bool = false

    /// Unthrottled live zoom scale for high-frequency Canvas/HUD reads without triggering SwiftUI `@Published` storms.
    var currentLiveZoomScale: CGFloat {
        scrollView?.zoomScale ?? zoomScale
    }

    func refreshUndoState() {
        canUndo = canvasView?.undoManager?.canUndo ?? false
        canRedo = canvasView?.undoManager?.canRedo ?? false
    }

    func toggleSystemRuler() {
        guard let pk = canvasView else { return }
        pk.isRulerActive.toggle()
        isSystemRulerActive = pk.isRulerActive
    }

    func setSystemRulerActive(_ active: Bool) {
        guard let pk = canvasView else { return }
        pk.isRulerActive = active
        isSystemRulerActive = active
    }

    func undo() {
        canvasView?.undoManager?.undo()
        refreshUndoState()
    }

    func redo() {
        canvasView?.undoManager?.redo()
        refreshUndoState()
    }

    func clearDrawing(onCleared: @escaping (PKDrawing) -> Void) {
        replaceDrawing(PKDrawing(), onCommitted: onCleared)
    }

    func resetZoom() {
        setZoomScale(1.0, animated: true)
    }

    func zoomIn() {
        guard let sv = scrollView else { return }
        let next = min(sv.maximumZoomScale, sv.zoomScale * 1.25)
        setZoomScale(next, animated: true)
    }

    func zoomOut() {
        guard let sv = scrollView else { return }
        let next = max(sv.minimumZoomScale, sv.zoomScale / 1.25)
        setZoomScale(next, animated: true)
    }

    /// Smoothly animates zoom to an exact scale while preserving the current canvas center point.
    func setZoomScale(_ targetScale: CGFloat, animated: Bool = true) {
        guard let sv = scrollView else { return }
        let clampedScale = max(sv.minimumZoomScale, min(sv.maximumZoomScale, targetScale))
        let anchorCenter = validViewportCenter(requireReady: false)
        onSetSyncingScroll?(true)

        let applyChanges: () -> Void = {
            sv.zoomScale = clampedScale
            if let anchorCenter, sv.bounds.width > 40, sv.bounds.height > 40 {
                let rawX = anchorCenter.x * clampedScale - sv.bounds.width * 0.5
                let rawY = anchorCenter.y * clampedScale - sv.bounds.height * 0.5
                let minX = -sv.contentInset.left
                let minY = -sv.contentInset.top
                let maxX = max(minX, sv.contentSize.width - sv.bounds.width + sv.contentInset.right)
                let maxY = max(minY, sv.contentSize.height - sv.bounds.height + sv.contentInset.bottom)
                sv.contentOffset = CGPoint(x: min(max(rawX, minX), maxX), y: min(max(rawY, minY), maxY))
            }
            self.onSyncTapeTransform?()
            if let pk = self.canvasView {
                pk.zoomScale = clampedScale
                pk.contentInset = sv.contentInset
                pk.contentOffset = sv.contentOffset
            }
            sv.layoutIfNeeded()
        }

        let finish: () -> Void = {
            self.onSetSyncingScroll?(false)
            self.zoomScale = sv.zoomScale
            self.onSyncTapeTransform?()
            self.onProgrammaticViewportChanged?(sv.zoomScale)
            if let center = self.validViewportCenter(requireReady: true) {
                self.onViewportCenterChanged?(center)
            }
        }

        if animated {
            UIView.animate(
                withDuration: 0.34,
                delay: 0,
                usingSpringWithDamping: 0.88,
                initialSpringVelocity: 0.2,
                options: [.beginFromCurrentState, .allowUserInteraction],
                animations: applyChanges,
                completion: { _ in finish() }
            )
        } else {
            applyChanges()
            finish()
        }
    }

    /// Smoothly frames an arbitrary canvas content bounding rectangle inside the visible iPad viewport.
    func fitCanvasRect(_ contentRect: CGRect, animated: Bool = true) {
        guard let sv = scrollView, sv.bounds.width > 80, sv.bounds.height > 80,
              !contentRect.isEmpty, contentRect.width.isFinite, contentRect.height.isFinite else { return }
        let usableW = max(120, sv.bounds.width - 112)
        let usableH = max(120, sv.bounds.height - 190)
        let rawScale = min(usableW / max(1, contentRect.width), usableH / max(1, contentRect.height))
        let clampedScale = max(sv.minimumZoomScale, min(min(1.5, sv.maximumZoomScale), rawScale))
        let targetBookmark = DraftBookmark(
            name: "fit",
            pinX: Double(contentRect.midX),
            pinY: Double(contentRect.midY),
            colorHex: "#007AFF",
            offsetX: 0,
            offsetY: 0,
            zoomScale: Double(clampedScale)
        )
        if animated {
            zoomTo(bookmark: targetBookmark)
        } else {
            onSetSyncingScroll?(true)
            sv.zoomScale = clampedScale
            let targetX = contentRect.midX * clampedScale - sv.bounds.width * 0.5
            let targetY = contentRect.midY * clampedScale - sv.bounds.height * 0.5
            let minX = -sv.contentInset.left
            let minY = -sv.contentInset.top
            let maxX = max(minX, sv.contentSize.width - sv.bounds.width + sv.contentInset.right)
            let maxY = max(minY, sv.contentSize.height - sv.bounds.height + sv.contentInset.bottom)
            let clampedOffset = CGPoint(x: min(max(targetX, minX), maxX), y: min(max(targetY, minY), maxY))
            sv.contentOffset = clampedOffset
            if let pk = canvasView {
                pk.zoomScale = clampedScale
                pk.contentInset = sv.contentInset
                pk.contentOffset = clampedOffset
            }
            onSetSyncingScroll?(false)
            zoomScale = sv.zoomScale
            onSyncTapeTransform?()
            onProgrammaticViewportChanged?(sv.zoomScale)
        }
    }

    /// Captures a clean, UI-chrome-free composite image of the currently visible canvas viewport
    /// (paper background + PDF/images/cards + handwritten PencilKit strokes + tapes).
    func captureVisibleViewportImage(maxDimension: CGFloat = 1440) -> UIImage? {
        guard let sv = scrollView, let host = sv.superview, host.bounds.width > 40, host.bounds.height > 40 else {
            return nil
        }
        let hostBounds = host.bounds
        let maxSide = max(hostBounds.width, hostBounds.height)
        let targetScale = min(1.5, maxDimension / max(1, maxSide))
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(1.0, targetScale)
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: hostBounds, format: format)
        return renderer.image { _ in
            host.drawHierarchy(in: hostBounds, afterScreenUpdates: false)
        }
    }

    /// Captures a high-clarity composite image of a lassoed canvas region (preserving underlying PDFs/images/cards AND strokes).
    /// Renders directly in canvas-world coordinates so off-screen/low-zoom PDFs never blur or turn blank, and caps pixel output to prevent OOM.
    func captureCanvasRegionImage(
        _ canvasRect: CGRect,
        fallbackDrawing: PKDrawing,
        backgroundColor: UIColor
    ) -> UIImage? {
        let rawPadded = canvasRect.insetBy(dx: -20, dy: -20)
        let canvasLimitRect: CGRect = {
            if let container = containerView, container.bounds.width > 1, container.bounds.height > 1 {
                return container.bounds
            }
            return rawPadded
        }()
        let padded = rawPadded.intersection(canvasLimitRect)
        guard padded.width > 8, padded.height > 8, padded.width.isFinite, padded.height.isFinite else {
            return nil
        }

        // Hide Apple Pencil hover cursor ring during capture so it never leaks into AI screenshots
        let hostViewRef = scrollView?.superview as? InfiniteCanvasHostView
        let prevHoverHidden = hostViewRef?.hoverCursorLayer.isHidden ?? true
        hostViewRef?.hoverCursorLayer.isHidden = true
        defer { hostViewRef?.hoverCursorLayer.isHidden = prevHoverHidden }

        let maxPixelEdge: CGFloat = 2048.0
        let maxSide = max(padded.width, padded.height, 1.0)
        let targetScale = min(2.2, max(0.5, maxPixelEdge / maxSide))
        let outSize = CGSize(
            width: max(24, (padded.width * targetScale).rounded()),
            height: max(24, (padded.height * targetScale).rounded())
        )

        // Direct world-coordinate render (container objects/PDFs + PKDrawing vector strokes) works at ANY zoom and even off-screen!
        if let container = containerView, container.bounds.width > 40, container.bounds.height > 40 {
            let drawing = canvasView?.drawing ?? fallbackDrawing
            // Temporarily hide CATiledLayer background during layer.render(in:) to avoid main-thread stalls or blank tiles
            let bgTiledView = container.subviews.first(where: { $0 is CanvasBackgroundUIView })
            let prevBgHidden = bgTiledView?.isHidden ?? false
            bgTiledView?.isHidden = true
            defer { bgTiledView?.isHidden = prevBgHidden }

            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: outSize, format: format)
            return renderer.image { ctx in
                backgroundColor.setFill()
                ctx.fill(CGRect(origin: .zero, size: outSize))

                ctx.cgContext.saveGState()
                ctx.cgContext.scaleBy(x: targetScale, y: targetScale)
                ctx.cgContext.translateBy(x: -padded.minX, y: -padded.minY)
                container.layer.render(in: ctx.cgContext)
                ctx.cgContext.restoreGState()

                // Composite crisp vector PencilKit strokes on top
                let strokeImg = drawing.image(from: padded, scale: targetScale)
                strokeImg.draw(in: CGRect(origin: .zero, size: outSize))

                // Composite top-layer occlusion tapes if visible
                if let tapeOverlay = hostViewRef?.tapeOverlay, !tapeOverlay.isHidden {
                    ctx.cgContext.saveGState()
                    ctx.cgContext.scaleBy(x: targetScale, y: targetScale)
                    ctx.cgContext.translateBy(x: -padded.minX, y: -padded.minY)
                    tapeOverlay.stageView.layer.render(in: ctx.cgContext)
                    ctx.cgContext.restoreGState()
                }
            }
        }

        let strokeImg = fallbackDrawing.image(from: padded, scale: targetScale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        return UIGraphicsImageRenderer(size: outSize, format: format).image { ctx in
            backgroundColor.setFill()
            ctx.fill(CGRect(origin: .zero, size: outSize))
            strokeImg.draw(in: CGRect(origin: .zero, size: outSize))
        }
    }

    func zoomTo(bookmark: DraftBookmark) {
        guard let sv = scrollView else { return }
        let clampedScale = max(sv.minimumZoomScale, min(sv.maximumZoomScale, CGFloat(bookmark.zoomScale)))
        onSetSyncingScroll?(true)
        UIView.animate(
            withDuration: 0.44,
            delay: 0,
            usingSpringWithDamping: 0.86,
            initialSpringVelocity: 0.25,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            sv.zoomScale = clampedScale
            self.onSyncTapeTransform?()
            let targetX = CGFloat(bookmark.pinX) * clampedScale - sv.bounds.width * 0.5
            let targetY = CGFloat(bookmark.pinY) * clampedScale - sv.bounds.height * 0.5
            let minX = -sv.contentInset.left
            let minY = -sv.contentInset.top
            let maxX = max(minX, sv.contentSize.width - sv.bounds.width + sv.contentInset.right)
            let maxY = max(minY, sv.contentSize.height - sv.bounds.height + sv.contentInset.bottom)
            let clampedOffset = CGPoint(
                x: min(max(targetX, minX), maxX),
                y: min(max(targetY, minY), maxY)
            )
            sv.contentOffset = clampedOffset
            if let pk = self.canvasView {
                pk.zoomScale = clampedScale
                pk.contentInset = sv.contentInset
                pk.contentOffset = clampedOffset
            }
            sv.layoutIfNeeded()
            self.onSyncTapeTransform?()
        } completion: { _ in
            self.onSetSyncingScroll?(false)
            self.zoomScale = sv.zoomScale
            self.onSyncTapeTransform?()
            self.onProgrammaticViewportChanged?(sv.zoomScale)
            if let center = self.validViewportCenter(requireReady: true) {
                self.onViewportCenterChanged?(center)
            }
        }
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

    /// Converts a fullscreen overlay point into canvas coordinates (handling zoom, scroll offset, and insets).
    func screenToCanvas(_ screenPoint: CGPoint) -> CGPoint {
        guard let sv = scrollView else { return screenPoint }
        if let parent = sv.superview, let container = containerView {
            return parent.convert(screenPoint, to: container)
        }
        let scale = max(sv.zoomScale, 0.1)
        return CGPoint(
            x: (screenPoint.x + sv.contentOffset.x) / scale,
            y: (screenPoint.y + sv.contentOffset.y) / scale
        )
    }

    /// Converts a canvas coordinate into fullscreen overlay screen coordinates.
    func canvasToScreen(_ canvasPoint: CGPoint) -> CGPoint {
        guard let sv = scrollView else { return canvasPoint }
        if let parent = sv.superview, let container = containerView {
            return container.convert(canvasPoint, to: parent)
        }
        let scale = max(sv.zoomScale, 0.1)
        return CGPoint(
            x: canvasPoint.x * scale - sv.contentOffset.x,
            y: canvasPoint.y * scale - sv.contentOffset.y
        )
    }

    /// Replaces the live PKDrawing programmatically (e.g. from Smart Lasso move/recolor/delete) with full synchronous symmetric Undo/Redo sync.
    func replaceDrawing(_ newDrawing: PKDrawing, onCommitted: @escaping (PKDrawing) -> Void) {
        guard let pk = canvasView else {
            onCommitted(newDrawing)
            return
        }
        let previous = pk.drawing
        pk.undoManager?.registerUndo(withTarget: self) { controller in
            MainActor.assumeIsolated {
                controller.replaceDrawing(previous, onCommitted: onCommitted)
            }
        }
        onSyncPreviousDrawing?(newDrawing)
        pk.drawing = newDrawing
        onCommitted(newDrawing)
        refreshUndoState()
    }

    /// Returns the exact canvas coordinate currently centered in the viewport,
    /// or `nil` when `scrollView` has not laid out yet (or before initial viewport restoration when `requireReady == true`).
    func validViewportCenter(requireReady: Bool = true) -> CGPoint? {
        if requireReady && !isViewportReady { return nil }
        guard let sv = scrollView, sv.bounds.width > 80, sv.bounds.height > 80 else { return nil }
        let scale = max(sv.zoomScale, 0.1)
        let centerX = (sv.contentOffset.x + sv.bounds.width * 0.5) / scale
        let centerY = (sv.contentOffset.y + sv.bounds.height * 0.5) / scale
        guard centerX.isFinite, centerY.isFinite else { return nil }
        return CGPoint(x: centerX, y: centerY)
    }

    /// Returns both the valid canvas center and zoom scale for persistence, or `nil` if viewport is not yet initialized.
    func validViewportState() -> (center: CGPoint, zoomScale: CGFloat)? {
        guard let sv = scrollView,
              let center = validViewportCenter(requireReady: true),
              sv.zoomScale.isFinite, sv.zoomScale >= 0.1 else { return nil }
        return (center, sv.zoomScale)
    }

    /// Returns the canvas coordinate currently centered in the user's screen (with safe fallback for object insertion).
    func currentViewportCenter() -> CGPoint {
        validViewportCenter(requireReady: false) ?? CGPoint(x: 1200, y: 1200)
    }

    /// Returns the currently visible viewport rectangle in unzoomed canvas coordinates, or `nil` if scrollView is not laid out yet.
    func visibleCanvasRect() -> CGRect? {
        guard let sv = scrollView, sv.bounds.width > 40, sv.bounds.height > 40 else { return nil }
        let scale = max(sv.zoomScale, 0.1)
        let originX = sv.contentOffset.x / scale
        let originY = sv.contentOffset.y / scale
        let width = sv.bounds.width / scale
        let height = sv.bounds.height / scale
        guard originX.isFinite, originY.isFinite, width.isFinite, height.isFinite, width > 10, height > 10 else {
            return nil
        }
        return CGRect(x: originX, y: originY, width: width, height: height)
    }

    func applyTool(
        kind: CanvasToolKind,
        color: UIColor,
        width: CGFloat,
        highlighterOpacity: Double = 0.38,
        eraserMode: EraserBehaviorMode = .pixel,
        eraserWidth: CGFloat = 26,
        markerBlend: Bool = true
    ) {
        guard let canvasView else { return }
        switch kind {
        case .select, .laser:
            break
        case .pen:
            canvasView.tool = PKInkingTool(.pen, color: color, width: width)
        case .fountainPen:
            canvasView.tool = PKInkingTool(.fountainPen, color: color, width: width)
        case .pencil:
            canvasView.tool = PKInkingTool(.pencil, color: color, width: max(width, 2.5))
        case .highlighter:
            let alpha: CGFloat = markerBlend ? CGFloat(highlighterOpacity) : min(0.82, CGFloat(highlighterOpacity) + 0.22)
            canvasView.tool = PKInkingTool(.marker, color: color.withAlphaComponent(alpha), width: max(width * 2.2, 14))
        case .eraser:
            switch eraserMode {
            case .pixel:
                canvasView.tool = PKEraserTool(.bitmap, width: max(10, eraserWidth))
            case .stroke:
                canvasView.tool = PKEraserTool(.vector)
            }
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

// MARK: - Zoomable Infinite Canvas UIViewRepresentable (Crisp Native-Zoom Dual Engine)

struct InfiniteCanvasView: UIViewRepresentable {
    var draft: Draft
    let settings: AppSettings
    @Binding var drawing: PKDrawing
    let drawingRevision: Int
    let activeTool: CanvasToolKind
    let strokeColor: UIColor
    let strokeWidth: CGFloat
    let highlighterOpacity: Double
    let eraserMode: EraserBehaviorMode
    let eraserWidth: CGFloat
    let eraserAnimationEnabled: Bool
    let stylusMode: StylusInputMode
    let isCanvasLocked: Bool
    let twoFingerUndo: Bool
    let controller: InfiniteCanvasController
    let eraserAnimController: EraserAnimationController
    let loadImage: (String) -> UIImage?
    let resolveFileURL: (String) -> URL
    let onRasterizeFileCard: (CanvasFileCardItem) -> Void
    let onUpdateDraft: (Draft) -> Void
    let onDrawingChanged: (PKDrawing) -> Void
    let onViewportStateChanged: (_ center: CGPoint, _ zoomScale: CGFloat) -> Void
    let onDidEndStroke: () -> Void
    let onHandwritingFeedback: (String) -> Void
    let onPencilDoubleTap: () -> Void
    let onPencilSqueeze: () -> Void
    let onCanvasLongPress: (_ screenPoint: CGPoint, _ canvasPoint: CGPoint) -> Void
    let onCanvasExpanded: (_ updatedDraft: Draft, _ shiftedDrawing: PKDrawing?, _ shiftDelta: CGPoint) -> Void
    let onAskAIWithText: (String) -> Void
    let onAskAIWithImage: (CanvasImageItem) -> Void
    let onPreviewImage: (UIImage) -> Void
    let onConvertImageToMindMap: (CanvasImageItem) -> Void
    var onPencilSqueezeAt: ((CGPoint?) -> Void)? = nil
    var onMutateDraft: (((inout Draft) -> Void) -> Void)? = nil
    var cachedImage: ((String) -> UIImage?)? = nil
    var loadImageAsync: ((String, CGFloat) async -> UIImage?)? = nil
    var onCleanupMediaFile: ((String) -> Void)? = nil
    var onCleanupFileCard: ((String) -> Void)? = nil

    private var usesCenteredPaperStage: Bool {
        draft.sizePreset.isFixedPaper || draft.sizePreset == .verticalInfinite || draft.kind == .vertical
    }

    private func computedMinZoom(for scrollView: UIScrollView) -> CGFloat {
        if draft.sizePreset.isFixedPaper {
            return 0.20
        }
        let boundsW = scrollView.bounds.width > 80 ? scrollView.bounds.width : 1024
        let canvasW = max(1, CGFloat(draft.canvasWidth))
        return min(0.15, max(0.06, (boundsW - 80) / canvasW))
    }

    private var deskBackgroundColor: UIColor {
        if usesCenteredPaperStage {
            return draft.canvasTheme.isDark
                ? UIColor(red: 0.025, green: 0.028, blue: 0.036, alpha: 1.0)
                : UIColor(red: 0.89, green: 0.905, blue: 0.925, alpha: 1.0)
        }
        return draft.canvasTheme.uiColor
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> InfiniteCanvasHostView {
        let hostView = InfiniteCanvasHostView()
        let scrollView = hostView.scrollView
        let pkCanvas = hostView.pkCanvas
        let coord = context.coordinator

        let minZoom = computedMinZoom(for: scrollView)
        let maxZoom: CGFloat = 5.0

        coord.scrollDelegateProxy.owner = coord
        scrollView.delegate = coord.scrollDelegateProxy
        scrollView.minimumZoomScale = minZoom
        scrollView.maximumZoomScale = maxZoom
        scrollView.bouncesZoom = false
        scrollView.delaysContentTouches = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.backgroundColor = deskBackgroundColor
        scrollView.decelerationRate = .fast
        scrollView.onBoundsSizeChanged = { [weak coord, weak scrollView] in
            guard let coord, let sv = scrollView else { return }
            if !coord.hasAppliedInitialViewport {
                coord.applyInitialViewportIfNeeded(in: sv)
            } else {
                coord.handleBoundsSizeChange(in: sv)
            }
        }
        hostView.onLayoutChanged = nil
        scrollView.shouldBlockSingleFingerPan = { [weak coord] scrollLocalPt in
            coord?.shouldBlockSingleFingerPan(atScrollPoint: scrollLocalPt) ?? false
        }

        let canvasSize = CGSize(width: draft.canvasWidth, height: draft.canvasHeight)
        let container = UIView(frame: CGRect(origin: .zero, size: canvasSize))
        container.backgroundColor = .clear
        if usesCenteredPaperStage {
            container.layer.shadowColor = UIColor.black.cgColor
            container.layer.shadowOpacity = draft.canvasTheme.isDark ? 0.45 : 0.16
            container.layer.shadowRadius = 22
            container.layer.shadowOffset = CGSize(width: 0, height: 8)
            container.layer.cornerRadius = 6
            container.layer.shadowPath = UIBezierPath(roundedRect: container.bounds, cornerRadius: 6).cgPath
        }

        // 1. Background & pattern (CATiledLayer, crisp up to 800% zoom!)
        let bgView = CanvasBackgroundUIView(frame: container.bounds)
        bgView.theme = draft.canvasTheme
        bgView.paperStyle = draft.paperStyle
        if usesCenteredPaperStage {
            bgView.layer.cornerRadius = 6
            bgView.clipsToBounds = true
            bgView.layer.borderWidth = 1.0
            bgView.layer.borderColor = (draft.canvasTheme.isDark ? UIColor.white.withAlphaComponent(0.14) : UIColor.black.withAlphaComponent(0.08)).cgColor
        }
        container.addSubview(bgView)

        // 2. Interactive SwiftUI objects (text boxes, images, file cards, mind maps, shapes, tables, formulas)
        let objectsRoot = coord.makeObjectsLayerView(renderZoomScale: 1.0)
        let hosting = UIHostingController(rootView: objectsRoot)
        hosting.view.backgroundColor = .clear
        hosting.view.frame = container.bounds
        container.addSubview(hosting.view)

        scrollView.addSubview(container)
        scrollView.contentSize = canvasSize

        // 2.5 Dedicated Top-Layer Occlusion Tape Host ABOVE PKCanvasView (100% opaque coverage over handwriting!)
        let tapeRoot = coord.makeTapeOverlayLayerView(renderZoomScale: 1.0)
        let tapeHosting = UIHostingController(rootView: tapeRoot)
        tapeHosting.view.backgroundColor = .clear
        tapeHosting.view.frame = CGRect(origin: .zero, size: canvasSize)
        hostView.tapeOverlay.stageView.bounds = CGRect(origin: .zero, size: canvasSize)
        hostView.tapeOverlay.stageView.addSubview(tapeHosting.view)
        hostView.tapeOverlay.isHidden = draft.tapeItems.isEmpty
        hostView.tapeOverlay.shouldCaptureCanvasPoint = { [weak coord] canvasPt, isPencil in
            coord?.shouldCaptureTopTapeHit(atCanvasPoint: canvasPt, isPencil: isPencil) ?? false
        }

        // 3. Native Screen-Sized Apple PencilKit Overlay (zooms its own PKTiledView natively for 500% vector sharpness!)
        pkCanvas.minimumZoomScale = minZoom
        pkCanvas.maximumZoomScale = maxZoom
        pkCanvas.bouncesZoom = false
        pkCanvas.contentSize = canvasSize
        pkCanvas.contentInsetAdjustmentBehavior = .never
        pkCanvas.isScrollEnabled = !isCanvasLocked
        pkCanvas.delegate = coord
        pkCanvas.stylusMode = stylusMode
        pkCanvas.syncPalmRejectionProxyForCurrentMode()
        pkCanvas.drawingPolicy = (stylusMode == .applePencilOnly) ? .pencilOnly : .anyInput
        pkCanvas.isUserInteractionEnabled = (activeTool != .select && activeTool != .laser && activeTool != .lasso)
        pkCanvas.decelerationRate = .fast
        pkCanvas.undoManager?.levelsOfUndo = 40

        coord.isUpdatingFromModel = true
        pkCanvas.drawing = drawing
        coord.previousDrawing = drawing
        coord.isUpdatingFromModel = false

        // Passive touch tracker on PKCanvasView (converts directly to unzoomed container canvas space!)
        let strokeTracker = PassiveEraserTrackerGesture()
        strokeTracker.stylusMode = stylusMode
        strokeTracker.referenceView = container
        strokeTracker.isEnabled = true
        strokeTracker.onBegan = { [weak coord] pt in
            coord?.handlePassiveTouchBegan(at: pt)
        }
        strokeTracker.onMove = { [weak coord] pt in
            coord?.handlePassiveTouchMoved(to: pt)
        }
        strokeTracker.onEnd = { [weak coord] in
            coord?.handlePassiveTouchEnded()
        }
        pkCanvas.addGestureRecognizer(strokeTracker)
        coord.eraserTracker = strokeTracker

        // Apple Pencil 2 / Pro Hover Feedback (pure CoreAnimation CAShapeLayer, 0 SwiftUI re-renders; pencil-only!)
        let hoverGesture = UIHoverGestureRecognizer(target: coord, action: #selector(Coordinator.handlePencilHover(_:)))
        hoverGesture.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        hostView.addGestureRecognizer(hoverGesture)
        coord.pencilHoverGesture = hoverGesture

        // Finger + Apple Pencil Stationary Long-Press on Host View (works in BOTH Draw & Select modes!)
        // When Apple Pencil / Stylus is held still (<9pt movement for 0.48s), opens Canvas Menu cleanly without colliding with Hold-to-Snap Perfect Shapes!
        let longPress = UILongPressGestureRecognizer(target: coord, action: #selector(Coordinator.handleCanvasLongPress(_:)))
        longPress.minimumPressDuration = 0.48
        longPress.allowableMovement = 9
        longPress.allowedTouchTypes = [
            NSNumber(value: UITouch.TouchType.direct.rawValue),
            NSNumber(value: UITouch.TouchType.pencil.rawValue)
        ]
        longPress.cancelsTouchesInView = false
        longPress.delegate = coord
        hostView.addGestureRecognizer(longPress)
        coord.canvasLongPressGesture = longPress

        // Native Apple Pencil Double-Tap & Apple Pencil Pro Squeeze interaction on always-interactive hostView
        // (keeps double-tap & squeeze alive even in Select / Smart Lasso / Laser modes when pkCanvas ignores touches!)
        let pencilInteraction = UIPencilInteraction()
        pencilInteraction.delegate = coord
        hostView.addInteraction(pencilInteraction)
        coord.pencilInteraction = pencilInteraction

        // Two-finger tap to undo (attached to hostView; zero-delay simultaneous recognition with pan/pinch!)
        let twoFingerTap = UITapGestureRecognizer(target: coord, action: #selector(Coordinator.handleTwoFingerTap))
        twoFingerTap.numberOfTouchesRequired = 2
        twoFingerTap.numberOfTapsRequired = 1
        twoFingerTap.cancelsTouchesInView = false
        twoFingerTap.delaysTouchesBegan = false
        twoFingerTap.delegate = coord
        hostView.addGestureRecognizer(twoFingerTap)
        coord.twoFingerTapGesture = twoFingerTap

        // Store references in coordinator & controller
        coord.hostView = hostView
        coord.scrollView = scrollView
        coord.containerView = container
        coord.hitTestRegistry.canvasWorldView = container
        coord.hitTestRegistry.tapeWorldView = hostView.tapeOverlay.stageView
        coord.bgView = bgView
        coord.objectsHost = hosting
        coord.tapeHost = tapeHosting
        coord.lastObjectsSignature = CanvasObjectsRenderSignature(draft: draft)
        coord.lastObjectsInteractive = (activeTool == .select)
        coord.lastObjectsRenderScale = 1.0
        coord.lastObjectsFontRaw = settings.handwritingFont.rawValue
        coord.lastObjectsRounded = settings.mediaRoundedCorners
        coord.lastObjectsAutoAlignSnap = settings.autoAlignSnap
        coord.lastObjectsShowAlignmentGuides = settings.showAlignmentGuides
        coord.lastObjectsMindMapConnector = settings.mindMapConnectorStyle
        coord.lastObjectsMindMapDensity = settings.mindMapDensity
        coord.lastObjectsMindMapShowConnectors = settings.mindMapShowConnectors
        coord.lastObjectsMindMapNewNodeStyle = settings.mindMapNewNodeStyle
        coord.lastObjectsPerformanceProfile = settings.performanceProfile
        coord.lastObjectsPowerSaving = DiagnosticsService.shared.isPowerSavingActive
        coord.lastTapeSignature = CanvasTapeRenderSignature(draft: draft)
        coord.lastTapeInteractive = (activeTool == .select)
        coord.lastTapeRenderScale = 1.0
        coord.lastTapeAutoAlignSnap = settings.autoAlignSnap
        coord.lastTapePowerSaving = DiagnosticsService.shared.isPowerSavingActive
        coord.pkCanvas = pkCanvas
        coord.loadedDraftId = draft.id
        coord.loadedRevision = drawingRevision
        coord.lastSettingsNativeBar = settings.showNativePencilBar
        coord.toolPicker.addObserver(pkCanvas)

        controller.scrollView = scrollView
        controller.containerView = container
        controller.canvasView = pkCanvas
        controller.toolPicker = coord.toolPicker
        controller.isViewportReady = false
        controller.onSyncPreviousDrawing = { [weak coord] synced in
            coord?.previousDrawing = synced
        }
        controller.onProgrammaticViewportChanged = { [weak coord] newScale in
            guard let coord else { return }
            coord.refreshObjectsLayerSharpness(zoomScale: newScale)
            coord.notifyViewportStateChanged()
        }
        controller.onSyncTapeTransform = { [weak coord] in
            guard let coord, let sv = coord.scrollView else { return }
            coord.applyCanvasInsetsIfNeeded(in: sv)
            coord.syncTapeOverlayFromScrollView()
        }
        controller.onSetSyncingScroll = { [weak coord] syncing in
            coord?.isSyncingScroll = syncing
        }

        controller.applyTool(
            kind: activeTool,
            color: strokeColor,
            width: strokeWidth,
            highlighterOpacity: highlighterOpacity,
            eraserMode: eraserMode,
            eraserWidth: eraserWidth,
            markerBlend: settings.markerBlendMode
        )
        if settings.showNativePencilBar && activeTool != .select {
            controller.isNativeToolPickerVisible = true
            coord.toolPicker.setVisible(true, forFirstResponder: pkCanvas)
            DispatchQueue.main.async { pkCanvas.becomeFirstResponder() }
        }

        // Fix 1: Unified initial viewport restoration — runs once when scrollView has valid non-zero bounds
        // (attempted immediately, on next main tick, and inside onBoundsSizeChanged / onLayoutChanged / updateUIView).
        coord.applyInitialViewportIfNeeded(in: scrollView)
        DispatchQueue.main.async {
            coord.applyInitialViewportIfNeeded(in: scrollView)
        }

        return hostView
    }

    func updateUIView(_ hostView: InfiniteCanvasHostView, context: Context) {
        let scrollView = hostView.scrollView
        let pkCanvas = hostView.pkCanvas
        let coord = context.coordinator
        coord.parent = self

        let minZoom = computedMinZoom(for: scrollView)
        let isLiveZooming = scrollView.isZooming || pkCanvas.isZooming
        scrollView.backgroundColor = deskBackgroundColor
        if !isLiveZooming {
            if abs(scrollView.minimumZoomScale - minZoom) > 0.0001 {
                scrollView.minimumZoomScale = minZoom
            }
            if scrollView.bouncesZoom {
                scrollView.bouncesZoom = false
            }
            if abs(pkCanvas.minimumZoomScale - minZoom) > 0.0001 {
                pkCanvas.minimumZoomScale = minZoom
            }
            if pkCanvas.bouncesZoom {
                pkCanvas.bouncesZoom = false
            }
        }
        let decel: UIScrollView.DecelerationRate = {
            switch settings.scrollSensitivity {
            case .slow: return UIScrollView.DecelerationRate(rawValue: 0.984)
            case .medium: return .normal
            case .fast: return .fast
            }
        }()
        if scrollView.decelerationRate != decel { scrollView.decelerationRate = decel }
        if pkCanvas.decelerationRate != decel { pkCanvas.decelerationRate = decel }
        coord.bgView?.theme = draft.canvasTheme
        coord.bgView?.paperStyle = draft.paperStyle

        // Check draft switch BEFORE mutating container size so old draft's zoom/offset never pollutes the incoming draft!
        let didSwitchDraft = (coord.loadedDraftId != draft.id)
        if didSwitchDraft {
            coord.hasAppliedInitialViewport = false
            controller.isViewportReady = false
            coord.hitTestRegistry.measuredRects.removeAll()
            coord.hitTestRegistry.activeSelectedId = nil
        }

        // Keep paper-stage shadow & border synced if draft upgrades from .verticalInfinite to .infinite
        if let container = coord.containerView {
            if usesCenteredPaperStage {
                container.layer.shadowColor = UIColor.black.cgColor
                container.layer.shadowOpacity = draft.canvasTheme.isDark ? 0.45 : 0.16
                container.layer.shadowRadius = 22
                container.layer.shadowOffset = CGSize(width: 0, height: 8)
                container.layer.cornerRadius = 6
                container.layer.shadowPath = UIBezierPath(roundedRect: container.bounds, cornerRadius: 6).cgPath
                coord.bgView?.layer.cornerRadius = 6
                coord.bgView?.clipsToBounds = true
                coord.bgView?.layer.borderWidth = 1.0
                coord.bgView?.layer.borderColor = (draft.canvasTheme.isDark ? UIColor.white.withAlphaComponent(0.14) : UIColor.black.withAlphaComponent(0.08)).cgColor
            } else {
                container.layer.shadowOpacity = 0
                container.layer.shadowPath = nil
                container.layer.cornerRadius = 0
                coord.bgView?.layer.cornerRadius = 0
                coord.bgView?.layer.borderWidth = 0
            }
        }

        // Keep container, scrollView & pkCanvas synced whenever infinite canvas grows or draft changes
        let targetSize = CGSize(width: draft.canvasWidth, height: draft.canvasHeight)
        if let container = coord.containerView, container.bounds.size != targetSize {
            let scale: CGFloat = didSwitchDraft ? 1.0 : max(0.05, scrollView.zoomScale)
            let savedOffset = scrollView.contentOffset
            coord.isSyncingScroll = true
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if didSwitchDraft {
                scrollView.zoomScale = 1.0
            }
            container.bounds = CGRect(origin: .zero, size: targetSize)
            container.center = CGPoint(x: targetSize.width * scale * 0.5, y: targetSize.height * scale * 0.5)
            if usesCenteredPaperStage {
                container.layer.shadowPath = UIBezierPath(roundedRect: container.bounds, cornerRadius: 6).cgPath
            }
            coord.bgView?.frame = container.bounds
            coord.objectsHost?.view.frame = container.bounds
            coord.hostView?.tapeOverlay.stageView.bounds = container.bounds
            coord.tapeHost?.view.frame = container.bounds
            scrollView.contentSize = CGSize(width: targetSize.width * scale, height: targetSize.height * scale)

            // Update PKCanvasView's unscaled contentSize cleanly by resetting zoom -> resizing -> restoring zoom
            pkCanvas.zoomScale = 1.0
            pkCanvas.contentSize = targetSize
            pkCanvas.zoomScale = scale
            coord.applyCanvasInsetsIfNeeded(in: scrollView)
            pkCanvas.contentInset = scrollView.contentInset
            if !didSwitchDraft {
                pkCanvas.contentOffset = savedOffset
                scrollView.contentOffset = pkCanvas.contentOffset
            }
            coord.syncTapeOverlayFromScrollView()
            CATransaction.commit()
            coord.isSyncingScroll = false
        } else if !didSwitchDraft && coord.hasAppliedInitialViewport {
            if !isLiveZooming {
                coord.applyCanvasInsetsIfNeeded(in: scrollView)
            }
        } else if !didSwitchDraft {
            coord.applyInitialViewportIfNeeded(in: scrollView)
        }

        // Skip redundant SwiftUI objects-layer tree rebuilds when actively writing mid-stroke or only unrelated metadata/viewport changed!
        let desiredInteractive = (activeTool == .select)
        let currentPowerSaving = DiagnosticsService.shared.isPowerSavingActive
        let shouldHideTapeOverlay = draft.tapeItems.isEmpty
        if hostView.tapeOverlay.isHidden != shouldHideTapeOverlay {
            hostView.tapeOverlay.isHidden = shouldHideTapeOverlay
        }

        let isLiveGestureActive = isLiveZooming || scrollView.isDragging || scrollView.isDecelerating || pkCanvas.isDragging || pkCanvas.isDecelerating
        if !coord.isActivelyDrawing && !isLiveGestureActive {
            coord.refreshHostsIfNeeded(in: scrollView, desiredInteractive: desiredInteractive, currentPowerSaving: currentPowerSaving)
            coord.needsDeferredHostRefresh = false
        } else {
            coord.needsDeferredHostRefresh = true
        }
        coord.eraserTracker?.stylusMode = stylusMode
        coord.eraserTracker?.isEnabled = (activeTool != .select && activeTool != .laser && activeTool != .lasso)
        // Disable canvas long-press menu in eraser mode so local precision scrubbing never pops the menu
        coord.canvasLongPressGesture?.isEnabled = (!isCanvasLocked && activeTool != .eraser && activeTool != .laser && activeTool != .lasso)

        // Reload drawing when draft switched or drawingRevision incremented
        if didSwitchDraft || coord.loadedRevision != drawingRevision {
            coord.loadedDraftId = draft.id
            coord.loadedRevision = drawingRevision
            coord.isUpdatingFromModel = true
            pkCanvas.drawing = drawing
            coord.previousDrawing = drawing
            pkCanvas.undoManager?.removeAllActions()
            coord.isUpdatingFromModel = false
            if didSwitchDraft {
                coord.applyInitialViewportIfNeeded(in: scrollView)
            }
            DispatchQueue.main.async {
                controller.refreshUndoState()
            }
        }

        // Sync live "显示原生笔" toggle from Settings
        if coord.lastSettingsNativeBar != settings.showNativePencilBar {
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

        // Update PencilKit interaction & gesture coordination (3-tier stylus modes)
        if pkCanvas.stylusMode != stylusMode {
            pkCanvas.stylusMode = stylusMode
        }
        let desiredPolicy: PKCanvasViewDrawingPolicy = (stylusMode == .applePencilOnly) ? .pencilOnly : .anyInput
        if pkCanvas.drawingPolicy != desiredPolicy {
            pkCanvas.drawingPolicy = desiredPolicy
        }

        let isDrawingMode = (activeTool != .select && activeTool != .laser && activeTool != .lasso)
        if !isDrawingMode && controller.isNativeToolPickerVisible {
            controller.hideNativeToolPicker()
        }
        if pkCanvas.isUserInteractionEnabled != isDrawingMode {
            pkCanvas.isUserInteractionEnabled = isDrawingMode
            if !isDrawingMode {
                controller.hideNativeToolPicker()
                hostView.hoverCursorLayer.isHidden = true
            }
            // Ensure lockstep viewport alignment on mode switch
            coord.isSyncingScroll = true
            coord.syncPKCanvasFromScrollView()
            coord.isSyncingScroll = false
        }

        if isDrawingMode && !controller.isNativeToolPickerVisible {
            let toolSig = "\(activeTool.rawValue)|\(strokeColor.description)|\(strokeWidth)|\(highlighterOpacity)|\(eraserMode.rawValue)|\(eraserWidth)|\(settings.markerBlendMode)"
            if coord.lastAppliedToolSignature != toolSig {
                coord.lastAppliedToolSignature = toolSig
                controller.applyTool(
                    kind: activeTool,
                    color: strokeColor,
                    width: strokeWidth,
                    highlighterOpacity: highlighterOpacity,
                    eraserMode: eraserMode,
                    eraserWidth: eraserWidth,
                    markerBlend: settings.markerBlendMode
                )
            }
        }

        // Pan & Zoom lock state on BOTH scrollView (Select mode) and pkCanvas (Draw mode)
        let scrollAllowed = !isCanvasLocked && activeTool != .laser && activeTool != .lasso
        if scrollView.isScrollEnabled != scrollAllowed { scrollView.isScrollEnabled = scrollAllowed }
        if scrollView.pinchGestureRecognizer?.isEnabled != scrollAllowed { scrollView.pinchGestureRecognizer?.isEnabled = scrollAllowed }
        if pkCanvas.isScrollEnabled != scrollAllowed { pkCanvas.isScrollEnabled = scrollAllowed }
        if pkCanvas.pinchGestureRecognizer?.isEnabled != scrollAllowed { pkCanvas.pinchGestureRecognizer?.isEnabled = scrollAllowed }

        if activeTool == .select {
            if scrollView.panGestureRecognizer.minimumNumberOfTouches != 1 {
                scrollView.panGestureRecognizer.minimumNumberOfTouches = 1
            }
        } else {
            let panTouches = (stylusMode == .applePencilOnly) ? 1 : 2
            if scrollView.panGestureRecognizer.minimumNumberOfTouches != panTouches {
                scrollView.panGestureRecognizer.minimumNumberOfTouches = panTouches
            }
            if pkCanvas.panGestureRecognizer.minimumNumberOfTouches != panTouches {
                pkCanvas.panGestureRecognizer.minimumNumberOfTouches = panTouches
            }
        }

        if coord.twoFingerTapGesture?.isEnabled != twoFingerUndo {
            coord.twoFingerTapGesture?.isEnabled = twoFingerUndo
        }
    }

    static func dismantleUIView(_ uiView: InfiniteCanvasHostView, coordinator: Coordinator) {
        coordinator.cancelHoldTimer()
        if let interaction = coordinator.pencilInteraction {
            interaction.delegate = nil
            uiView.removeInteraction(interaction)
            coordinator.pencilInteraction = nil
        }
        if let pk = coordinator.pkCanvas {
            coordinator.toolPicker.setVisible(false, forFirstResponder: pk)
            coordinator.toolPicker.removeObserver(pk)
            pk.delegate = nil
            pk.restoreOriginalDrawingDelegate()
        }
        coordinator.eraserTracker?.onBegan = nil
        coordinator.eraserTracker?.onMove = nil
        coordinator.eraserTracker?.onEnd = nil
        coordinator.canvasLongPressGesture?.delegate = nil
        coordinator.twoFingerTapGesture?.delegate = nil
        uiView.onLayoutChanged = nil
        uiView.scrollView.onBoundsSizeChanged = nil
        uiView.scrollView.shouldBlockSingleFingerPan = nil
        uiView.scrollView.delegate = nil
        uiView.tapeOverlay.shouldCaptureCanvasPoint = nil
        coordinator.scrollDelegateProxy.owner = nil
    }

    // MARK: - Lightweight Render Signatures (Avoid Full-Draft Diffs on Viewport/Metadata Updates)

    struct CanvasObjectsRenderSignature: Equatable {
        let id: UUID
        let canvasWidth: Double
        let canvasHeight: Double
        let canvasTheme: CanvasTheme
        let imageItems: [CanvasImageItem]
        let textItems: [CanvasTextItem]
        let mindMaps: [MindMapCanvasItem]
        let shapeItems: [CanvasShapeItem]
        let tableItems: [CanvasTableItem]
        let formulaItems: [CanvasFormulaItem]
        let stickerItems: [CanvasStickerItem]
        let fileCardItems: [CanvasFileCardItem]
        let webCardItems: [CanvasWebCardItem]
        let bookmarks: [DraftBookmark]

        init(draft: Draft) {
            self.id = draft.id
            self.canvasWidth = draft.canvasWidth
            self.canvasHeight = draft.canvasHeight
            self.canvasTheme = draft.canvasTheme
            self.imageItems = draft.imageItems
            self.textItems = draft.textItems
            self.mindMaps = draft.mindMaps
            self.shapeItems = draft.shapeItems
            self.tableItems = draft.tableItems
            self.formulaItems = draft.formulaItems
            self.stickerItems = draft.stickerItems
            self.fileCardItems = draft.fileCardItems
            self.webCardItems = draft.webCardItems
            self.bookmarks = draft.bookmarks
        }
    }

    struct CanvasTapeRenderSignature: Equatable {
        let id: UUID
        let canvasWidth: Double
        let canvasHeight: Double
        let tapeItems: [CanvasTapeItem]

        init(draft: Draft) {
            self.id = draft.id
            self.canvasWidth = draft.canvasWidth
            self.canvasHeight = draft.canvasHeight
            self.tapeItems = draft.tapeItems
        }
    }

    // MARK: - Coordinator (PKCanvasViewDelegate + Dual Scroll Sync + High-DPI Sharpness)
    // NOTE: Coordinator intentionally does NOT implement `viewForZooming(in:)` so PKCanvasView uses
    // its own native PKTiledView zoom engine for razor-sharp 500% vector ink!

    final class Coordinator: NSObject, PKCanvasViewDelegate, UIPencilInteractionDelegate, UIGestureRecognizerDelegate {
        var parent: InfiniteCanvasView
        weak var hostView: InfiniteCanvasHostView?
        weak var scrollView: InfiniteScrollView?
        var containerView: UIView?
        var bgView: CanvasBackgroundUIView?
        var objectsHost: UIHostingController<CanvasObjectsLayerView>?
        var tapeHost: UIHostingController<CanvasTapeOverlayLayerView>?
        weak var pkCanvas: StylusAwarePKCanvasView?
        var twoFingerTapGesture: UITapGestureRecognizer?
        var canvasLongPressGesture: UILongPressGestureRecognizer?
        var eraserTracker: PassiveEraserTrackerGesture?
        var pencilHoverGesture: UIHoverGestureRecognizer?
        var pencilInteraction: UIPencilInteraction?

        let scrollDelegateProxy = ScrollViewDelegateProxy()
        let hitTestRegistry = CanvasHitTestRegistry()
        var isExpandingCanvas = false
        var isSyncingScroll = false
        var isActivelyDrawing = false
        var hasAppliedInitialViewport = false
        var settledRenderZoomScale: CGFloat = 1.0
        var liveCanvasZoomScale: CGFloat = 1.0
        var lastObjectsCanvasZoom: CGFloat = 1.0
        var lastTapeCanvasZoom: CGFloat = 1.0
        var lastZoomPublishTime: TimeInterval = 0
        var lastPublishedZoomPercent: Int = 100
        var suppressAccidentalLongPressDotUntil: Date = .distantPast
        var lastLongPressCanvasPoint: CGPoint? = nil
        var lastAppliedToolSignature: String = ""
        var lastObjectsSignature: CanvasObjectsRenderSignature? = nil
        var lastObjectsInteractive: Bool? = nil
        var lastObjectsRenderScale: CGFloat = -1
        var lastObjectsFontRaw: String = ""
        var lastObjectsRounded: Bool? = nil
        var lastObjectsAutoAlignSnap: Bool? = nil
        var lastObjectsShowAlignmentGuides: Bool? = nil
        var lastObjectsMindMapConnector: MindMapConnectorStyle? = nil
        var lastObjectsMindMapDensity: MindMapDensity? = nil
        var lastObjectsMindMapShowConnectors: Bool? = nil
        var lastObjectsMindMapNewNodeStyle: MindMapNewNodeStyle? = nil
        var lastObjectsPerformanceProfile: PerformanceProfileMode? = nil
        var lastObjectsPowerSaving: Bool? = nil
        var lastTapeSignature: CanvasTapeRenderSignature? = nil
        var lastTapeInteractive: Bool? = nil
        var lastTapeRenderScale: CGFloat = -1
        var lastTapeAutoAlignSnap: Bool? = nil
        var lastTapePowerSaving: Bool? = nil
        var needsDeferredHostRefresh = false
        /// Buffered viewport culling rect in unzoomed canvas coordinates so 50-100 page PDFs only mount visible cards.
        var visibleCullingRect: CGRect? = nil
        var lastCullingAnchorViewport: CGRect = .null

        // Cached Apple Pencil Pro hover cursor geometry/style (avoids per-frame UIBezierPath alloc at 60Hz)
        var lastHoverTool: CanvasToolKind? = nil
        var lastHoverColor: UIColor? = nil
        var lastHoverDiameter: CGFloat = -1

        let toolPicker = PKToolPicker()
        var loadedDraftId: UUID?
        var loadedRevision: Int = -1
        var lastSettingsNativeBar: Bool = false
        var isUpdatingFromModel = false
        var previousDrawing: PKDrawing = PKDrawing()

        var lastKnownViewportCenter: CGPoint? = nil

        // Hold-to-Snap Perfect Shape tracking state
        private var strokeTravelDistance: CGFloat = 0
        private var lastTouchPoint: CGPoint? = nil
        private var holdAnchorPoint: CGPoint? = nil
        private var holdTimer: Timer? = nil
        private var holdSnapArmed: Bool = false

        init(parent: InfiniteCanvasView) {
            self.parent = parent
        }

        private var isPenToolActive: Bool {
            [.pen, .fountainPen, .pencil, .highlighter].contains(parent.activeTool)
        }

        private var isScribbleEligibleTool: Bool {
            [.pen, .fountainPen, .pencil].contains(parent.activeTool)
        }

        private var isVerticalCanvas: Bool {
            parent.draft.sizePreset == .verticalInfinite || parent.draft.kind == .vertical
        }

        func refreshHostsIfNeeded(in scrollView: UIScrollView, desiredInteractive: Bool, currentPowerSaving: Bool) {
            let draft = parent.draft
            let settings = parent.settings
            let objectsSig = CanvasObjectsRenderSignature(draft: draft)
            let shouldRebuildObjects =
                lastObjectsSignature != objectsSig ||
                lastObjectsInteractive != desiredInteractive ||
                lastObjectsRenderScale != settledRenderZoomScale ||
                abs(lastObjectsCanvasZoom - liveCanvasZoomScale) > 0.08 ||
                lastObjectsFontRaw != settings.handwritingFont.rawValue ||
                lastObjectsRounded != settings.mediaRoundedCorners ||
                lastObjectsAutoAlignSnap != settings.autoAlignSnap ||
                lastObjectsShowAlignmentGuides != settings.showAlignmentGuides ||
                lastObjectsMindMapConnector != settings.mindMapConnectorStyle ||
                lastObjectsMindMapDensity != settings.mindMapDensity ||
                lastObjectsMindMapShowConnectors != settings.mindMapShowConnectors ||
                lastObjectsMindMapNewNodeStyle != settings.mindMapNewNodeStyle ||
                lastObjectsPerformanceProfile != settings.performanceProfile ||
                lastObjectsPowerSaving != currentPowerSaving
            if shouldRebuildObjects {
                lastObjectsSignature = objectsSig
                lastObjectsInteractive = desiredInteractive
                lastObjectsRenderScale = settledRenderZoomScale
                lastObjectsCanvasZoom = liveCanvasZoomScale
                lastObjectsFontRaw = settings.handwritingFont.rawValue
                lastObjectsRounded = settings.mediaRoundedCorners
                lastObjectsAutoAlignSnap = settings.autoAlignSnap
                lastObjectsShowAlignmentGuides = settings.showAlignmentGuides
                lastObjectsMindMapConnector = settings.mindMapConnectorStyle
                lastObjectsMindMapDensity = settings.mindMapDensity
                lastObjectsMindMapShowConnectors = settings.mindMapShowConnectors
                lastObjectsMindMapNewNodeStyle = settings.mindMapNewNodeStyle
                lastObjectsPerformanceProfile = settings.performanceProfile
                lastObjectsPowerSaving = currentPowerSaving
                updateVisibleCullingRect(from: scrollView, forceRefreshHosts: false)
                objectsHost?.rootView = makeObjectsLayerView(renderZoomScale: settledRenderZoomScale)
            }

            let tapeSig = CanvasTapeRenderSignature(draft: draft)
            let shouldRebuildTape =
                lastTapeSignature != tapeSig ||
                lastTapeInteractive != desiredInteractive ||
                lastTapeRenderScale != settledRenderZoomScale ||
                abs(lastTapeCanvasZoom - liveCanvasZoomScale) > 0.08 ||
                lastTapeAutoAlignSnap != settings.autoAlignSnap ||
                lastTapePowerSaving != currentPowerSaving
            if shouldRebuildTape {
                let hadTapeItems = !(lastTapeSignature?.tapeItems.isEmpty ?? true)
                lastTapeSignature = tapeSig
                lastTapeInteractive = desiredInteractive
                lastTapeRenderScale = settledRenderZoomScale
                lastTapeCanvasZoom = liveCanvasZoomScale
                lastTapeAutoAlignSnap = settings.autoAlignSnap
                lastTapePowerSaving = currentPowerSaving
                if !draft.tapeItems.isEmpty || hadTapeItems {
                    tapeHost?.rootView = makeTapeOverlayLayerView(renderZoomScale: settledRenderZoomScale)
                }
            }
        }

        func flushDeferredHostRefreshIfNeeded() {
            guard needsDeferredHostRefresh, !isActivelyDrawing, let sv = scrollView else { return }
            let pk = pkCanvas
            let isLive = sv.isZooming || sv.isDragging || sv.isDecelerating || (pk?.isZooming ?? false) || (pk?.isDragging ?? false) || (pk?.isDecelerating ?? false)
            guard !isLive else { return }
            needsDeferredHostRefresh = false
            refreshHostsIfNeeded(
                in: sv,
                desiredInteractive: parent.activeTool == .select,
                currentPowerSaving: DiagnosticsService.shared.isPowerSavingActive
            )
        }

        func updateVisibleCullingRect(from sv: UIScrollView, forceRefreshHosts: Bool) {
            guard sv.bounds.width > 80, sv.bounds.height > 80 else { return }
            let scale = max(0.05, sv.zoomScale)
            let rawViewport = CGRect(
                x: sv.contentOffset.x / scale,
                y: sv.contentOffset.y / scale,
                width: sv.bounds.width / scale,
                height: sv.bounds.height / scale
            )
            // Keep generous 1.45x buffer around the viewport so fast panning stays 100% seamless with zero pop-in
            let marginX = max(420, rawViewport.width * 1.1)
            let marginY = max(420, rawViewport.height * 1.1)
            let buffered = rawViewport.insetBy(dx: -marginX, dy: -marginY)

            let movedSignificantly: Bool = {
                if lastCullingAnchorViewport.isNull || visibleCullingRect == nil { return true }
                let dx = abs(rawViewport.midX - lastCullingAnchorViewport.midX)
                let dy = abs(rawViewport.midY - lastCullingAnchorViewport.midY)
                let dw = abs(rawViewport.width - lastCullingAnchorViewport.width)
                let dh = abs(rawViewport.height - lastCullingAnchorViewport.height)
                return dx > max(260, rawViewport.width * 0.45)
                    || dy > max(260, rawViewport.height * 0.45)
                    || dw > rawViewport.width * 0.35
                    || dh > rawViewport.height * 0.35
            }()
            guard movedSignificantly else { return }
            lastCullingAnchorViewport = rawViewport
            visibleCullingRect = buffered

            if forceRefreshHosts && !isActivelyDrawing {
                let totalObjects = parent.draft.imageItems.count + parent.draft.textItems.count
                    + parent.draft.fileCardItems.count + parent.draft.webCardItems.count
                    + parent.draft.mindMaps.count + parent.draft.shapeItems.count
                    + parent.draft.tableItems.count + parent.draft.formulaItems.count
                    + parent.draft.stickerItems.count
                if totalObjects > 12 {
                    objectsHost?.rootView = makeObjectsLayerView(renderZoomScale: settledRenderZoomScale)
                }
                if parent.draft.tapeItems.count > 12 {
                    tapeHost?.rootView = makeTapeOverlayLayerView(renderZoomScale: settledRenderZoomScale)
                }
            }
        }

        func makeObjectsLayerView(renderZoomScale: CGFloat) -> CanvasObjectsLayerView {
            CanvasObjectsLayerView(
                draft: parent.draft,
                settings: parent.settings,
                isInteractive: parent.activeTool == .select,
                renderZoomScale: renderZoomScale,
                canvasZoomScale: liveCanvasZoomScale,
                visibleCanvasRect: visibleCullingRect,
                hitTestRegistry: hitTestRegistry,
                loadImage: parent.loadImage,
                resolveFileURL: parent.resolveFileURL,
                onRasterizeFileCard: parent.onRasterizeFileCard,
                onUpdateDraft: parent.onUpdateDraft,
                onAskAIWithText: parent.onAskAIWithText,
                onAskAIWithImage: parent.onAskAIWithImage,
                onPreviewImage: parent.onPreviewImage,
                onConvertImageToMindMap: parent.onConvertImageToMindMap,
                onShowToast: parent.onHandwritingFeedback,
                onMutateDraft: parent.onMutateDraft,
                cachedImage: parent.cachedImage,
                loadImageAsync: parent.loadImageAsync,
                onCleanupMediaFile: parent.onCleanupMediaFile,
                onCleanupFileCard: parent.onCleanupFileCard
            )
        }

        func makeTapeOverlayLayerView(renderZoomScale: CGFloat) -> CanvasTapeOverlayLayerView {
            CanvasTapeOverlayLayerView(
                draft: parent.draft,
                autoAlignSnap: parent.settings.autoAlignSnap,
                isSelectMode: parent.activeTool == .select,
                renderZoomScale: renderZoomScale,
                canvasZoomScale: liveCanvasZoomScale,
                visibleCanvasRect: visibleCullingRect,
                onUpdateDraft: parent.onUpdateDraft,
                onShowToast: parent.onHandwritingFeedback,
                hitTestRegistry: hitTestRegistry,
                onMutateDraft: parent.onMutateDraft
            )
        }

        func shouldCaptureTopTapeHit(atCanvasPoint pt: CGPoint, isPencil: Bool) -> Bool {
            let tapes = parent.draft.tapeItems
            guard !tapes.isEmpty else { return false }
            let isSelect = (parent.activeTool == .select)
            if !isSelect {
                // Never steal active stylus/eraser/free-hand strokes over occlusion tape
                if parent.activeTool == .eraser || parent.activeTool == .laser || parent.activeTool == .lasso {
                    return false
                }
                if isPencil {
                    return false
                }
                if parent.stylusMode != .applePencilOnly {
                    return false
                }
            }
            let scale = max(0.2, scrollView?.zoomScale ?? 1.0)
            let basePad: CGFloat = isSelect ? max(20, 26 / scale) : 4
            let selectedPad: CGFloat = max(38, 48 / scale)
            let selectedTopPad: CGFloat = max(92, 118 / scale)
            for tape in tapes {
                let isSelectedTape = isSelect && (hitTestRegistry.activeSelectedId == tape.id)
                let pad = isSelectedTape ? selectedPad : basePad
                let topPad = isSelectedTape ? selectedTopPad : basePad
                let expanded = CGRect(
                    x: CGFloat(tape.x) - pad,
                    y: CGFloat(tape.y) - topPad,
                    width: CGFloat(tape.width) + pad * 2,
                    height: CGFloat(tape.height) + topPad + pad
                )
                if expanded.contains(pt) {
                    return true
                }
            }
            return false
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === canvasLongPressGesture {
                if gestureRecognizer.numberOfTouches > 1 { return false }
                if isActivelyDrawing && strokeTravelDistance > 16 { return false }
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === canvasLongPressGesture {
                return true
            }
            if gestureRecognizer === twoFingerTapGesture {
                // Allow 2-finger pan/pinch to begin with ZERO delay; tap only triggers if fingers lift without moving
                if otherGestureRecognizer is UIPanGestureRecognizer || otherGestureRecognizer is UIPinchGestureRecognizer {
                    return true
                }
            }
            return false
        }

        @objc func handlePencilHover(_ gesture: UIHoverGestureRecognizer) {
            guard let host = hostView, let sv = scrollView else { return }
            let isDrawingMode = (parent.activeTool != .select && parent.activeTool != .laser && parent.activeTool != .lasso)
            guard isDrawingMode && !parent.isCanvasLocked else {
                host.hoverCursorLayer.isHidden = true
                return
            }
            switch gesture.state {
            case .began, .changed:
                let pt = gesture.location(in: host)
                let scale = max(0.2, sv.zoomScale)
                let rawDiameter: CGFloat = (parent.activeTool == .eraser)
                    ? max(14, parent.eraserWidth * scale)
                    : max(7, min(38, parent.strokeWidth * scale * 1.45))
                let diameterChanged = abs(rawDiameter - lastHoverDiameter) > 0.25
                let styleChanged = (lastHoverTool != parent.activeTool) || (lastHoverColor != parent.strokeColor)

                CATransaction.begin()
                CATransaction.setDisableActions(true)
                if host.hoverCursorLayer.isHidden {
                    host.hoverCursorLayer.isHidden = false
                }
                host.hoverCursorLayer.position = pt
                if diameterChanged {
                    lastHoverDiameter = rawDiameter
                    let r = rawDiameter * 0.5
                    host.hoverCursorLayer.path = UIBezierPath(ovalIn: CGRect(x: -r, y: -r, width: rawDiameter, height: rawDiameter)).cgPath
                }
                if styleChanged {
                    lastHoverTool = parent.activeTool
                    lastHoverColor = parent.strokeColor
                    if parent.activeTool == .eraser {
                        host.hoverCursorLayer.strokeColor = UIColor.systemPink.withAlphaComponent(0.85).cgColor
                        host.hoverCursorLayer.fillColor = UIColor.systemPink.withAlphaComponent(0.10).cgColor
                        host.hoverCursorLayer.lineDashPattern = [4, 3]
                    } else {
                        host.hoverCursorLayer.strokeColor = parent.strokeColor.withAlphaComponent(0.72).cgColor
                        host.hoverCursorLayer.fillColor = parent.strokeColor.withAlphaComponent(0.12).cgColor
                        host.hoverCursorLayer.lineDashPattern = nil
                    }
                }
                CATransaction.commit()
            default:
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                host.hoverCursorLayer.isHidden = true
                CATransaction.commit()
            }
        }

        // MARK: - Smart Single-Finger Pan Arbitration (Prevents UIScrollView From Stealing Object/Handle Drags!)

        func shouldBlockSingleFingerPan(atScrollPoint scrollLocalPt: CGPoint) -> Bool {
            guard parent.activeTool == .select, let sv = scrollView, let container = containerView else {
                return false
            }
            let canvasPt = sv.convert(scrollLocalPt, to: container)
            return hitTestsAnyInteractiveObject(atCanvasPoint: canvasPt, zoomScale: max(0.05, sv.zoomScale))
        }

        func hitTestsAnyInteractiveObject(atCanvasPoint pt: CGPoint, zoomScale: CGFloat) -> Bool {
            let handlePad: CGFloat = max(36, 44 / zoomScale)
            let toolbarTopPad: CGFloat = max(96, 128 / zoomScale)
            let d = parent.draft

            // 1. Check dynamically measured rects (Mind Maps & selected floating toolbars)
            for (id, rect) in hitTestRegistry.measuredRects {
                let extra = (id == hitTestRegistry.activeSelectedId) ? max(52, 68 / zoomScale) : handlePad
                if rect.insetBy(dx: -extra, dy: -extra).contains(pt) {
                    return true
                }
            }

            // 2. Check all known canvas items with generous handle + floating toolbar padding
            for img in d.imageItems {
                let isSel = (hitTestRegistry.activeSelectedId == img.id)
                let rad = img.rotationDegrees * .pi / 180.0
                let c = abs(cos(rad))
                let s = abs(sin(rad))
                let rotW = img.width * c + img.height * s
                let rotH = img.width * s + img.height * c
                let cx = img.x + img.width * 0.5
                let cy = img.y + img.height * 0.5
                let base = CGRect(x: cx - rotW * 0.5, y: cy - rotH * 0.5, width: rotW, height: rotH)
                let sidePad = isSel ? (handlePad + 56 / zoomScale) : handlePad
                let topPad = isSel ? max(toolbarTopPad, sidePad) : handlePad
                let bottomPad = isSel ? sidePad : handlePad
                let expanded = CGRect(
                    x: base.minX - sidePad,
                    y: base.minY - topPad,
                    width: base.width + sidePad * 2,
                    height: base.height + topPad + bottomPad
                )
                if expanded.contains(pt) { return true }
            }

            for txt in d.textItems {
                let isSel = (hitTestRegistry.activeSelectedId == txt.id)
                let h = max(txt.height ?? (txt.isSticky ? 120 : 64), 64)
                let rad = txt.rotationDegrees * .pi / 180.0
                let c = abs(cos(rad))
                let s = abs(sin(rad))
                let rotW = txt.width * c + h * s
                let rotH = txt.width * s + h * c
                let cx = txt.x + txt.width * 0.5
                let cy = txt.y + h * 0.5
                let base = CGRect(x: cx - rotW * 0.5, y: cy - rotH * 0.5, width: rotW, height: rotH)
                let expanded = CGRect(
                    x: base.minX - handlePad,
                    y: base.minY - (isSel ? toolbarTopPad : handlePad),
                    width: base.width + handlePad * 2,
                    height: base.height + handlePad + (isSel ? toolbarTopPad : handlePad)
                )
                if expanded.contains(pt) { return true }
            }

            for map in d.mindMaps {
                let scale = CGFloat(map.scale)
                let estW = max(480, 560 * scale)
                let estH = max(320, 380 * scale)
                let rect = CGRect(
                    x: CGFloat(map.x) - 180 * scale,
                    y: CGFloat(map.y) - 100 * scale,
                    width: estW + 240 * scale,
                    height: estH + 220 * scale
                )
                if rect.contains(pt) { return true }
            }

            for card in d.fileCardItems {
                let isSel = (hitTestRegistry.activeSelectedId == card.id)
                let topPad = isSel ? toolbarTopPad : handlePad
                let expanded = CGRect(
                    x: CGFloat(card.x) - handlePad,
                    y: CGFloat(card.y) - topPad,
                    width: CGFloat(card.width) + handlePad * 2,
                    height: CGFloat(card.height) + topPad + handlePad
                )
                if expanded.contains(pt) {
                    return true
                }
            }

            for shape in d.shapeItems {
                let isSel = (hitTestRegistry.activeSelectedId == shape.id)
                let rad = shape.rotationDegrees * .pi / 180.0
                let c = abs(cos(rad))
                let s = abs(sin(rad))
                let rotW = shape.width * c + shape.height * s
                let rotH = shape.width * s + shape.height * c
                let cx = shape.x + shape.width * 0.5
                let cy = shape.y + shape.height * 0.5
                let base = CGRect(x: cx - rotW * 0.5, y: cy - rotH * 0.5, width: rotW, height: rotH)
                let expanded = CGRect(
                    x: base.minX - handlePad,
                    y: base.minY - (isSel ? toolbarTopPad : handlePad),
                    width: base.width + handlePad * 2,
                    height: base.height + handlePad + (isSel ? toolbarTopPad : handlePad)
                )
                if expanded.contains(pt) {
                    return true
                }
            }

            for table in d.tableItems {
                let isSel = (hitTestRegistry.activeSelectedId == table.id)
                let cols = max(1, table.rows.first?.count ?? 3)
                let rows = max(1, table.rows.count)
                let rowH = table.rowHeight ?? 44.0
                let w = CGFloat(Double(cols) * table.columnWidth)
                let h = CGFloat(Double(rows) * rowH + 34.0)
                let expanded = CGRect(
                    x: CGFloat(table.x) - handlePad,
                    y: CGFloat(table.y) - (isSel ? toolbarTopPad : handlePad),
                    width: w + handlePad * 2,
                    height: h + handlePad + (isSel ? toolbarTopPad : handlePad)
                )
                if expanded.contains(pt) {
                    return true
                }
            }

            for tape in d.tapeItems {
                let isSel = (hitTestRegistry.activeSelectedId == tape.id)
                let topPad = isSel ? toolbarTopPad : handlePad
                if CGRect(x: CGFloat(tape.x) - handlePad, y: CGFloat(tape.y) - topPad, width: CGFloat(tape.width) + handlePad * 2, height: CGFloat(tape.height) + topPad + handlePad).contains(pt) {
                    return true
                }
            }

            for sticker in d.stickerItems {
                let isSel = (hitTestRegistry.activeSelectedId == sticker.id)
                let topPad = isSel ? toolbarTopPad : handlePad
                let s = max(90.0, 96.0 * sticker.scale)
                if CGRect(x: CGFloat(sticker.x - s * 0.65) - handlePad, y: CGFloat(sticker.y - s * 0.65) - topPad, width: CGFloat(s * 1.3) + handlePad * 2, height: CGFloat(s * 1.3) + topPad + handlePad).contains(pt) {
                    return true
                }
            }

            for web in d.webCardItems {
                let isSel = (hitTestRegistry.activeSelectedId == web.id)
                let topPad = isSel ? toolbarTopPad : handlePad
                if CGRect(x: CGFloat(web.x) - handlePad, y: CGFloat(web.y) - topPad, width: CGFloat(web.width) + handlePad * 2, height: CGFloat(web.height) + topPad + handlePad).contains(pt) {
                    return true
                }
            }

            for formula in d.formulaItems {
                let isSel = (hitTestRegistry.activeSelectedId == formula.id)
                let baseW = CGFloat(formula.width ?? 340.0)
                let baseH = CGFloat(formula.height ?? 116.0)
                let fw = isSel ? max(baseW, 380.0) : baseW
                let fh = isSel ? max(baseH, 232.0) : baseH
                let topPad = isSel ? toolbarTopPad : handlePad
                let expanded = CGRect(
                    x: CGFloat(formula.x) - fw * 0.5 - handlePad,
                    y: CGFloat(formula.y) - fh * 0.5 - topPad,
                    width: fw + handlePad * 2,
                    height: fh + topPad + handlePad
                )
                if expanded.contains(pt) {
                    return true
                }
            }

            return false
        }

        // MARK: - High-DPI Sharpness Refresh on Zoom End (Safe SwiftUI displayScale Update — NEVER Wipes CALayer.contents!)

        func refreshObjectsLayerSharpness(zoomScale: CGFloat) {
            let clampedLive = max(0.05, zoomScale)
            let maxQuantized: CGFloat
            if parent.settings.performanceProfile == .eco || DiagnosticsService.isPowerSavingActiveSnapshot {
                maxQuantized = 2.0
            } else if parent.settings.performanceProfile == .balanced {
                maxQuantized = 2.5
            } else {
                maxQuantized = 3.0
            }
            let quantized = max(1.0, min(maxQuantized, (zoomScale * 2.0).rounded() / 2.0))
            let needsRenderScaleUpdate = abs(quantized - settledRenderZoomScale) >= 0.01
            let needsHandleScaleUpdate = abs(clampedLive - lastObjectsCanvasZoom) > 0.05
            liveCanvasZoomScale = clampedLive
            guard needsRenderScaleUpdate || needsHandleScaleUpdate else {
                return
            }
            settledRenderZoomScale = quantized
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isActivelyDrawing else { return }
                self.lastObjectsRenderScale = quantized
                self.lastObjectsCanvasZoom = clampedLive
                self.objectsHost?.rootView = self.makeObjectsLayerView(renderZoomScale: quantized)
                if !self.parent.draft.tapeItems.isEmpty {
                    self.lastTapeRenderScale = quantized
                    self.lastTapeCanvasZoom = clampedLive
                    self.tapeHost?.rootView = self.makeTapeOverlayLayerView(renderZoomScale: quantized)
                }
            }
        }

        // MARK: - Dual Scroll Synchronization (ScrollView <-> PKCanvasView <-> Top Tape Overlay, Zero Frame Lag!)

        func syncTapeOverlayFromScrollView() {
            guard let sv = scrollView, let stage = hostView?.tapeOverlay.stageView else { return }
            stage.layer.position = CGPoint(x: -sv.contentOffset.x, y: -sv.contentOffset.y)
            stage.layer.transform = CATransform3DMakeScale(sv.zoomScale, sv.zoomScale, 1.0)
        }

        func syncPKCanvasFromScrollView() {
            guard let sv = scrollView, let pk = pkCanvas else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if abs(pk.zoomScale - sv.zoomScale) > 0.0005 {
                pk.zoomScale = sv.zoomScale
            }
            if pk.contentInset != sv.contentInset {
                pk.contentInset = sv.contentInset
            }
            if pk.contentOffset != sv.contentOffset {
                pk.contentOffset = sv.contentOffset
            }
            syncTapeOverlayFromScrollView()
            CATransaction.commit()
        }

        func syncScrollViewFromPKCanvas() {
            guard let sv = scrollView, let pk = pkCanvas else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let clampedScale = max(sv.minimumZoomScale, min(sv.maximumZoomScale, pk.zoomScale))
            if abs(sv.zoomScale - clampedScale) > 0.0005 {
                sv.zoomScale = clampedScale
            }
            applyCanvasInsetsIfNeeded(in: sv, keepHorizontalCentered: false)
            // Never overwrite pkCanvas.zoomScale or contentOffset while pkCanvas itself is mid-pinch!
            if !pk.isZooming && pk.contentInset != sv.contentInset {
                pk.contentInset = sv.contentInset
            }
            if sv.contentOffset != pk.contentOffset {
                sv.contentOffset = pk.contentOffset
            }
            syncTapeOverlayFromScrollView()
            CATransaction.commit()
        }

        // MARK: - Unified Initial Viewport Restoration (Fix 1: 100% Reliable Post-Layout Restore)

        func applyInitialViewportIfNeeded(in scrollView: UIScrollView) {
            guard !hasAppliedInitialViewport else { return }
            let bounds = scrollView.bounds.size
            guard bounds.width > 80 && bounds.height > 80 else { return }

            let draft = parent.draft
            let canvasSize = CGSize(width: draft.canvasWidth, height: draft.canvasHeight)

            isSyncingScroll = true
            if let savedX = draft.lastViewportCenterX,
               let savedY = draft.lastViewportCenterY,
               let savedScale = draft.lastZoomScale,
               savedX.isFinite, savedY.isFinite, savedScale.isFinite, savedScale >= 0.04 {
                let restoredScale = max(scrollView.minimumZoomScale, min(scrollView.maximumZoomScale, CGFloat(savedScale)))
                scrollView.setZoomScale(restoredScale, animated: false)
                applyCanvasInsetsIfNeeded(in: scrollView, keepHorizontalCentered: false)
                let rawX = CGFloat(savedX) * restoredScale - bounds.width * 0.5
                let rawY = CGFloat(savedY) * restoredScale - bounds.height * 0.5
                let minX = -scrollView.contentInset.left
                let minY = -scrollView.contentInset.top
                let maxX = max(minX, scrollView.contentSize.width - bounds.width + scrollView.contentInset.right)
                let maxY = max(minY, scrollView.contentSize.height - bounds.height + scrollView.contentInset.bottom)
                let clampedOffset = CGPoint(
                    x: min(max(rawX, minX), maxX),
                    y: min(max(rawY, minY), maxY)
                )
                scrollView.setContentOffset(clampedOffset, animated: false)
                syncPKCanvasFromScrollView()
            } else if draft.sizePreset.isFixedPaper {
                let fitScale = min(
                    (bounds.width - 90) / max(1, canvasSize.width),
                    (bounds.height - 140) / max(1, canvasSize.height)
                )
                let clamped = max(scrollView.minimumZoomScale, min(1.0, fitScale))
                scrollView.setZoomScale(clamped, animated: false)
                applyCanvasInsetsIfNeeded(in: scrollView, keepHorizontalCentered: true)
                let startX = (scrollView.contentSize.width <= bounds.width)
                    ? (scrollView.contentSize.width - bounds.width) * 0.5
                    : -scrollView.contentInset.left
                let startY = (scrollView.contentSize.height <= bounds.height)
                    ? (scrollView.contentSize.height - bounds.height) * 0.5
                    : -scrollView.contentInset.top
                scrollView.setContentOffset(CGPoint(x: startX, y: startY), animated: false)
                syncPKCanvasFromScrollView()
            } else if isVerticalCanvas {
                let fitWidthScale = min(1.0, (bounds.width - 112) / max(1, canvasSize.width))
                let initialScale = max(scrollView.minimumZoomScale, fitWidthScale)
                scrollView.setZoomScale(initialScale, animated: false)
                applyCanvasInsetsIfNeeded(in: scrollView, keepHorizontalCentered: true)
                let startX = (scrollView.contentSize.width <= bounds.width)
                    ? (scrollView.contentSize.width - bounds.width) * 0.5
                    : -scrollView.contentInset.left
                let startOffset = CGPoint(x: startX, y: -scrollView.contentInset.top)
                scrollView.setContentOffset(startOffset, animated: false)
                syncPKCanvasFromScrollView()
            } else {
                scrollView.setZoomScale(1.0, animated: false)
                applyCanvasInsetsIfNeeded(in: scrollView, keepHorizontalCentered: false)
                let cx = max(0, (canvasSize.width - bounds.width) * 0.5)
                let cy = max(0, (canvasSize.height - bounds.height) * 0.5)
                scrollView.setContentOffset(CGPoint(x: cx, y: cy), animated: false)
                syncPKCanvasFromScrollView()
            }
            isSyncingScroll = false

            hasAppliedInitialViewport = true
            let finalScale = scrollView.zoomScale
            liveCanvasZoomScale = max(0.05, finalScale)
            parent.controller.isViewportReady = true
            lastKnownViewportCenter = parent.controller.validViewportCenter(requireReady: true)

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.parent.controller.zoomScale = finalScale
                self.refreshObjectsLayerSharpness(zoomScale: finalScale)
                if let center = self.parent.controller.validViewportCenter(requireReady: true) {
                    self.lastKnownViewportCenter = center
                    self.parent.controller.onViewportCenterChanged?(center)
                }
            }
        }

        /// Preserves the user's focal viewport anchor smoothly across rotation or Split View / Stage Manager resizes.
        func handleBoundsSizeChange(in scrollView: UIScrollView) {
            let bounds = scrollView.bounds.size
            guard bounds.width > 80, bounds.height > 80 else { return }
            let anchor = lastKnownViewportCenter
            isSyncingScroll = true
            let newMinZoom = parent.computedMinZoom(for: scrollView)
            if abs(scrollView.minimumZoomScale - newMinZoom) > 0.0001 {
                scrollView.minimumZoomScale = newMinZoom
            }
            if let pk = pkCanvas, abs(pk.minimumZoomScale - newMinZoom) > 0.0001 {
                pk.minimumZoomScale = newMinZoom
            }
            applyCanvasInsetsIfNeeded(in: scrollView, keepHorizontalCentered: true)
            if let anchor {
                let scale = max(0.05, scrollView.zoomScale)
                let rawX = anchor.x * scale - bounds.width * 0.5
                let rawY = anchor.y * scale - bounds.height * 0.5
                let minX = -scrollView.contentInset.left
                let minY = -scrollView.contentInset.top
                let maxX = max(minX, scrollView.contentSize.width - bounds.width + scrollView.contentInset.right)
                let maxY = max(minY, scrollView.contentSize.height - bounds.height + scrollView.contentInset.bottom)
                let centerHorizontally = (isVerticalCanvas || parent.draft.sizePreset.isFixedPaper) && scrollView.contentSize.width <= bounds.width
                let centerVertically = parent.draft.sizePreset.isFixedPaper && scrollView.contentSize.height <= bounds.height
                let targetX = centerHorizontally
                    ? (scrollView.contentSize.width - bounds.width) * 0.5
                    : min(max(rawX, minX), maxX)
                let targetY = centerVertically
                    ? (scrollView.contentSize.height - bounds.height) * 0.5
                    : min(max(rawY, minY), maxY)
                scrollView.contentOffset = CGPoint(x: targetX, y: targetY)
            }
            syncPKCanvasFromScrollView()
            isSyncingScroll = false
            lastKnownViewportCenter = parent.controller.validViewportCenter(requireReady: true)
        }

        func notifyViewportStateChanged() {
            guard hasAppliedInitialViewport,
                  let state = parent.controller.validViewportState() else { return }
            let scale = max(0.05, state.zoomScale)
            let center = state.center
            lastKnownViewportCenter = center
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.parent.controller.onViewportCenterChanged?(center)
                self.parent.onViewportStateChanged(center, scale)
            }
        }

        // MARK: - Centered Paper & Vertical Canvas Insets (Task 2: True Geometric Horizontal Centering + Desk Side Margins!)

        func applyCanvasInsetsIfNeeded(in scrollView: UIScrollView, keepHorizontalCentered: Bool = false) {
            let preset = parent.draft.sizePreset
            let boundsSize = scrollView.bounds.size
            guard boundsSize.width > 50 && boundsSize.height > 50 else { return }
            let contentSize = scrollView.contentSize

            let newInset: UIEdgeInsets
            if preset.isFixedPaper {
                let insetX = max(48, (boundsSize.width - contentSize.width) * 0.5)
                let insetY = max(84, (boundsSize.height - contentSize.height) * 0.5)
                newInset = UIEdgeInsets(top: insetY, left: insetX, bottom: insetY, right: insetX)
            } else if isVerticalCanvas {
                let sideMargin: CGFloat = 56
                let insetX = max(sideMargin, (boundsSize.width - contentSize.width) * 0.5)
                let topInset: CGFloat = 92
                let bottomInset: CGFloat = 140
                newInset = UIEdgeInsets(top: topInset, left: insetX, bottom: bottomInset, right: insetX)
            } else {
                newInset = .zero
            }

            // Never mutate contentInset on whichever UIScrollView is actively mid-pinch
            if !scrollView.isZooming && scrollView.contentInset != newInset {
                scrollView.contentInset = newInset
            }
            if let pk = pkCanvas, !pk.isZooming && pk.contentInset != newInset {
                pk.contentInset = newInset
            }

            // Geometrically center horizontally when paper is narrower than viewport,
            // never fighting live pinch-to-zoom gestures mid-flight.
            let isActivelyZooming = scrollView.isZooming || (pkCanvas?.isZooming ?? false)
            if (isVerticalCanvas || preset.isFixedPaper),
               contentSize.width <= boundsSize.width,
               keepHorizontalCentered,
               !isActivelyZooming {
                let centeredX = (contentSize.width - boundsSize.width) * 0.5
                if abs(scrollView.contentOffset.x - centeredX) > 0.5 {
                    scrollView.contentOffset.x = centeredX
                    pkCanvas?.contentOffset.x = centeredX
                }
            }
        }

        private func publishThrottledZoomHUD(_ scale: CGFloat, force: Bool = false) {
            let now = CACurrentMediaTime()
            let pct = Int((scale * 100).rounded())
            if !force && (now - lastZoomPublishTime < 0.08 || pct == lastPublishedZoomPercent) {
                return
            }
            lastZoomPublishTime = now
            lastPublishedZoomPercent = pct
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.parent.controller.zoomScale = scale
                if let center = self.parent.controller.validViewportCenter(requireReady: true) {
                    self.lastKnownViewportCenter = center
                    self.parent.controller.onViewportCenterChanged?(center)
                }
            }
        }

        func handleScrollViewDidZoom(_ sv: UIScrollView) {
            guard !isSyncingScroll else { return }
            isSyncingScroll = true
            applyCanvasInsetsIfNeeded(in: sv, keepHorizontalCentered: false)
            syncPKCanvasFromScrollView()
            isSyncingScroll = false

            let scale = sv.zoomScale
            liveCanvasZoomScale = max(0.05, scale)
            publishThrottledZoomHUD(scale, force: false)
        }

        func handleScrollViewDidEndZooming(_ sv: UIScrollView, atScale scale: CGFloat) {
            isSyncingScroll = true
            applyCanvasInsetsIfNeeded(in: sv, keepHorizontalCentered: true)
            syncPKCanvasFromScrollView()
            isSyncingScroll = false
            publishThrottledZoomHUD(scale, force: true)
            updateVisibleCullingRect(from: sv, forceRefreshHosts: true)
            refreshObjectsLayerSharpness(zoomScale: scale)
            flushDeferredHostRefreshIfNeeded()
            notifyViewportStateChanged()
        }

        func handleScrollViewDidScroll(_ sv: UIScrollView) {
            guard !isSyncingScroll else { return }
            isSyncingScroll = true
            syncPKCanvasFromScrollView()
            isSyncingScroll = false
            if hasAppliedInitialViewport && !(scrollView?.isInBoundsTransition ?? false) {
                lastKnownViewportCenter = parent.controller.validViewportCenter(requireReady: true)
            }
            updateVisibleCullingRect(from: sv, forceRefreshHosts: true)
            expandInfiniteCanvasIfNeeded(in: sv, allowOriginShift: false)
        }

        func handleScrollViewDidEndDragging(_ sv: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate {
                expandInfiniteCanvasIfNeeded(in: sv, allowOriginShift: true)
                updateVisibleCullingRect(from: sv, forceRefreshHosts: true)
                flushDeferredHostRefreshIfNeeded()
                notifyViewportStateChanged()
            }
        }

        func handleScrollViewDidEndDecelerating(_ sv: UIScrollView) {
            expandInfiniteCanvasIfNeeded(in: sv, allowOriginShift: true)
            updateVisibleCullingRect(from: sv, forceRefreshHosts: true)
            flushDeferredHostRefreshIfNeeded()
            notifyViewportStateChanged()
        }

        // MARK: - PKCanvasView UIScrollViewDelegate Callbacks (Drawing Mode Native Pan/Zoom)

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            guard scrollView === pkCanvas, !isSyncingScroll else { return }
            isSyncingScroll = true
            // Strict one-way sync (PKCanvas -> ScrollView + Tape) during live pinch so PK's pinch anchor never rebounds!
            syncScrollViewFromPKCanvas()
            isSyncingScroll = false

            let scale = max(scrollView.minimumZoomScale, min(scrollView.maximumZoomScale, scrollView.zoomScale))
            liveCanvasZoomScale = max(0.05, scale)
            publishThrottledZoomHUD(scale, force: false)
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            guard scrollView === pkCanvas else { return }
            let clampedScale = max(scrollView.minimumZoomScale, min(scrollView.maximumZoomScale, scale))
            if let sv = self.scrollView {
                isSyncingScroll = true
                if abs(sv.zoomScale - clampedScale) > 0.0005 {
                    sv.zoomScale = clampedScale
                }
                applyCanvasInsetsIfNeeded(in: sv, keepHorizontalCentered: true)
                syncPKCanvasFromScrollView()
                isSyncingScroll = false
                updateVisibleCullingRect(from: sv, forceRefreshHosts: true)
            }
            publishThrottledZoomHUD(clampedScale, force: true)
            refreshObjectsLayerSharpness(zoomScale: clampedScale)
            flushDeferredHostRefreshIfNeeded()
            notifyViewportStateChanged()
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard scrollView === pkCanvas, !isSyncingScroll else { return }
            isSyncingScroll = true
            syncScrollViewFromPKCanvas()
            isSyncingScroll = false
            if hasAppliedInitialViewport && !(self.scrollView?.isInBoundsTransition ?? false) {
                lastKnownViewportCenter = parent.controller.validViewportCenter(requireReady: true)
            }
            if let sv = self.scrollView {
                updateVisibleCullingRect(from: sv, forceRefreshHosts: true)
                expandInfiniteCanvasIfNeeded(in: sv, allowOriginShift: false)
            }
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            guard scrollView === pkCanvas else { return }
            if !decelerate {
                if let sv = self.scrollView {
                    expandInfiniteCanvasIfNeeded(in: sv, allowOriginShift: true)
                    updateVisibleCullingRect(from: sv, forceRefreshHosts: true)
                }
                flushDeferredHostRefreshIfNeeded()
                notifyViewportStateChanged()
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            guard scrollView === pkCanvas else { return }
            if let sv = self.scrollView {
                expandInfiniteCanvasIfNeeded(in: sv, allowOriginShift: true)
                updateVisibleCullingRect(from: sv, forceRefreshHosts: true)
            }
            flushDeferredHostRefreshIfNeeded()
            notifyViewportStateChanged()
        }

        // MARK: - Passive Touch Tracking (Animated Eraser + Hold-to-Snap Perfect Shapes)

        func handlePassiveTouchBegan(at pt: CGPoint) {
            if parent.activeTool == .eraser && parent.eraserAnimationEnabled {
                parent.eraserAnimController.updateCursor(
                    point: pt,
                    diameter: parent.eraserWidth,
                    isDarkCanvas: parent.draft.canvasTheme.isDark
                )
                return
            }

            guard isPenToolActive && parent.settings.perfectShapeEnabled else { return }
            cancelHoldTimer()
            strokeTravelDistance = 0
            lastTouchPoint = pt
            holdAnchorPoint = pt
            holdSnapArmed = false
        }

        func handlePassiveTouchMoved(to pt: CGPoint) {
            if parent.activeTool == .eraser && parent.eraserAnimationEnabled {
                parent.eraserAnimController.updateCursor(
                    point: pt,
                    diameter: parent.eraserWidth,
                    isDarkCanvas: parent.draft.canvasTheme.isDark
                )
                return
            }

            guard isPenToolActive && parent.settings.perfectShapeEnabled else { return }
            if let prev = lastTouchPoint {
                strokeTravelDistance += hypot(pt.x - prev.x, pt.y - prev.y)
            }
            lastTouchPoint = pt

            if let anchor = holdAnchorPoint, hypot(pt.x - anchor.x, pt.y - anchor.y) > 7.5 {
                holdAnchorPoint = pt
                if holdSnapArmed {
                    holdSnapArmed = false
                    DispatchQueue.main.async { self.parent.eraserAnimController.clearHoldSnapHalo() }
                }
                scheduleHoldTimer(at: pt)
            } else if holdTimer == nil && strokeTravelDistance > 36 {
                scheduleHoldTimer(at: pt)
            }
        }

        func handlePassiveTouchEnded() {
            cancelHoldTimer()
            DispatchQueue.main.async {
                self.parent.eraserAnimController.endScrub()
                self.parent.eraserAnimController.clearHoldSnapHalo()
            }
        }

        private func scheduleHoldTimer(at point: CGPoint) {
            holdTimer?.invalidate()
            guard strokeTravelDistance >= 36 else { return }
            let timer = Timer(timeInterval: 0.40, repeats: false) { [weak self] _ in
                guard let self, self.isPenToolActive, self.parent.settings.perfectShapeEnabled, self.strokeTravelDistance >= 36 else { return }
                self.holdSnapArmed = true
                let gen = UIImpactFeedbackGenerator(style: .medium)
                gen.impactOccurred()
                let snapPt = self.lastTouchPoint ?? point
                DispatchQueue.main.async { [weak self] in
                    self?.parent.eraserAnimController.showHoldSnapHalo(at: snapPt)
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            holdTimer = timer
        }

        func cancelHoldTimer() {
            holdTimer?.invalidate()
            holdTimer = nil
        }

        // MARK: - True Auto-Expanding Infinite Canvas (Syncs Both ScrollView & PKCanvasView With Zero Jump!)

        func expandInfiniteCanvasIfNeeded(in scrollView: UIScrollView, allowOriginShift: Bool) {
            guard hasAppliedInitialViewport, !isExpandingCanvas else { return }
            let preset = parent.draft.sizePreset
            guard !preset.isFixedPaper else { return }
            guard let pkCanvas, !scrollView.isZooming, !scrollView.isZoomBouncing, !pkCanvas.isZooming, !pkCanvas.isZoomBouncing else { return }
            guard scrollView.bounds.width > 80 && scrollView.bounds.height > 80 else { return }
            guard let container = containerView else { return }

            let currentW = container.bounds.width
            let currentH = container.bounds.height
            let scale = max(0.05, scrollView.zoomScale)

            let visMinX = scrollView.contentOffset.x / scale
            let visMinY = scrollView.contentOffset.y / scale
            let visMaxX = (scrollView.contentOffset.x + scrollView.bounds.width) / scale
            let visMaxY = (scrollView.contentOffset.y + scrollView.bounds.height) / scale

            let strokeBounds = pkCanvas.drawing.bounds
            // Guard against runaway expansion when zoomed far out (scale < 0.45) where visible viewport spans the entire canvas:
            // Only let viewport proximity trigger expansion when zoomed in enough OR scroll offset is pinned at a scroll extreme!
            let minScrollX = -scrollView.contentInset.left
            let minScrollY = -scrollView.contentInset.top
            let maxScrollX = max(minScrollX, scrollView.contentSize.width - scrollView.bounds.width + scrollView.contentInset.right)
            let maxScrollY = max(minScrollY, scrollView.contentSize.height - scrollView.bounds.height + scrollView.contentInset.bottom)
            let canUseViewportTrigger = scale >= 0.45 && (scrollView.contentSize.width > scrollView.bounds.width * 1.15 || scrollView.contentSize.height > scrollView.bounds.height * 1.15)
            let edgeMargin: CGFloat = min(640, max(240, 480 / max(scale, 0.5)))
            let expandStep: CGFloat = 2380
            let maxDimension: CGFloat = 32_000

            let nearLeft = (canUseViewportTrigger && visMinX < edgeMargin && scrollView.contentOffset.x <= minScrollX + 240)
                || (!strokeBounds.isNull && strokeBounds.minX < 360)
            let nearRight = (canUseViewportTrigger && visMaxX > currentW - edgeMargin && scrollView.contentOffset.x >= maxScrollX - 240)
                || (!strokeBounds.isNull && strokeBounds.maxX > currentW - 360)
            let nearTop = (canUseViewportTrigger && visMinY < edgeMargin && scrollView.contentOffset.y <= minScrollY + 240)
                || (!strokeBounds.isNull && strokeBounds.minY < 360)
            let nearBottom = (canUseViewportTrigger && visMaxY > currentH - edgeMargin && scrollView.contentOffset.y >= maxScrollY - 240)
                || (!strokeBounds.isNull && strokeBounds.maxY > currentH - 360)

            var addLeft: CGFloat = 0
            var addRight: CGFloat = 0
            var addTop: CGFloat = 0
            var addBottom: CGFloat = 0

            if preset == .infinite {
                if allowOriginShift && nearLeft && currentW + expandStep <= maxDimension {
                    addLeft = expandStep
                }
                if nearRight && currentW + addLeft + expandStep <= maxDimension {
                    addRight = expandStep
                }
                if allowOriginShift && nearTop && currentH + expandStep <= maxDimension {
                    addTop = expandStep
                }
                if nearBottom && currentH + addTop + expandStep <= maxDimension {
                    addBottom = expandStep
                }
            } else if isVerticalCanvas {
                if nearBottom && currentH + expandStep <= maxDimension {
                    addBottom = expandStep
                }
            }

            guard addLeft > 0 || addRight > 0 || addTop > 0 || addBottom > 0 else { return }

            isExpandingCanvas = true
            isSyncingScroll = true
            defer {
                isSyncingScroll = false
                isExpandingCanvas = false
            }

            let newSize = CGSize(width: currentW + addLeft + addRight, height: currentH + addTop + addBottom)
            let oldOffset = scrollView.contentOffset
            let targetOffset = CGPoint(
                x: oldOffset.x + addLeft * scale,
                y: oldOffset.y + addTop * scale
            )

            var shiftedDrawing: PKDrawing? = nil
            if addLeft > 0 || addTop > 0 {
                let shift = CGAffineTransform(translationX: addLeft, y: addTop)
                let moved = pkCanvas.drawing.transformed(using: shift)
                isUpdatingFromModel = true
                pkCanvas.drawing = moved
                previousDrawing = moved
                // Clear pre-shift PencilKit undo frames whose unshifted coordinates would fly 2380pt off PDFs/objects on Undo!
                pkCanvas.undoManager?.removeAllActions()
                isUpdatingFromModel = false
                shiftedDrawing = moved
                hitTestRegistry.shiftMeasuredRects(dx: addLeft, dy: addTop)
                if let oldCull = visibleCullingRect {
                    visibleCullingRect = oldCull.offsetBy(dx: addLeft, dy: addTop)
                }
                if !lastCullingAnchorViewport.isNull {
                    lastCullingAnchorViewport = lastCullingAnchorViewport.offsetBy(dx: addLeft, dy: addTop)
                }
                if let prevCenter = lastKnownViewportCenter {
                    lastKnownViewportCenter = CGPoint(x: prevCenter.x + addLeft, y: prevCenter.y + addTop)
                }
                let dxVal = addLeft
                let dyVal = addTop
                DispatchQueue.main.async { [weak self] in
                    self?.parent.eraserAnimController.shiftEffects(dx: dxVal, dy: dyVal)
                }
            }

            var updatedDraft = parent.draft
            updatedDraft.canvasWidth = Double(newSize.width)
            updatedDraft.canvasHeight = Double(newSize.height)
            if addLeft > 0 || addTop > 0 {
                updatedDraft.shiftAllCanvasContent(dx: Double(addLeft), dy: Double(addTop))
            }

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            container.bounds = CGRect(origin: .zero, size: newSize)
            container.center = CGPoint(x: newSize.width * scale * 0.5, y: newSize.height * scale * 0.5)
            if parent.usesCenteredPaperStage {
                container.layer.shadowPath = UIBezierPath(roundedRect: container.bounds, cornerRadius: 6).cgPath
            }
            bgView?.frame = container.bounds
            if addLeft > 0 || addTop > 0 {
                bgView?.setNeedsDisplay()
            }
            objectsHost?.view.frame = container.bounds
            hostView?.tapeOverlay.stageView.bounds = container.bounds
            tapeHost?.view.frame = container.bounds
            // Synchronously update SwiftUI object/tape host rootViews in the same frame to prevent 1-frame flash-jump!
            if addLeft > 0 || addTop > 0 {
                parent.draft = updatedDraft
                lastObjectsSignature = CanvasObjectsRenderSignature(draft: updatedDraft)
                objectsHost?.rootView = makeObjectsLayerView(renderZoomScale: settledRenderZoomScale)
                if !updatedDraft.tapeItems.isEmpty {
                    lastTapeSignature = CanvasTapeRenderSignature(draft: updatedDraft)
                    tapeHost?.rootView = makeTapeOverlayLayerView(renderZoomScale: settledRenderZoomScale)
                }
            }
            scrollView.contentSize = CGSize(width: newSize.width * scale, height: newSize.height * scale)
            if addLeft > 0 || addTop > 0 {
                scrollView.contentOffset = targetOffset
            }

            // Atomically grow PKCanvasView's unscaled backing bounds & preserve zoom/insets/offset (zero horizontal jump on vertical canvas!)
            let updatedMinZoom = min(0.15, max(0.06, ((scrollView.bounds.width > 80 ? scrollView.bounds.width : 1024) - 80) / max(1, newSize.width)))
            scrollView.minimumZoomScale = updatedMinZoom
            pkCanvas.minimumZoomScale = updatedMinZoom
            pkCanvas.zoomScale = 1.0
            pkCanvas.contentSize = newSize
            pkCanvas.zoomScale = scale
            applyCanvasInsetsIfNeeded(in: scrollView)
            pkCanvas.contentInset = scrollView.contentInset
            pkCanvas.contentOffset = (addLeft > 0 || addTop > 0) ? targetOffset : oldOffset
            syncTapeOverlayFromScrollView()
            CATransaction.commit()

            let committedDraft = updatedDraft
            let committedDrawing = shiftedDrawing
            let shiftDelta = CGPoint(x: addLeft, y: addTop)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.parent.onCanvasExpanded(committedDraft, committedDrawing, shiftDelta)
                self.parent.controller.refreshUndoState()
                self.notifyViewportStateChanged()
            }
        }

        @objc func handleCanvasLongPress(_ gesture: UILongPressGestureRecognizer) {
            if gesture.state == .ended || gesture.state == .cancelled {
                // Extend accidental dot suppression window upon finger/pencil lift even if user held >0.8s
                if lastLongPressCanvasPoint != nil {
                    suppressAccidentalLongPressDotUntil = Date().addingTimeInterval(0.28)
                }
                return
            }
            guard gesture.state == .began, let host = hostView, let sv = scrollView, let container = containerView else { return }
            guard !parent.isCanvasLocked, parent.activeTool != .eraser, parent.activeTool != .laser, parent.activeTool != .lasso else { return }
            // If Apple Pencil actually drew a stroke (>16pt), do NOT open canvas menu (reserve for Hold-to-Snap Perfect Shape!)
            if isPenToolActive && strokeTravelDistance > 16 {
                return
            }
            let canvasPt = gesture.location(in: container)
            // Don't hijack long-presses on top of an interactive object in Select mode
            if parent.activeTool == .select && hitTestsAnyInteractiveObject(atCanvasPoint: canvasPt, zoomScale: max(0.05, sv.zoomScale)) {
                return
            }
            // Suppress any accidental tiny dot left at this exact long-press spot while held OR on lift
            suppressAccidentalLongPressDotUntil = Date().addingTimeInterval(3.0)
            lastLongPressCanvasPoint = canvasPt
            cancelHoldTimer()
            holdSnapArmed = false
            // Return raw host point; CanvasWorkspaceView converts cleanly into its safe-area GeometryReader space once
            let screenPt = gesture.location(in: host)
            let gen = UIImpactFeedbackGenerator(style: .medium)
            gen.impactOccurred()
            DispatchQueue.main.async {
                self.parent.onCanvasLongPress(screenPt, canvasPt)
            }
        }

        // MARK: - PKCanvasViewDelegate (Animated Eraser + Perfect Shape Snap + Scribble-to-Erase)

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isUpdatingFromModel else { return }
            var updated = canvasView.drawing
            let prev = previousDrawing
            let didAddStroke = updated.strokes.count > prev.strokes.count

            // 0. Remove accidental tiny dot stroke created right at the stationary long-press anchor (never eats intentional periods!)
            if didAddStroke && Date() < suppressAccidentalLongPressDotUntil,
               let lpPt = lastLongPressCanvasPoint,
               let lastStroke = updated.strokes.last,
               lastStroke.renderBounds.width < 14 && lastStroke.renderBounds.height < 14,
               hypot(lastStroke.renderBounds.midX - lpPt.x, lastStroke.renderBounds.midY - lpPt.y) < 18 {
                suppressAccidentalLongPressDotUntil = .distantPast
                lastLongPressCanvasPoint = nil
                isUpdatingFromModel = true
                canvasView.drawing = prev
                isUpdatingFromModel = false
                return
            }

            // 1 & 2. Hold-to-Snap Perfect Shape and Scribble-to-Erase (single-step atomic Undo!)
            let activeScale = max(0.05, scrollView?.zoomScale ?? 1.0)
            var didSnapShape = false
            if holdSnapArmed && didAddStroke && isPenToolActive && parent.settings.perfectShapeEnabled,
               let lastStroke = updated.strokes.last {
                holdSnapArmed = false
                if let snapped = PerfectShapeRecognizer.recognizeAndSnap(stroke: lastStroke, zoomScale: activeScale) {
                    didSnapShape = true
                    let beforeRawStroke = prev
                    var strokes = updated.strokes
                    strokes[strokes.count - 1] = snapped.stroke
                    let snappedDrawing = PKDrawing(strokes: strokes)
                    isUpdatingFromModel = true
                    canvasView.drawing = snappedDrawing
                    isUpdatingFromModel = false
                    updated = snappedDrawing
                    // Replace PencilKit's raw-stroke undo step so 1 Undo cleanly removes the snapped shape!
                    DispatchQueue.main.async { [weak self, weak canvasView] in
                        guard let self, let pk = canvasView, let um = pk.undoManager else { return }
                        if um.canUndo {
                            self.isUpdatingFromModel = true
                            um.undo()
                            pk.drawing = snappedDrawing
                            self.previousDrawing = snappedDrawing
                            self.isUpdatingFromModel = false
                        }
                        um.beginUndoGrouping()
                        um.registerUndo(withTarget: self) { coord in
                            coord.applyProgrammaticUndoDrawing(beforeRawStroke)
                        }
                        um.endUndoGrouping()
                        self.parent.controller.refreshUndoState()
                    }
                    let name = snapped.shapeName
                    DispatchQueue.main.async { [weak self] in
                        self?.parent.onHandwritingFeedback("已吸附为完美\(name)")
                    }
                }
            } else {
                holdSnapArmed = false
            }

            if !didSnapShape && didAddStroke && isScribbleEligibleTool && parent.settings.scribbleEraseMode != .off,
               let scribbleResult = ScribbleEraseService.evaluate(
                   newDrawing: updated,
                   mode: parent.settings.scribbleEraseMode,
                   zoomScale: activeScale
               ) {
                let beforeScribble = prev
                let cleanedDrawing = PKDrawing(strokes: scribbleResult.remainingStrokes)
                isUpdatingFromModel = true
                canvasView.drawing = cleanedDrawing
                isUpdatingFromModel = false
                updated = cleanedDrawing
                // Collapse raw scribble stroke undo step so 1 Undo immediately restores the erased strokes!
                DispatchQueue.main.async { [weak self, weak canvasView] in
                    guard let self, let pk = canvasView, let um = pk.undoManager else { return }
                    if um.canUndo {
                        self.isUpdatingFromModel = true
                        um.undo()
                        pk.drawing = cleanedDrawing
                        self.previousDrawing = cleanedDrawing
                        self.isUpdatingFromModel = false
                    }
                    um.beginUndoGrouping()
                    um.registerUndo(withTarget: self) { coord in
                        coord.applyProgrammaticUndoDrawing(beforeScribble)
                    }
                    um.endUndoGrouping()
                    self.parent.controller.refreshUndoState()
                }
                let gen = UIImpactFeedbackGenerator(style: .medium)
                gen.impactOccurred()
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if self.parent.eraserAnimationEnabled {
                        self.parent.eraserAnimController.animateErasedStrokes(scribbleResult.erasedStrokes)
                    }
                    self.parent.onHandwritingFeedback("涂抹已擦除")
                }
            }

            previousDrawing = updated

            // 3. Diff removed strokes when using Eraser tool (only when stroke count actually decreased!)
            if parent.activeTool == .eraser && parent.eraserAnimationEnabled && updated.strokes.count < prev.strokes.count {
                let newKeys = Set(updated.strokes.map { StrokeKey($0) })
                let removed = prev.strokes.filter { !newKeys.contains(StrokeKey($0)) }
                if !removed.isEmpty {
                    DispatchQueue.main.async { [weak self] in
                        self?.parent.eraserAnimController.animateErasedStrokes(removed)
                    }
                }
            }

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.parent.drawing = updated
                self.parent.onDrawingChanged(updated)
                self.parent.controller.refreshUndoState()
                if let sv = self.scrollView {
                    self.expandInfiniteCanvasIfNeeded(in: sv, allowOriginShift: true)
                }
                self.notifyViewportStateChanged()
            }
        }

        // MARK: - UIPencilInteractionDelegate

        func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
            guard UIPencilInteraction.preferredTapAction != .ignore else { return }
            guard !parent.controller.isNativeToolPickerVisible else { return }
            DispatchQueue.main.async { [weak self] in
                self?.parent.onPencilDoubleTap()
            }
        }

        @available(iOS 17.5, *)
        func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
            guard squeeze.phase == .ended else { return }
            guard UIPencilInteraction.preferredSqueezeAction != .ignore else { return }
            let hoverLocation: CGPoint? = {
                guard let raw = squeeze.hoverPose?.location else { return nil }
                let insets = hostView?.safeAreaInsets ?? .zero
                return CGPoint(x: raw.x - insets.left, y: raw.y - insets.top)
            }()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if let handler = self.parent.onPencilSqueezeAt {
                    handler(hoverLocation)
                } else {
                    self.parent.onPencilSqueeze()
                }
            }
        }

        private func applyProgrammaticUndoDrawing(_ targetDrawing: PKDrawing) {
            guard let pkCanvas else { return }
            let current = pkCanvas.drawing
            pkCanvas.undoManager?.registerUndo(withTarget: self) { coord in
                coord.applyProgrammaticUndoDrawing(current)
            }
            isUpdatingFromModel = true
            pkCanvas.drawing = targetDrawing
            previousDrawing = targetDrawing
            isUpdatingFromModel = false
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.parent.drawing = targetDrawing
                self.parent.onDrawingChanged(targetDrawing)
                self.parent.controller.refreshUndoState()
            }
        }

        private struct StrokeKey: Hashable {
            let x: Int
            let y: Int
            let w: Int
            let h: Int
            let count: Int
            let hasMask: Bool

            init(_ stroke: PKStroke) {
                let b = stroke.renderBounds
                self.x = Int(b.origin.x.rounded())
                self.y = Int(b.origin.y.rounded())
                self.w = Int(b.width.rounded())
                self.h = Int(b.height.rounded())
                self.count = stroke.path.count
                self.hasMask = (stroke.mask != nil)
            }
        }

        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            isActivelyDrawing = true
            LiquidGlassMotionLight.shared.setSuspendedForWriting(true)
        }

        func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
            isActivelyDrawing = false
            LiquidGlassMotionLight.shared.setSuspendedForWriting(false)
            flushDeferredHostRefreshIfNeeded()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.parent.onDidEndStroke()
            }
        }

        @objc func handleTwoFingerTap() {
            if let sv = scrollView, sv.isDragging || sv.isZooming { return }
            if let pk = pkCanvas, pk.isDragging || pk.isZooming { return }
            DispatchQueue.main.async { [weak self] in
                self?.parent.controller.undo()
            }
        }
    }
}
