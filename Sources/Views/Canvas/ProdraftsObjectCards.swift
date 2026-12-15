import SwiftUI
import UIKit

// MARK: - Shared Prodrafts Selection Chrome Primitives

struct ProdraftsSelectionDot: View {
    var color: Color = Color(hex: "#007AFF")
    var size: CGFloat = 10

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .overlay(Circle().stroke(Color.white, lineWidth: 2))
            .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
    }
}

struct ProdraftsToolbarIconButton: View {
    let icon: String
    var tint: Color = .primary
    var isActive: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(isActive ? Color.accentColor : tint)
                .frame(width: 34, height: 34)
                .background(
                    Circle().fill(isActive ? Color.accentColor.opacity(0.14) : Color.clear)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.tactile(0.90))
    }
}

// MARK: - Prodrafts-Style Interactive Image Card
// Zero-lag "CanvasObjectsSpace" dragging, 100%-hittable 4 corner resize dots, 360-deg vector orange rotation handle,
// and floating Liquid Glass action capsule above the image.

struct ProdraftsImageCard: View {
    let item: CanvasImageItem
    let image: UIImage?
    let globalRoundedCorners: Bool
    let showGuides: Bool
    let isCanvasSelectMode: Bool
    let isSelected: Bool
    let canvasZoomScale: CGFloat
    let onSelect: () -> Void
    let onUpdate: (CanvasImageItem) -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void
    let onAskAI: () -> Void
    let onPreview: (UIImage) -> Void
    let onConvertToMindMap: () -> Void
    let onToast: (String) -> Void
    var loadImageAsync: ((String, CGFloat) async -> UIImage?)? = nil

    @State private var asyncLoadedImage: UIImage? = nil
    @State private var moveOffset: CGSize = .zero
    @State private var isDraggingMove = false
    @State private var liveRectDelta: CGRect = .zero
    @State private var resizeStartCornerOffset: CGSize? = nil
    @State private var liveRotationDelta: Double = 0
    @State private var rotationStartAngle: Double? = nil
    @State private var isRotating = false
    @State private var isResizing = false
    @State private var showStyleBar = false
    @GestureState private var isMoveGestureActive = false
    @GestureState private var isResizeGestureActive = false
    @GestureState private var isRotateGestureActive = false

    private let handlePad: CGFloat = 46

    private var resolvedImage: UIImage? {
        image ?? asyncLoadedImage
    }

    private var handleScale: CGFloat {
        max(0.28, min(1.85, 1.0 / max(0.35, canvasZoomScale)))
    }

    private var effectiveW: CGFloat { max(48, min(2400, CGFloat(item.width) + liveRectDelta.width)) }
    private var effectiveH: CGFloat { max(48, min(2400, CGFloat(item.height) + liveRectDelta.height)) }
    private var cornerHitSide: CGFloat {
        min(48 * handleScale, max(26, min(effectiveW, effectiveH) * 0.44))
    }
    private var effectiveRotation: Double { item.rotationDegrees + liveRotationDelta }
    private var effectiveRadius: CGFloat {
        globalRoundedCorners ? CGFloat(item.cornerRadius) : 0
    }
    private var isActivelyTransforming: Bool {
        isDraggingMove || isResizing || isRotating
    }

    var body: some View {
        let centerX = CGFloat(item.x) + CGFloat(item.width) * 0.5 + moveOffset.width + liveRectDelta.origin.x
        let centerY = CGFloat(item.y) + CGFloat(item.height) * 0.5 + moveOffset.height + liveRectDelta.origin.y

        ZStack {
            rotatableImageStage(centerX: centerX, centerY: centerY)
            transformReadoutPill
            floatingToolbarOverlay
        }
        .position(x: centerX, y: centerY)
        .transaction { txn in
            if isActivelyTransforming { txn.animation = nil }
        }
        .onChange(of: isMoveGestureActive) { _, active in
            if !active && (isDraggingMove || moveOffset != .zero) {
                isDraggingMove = false
                moveOffset = .zero
            }
        }
        .onChange(of: isResizeGestureActive) { _, active in
            if !active && (isResizing || liveRectDelta != .zero || resizeStartCornerOffset != nil) {
                isResizing = false
                liveRectDelta = .zero
                resizeStartCornerOffset = nil
            }
        }
        .onChange(of: isRotateGestureActive) { _, active in
            if !active && (isRotating || liveRotationDelta != 0 || rotationStartAngle != nil) {
                isRotating = false
                liveRotationDelta = 0
                rotationStartAngle = nil
            }
        }
        .task(id: item.fileName) {
            if image != nil {
                asyncLoadedImage = nil
                return
            }
            guard let loader = loadImageAsync else { return }
            let targetPx = max(800, min(2600, max(CGFloat(item.width), CGFloat(item.height)) * 2.5))
            let loaded = await loader(item.fileName, targetPx)
            if !Task.isCancelled {
                asyncLoadedImage = loaded
            }
        }
        .zIndex(isSelected ? 50 : 1)
    }

    private func rotatableImageStage(centerX: CGFloat, centerY: CGFloat) -> some View {
        let stageW = effectiveW + handlePad * 2
        let stageH = effectiveH + handlePad * 2

        return ZStack {
            // Core image + tap/move gesture ONLY on image body (never steals handle drags!)
            imageBodyView
                .frame(width: effectiveW, height: effectiveH)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard isCanvasSelectMode else { return }
                    withAnimation(InkMotion.popover) {
                        onSelect()
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .named("CanvasObjectsSpace"))
                        .updating($isMoveGestureActive) { _, state, _ in
                            state = true
                        }
                        .onChanged { value in
                            guard isCanvasSelectMode else { return }
                            if !isSelected { onSelect() }
                            isDraggingMove = true
                            moveOffset = value.translation
                        }
                        .onEnded { value in
                            guard isCanvasSelectMode else { return }
                            isDraggingMove = false
                            var copy = item
                            copy.x += Double(value.translation.width)
                            copy.y += Double(value.translation.height)
                            onUpdate(copy)
                            moveOffset = .zero
                        }
                )

            // Alignment guides during drag
            if showGuides && isDraggingMove {
                ZStack {
                    Rectangle().fill(Color.cyan.opacity(0.65)).frame(height: 1)
                    Rectangle().fill(Color.cyan.opacity(0.65)).frame(width: 1)
                }
                .frame(width: effectiveW, height: effectiveH)
                .allowsHitTesting(false)
            }

            // Blue bounding box + 4 corner handles + right-side orange rotation handle (ALL strictly inside stageW x stageH!)
            if isCanvasSelectMode && isSelected {
                Rectangle()
                    .stroke(Color(hex: "#007AFF"), lineWidth: 1.5)
                    .frame(width: effectiveW, height: effectiveH)
                    .allowsHitTesting(false)

                cornerHandle(corner: .topLeading)
                    .position(x: handlePad, y: handlePad)
                cornerHandle(corner: .topTrailing)
                    .position(x: handlePad + effectiveW, y: handlePad)
                cornerHandle(corner: .bottomLeading)
                    .position(x: handlePad, y: handlePad + effectiveH)
                cornerHandle(corner: .bottomTrailing)
                    .position(x: handlePad + effectiveW, y: handlePad + effectiveH)

                rotationHandleView(centerX: centerX, centerY: centerY)
                    .position(x: handlePad + effectiveW + 24, y: handlePad + effectiveH * 0.5)
            }
        }
        .frame(width: stageW, height: stageH)
        .rotationEffect(.degrees(effectiveRotation))
    }

    private var imageBodyView: some View {
        Group {
            if let img = resolvedImage {
                if item.isAspectLocked {
                    Image(uiImage: img)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                } else {
                    Image(uiImage: img)
                        .resizable()
                        .interpolation(.high)
                }
            } else {
                ZStack {
                    Color.secondary.opacity(0.15)
                    Image(systemName: "photo")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: effectiveW, height: effectiveH)
        .opacity(item.opacity)
        .clipShape(RoundedRectangle(cornerRadius: effectiveRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: effectiveRadius, style: .continuous)
                .strokeBorder(
                    item.hasBorder ? Color.white.opacity(0.92) : Color.clear,
                    lineWidth: item.hasBorder ? 4 : 0
                )
        )
        .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
    }

    @ViewBuilder
    private var transformReadoutPill: some View {
        if isRotating || isResizing {
            Text(isRotating ? "\(Int(normalizedDegrees(effectiveRotation).rounded()))°" : "\(Int(effectiveW)) × \(Int(effectiveH))")
                .font(.caption2.bold().monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.74), in: Capsule())
                .offset(y: -(effectiveH * 0.5 + 36))
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var floatingToolbarOverlay: some View {
        if isCanvasSelectMode && isSelected && !isActivelyTransforming {
            let rad = effectiveRotation * .pi / 180.0
            let visualHalfH = abs(CGFloat(cos(rad))) * effectiveH * 0.5 + abs(CGFloat(sin(rad))) * effectiveW * 0.5
            let barScale = max(0.32, min(1.75, 1.0 / max(0.35, canvasZoomScale)))
            let unscaledHalfH: CGFloat = showStyleBar ? 48 : 24
            let gapInCanvasPts: CGFloat = 16 * barScale

            VStack(spacing: 8) {
                if showStyleBar {
                    imageStyleInlineBar
                        .transition(.inkMaterialize(anchor: .bottom))
                }
                imageActionCapsule
            }
            .scaleEffect(barScale, anchor: .bottom)
            .offset(y: -(visualHalfH + unscaledHalfH + gapInCanvasPts))
            .transition(.inkMaterialize(anchor: .bottom))
        }
    }

    // MARK: - Floating Liquid Glass Action Capsule

    private var imageActionCapsule: some View {
        HStack(spacing: 2) {
            ProdraftsToolbarIconButton(icon: "sparkle") {
                onAskAI()
            }
            .help("AI 识图与讲解")

            ProdraftsToolbarIconButton(icon: "eye") {
                if let img = resolvedImage { onPreview(img) }
            }
            .help("全屏预览图片")

            ProdraftsToolbarIconButton(icon: "crop", isActive: item.cornerRadius > 0) {
                var copy = item
                let nextRadius: Double = (copy.cornerRadius == 0) ? 14 : (copy.cornerRadius < 22 ? 28 : 0)
                copy.cornerRadius = nextRadius
                onUpdate(copy)
                onToast(nextRadius == 0 ? "已切换为直角" : "已切换为圆角 \(Int(nextRadius))pt")
            }
            .help("切换圆角裁剪")

            ProdraftsToolbarIconButton(icon: "paintbrush", isActive: showStyleBar) {
                withAnimation(InkMotion.popover) { showStyleBar.toggle() }
            }
            .help("调节透明度与边框样式")

            ProdraftsToolbarIconButton(icon: "point.3.connected.trianglepath.dotted") {
                onConvertToMindMap()
            }
            .help("识别内容生成思维导图")

            Divider().frame(height: 18).padding(.horizontal, 4)

            ProdraftsToolbarIconButton(icon: "doc.on.doc") {
                if let img = resolvedImage {
                    UIPasteboard.general.image = img
                    onToast("已复制图片到剪贴板")
                }
            }
            .help("复制图片")

            ProdraftsToolbarIconButton(icon: "scissors") {
                if let img = resolvedImage { UIPasteboard.general.image = img }
                onDelete()
                onToast("已剪切图片")
            }
            .help("剪切图片")

            ProdraftsToolbarIconButton(icon: "plus.square.on.square") {
                onDuplicate()
                onToast("已创建图片副本")
            }
            .help("创建副本")

            ProdraftsToolbarIconButton(icon: "trash", tint: .red) {
                onDelete()
            }
            .help("删除图片")

            Menu {
                Button {
                    var copy = item
                    copy.isAspectLocked.toggle()
                    onUpdate(copy)
                    onToast(copy.isAspectLocked ? "已锁定宽高比" : "已开启自由拉伸")
                } label: {
                    Label(item.isAspectLocked ? "解除等比锁定（自由拉伸）" : "锁定等比缩放", systemImage: item.isAspectLocked ? "lock.open" : "lock")
                }

                Button {
                    var copy = item
                    copy.rotationDegrees = 0
                    onUpdate(copy)
                } label: {
                    Label("重置旋转角度 (0°)", systemImage: "arrow.counterclockwise")
                }

                Button {
                    var copy = item
                    copy.rotationDegrees = normalizedDegrees(copy.rotationDegrees + 90)
                    onUpdate(copy)
                } label: {
                    Label("顺时针旋转 90°", systemImage: "rotate.right")
                }

                Button {
                    var copy = item
                    copy.hasBorder.toggle()
                    onUpdate(copy)
                } label: {
                    Label(item.hasBorder ? "隐藏白边相框" : "添加白边相框", systemImage: "photo.artframe")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .canvasFloatingBarSurface()
    }

    private var imageStyleInlineBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Text("透明度")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: { item.opacity },
                        set: { val in
                            var copy = item
                            copy.opacity = val
                            onUpdate(copy)
                        }
                    ),
                    in: 0.2...1.0
                )
                .frame(width: 100)
                Text("\(Int((item.opacity * 100).rounded()))%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .trailing)
            }

            Divider().frame(height: 16)

            Button {
                var copy = item
                copy.hasBorder.toggle()
                onUpdate(copy)
            } label: {
                Label("相框", systemImage: item.hasBorder ? "checkmark.square.fill" : "square")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(item.hasBorder ? Color.accentColor : .primary)
            }
            .buttonStyle(.tactile(0.94))

            Button {
                var copy = item
                copy.isAspectLocked.toggle()
                onUpdate(copy)
            } label: {
                Label(item.isAspectLocked ? "等比" : "自由", systemImage: item.isAspectLocked ? "lock.fill" : "lock.open")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(item.isAspectLocked ? Color.accentColor : .secondary)
            }
            .buttonStyle(.tactile(0.94))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .canvasFloatingBarSurface()
    }

    // MARK: - Corner Resize & 360-Degree Vector Orange Rotation Handles

    private enum ResizeCorner { case topLeading, topTrailing, bottomLeading, bottomTrailing }

    private func cornerHandle(corner: ResizeCorner) -> some View {
        let signX: CGFloat = (corner == .topTrailing || corner == .bottomTrailing) ? 1 : -1
        let signY: CGFloat = (corner == .bottomLeading || corner == .bottomTrailing) ? 1 : -1
        return ProdraftsSelectionDot(color: Color(hex: "#007AFF"), size: 11 * min(1.3, handleScale))
            .frame(width: cornerHitSide, height: cornerHitSide)
            .contentShape(Circle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("CanvasObjectsSpace"))
                    .updating($isResizeGestureActive) { _, state, _ in
                        state = true
                    }
                    .onChanged { val in
                        isResizing = true
                        if resizeStartCornerOffset == nil {
                            let initialCorner = worldCornerPoint(signX: signX, signY: signY)
                            resizeStartCornerOffset = CGSize(
                                width: initialCorner.x - val.startLocation.x,
                                height: initialCorner.y - val.startLocation.y
                            )
                        }
                        let offset = resizeStartCornerOffset ?? .zero
                        let draggedCorner = CGPoint(
                            x: val.location.x + offset.width,
                            y: val.location.y + offset.height
                        )
                        liveRectDelta = computeMonotonicResizeDelta(
                            signX: signX,
                            signY: signY,
                            draggedCornerWorld: draggedCorner
                        )
                    }
                    .onEnded { val in
                        let offset = resizeStartCornerOffset ?? .zero
                        let draggedCorner = CGPoint(
                            x: val.location.x + offset.width,
                            y: val.location.y + offset.height
                        )
                        let delta = computeMonotonicResizeDelta(
                            signX: signX,
                            signY: signY,
                            draggedCornerWorld: draggedCorner
                        )
                        var copy = item
                        let newW = max(48, min(2400, item.width + Double(delta.width)))
                        let newH = max(48, min(2400, item.height + Double(delta.height)))
                        let newCenterX = item.x + item.width * 0.5 + Double(delta.origin.x)
                        let newCenterY = item.y + item.height * 0.5 + Double(delta.origin.y)
                        copy.width = newW
                        copy.height = newH
                        copy.x = newCenterX - newW * 0.5
                        copy.y = newCenterY - newH * 0.5
                        onUpdate(copy)
                        liveRectDelta = .zero
                        resizeStartCornerOffset = nil
                        isResizing = false
                    }
            )
    }

    private func worldCornerPoint(signX: CGFloat, signY: CGFloat) -> CGPoint {
        let origCenterX = CGFloat(item.x) + CGFloat(item.width) * 0.5
        let origCenterY = CGFloat(item.y) + CGFloat(item.height) * 0.5
        let lx = signX * CGFloat(item.width) * 0.5
        let ly = signY * CGFloat(item.height) * 0.5
        let fwdRad = item.rotationDegrees * .pi / 180.0
        let fCos = CGFloat(cos(fwdRad))
        let fSin = CGFloat(sin(fwdRad))
        return CGPoint(
            x: origCenterX + lx * fCos - ly * fSin,
            y: origCenterY + lx * fSin + ly * fCos
        )
    }

    /// Monotonic opposite-corner anchored resize:
    /// Measures directly from the stationary opposite corner in `CanvasObjectsSpace` so shrinking past
    /// minimum size or diagonally never flips sign or rebounds into enlargement, and strictly preserves
    /// aspect ratio when locked.
    private func computeMonotonicResizeDelta(
        signX: CGFloat,
        signY: CGFloat,
        draggedCornerWorld: CGPoint
    ) -> CGRect {
        let origW = max(48, CGFloat(item.width))
        let origH = max(48, CGFloat(item.height))
        let anchorWorld = worldCornerPoint(signX: -signX, signY: -signY)

        // Vector from stationary opposite corner to live dragged corner, rotated into unrotated local axes
        let worldVX = draggedCornerWorld.x - anchorWorld.x
        let worldVY = draggedCornerWorld.y - anchorWorld.y
        let invRad = -item.rotationDegrees * .pi / 180.0
        let cosR = CGFloat(cos(invRad))
        let sinR = CGFloat(sin(invRad))
        let localVX = worldVX * cosR - worldVY * sinR
        let localVY = worldVX * sinR + worldVY * cosR

        // Signed distance along outward corner axes (strictly negative if dragged past the anchor — never flips!)
        let desiredW = localVX * signX
        let desiredH = localVY * signY

        let minSide: CGFloat = 48
        let maxSide: CGFloat = 2400
        let clampedW: CGFloat
        let clampedH: CGFloat

        if item.isAspectLocked {
            let diag = max(1, hypot(origW, origH))
            let signedDiag = desiredW * (origW / diag) + desiredH * (origH / diag)
            let rawScale = signedDiag / diag
            let minScale = max(minSide / origW, minSide / origH)
            let maxScale = min(maxSide / origW, maxSide / origH)
            let safeScale = min(maxScale, max(minScale, rawScale))
            clampedW = origW * safeScale
            clampedH = origH * safeScale
        } else {
            clampedW = max(minSide, min(maxSide, desiredW))
            clampedH = max(minSide, min(maxSide, desiredH))
        }

        let actualDW = clampedW - origW
        let actualDH = clampedH - origH

        // Anchor the stationary opposite corner in world space
        let localShiftX = actualDW * 0.5 * signX
        let localShiftY = actualDH * 0.5 * signY
        let fwdRad = item.rotationDegrees * .pi / 180.0
        let fCos = CGFloat(cos(fwdRad))
        let fSin = CGFloat(sin(fwdRad))
        let worldShiftX = localShiftX * fCos - localShiftY * fSin
        let worldShiftY = localShiftX * fSin + localShiftY * fCos

        return CGRect(x: worldShiftX, y: worldShiftY, width: actualDW, height: actualDH)
    }

    private func rotationHandleView(centerX: CGFloat, centerY: CGFloat) -> some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(Color(hex: "#007AFF").opacity(0.45))
                .frame(width: 14, height: 1.5)
            ProdraftsSelectionDot(color: Color(hex: "#FF9500"), size: 11 * min(1.3, handleScale))
        }
        .frame(width: 48 * handleScale, height: 48 * handleScale)
        .contentShape(Circle())
        .highPriorityGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("CanvasObjectsSpace"))
                .updating($isRotateGestureActive) { _, state, _ in
                    state = true
                }
                .onChanged { val in
                    isRotating = true
                    let currentAngle = Double(atan2(val.location.y - centerY, val.location.x - centerX) * 180 / .pi)
                    if rotationStartAngle == nil {
                        rotationStartAngle = currentAngle
                    }
                    let delta = currentAngle - (rotationStartAngle ?? currentAngle)
                    let rawTotal = item.rotationDegrees + delta
                    liveRotationDelta = snappedAngle(rawTotal) - item.rotationDegrees
                }
                .onEnded { _ in
                    var copy = item
                    copy.rotationDegrees = normalizedDegrees(item.rotationDegrees + liveRotationDelta)
                    onUpdate(copy)
                    liveRotationDelta = 0
                    rotationStartAngle = nil
                    isRotating = false
                }
        )
    }

    private func snappedAngle(_ deg: Double) -> Double {
        let norm = normalizedDegrees(deg)
        for snap in [-180.0, -90.0, 0.0, 90.0, 180.0] {
            if abs(norm - snap) < 4.5 { return snap }
        }
        return norm
    }

    private func normalizedDegrees(_ deg: Double) -> Double {
        var d = deg.truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }
}

// MARK: - Prodrafts-Style Resizable Text Box & Sticky Note Card
// Zero-lag "CanvasObjectsSpace" drag, 100%-hittable left/right width dots + 4-corner/green W+H resize dot,
// inline Bold/Underline/FontSize/Color/Sticky-Color Liquid Glass bar.

struct ProdraftsTextStickyCard: View {
    let item: CanvasTextItem
    let fontDesign: Font.Design
    let isDarkCanvas: Bool
    let isCanvasSelectMode: Bool
    let isSelected: Bool
    let canvasZoomScale: CGFloat
    let onSelect: () -> Void
    let onUpdate: (CanvasTextItem) -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void
    let onAskAI: (String) -> Void
    let onToast: (String) -> Void

    @State private var localText: String = ""
    @State private var isEditingText = false
    @State private var isDeleted = false
    @State private var measuredBoxHeight: CGFloat = 0
    @FocusState private var isTextFieldFocused: Bool
    @State private var moveOffset: CGSize = .zero
    @State private var isDraggingMove = false
    @State private var liveWidthDelta: CGFloat = 0
    @State private var liveHeightDelta: CGFloat = 0
    @State private var liveCenterShiftX: CGFloat = 0
    @State private var liveCenterShiftY: CGFloat = 0
    @State private var isResizing = false
    @State private var activeSubPanel: TextSubPanel? = nil
    @GestureState private var isMoveGestureActive = false
    @GestureState private var isResizeGestureActive = false

    private enum TextSubPanel { case color, fontSize, style }

    private let handlePad: CGFloat = 36
    private let textColors = ["#1C1C1E", "#007AFF", "#FF3B30", "#34C759", "#FF9500", "#AF52DE", "#FFFFFF"]
    private let stickyColors = ["#FFF3B0", "#D8F5E3", "#FFE0EC", "#DCEEFF", "#FFFFFF", "#EDE4FF"]

    private var handleScale: CGFloat {
        max(0.28, min(1.85, 1.0 / max(0.35, canvasZoomScale)))
    }

    private var baseHeight: CGFloat {
        CGFloat(item.height ?? (item.isSticky ? 120 : 56))
    }

    private var effectiveWidth: CGFloat {
        max(120, min(1100, CGFloat(item.width) + liveWidthDelta))
    }

    private var effectiveMinHeight: CGFloat {
        max(48, min(1100, baseHeight + liveHeightDelta))
    }

    private var renderedBoxHeight: CGFloat {
        max(effectiveMinHeight, measuredBoxHeight)
    }

    private var isActivelyTransforming: Bool {
        isDraggingMove || isResizing
    }

    private func commitTextEdit() {
        guard !isDeleted else { return }
        if localText != item.text {
            var copy = item
            copy.text = localText
            onUpdate(copy)
        }
    }

    private func itemWithPendingText() -> CanvasTextItem {
        var copy = item
        if isEditingText || localText != item.text {
            copy.text = localText
        }
        return copy
    }

    var body: some View {
        let centerX = CGFloat(item.x) + CGFloat(item.width) * 0.5 + moveOffset.width + liveCenterShiftX
        let centerY = CGFloat(item.y) + baseHeight * 0.5 + moveOffset.height + liveCenterShiftY

        ZStack {
            cardWithHandlesView
            sizeReadoutPill
            floatingToolbarOverlay
        }
        .position(x: centerX, y: centerY)
        .transaction { txn in
            if isActivelyTransforming { txn.animation = nil }
        }
        .zIndex(isSelected ? 52 : 2)
        .onAppear { localText = item.text }
        .onChange(of: item.text) { _, newVal in
            if !isEditingText && localText != newVal {
                localText = newVal
            }
        }
        .onChange(of: isTextFieldFocused) { _, focused in
            if !focused && isEditingText {
                commitTextEdit()
            }
        }
        .onChange(of: isSelected) { _, sel in
            if !sel {
                if isEditingText {
                    commitTextEdit()
                }
                activeSubPanel = nil
                isEditingText = false
                isTextFieldFocused = false
            }
        }
        .onChange(of: isMoveGestureActive) { _, active in
            if !active && (isDraggingMove || moveOffset != .zero) {
                isDraggingMove = false
                moveOffset = .zero
            }
        }
        .onChange(of: isResizeGestureActive) { _, active in
            if !active && (isResizing || liveWidthDelta != 0 || liveHeightDelta != 0 || liveCenterShiftX != 0 || liveCenterShiftY != 0) {
                isResizing = false
                liveWidthDelta = 0
                liveHeightDelta = 0
                liveCenterShiftX = 0
                liveCenterShiftY = 0
            }
        }
        .onDisappear {
            if !isDeleted && (isEditingText || localText != item.text) {
                commitTextEdit()
            }
        }
    }

    // CRITICAL: Single-tap selects (renders pure Text -> ZERO TextField/Scribble stealing corner or move drags!).
    // Double-tap OR tap "编辑" (pencil) in top bar activates TextField; while editing, outer drag yields to subviews without destroying view identity!
    private var cardWithHandlesView: some View {
        let editingActive = isCanvasSelectMode && isSelected && isEditingText

        return textContentBox
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                guard isCanvasSelectMode && !editingActive else { return }
                onSelect()
                localText = item.text
                isEditingText = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    isTextFieldFocused = true
                }
            }
            .onTapGesture(count: 1) {
                guard isCanvasSelectMode && !editingActive else { return }
                withAnimation(InkMotion.popover) {
                    onSelect()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named("CanvasObjectsSpace"))
                    .updating($isMoveGestureActive) { _, state, _ in
                        state = true
                    }
                    .onChanged { val in
                        guard isCanvasSelectMode && !isEditingText else { return }
                        if !isSelected { onSelect() }
                        isDraggingMove = true
                        moveOffset = val.translation
                    }
                    .onEnded { val in
                        guard isCanvasSelectMode && !isEditingText else { return }
                        isDraggingMove = false
                        var copy = item
                        copy.x += Double(val.translation.width)
                        copy.y += Double(val.translation.height)
                        onUpdate(copy)
                        moveOffset = .zero
                    },
                including: editingActive ? .subviews : .all
            )
            .padding(handlePad)
            .overlay {
                if isCanvasSelectMode && isSelected && !isEditingText {
                    selectionHandlesOverlay
                }
            }
            .rotationEffect(.degrees(item.rotationDegrees))
    }

    private var textContentBox: some View {
        let cornerRadius: CGFloat = item.isSticky ? 16 : 10
        let showBlueBorder = isCanvasSelectMode && isSelected
        let fillColor: Color = item.isSticky ? Color(hex: item.stickyColorHex).opacity(0.96) : (showBlueBorder ? Color.white.opacity(0.06) : .clear)
        let shadowColor: Color = item.isSticky ? Color.black.opacity(0.09) : .clear
        let borderColor: Color = showBlueBorder
            ? (isEditingText ? Color(hex: "#34C759") : Color(hex: "#007AFF"))
            : (item.isSticky ? Color.black.opacity(0.06) : .clear)
        let borderWidth: CGFloat = showBlueBorder ? 1.6 : 1.0
        let textFont = Font.system(size: CGFloat(item.fontSize), weight: item.isBold ? .bold : .regular, design: fontDesign)
        let placeholder = item.isSticky ? "输入便签内容..." : "输入文字..."

        return Group {
            if showBlueBorder && isEditingText {
                TextField(placeholder, text: $localText, axis: .vertical)
                    .font(textFont)
                    .underline(item.isUnderlined)
                    .foregroundStyle(Color(hex: item.colorHex))
                    .textFieldStyle(.plain)
                    .focused($isTextFieldFocused)
            } else {
                let displayStr = item.text.isEmpty ? (item.isSticky ? "双击编辑便签..." : "双击输入文字...") : item.text
                let displayColor: Color = item.text.isEmpty ? Color.secondary.opacity(0.6) : Color(hex: item.colorHex)
                Text(displayStr)
                    .font(textFont)
                    .underline(item.isUnderlined)
                    .foregroundStyle(displayColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(minWidth: effectiveWidth, maxWidth: effectiveWidth, minHeight: effectiveMinHeight, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(fillColor)
                .shadow(color: shadowColor, radius: 10, y: 4)
        )
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        let h = geo.size.height
                        if h.isFinite && h > 10 && abs(measuredBoxHeight - h) > 1 {
                            measuredBoxHeight = h
                        }
                    }
                    .onChange(of: geo.size.height) { _, h in
                        if h.isFinite && h > 10 && abs(measuredBoxHeight - h) > 1 {
                            measuredBoxHeight = h
                        }
                    }
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(borderColor, lineWidth: borderWidth)
        )
    }

    // All handles sit cleanly inside the padded overlay -> 100% hittable with zero clipping!
    private var selectionHandlesOverlay: some View {
        let inset = handlePad - 24 * handleScale
        return ZStack {
            edgeWidthHandle(isRight: false)
                .frame(maxWidth: .infinity, alignment: .leading)
                .offset(x: inset)

            edgeWidthHandle(isRight: true)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .offset(x: -inset)

            boxCornerResizeHandle(signX: -1, signY: -1, dotColor: Color(hex: "#007AFF"))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .offset(x: inset, y: inset)

            boxCornerResizeHandle(signX: 1, signY: -1, dotColor: Color(hex: "#007AFF"))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .offset(x: -inset, y: inset)

            boxCornerResizeHandle(signX: -1, signY: 1, dotColor: Color(hex: "#007AFF"))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .offset(x: inset, y: -inset)

            boxCornerResizeHandle(signX: 1, signY: 1, dotColor: Color(hex: "#34C759"))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .offset(x: -inset, y: -inset)
        }
    }

    @ViewBuilder
    private var sizeReadoutPill: some View {
        if isResizing {
            Text("\(Int(effectiveWidth)) × \(Int(effectiveMinHeight))")
                .font(.caption2.bold().monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.74), in: Capsule())
                .offset(y: -(effectiveMinHeight * 0.5 + 34))
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var floatingToolbarOverlay: some View {
        if isCanvasSelectMode && isSelected && !isActivelyTransforming {
            let barScale = max(0.32, min(1.75, 1.0 / max(0.35, canvasZoomScale)))
            let unscaledHalfH: CGFloat = activeSubPanel != nil ? 48 : 24
            let offsetY: CGFloat = -(renderedBoxHeight * 0.5 + unscaledHalfH + 16 * barScale)
            VStack(spacing: 8) {
                if let panel = activeSubPanel {
                    textSubPanelView(panel)
                        .transition(.inkMaterialize(anchor: .bottom))
                }
                textActionCapsule
            }
            .scaleEffect(barScale, anchor: .bottom)
            .offset(y: offsetY)
            .transition(.inkMaterialize(anchor: .bottom))
        }
    }

    // MARK: - Action Capsule (Prodrafts Style)

    private var textActionCapsule: some View {
        HStack(spacing: 2) {
            ProdraftsToolbarIconButton(icon: isEditingText ? "checkmark.circle.fill" : "pencil", isActive: isEditingText) {
                if isEditingText {
                    commitTextEdit()
                    isTextFieldFocused = false
                    isEditingText = false
                } else {
                    localText = item.text
                    isEditingText = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        isTextFieldFocused = true
                    }
                }
            }
            .help(isEditingText ? "完成编辑" : "编辑文字")

            ProdraftsToolbarIconButton(icon: "sparkle") {
                let currentText = isEditingText ? localText : item.text
                if isEditingText { commitTextEdit() }
                onAskAI(currentText)
            }
            .help("问 AI")

            Button {
                withAnimation(InkMotion.popover) {
                    activeSubPanel = (activeSubPanel == .color) ? nil : .color
                }
            } label: {
                Circle()
                    .fill(Color(hex: item.colorHex))
                    .frame(width: 19, height: 19)
                    .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1.5))
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
            }
            .buttonStyle(.tactile(0.90))
            .help("文字颜色")

            Button {
                withAnimation(InkMotion.popover) {
                    activeSubPanel = (activeSubPanel == .fontSize) ? nil : .fontSize
                }
            } label: {
                Text("\(Int(item.fontSize.rounded()))")
                    .font(.system(size: 15, weight: .bold).monospacedDigit())
                    .foregroundStyle(activeSubPanel == .fontSize ? Color.accentColor : .primary)
                    .frame(minWidth: 32, minHeight: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.tactile(0.90))
            .help("调节字号")

            Button {
                var copy = itemWithPendingText()
                copy.isBold.toggle()
                onUpdate(copy)
            } label: {
                Text("B")
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundStyle(item.isBold ? Color.accentColor : .primary)
                    .frame(width: 26, height: 34)
                    .background(RoundedRectangle(cornerRadius: 7).fill(item.isBold ? Color.accentColor.opacity(0.14) : .clear))
            }
            .buttonStyle(.tactile(0.90))
            .help("加粗")

            Button {
                var copy = itemWithPendingText()
                copy.isUnderlined.toggle()
                onUpdate(copy)
            } label: {
                Text("U")
                    .font(.system(size: 15, weight: .semibold))
                    .underline()
                    .foregroundStyle(item.isUnderlined ? Color.accentColor : .primary)
                    .frame(width: 26, height: 34)
                    .background(RoundedRectangle(cornerRadius: 7).fill(item.isUnderlined ? Color.accentColor.opacity(0.14) : .clear))
            }
            .buttonStyle(.tactile(0.90))
            .help("下划线")

            ProdraftsToolbarIconButton(icon: "paintbrush", isActive: activeSubPanel == .style) {
                withAnimation(InkMotion.popover) {
                    activeSubPanel = (activeSubPanel == .style) ? nil : .style
                }
            }
            .help("切换便签背景样式")

            Divider().frame(height: 18).padding(.horizontal, 4)

            ProdraftsToolbarIconButton(icon: "doc.on.doc") {
                UIPasteboard.general.string = isEditingText ? localText : item.text
                onToast("已复制文字到剪贴板")
            }

            ProdraftsToolbarIconButton(icon: "scissors") {
                UIPasteboard.general.string = isEditingText ? localText : item.text
                isDeleted = true
                onDelete()
                onToast("已剪切文字")
            }

            ProdraftsToolbarIconButton(icon: "plus.square.on.square") {
                if isEditingText { commitTextEdit() }
                onDuplicate()
                onToast("已创建副本")
            }

            ProdraftsToolbarIconButton(icon: "trash", tint: .red) {
                isDeleted = true
                onDelete()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .canvasFloatingBarSurface()
    }

    @ViewBuilder
    private func textSubPanelView(_ panel: TextSubPanel) -> some View {
        switch panel {
        case .color:
            HStack(spacing: 10) {
                ForEach(textColors, id: \.self) { hex in
                    Button {
                        var copy = itemWithPendingText()
                        copy.colorHex = hex
                        onUpdate(copy)
                    } label: {
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 22, height: 22)
                            .overlay(
                                Circle().stroke(item.colorHex == hex ? Color.accentColor : Color.primary.opacity(0.22), lineWidth: item.colorHex == hex ? 2.5 : 1)
                            )
                    }
                    .buttonStyle(.tactile(0.90))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .canvasFloatingBarSurface()

        case .fontSize:
            HStack(spacing: 10) {
                Button {
                    var copy = itemWithPendingText()
                    copy.fontSize = max(12, copy.fontSize - 2)
                    onUpdate(copy)
                } label: {
                    Image(systemName: "minus")
                        .font(.caption.bold())
                        .frame(width: 28, height: 28)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.tactile(0.90))

                Slider(
                    value: Binding(
                        get: { item.fontSize },
                        set: { val in
                            var copy = itemWithPendingText()
                            copy.fontSize = val.rounded()
                            onUpdate(copy)
                        }
                    ),
                    in: 12...56,
                    step: 1
                )
                .frame(width: 130)

                Button {
                    var copy = itemWithPendingText()
                    copy.fontSize = min(56, copy.fontSize + 2)
                    onUpdate(copy)
                } label: {
                    Image(systemName: "plus")
                        .font(.caption.bold())
                        .frame(width: 28, height: 28)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.tactile(0.90))

                Text("\(Int(item.fontSize.rounded()))pt")
                    .font(.caption.bold().monospacedDigit())
                    .frame(width: 36)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .canvasFloatingBarSurface()

        case .style:
            HStack(spacing: 8) {
                Button {
                    var copy = itemWithPendingText()
                    copy.isSticky = false
                    copy.colorHex = isDarkCanvas ? "#F2F2F7" : "#1C1C1E"
                    onUpdate(copy)
                } label: {
                    Text("无底色")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(!item.isSticky ? Color.accentColor : .primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(!item.isSticky ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.tactile(0.94))

                ForEach(stickyColors, id: \.self) { hex in
                    Button {
                        var copy = itemWithPendingText()
                        copy.isSticky = true
                        copy.stickyColorHex = hex
                        copy.colorHex = "#1C1C1E"
                        onUpdate(copy)
                    } label: {
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 22, height: 22)
                            .overlay(
                                Circle().stroke(
                                    (item.isSticky && item.stickyColorHex == hex) ? Color.accentColor : Color.black.opacity(0.14),
                                    lineWidth: (item.isSticky && item.stickyColorHex == hex) ? 2.5 : 1
                                )
                            )
                    }
                    .buttonStyle(.tactile(0.90))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .canvasFloatingBarSurface()
        }
    }

    // MARK: - Zero-Ghosting High-Priority Resize Handles ("CanvasObjectsSpace")

    private func edgeWidthHandle(isRight: Bool) -> some View {
        let sign: CGFloat = isRight ? 1 : -1
        let hitSide = min(48 * handleScale, max(28, effectiveWidth * 0.36))
        return ProdraftsSelectionDot(color: Color(hex: "#007AFF"), size: 11 * min(1.3, handleScale))
            .frame(width: hitSide, height: hitSide)
            .contentShape(Circle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("CanvasObjectsSpace"))
                    .updating($isResizeGestureActive) { _, state, _ in
                        state = true
                    }
                    .onChanged { val in
                        isEditingText = false
                        isTextFieldFocused = false
                        isResizing = true
                        let anchorX = isRight ? CGFloat(item.x) : CGFloat(item.x + item.width)
                        let edgeStartX = isRight ? CGFloat(item.x + item.width) : CGFloat(item.x)
                        let touchOffsetX = edgeStartX - val.startLocation.x
                        let desiredW = ((val.location.x + touchOffsetX) - anchorX) * sign
                        let targetW = max(120, min(1100, desiredW))
                        liveWidthDelta = targetW - CGFloat(item.width)
                        liveCenterShiftX = liveWidthDelta * 0.5 * sign
                    }
                    .onEnded { val in
                        let anchorX = isRight ? CGFloat(item.x) : CGFloat(item.x + item.width)
                        let edgeStartX = isRight ? CGFloat(item.x + item.width) : CGFloat(item.x)
                        let touchOffsetX = edgeStartX - val.startLocation.x
                        let desiredW = ((val.location.x + touchOffsetX) - anchorX) * sign
                        let targetW = max(120, min(1100, desiredW))
                        let dw = targetW - CGFloat(item.width)
                        var copy = item
                        let newCenterX = item.x + item.width * 0.5 + Double(dw * 0.5 * sign)
                        copy.width = Double(targetW)
                        copy.x = newCenterX - Double(targetW) * 0.5
                        onUpdate(copy)
                        liveWidthDelta = 0
                        liveCenterShiftX = 0
                        isResizing = false
                    }
            )
    }

    private func boxCornerResizeHandle(signX: CGFloat, signY: CGFloat, dotColor: Color) -> some View {
        let hitSide = min(48 * handleScale, max(26, min(effectiveWidth, renderedBoxHeight) * 0.40))
        return ProdraftsSelectionDot(color: dotColor, size: 11 * min(1.3, handleScale))
            .frame(width: hitSide, height: hitSide)
            .contentShape(Circle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("CanvasObjectsSpace"))
                    .updating($isResizeGestureActive) { _, state, _ in
                        state = true
                    }
                    .onChanged { val in
                        isEditingText = false
                        isTextFieldFocused = false
                        isResizing = true
                        let anchorX = signX > 0 ? CGFloat(item.x) : CGFloat(item.x + item.width)
                        let anchorY = signY > 0 ? CGFloat(item.y) : CGFloat(item.y) + baseHeight
                        let cornerX = signX > 0 ? CGFloat(item.x + item.width) : CGFloat(item.x)
                        let cornerY = signY > 0 ? CGFloat(item.y) + baseHeight : CGFloat(item.y)
                        let desiredW = ((val.location.x + (cornerX - val.startLocation.x)) - anchorX) * signX
                        let desiredH = ((val.location.y + (cornerY - val.startLocation.y)) - anchorY) * signY
                        let targetW = max(120, min(1100, desiredW))
                        let targetH = max(48, min(1100, desiredH))
                        liveWidthDelta = targetW - CGFloat(item.width)
                        liveHeightDelta = targetH - baseHeight
                        liveCenterShiftX = liveWidthDelta * 0.5 * signX
                        liveCenterShiftY = liveHeightDelta * 0.5 * signY
                    }
                    .onEnded { _ in
                        var copy = item
                        let newW = max(120, min(1100, item.width + Double(liveWidthDelta)))
                        let newH = max(48, min(1100, Double(baseHeight) + Double(liveHeightDelta)))
                        let newCenterX = item.x + item.width * 0.5 + Double(liveCenterShiftX)
                        let newCenterY = item.y + Double(baseHeight) * 0.5 + Double(liveCenterShiftY)
                        copy.width = newW
                        copy.height = newH
                        copy.x = newCenterX - newW * 0.5
                        copy.y = newCenterY - newH * 0.5
                        onUpdate(copy)
                        liveWidthDelta = 0
                        liveHeightDelta = 0
                        liveCenterShiftX = 0
                        liveCenterShiftY = 0
                        isResizing = false
                    }
            )
    }
}
