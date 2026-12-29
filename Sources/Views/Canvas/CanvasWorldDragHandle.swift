import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - Native UIKit Canvas-World Drag Recognizer (Zero SwiftUI CoordinateSpace Drift)

/// Captures single-finger / Apple Pencil drags directly in the immutable, unzoomed canvas world `UIView`
/// (`containerView` inside `UIScrollView`, or `tapeOverlay.stageView`), completely bypassing SwiftUI's
/// `.coordinateSpace(name:)` which can drift or invert when attached to moving/resizing views inside
/// a zoomed `UIHostingController`.
final class ImmediateWorldDragGestureRecognizer: UIGestureRecognizer {
    var worldViewProvider: (() -> UIView?)?
    var slopThreshold: CGFloat = 2.5
    private(set) var startWorldPoint: CGPoint = .zero
    private(set) var currentWorldPoint: CGPoint = .zero

    private weak var activeTouch: UITouch?
    private weak var lockedReferenceView: UIView?
    private var startWindowPoint: CGPoint = .zero
    private var hasExceededSlop: Bool = false

    private static func isPalmContact(_ touch: UITouch) -> Bool {
        touch.type == .direct && touch.majorRadius >= 28.0
    }

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = true
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        allowedTouchTypes = [
            NSNumber(value: UITouch.TouchType.direct.rawValue),
            NSNumber(value: UITouch.TouchType.pencil.rawValue)
        ]
    }

    private func resolveReferenceView() -> UIView? {
        if let explicit = worldViewProvider?() {
            return explicit
        }
        // Fallback: climb to UIScrollView's direct zooming content container (`containerView`)
        var current = view
        while let v = current {
            if v.superview is UIScrollView {
                return v
            }
            current = v.superview
        }
        return view?.window
    }

    private func activeTouchCount(in event: UIEvent, fallback: Set<UITouch>) -> Int {
        guard let all = event.allTouches else { return fallback.count }
        return all.reduce(into: 0) { count, touch in
            if touch.phase != .ended && touch.phase != .cancelled {
                count += 1
            }
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if activeTouchCount(in: event, fallback: touches) >= 2 {
            // Yield cleanly to 2-finger pinch / pan gestures without committing dirty sizes
            if state == .began || state == .changed {
                state = .cancelled
            } else {
                state = .failed
            }
            return
        }
        if activeTouch != nil { return }
        guard let touch = touches.first, !Self.isPalmContact(touch), let ref = resolveReferenceView() else {
            state = .failed
            return
        }
        let pt = touch.location(in: ref)
        guard pt.x.isFinite, pt.y.isFinite else {
            state = .failed
            return
        }
        lockedReferenceView = ref
        activeTouch = touch
        startWorldPoint = pt
        currentWorldPoint = pt
        startWindowPoint = touch.location(in: nil)
        hasExceededSlop = false
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if activeTouchCount(in: event, fallback: touches) >= 2 {
            state = (state == .began || state == .changed) ? .cancelled : .failed
            return
        }
        guard let activeTouch, touches.contains(activeTouch),
              let ref = lockedReferenceView ?? resolveReferenceView() else { return }
        if Self.isPalmContact(activeTouch) {
            state = (state == .began || state == .changed) ? .cancelled : .failed
            return
        }
        if !hasExceededSlop {
            let winPt = activeTouch.location(in: nil)
            let dist = hypot(winPt.x - startWindowPoint.x, winPt.y - startWindowPoint.y)
            guard dist >= slopThreshold else { return }
            hasExceededSlop = true
            state = .began
        }
        let pt = activeTouch.location(in: ref)
        guard pt.x.isFinite, pt.y.isFinite else { return }
        currentWorldPoint = pt
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let activeTouch, touches.contains(activeTouch) else { return }
        if !hasExceededSlop {
            state = .failed
            return
        }
        if let ref = lockedReferenceView ?? resolveReferenceView() {
            let pt = activeTouch.location(in: ref)
            if pt.x.isFinite, pt.y.isFinite {
                currentWorldPoint = pt
            }
        }
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let activeTouch, touches.contains(activeTouch) else { return }
        state = (state == .began || state == .changed) ? .cancelled : .failed
    }

    override func reset() {
        activeTouch = nil
        lockedReferenceView = nil
        hasExceededSlop = false
        super.reset()
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool {
        if preventedGestureRecognizer is UIPinchGestureRecognizer {
            return false
        }
        if let pan = preventedGestureRecognizer as? UIPanGestureRecognizer, pan.minimumNumberOfTouches >= 2 {
            return false
        }
        return true
    }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        if preventingGestureRecognizer is UIPinchGestureRecognizer {
            return true
        }
        if let pan = preventingGestureRecognizer as? UIPanGestureRecognizer, pan.minimumNumberOfTouches >= 2 {
            return true
        }
        return false
    }
}

/// Transparent UIKit touch overlay that delivers rock-solid, unzoomed canvas-world coordinates
/// (`startWorld`, `currentWorld`) for resize and rotation handles.
struct CanvasWorldDragOverlay: UIViewRepresentable {
    var worldViewProvider: (() -> UIView?)? = nil
    var slopThreshold: CGFloat = 2.5
    var onBegan: ((_ startWorld: CGPoint) -> Void)? = nil
    var onChanged: (_ startWorld: CGPoint, _ currentWorld: CGPoint) -> Void
    var onEnded: (_ startWorld: CGPoint, _ finalWorld: CGPoint) -> Void
    var onCancelled: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .clear
        view.isOpaque = false
        view.isUserInteractionEnabled = true
        view.isMultipleTouchEnabled = true

        let recognizer = ImmediateWorldDragGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDrag(_:))
        )
        recognizer.worldViewProvider = worldViewProvider
        recognizer.slopThreshold = slopThreshold
        recognizer.delegate = context.coordinator
        view.addGestureRecognizer(recognizer)
        context.coordinator.recognizer = recognizer
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.recognizer?.worldViewProvider = worldViewProvider
        context.coordinator.recognizer?.slopThreshold = slopThreshold
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: CanvasWorldDragOverlay
        weak var recognizer: ImmediateWorldDragGestureRecognizer?

        init(parent: CanvasWorldDragOverlay) {
            self.parent = parent
        }

        @objc func handleDrag(_ gesture: ImmediateWorldDragGestureRecognizer) {
            switch gesture.state {
            case .began:
                parent.onBegan?(gesture.startWorldPoint)
            case .changed:
                parent.onChanged(gesture.startWorldPoint, gesture.currentWorldPoint)
            case .ended:
                parent.onEnded(gesture.startWorldPoint, gesture.currentWorldPoint)
            case .cancelled, .failed:
                parent.onCancelled?()
            default:
                break
            }
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            if otherGestureRecognizer is UIPinchGestureRecognizer {
                return true
            }
            if let pan = otherGestureRecognizer as? UIPanGestureRecognizer, pan.minimumNumberOfTouches >= 2 {
                return true
            }
            return false
        }
    }
}

// MARK: - Signed Resize Delta (NEVER use CGRect — CoreGraphics CGRect.width/height returns abs()!)

/// Signed resize delta `(centerShiftX, centerShiftY, widthDelta, heightDelta)`.
/// Using a dedicated struct instead of `CGRect` avoids CoreGraphics's `CGRect.width`/`height`
/// silently returning `abs(size.width)`/`abs(size.height)` (which turned shrinking into enlarging!).
struct CanvasResizeDelta: Equatable {
    var centerShiftX: CGFloat = 0
    var centerShiftY: CGFloat = 0
    var widthDelta: CGFloat = 0
    var heightDelta: CGFloat = 0

    static let zero = CanvasResizeDelta()
}

// MARK: - Monotonic Opposite-Corner Anchored Resize Math (Mathematically Impossible to Rebound)

enum CanvasResizeMath {
    /// Computes the world-space position of a corner (`signX, signY` in `{-1, +1}`) on a rotated rectangle.
    static func worldCornerPoint(
        centerX: CGFloat,
        centerY: CGFloat,
        width: CGFloat,
        height: CGFloat,
        rotationDegrees: Double = 0,
        signX: CGFloat,
        signY: CGFloat
    ) -> CGPoint {
        let lx = signX * width * 0.5
        let ly = signY * height * 0.5
        if rotationDegrees == 0 {
            return CGPoint(x: centerX + lx, y: centerY + ly)
        }
        let rad = rotationDegrees * .pi / 180.0
        let fCos = CGFloat(cos(rad))
        let fSin = CGFloat(sin(rad))
        return CGPoint(
            x: centerX + lx * fCos - ly * fSin,
            y: centerY + lx * fSin + ly * fCos
        )
    }

    /// Computes a strictly monotonic, opposite-corner anchored signed resize delta
    /// `(centerShiftX, centerShiftY, widthDelta, heightDelta)`.
    ///
    /// For `aspectLocked == true`, uses the $C^0$-continuous geometric-mean scale
    /// `sqrt(max(0, desiredW / origW) * max(0, desiredH / origH))`, which:
    /// - tracks 1:1 along the diagonal,
    /// - decreases monotonically whenever dragging inward,
    /// - smoothly clamps to `minScale` the moment either axis reaches or crosses the opposite edge (never rebounds larger!).
    static func monotonicCornerDelta(
        centerX: CGFloat,
        centerY: CGFloat,
        origWidth: CGFloat,
        origHeight: CGFloat,
        rotationDegrees: Double = 0,
        signX: CGFloat,
        signY: CGFloat,
        startWorld: CGPoint,
        currentWorld: CGPoint,
        minWidth: CGFloat,
        maxWidth: CGFloat,
        minHeight: CGFloat,
        maxHeight: CGFloat,
        aspectLocked: Bool
    ) -> CanvasResizeDelta {
        let safeW = max(1, origWidth)
        let safeH = max(1, origHeight)
        let initialCorner = worldCornerPoint(
            centerX: centerX,
            centerY: centerY,
            width: safeW,
            height: safeH,
            rotationDegrees: rotationDegrees,
            signX: signX,
            signY: signY
        )
        let anchorWorld = worldCornerPoint(
            centerX: centerX,
            centerY: centerY,
            width: safeW,
            height: safeH,
            rotationDegrees: rotationDegrees,
            signX: -signX,
            signY: -signY
        )

        let draggedCorner = CGPoint(
            x: initialCorner.x + (currentWorld.x - startWorld.x),
            y: initialCorner.y + (currentWorld.y - startWorld.y)
        )

        let worldVX = draggedCorner.x - anchorWorld.x
        let worldVY = draggedCorner.y - anchorWorld.y
        let localVX: CGFloat
        let localVY: CGFloat
        if rotationDegrees == 0 {
            localVX = worldVX
            localVY = worldVY
        } else {
            let invRad = -rotationDegrees * .pi / 180.0
            let cosR = CGFloat(cos(invRad))
            let sinR = CGFloat(sin(invRad))
            localVX = worldVX * cosR - worldVY * sinR
            localVY = worldVX * sinR + worldVY * cosR
        }

        // Signed outward extents along the card's local axes
        let desiredW = (signX == 0) ? safeW : (localVX * signX)
        let desiredH = (signY == 0) ? safeH : (localVY * signY)

        let clampedW: CGFloat
        let clampedH: CGFloat
        if aspectLocked && signX != 0 && signY != 0 {
            // Signed diagonal projection: strictly monotonic inward/outward with zero collapse when one axis crosses on wide/tall cards
            let diagSq = max(1, safeW * safeW + safeH * safeH)
            let rawScale = max(0, (desiredW * safeW + desiredH * safeH) / diagSq)
            let rawMinScale = max(minWidth / safeW, minHeight / safeH)
            let rawMaxScale = min(maxWidth / safeW, maxHeight / safeH)
            let maxScale = max(0.05, rawMaxScale)
            let minScale = min(rawMinScale, maxScale)
            let safeScale = min(maxScale, max(minScale, rawScale))
            clampedW = safeW * safeScale
            clampedH = safeH * safeScale
        } else {
            clampedW = (signX == 0) ? safeW : max(minWidth, min(maxWidth, desiredW))
            clampedH = (signY == 0) ? safeH : max(minHeight, min(maxHeight, desiredH))
        }

        let actualDW = (signX == 0) ? 0 : (clampedW - safeW)
        let actualDH = (signY == 0) ? 0 : (clampedH - safeH)

        let localShiftX = actualDW * 0.5 * signX
        let localShiftY = actualDH * 0.5 * signY
        let worldShiftX: CGFloat
        let worldShiftY: CGFloat
        if rotationDegrees == 0 {
            worldShiftX = localShiftX
            worldShiftY = localShiftY
        } else {
            let fwdRad = rotationDegrees * .pi / 180.0
            let fCos = CGFloat(cos(fwdRad))
            let fSin = CGFloat(sin(fwdRad))
            worldShiftX = localShiftX * fCos - localShiftY * fSin
            worldShiftY = localShiftX * fSin + localShiftY * fCos
        }

        return CanvasResizeDelta(
            centerShiftX: worldShiftX,
            centerShiftY: worldShiftY,
            widthDelta: actualDW,
            heightDelta: actualDH
        )
    }

    /// Monotonic uniform scale factor for centered objects (stickers, mind maps) based on
    /// signed outward displacement from the center along the dragged corner's quadrant.
    static func monotonicUniformScale(
        baseScale: CGFloat,
        baseHalfWidth: CGFloat,
        baseHalfHeight: CGFloat,
        rotationDegrees: Double = 0,
        signX: CGFloat,
        signY: CGFloat,
        startWorld: CGPoint,
        currentWorld: CGPoint,
        minScale: CGFloat,
        maxScale: CGFloat
    ) -> CGFloat {
        let halfW = max(20, baseHalfWidth)
        let halfH = max(20, baseHalfHeight)
        let worldDX = currentWorld.x - startWorld.x
        let worldDY = currentWorld.y - startWorld.y
        let localDX: CGFloat
        let localDY: CGFloat
        if rotationDegrees == 0 {
            localDX = worldDX
            localDY = worldDY
        } else {
            let invRad = -rotationDegrees * .pi / 180.0
            let cosR = CGFloat(cos(invRad))
            let sinR = CGFloat(sin(invRad))
            localDX = worldDX * cosR - worldDY * sinR
            localDY = worldDX * sinR + worldDY * cosR
        }
        let desiredHalfW = halfW + localDX * signX
        let desiredHalfH = halfH + localDY * signY
        let diagSq = max(1, halfW * halfW + halfH * halfH)
        let multiplier = max(0, (desiredHalfW * halfW + desiredHalfH * halfH) / diagSq)
        return min(maxScale, max(minScale, baseScale * multiplier))
    }
}
