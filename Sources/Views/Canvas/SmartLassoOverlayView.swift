import SwiftUI
import PencilKit

/// Custom Interactive Smart Freeform Lasso Overlay (智能手写与区域截图套索 + 液态玻璃浮动菜单).
/// Supports freeform circling of handwriting strokes OR any canvas PDF/image/text region:
/// - Sends crisp composite region screenshots directly to AI (no error-prone OCR distortion!)
/// - Supports live drag-to-move, monotonic scale, instant recolor, handwriting-to-text, duplicate, rasterize-to-image, and dissolve delete.
struct SmartLassoOverlayView: View {
    let drawing: PKDrawing
    @ObservedObject var canvasController: InfiniteCanvasController
    let isDarkCanvas: Bool
    var draftId: UUID? = nil

    let onMoveStrokes: (Set<Int>, CGSize) -> Void
    let onScaleStrokes: (Set<Int>, CGFloat, CGPoint) -> Void
    let onRecolorStrokes: (Set<Int>, String) -> Void
    let onConvertToText: (PKDrawing, CGRect, Set<Int>) -> Void
    let onAskAI: (PKDrawing, CGRect) -> Void
    let onDuplicateStrokes: (Set<Int>) -> Void
    let onRasterizeToImage: (PKDrawing, CGRect) -> Void
    var onCopySnapshot: ((PKDrawing, CGRect) -> Void)? = nil
    let onDeleteStrokes: (Set<Int>) -> Void

    @State private var lassoScreenPoints: [CGPoint] = []
    @State private var selectedIndices: Set<Int> = []
    @State private var selectionHadStrokes: Bool = false
    /// Canvas bounding box of the user's drawn lasso polygon so PDF/image/text regions can ALSO be lassoed and sent to AI as images!
    @State private var regionSelectionCanvasBounds: CGRect? = nil
    @State private var showColorRow: Bool = false

    // Live drag / scale deltas in screen space
    @State private var moveDeltaScreen: CGSize = .zero
    @State private var scaleFactor: CGFloat = 1.0
    @State private var isDraggingSelection = false
    @State private var isScalingSelection = false
    @GestureState private var isLassoDragActive: Bool = false
    @GestureState private var isMoveGestureActive: Bool = false
    @GestureState private var isScaleGestureActive: Bool = false

    private let quickRecolorPalette = [
        "#1C1C1E", "#007AFF", "#FF3B30", "#34C759", "#FF9500", "#AF52DE", "#5AC8FA", "#FFFFFF"
    ]

    private var strokeSelectionCanvasBounds: CGRect? {
        let strokes = drawing.strokes
        var unionRect: CGRect? = nil
        for idx in selectedIndices where idx < strokes.count {
            let b = strokes[idx].renderBounds
            unionRect = unionRect.map { $0.union(b) } ?? b
        }
        return unionRect?.insetBy(dx: -10, dy: -10)
    }

    /// Active selection bounds in canvas coordinates (either selected strokes or a pure canvas region lasso).
    private var activeSelectionCanvasBounds: CGRect? {
        strokeSelectionCanvasBounds ?? regionSelectionCanvasBounds
    }

    /// Bounds used when screenshotting the lassoed area for AI (unions strokes and user's drawn loop so underlying PDF/problem statement is never clipped!).
    private var captureBoundsForAI: CGRect? {
        switch (strokeSelectionCanvasBounds, regionSelectionCanvasBounds) {
        case (let s?, let r?):
            return s.union(r)
        case (let s?, nil):
            return s
        case (nil, let r?):
            return r
        case (nil, nil):
            return nil
        }
    }

    private var hasAnySelection: Bool {
        !selectedIndices.isEmpty || regionSelectionCanvasBounds != nil
    }

    private var isRegionOnlySelection: Bool {
        selectedIndices.isEmpty && regionSelectionCanvasBounds != nil
    }

    var body: some View {
        GeometryReader { geo in
            let screenRect = activeSelectionCanvasBounds.map { canvasRectToScreen($0) }

            ZStack(alignment: .topLeading) {
                // Fullscreen Lasso Capture Layer
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if hasAnySelection || showColorRow {
                            withAnimation(.snappy) {
                                clearSelection()
                            }
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 3)
                            .updating($isLassoDragActive) { _, state, _ in
                                state = true
                            }
                            .onChanged { value in
                                if lassoScreenPoints.isEmpty {
                                    // Starting a new lasso clears previous selection
                                    clearSelection()
                                    lassoScreenPoints = [value.startLocation]
                                }
                                if let prev = lassoScreenPoints.last {
                                    let d = hypot(value.location.x - prev.x, value.location.y - prev.y)
                                    if d >= 3.0 && lassoScreenPoints.count < 600 {
                                        lassoScreenPoints.append(value.location)
                                    }
                                } else {
                                    lassoScreenPoints.append(value.location)
                                }
                            }
                            .onEnded { value in
                                finishLassoSelection(endPoint: value.location)
                            }
                    )

                // Active animated dashed freeform lasso loop while drawing (native ProMotion 120Hz)
                if lassoScreenPoints.count >= 2 {
                    TimelineView(.animation) { timeline in
                        let phase = CGFloat(timeline.date.timeIntervalSinceReferenceDate * 36)
                        Canvas { ctx, _ in
                            var path = Path()
                            path.move(to: lassoScreenPoints[0])
                            for pt in lassoScreenPoints.dropFirst() {
                                path.addLine(to: pt)
                            }
                            path.closeSubpath()

                            ctx.fill(path, with: .color(Color.accentColor.opacity(0.10)))
                            ctx.stroke(
                                path,
                                with: .color(Color.accentColor),
                                style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round, dash: [7, 5], dashPhase: -phase)
                            )
                        }
                        .allowsHitTesting(false)
                    }
                }

                // Live translucent stroke ghost preview while dragging strokes so movement is 100% WYSIWYG
                if isDraggingSelection && !isRegionOnlySelection && (abs(moveDeltaScreen.width) > 1 || abs(moveDeltaScreen.height) > 1) {
                    Canvas { ctx, _ in
                        let strokes = drawing.strokes
                        let zoom = max(0.05, canvasController.currentLiveZoomScale)
                        for idx in selectedIndices where idx < strokes.count {
                            let stroke = strokes[idx]
                            let path = stroke.path
                            guard path.count >= 2 else { continue }
                            var p = Path()
                            let step = max(1, path.count / 40)
                            let p0 = canvasController.canvasToScreen(path[0].location.applying(stroke.transform))
                            p.move(to: CGPoint(x: p0.x + moveDeltaScreen.width, y: p0.y + moveDeltaScreen.height))
                            var i = step
                            while i < path.count {
                                let sp = canvasController.canvasToScreen(path[i].location.applying(stroke.transform))
                                p.addLine(to: CGPoint(x: sp.x + moveDeltaScreen.width, y: sp.y + moveDeltaScreen.height))
                                i += step
                            }
                            if let last = path.last {
                                let sp = canvasController.canvasToScreen(last.location.applying(stroke.transform))
                                p.addLine(to: CGPoint(x: sp.x + moveDeltaScreen.width, y: sp.y + moveDeltaScreen.height))
                            }
                            let w = max(1.5, min(20, (path.first?.size.width ?? 3.0) * zoom))
                            ctx.stroke(
                                p,
                                with: .color(Color(uiColor: stroke.ink.color).opacity(0.65)),
                                style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round)
                            )
                        }
                    }
                    .allowsHitTesting(false)
                }

                // Selected Strokes / Region Bounding Box + Handles + Floating Liquid Glass Menu
                if hasAnySelection, let box = screenRect, box.width > 4 && box.height > 4 {
                    let displayW = box.width * scaleFactor
                    let displayH = box.height * scaleFactor
                    let centerX = box.midX + moveDeltaScreen.width
                    let centerY = box.midY + moveDeltaScreen.height

                    // Draggable glowing selection rectangle
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill((isRegionOnlySelection ? Color.indigo : Color.accentColor).opacity(isDraggingSelection ? 0.14 : 0.07))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(
                                    isRegionOnlySelection ? Color.indigo : Color.accentColor,
                                    style: StrokeStyle(lineWidth: 2.0, dash: [6, 4])
                                )
                        )
                        .frame(width: max(48, displayW), height: max(48, displayH))
                        .overlay(alignment: .bottomTrailing) {
                            if !isRegionOnlySelection {
                                // Monotonic center-anchored scale handle (never rebounds into enlargement when shrunk!)
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.white)
                                    .frame(width: 28, height: 28)
                                    .background(Color.accentColor.gradient, in: Circle())
                                    .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                                    .frame(width: 40, height: 40)
                                    .contentShape(Circle())
                                    .offset(x: 12, y: 12)
                                    .highPriorityGesture(
                                        DragGesture(minimumDistance: 2, coordinateSpace: .named("SmartLassoSpace"))
                                            .updating($isScaleGestureActive) { _, state, _ in
                                                state = true
                                            }
                                            .onChanged { val in
                                                isScalingSelection = true
                                                scaleFactor = computeMonotonicScale(box: box, value: val)
                                            }
                                            .onEnded { val in
                                                isScalingSelection = false
                                                let finalScale = computeMonotonicScale(box: box, value: val)
                                                scaleFactor = 1.0
                                                if let cb = strokeSelectionCanvasBounds, abs(finalScale - 1.0) > 0.02 {
                                                    let center = CGPoint(x: cb.midX, y: cb.midY)
                                                    if let rb = regionSelectionCanvasBounds {
                                                        let newW = rb.width * finalScale
                                                        let newH = rb.height * finalScale
                                                        let newMidX = center.x + (rb.midX - center.x) * finalScale
                                                        let newMidY = center.y + (rb.midY - center.y) * finalScale
                                                        regionSelectionCanvasBounds = CGRect(x: newMidX - newW * 0.5, y: newMidY - newH * 0.5, width: newW, height: newH)
                                                    }
                                                    onScaleStrokes(selectedIndices, finalScale, center)
                                                }
                                            }
                                    )
                            }
                        }
                        .position(x: centerX, y: centerY)
                        .transaction { txn in
                            if isDraggingSelection || isScalingSelection { txn.animation = nil }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 3, coordinateSpace: .named("SmartLassoSpace"))
                                .updating($isMoveGestureActive) { _, state, _ in
                                    state = true
                                }
                                .onChanged { val in
                                    guard !isRegionOnlySelection else { return }
                                    isDraggingSelection = true
                                    moveDeltaScreen = val.translation
                                }
                                .onEnded { val in
                                    guard !isRegionOnlySelection else { return }
                                    isDraggingSelection = false
                                    let scale = max(0.1, canvasController.currentLiveZoomScale)
                                    let canvasDelta = CGSize(
                                        width: val.translation.width / scale,
                                        height: val.translation.height / scale
                                    )
                                    moveDeltaScreen = .zero
                                    if let rb = regionSelectionCanvasBounds {
                                        regionSelectionCanvasBounds = rb.offsetBy(dx: canvasDelta.width, dy: canvasDelta.height)
                                    }
                                    onMoveStrokes(selectedIndices, canvasDelta)
                                }
                        )

                    // Floating Liquid Glass Action Bar above (or below if near top) the selection box
                    let extraHeight: CGFloat = showColorRow ? 54 : 0
                    let preferredAboveY = centerY - max(48, displayH) / 2 - 48 - extraHeight * 0.5
                    let preferredBelowY = centerY + max(48, displayH) / 2 + 54 + extraHeight * 0.5
                    let rawMenuY = preferredAboveY > 100 ? preferredAboveY : preferredBelowY
                    let menuY = min(max(100, rawMenuY), max(100, geo.size.height - 96 - extraHeight * 0.5))
                    let clampedMenuX = min(max(220, centerX), max(220, geo.size.width - 220))

                    VStack(spacing: 8) {
                        smartActionPill
                        if showColorRow && !isRegionOnlySelection {
                            recolorSwatchesPill
                                .transition(.inkMaterialize(anchor: .top))
                        }
                    }
                    .position(x: clampedMenuX, y: menuY)
                    .transition(.inkMaterialize(anchor: .center))
                }

                // Helpful subtle hint pill at bottom center when nothing is selected yet
                if !hasAnySelection && lassoScreenPoints.isEmpty {
                    VStack {
                        Spacer()
                        HStack(spacing: 8) {
                            Image(systemName: "lasso")
                                .foregroundStyle(Color.accentColor)
                            Text("圈选手写笔迹或 PDF / 图片题目区域，直接以高清截图发给 AI")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .liquidGlassPill(interactive: false)
                        .padding(.bottom, 76)
                    }
                    .frame(maxWidth: .infinity)
                    .allowsHitTesting(false)
                }
            }
            .coordinateSpace(name: "SmartLassoSpace")
        }
        .ignoresSafeArea()
        .onChange(of: draftId) { _, _ in
            clearSelection()
            lassoScreenPoints.removeAll()
        }
        .onChange(of: drawing.strokes.count) { _, newCount in
            selectedIndices = selectedIndices.filter { $0 < newCount }
            // If this selection originally targeted strokes and external Undo/Delete cleared them all, dismiss ghost box!
            if selectedIndices.isEmpty && selectionHadStrokes {
                regionSelectionCanvasBounds = nil
                selectionHadStrokes = false
            }
        }
        .onChange(of: isLassoDragActive) { _, active in
            if !active && !lassoScreenPoints.isEmpty {
                // Defer clearing by one runloop tick so `.onEnded` always receives `lassoScreenPoints` first
                DispatchQueue.main.async {
                    if !isLassoDragActive && !lassoScreenPoints.isEmpty {
                        lassoScreenPoints.removeAll()
                    }
                }
            }
        }
        .onChange(of: isMoveGestureActive) { _, active in
            if !active && (isDraggingSelection || moveDeltaScreen != .zero) {
                isDraggingSelection = false
                moveDeltaScreen = .zero
            }
        }
        .onChange(of: isScaleGestureActive) { _, active in
            if !active && (isScalingSelection || scaleFactor != 1.0) {
                isScalingSelection = false
                scaleFactor = 1.0
            }
        }
        .onDisappear {
            isDraggingSelection = false
            isScalingSelection = false
            moveDeltaScreen = .zero
            scaleFactor = 1.0
        }
    }

    private func clearSelection() {
        selectedIndices.removeAll()
        regionSelectionCanvasBounds = nil
        showColorRow = false
    }

    private func computeMonotonicScale(box: CGRect, value: DragGesture.Value) -> CGFloat {
        // Compute vector from box center using actual handle start position so first frame is guaranteed 1.0x even on tiny boxes!
        let startVX = max(12, value.startLocation.x - box.midX)
        let startVY = max(12, value.startLocation.y - box.midY)
        let startDiag = max(18, hypot(startVX, startVY))
        let ux = startVX / startDiag
        let uy = startVY / startDiag
        let curVX = value.location.x - box.midX
        let curVY = value.location.y - box.midY
        // Signed projection along center -> initial handle direction (never rebounds positive past center!)
        let proj = curVX * ux + curVY * uy
        return max(0.35, min(3.0, proj / startDiag))
    }

    // MARK: - Smart Liquid Glass Action Bar

    private var smartActionPill: some View {
        HStack(spacing: 4) {
            if isRegionOnlySelection {
                lassoButton(icon: "camera.viewfinder", title: "截图问 AI", tint: .indigo, active: true) {
                    guard let bounds = captureBoundsForAI else { return }
                    clearSelection()
                    onAskAI(PKDrawing(), bounds)
                }

                lassoButton(icon: "photo.badge.plus", title: "存为贴纸", tint: .purple) {
                    guard let bounds = captureBoundsForAI else { return }
                    clearSelection()
                    onRasterizeToImage(PKDrawing(), bounds)
                }

                if let onCopySnapshot {
                    lassoButton(icon: "doc.on.clipboard", title: "拷贝截图", tint: .teal) {
                        guard let bounds = captureBoundsForAI else { return }
                        clearSelection()
                        onCopySnapshot(PKDrawing(), bounds)
                    }
                }
            } else {
                lassoButton(icon: "camera.viewfinder", title: "图问 AI", tint: .indigo, active: true) {
                    guard let bounds = captureBoundsForAI else { return }
                    let sub = selectedSubDrawing() ?? PKDrawing()
                    clearSelection()
                    onAskAI(sub, bounds)
                }

                lassoButton(icon: "paintpalette.fill", title: "改色", tint: .blue, active: showColorRow) {
                    withAnimation(.snappy) { showColorRow.toggle() }
                }

                lassoButton(icon: "textformat.abc", title: "转文字", tint: .teal) {
                    guard let sub = selectedSubDrawing(), let bounds = strokeSelectionCanvasBounds else { return }
                    let indices = selectedIndices
                    clearSelection()
                    onConvertToText(sub, bounds, indices)
                }

                lassoButton(icon: "plus.square.on.square", title: "复制", tint: .orange) {
                    let indices = selectedIndices
                    clearSelection()
                    onDuplicateStrokes(indices)
                }

                lassoButton(icon: "photo.badge.plus", title: "转贴纸", tint: .purple) {
                    guard let sub = selectedSubDrawing(), let bounds = captureBoundsForAI else { return }
                    clearSelection()
                    onRasterizeToImage(sub, bounds)
                }

                if let onCopySnapshot {
                    lassoButton(icon: "doc.on.clipboard", title: "拷贝图", tint: .cyan) {
                        guard let bounds = captureBoundsForAI else { return }
                        let sub = selectedSubDrawing() ?? PKDrawing()
                        clearSelection()
                        onCopySnapshot(sub, bounds)
                    }
                }

                Divider()
                    .frame(height: 22)
                    .padding(.horizontal, 2)

                lassoButton(icon: "trash.fill", title: "删除", tint: .red) {
                    let toDelete = selectedIndices
                    clearSelection()
                    onDeleteStrokes(toDelete)
                }
            }

            Button {
                withAnimation(.snappy) {
                    clearSelection()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 34)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .liquidGlassPill(interactive: false)
    }

    private var recolorSwatchesPill: some View {
        HStack(spacing: 10) {
            ForEach(quickRecolorPalette, id: \.self) { hex in
                Button {
                    onRecolorStrokes(selectedIndices, hex)
                    withAnimation(.snappy) { showColorRow = false }
                } label: {
                    LiquidGlassInkBead(color: Color(hex: hex), size: 24, isSelected: false)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .liquidGlassPill(interactive: false)
    }

    private func lassoButton(icon: String, title: String, tint: Color, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(active ? tint.opacity(0.16) : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Selection Math (Screen <-> Canvas)

    private func finishLassoSelection(endPoint: CGPoint) {
        let polygonCanvas = lassoScreenPoints.map { canvasController.screenToCanvas($0) }
        lassoScreenPoints.removeAll()

        let strokes = drawing.strokes
        var matched = Set<Int>()
        var drawnPolyBox: CGRect? = nil

        if polygonCanvas.count < 5 {
            // Tap-select nearby stroke
            let tapCanvas = canvasController.screenToCanvas(endPoint)
            let hitRect = CGRect(x: tapCanvas.x - 18, y: tapCanvas.y - 18, width: 36, height: 36)
            for (idx, s) in strokes.enumerated() where s.renderBounds.intersects(hitRect) {
                matched.insert(idx)
            }
        } else {
            // Freeform polygon selection: compute bounding box for BOTH stroke hit-testing & pure PDF/image region capture
            var minX = CGFloat.greatestFiniteMagnitude
            var minY = CGFloat.greatestFiniteMagnitude
            var maxX = -CGFloat.greatestFiniteMagnitude
            var maxY = -CGFloat.greatestFiniteMagnitude
            for p in polygonCanvas {
                if p.x < minX { minX = p.x }
                if p.x > maxX { maxX = p.x }
                if p.y < minY { minY = p.y }
                if p.y > maxY { maxY = p.y }
            }
            let polyBox = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            if polyBox.width >= 24 && polyBox.height >= 24 && polyBox.width.isFinite && polyBox.height.isFinite {
                drawnPolyBox = polyBox
            }

            for (idx, stroke) in strokes.enumerated() {
                guard stroke.renderBounds.intersects(polyBox) else { continue }
                let path = stroke.path
                let count = path.count
                guard count > 0 else { continue }
                var insideCount = 0
                var sampledCount = 0
                if count < 8 && count >= 2 {
                    // Interpolate sparse straight/geometric strokes (e.g. PerfectShape lines with 2-3 control points)
                    for segIdx in 0..<(count - 1) {
                        let a = path[segIdx].location.applying(stroke.transform)
                        let b = path[segIdx + 1].location.applying(stroke.transform)
                        let segLen = hypot(b.x - a.x, b.y - a.y)
                        let subSteps = max(2, min(16, Int((segLen / 18.0).rounded(.up))))
                        for s in 0...subSteps {
                            let t = CGFloat(s) / CGFloat(subSteps)
                            let pt = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                            sampledCount += 1
                            if pointInPolygon(pt, polygon: polygonCanvas) {
                                insideCount += 1
                            }
                        }
                    }
                } else {
                    let step = max(1, count / 18)
                    var i = 0
                    while i < count {
                        let pt = path[i].location.applying(stroke.transform)
                        sampledCount += 1
                        if pointInPolygon(pt, polygon: polygonCanvas) {
                            insideCount += 1
                        }
                        i += step
                    }
                }
                if insideCount > 0 && Double(insideCount) / Double(max(1, sampledCount)) >= 0.30 {
                    matched.insert(idx)
                }
            }
        }

        if !matched.isEmpty || drawnPolyBox != nil {
            let gen = UIImpactFeedbackGenerator(style: .light)
            gen.impactOccurred()
        }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
            selectedIndices = matched
            selectionHadStrokes = !matched.isEmpty
            regionSelectionCanvasBounds = drawnPolyBox
        }
    }

    private func selectedSubDrawing() -> PKDrawing? {
        let strokes = drawing.strokes
        let picked = selectedIndices.sorted().compactMap { $0 < strokes.count ? strokes[$0] : nil }
        guard !picked.isEmpty else { return nil }
        return PKDrawing(strokes: picked)
    }

    private func canvasRectToScreen(_ rect: CGRect) -> CGRect {
        let tl = canvasController.canvasToScreen(CGPoint(x: rect.minX, y: rect.minY))
        let br = canvasController.canvasToScreen(CGPoint(x: rect.maxX, y: rect.maxY))
        return CGRect(x: tl.x, y: tl.y, width: br.x - tl.x, height: br.y - tl.y)
    }

    private func pointInPolygon(_ pt: CGPoint, polygon: [CGPoint]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let xi = polygon[i].x, yi = polygon[i].y
            let xj = polygon[j].x, yj = polygon[j].y
            let dy = yj - yi
            if (yi > pt.y) != (yj > pt.y), abs(dy) > 1e-6 {
                let hitX = (xj - xi) * (pt.y - yi) / dy + xi
                if pt.x < hitX { inside.toggle() }
            }
            j = i
        }
        return inside
    }
}
