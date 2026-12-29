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
    var hitTestRegistry: CanvasHitTestRegistry? = nil

    @State private var asyncLoadedImage: UIImage? = nil
    @State private var liveOpacityOverride: Double? = nil
    @State private var moveOffset: CGSize = .zero
    @State private var isDraggingMove = false
    @State private var liveRectDelta: CanvasResizeDelta = .zero
    @State private var liveRotationDelta: Double = 0
    @State private var isRotating = false
    @State private var isResizing = false
    @State private var showStyleBar = false

    private let handlePad: CGFloat = 46

    private var resolvedImage: UIImage? {
        image ?? asyncLoadedImage
    }

    private var handleScale: CGFloat {
        max(0.28, min(1.85, 1.0 / max(0.35, canvasZoomScale)))
    }

    private var effectiveW: CGFloat { max(48, min(2400, CGFloat(item.width) + liveRectDelta.widthDelta)) }
    private var effectiveH: CGFloat { max(48, min(2400, CGFloat(item.height) + liveRectDelta.heightDelta)) }
    /// Hit side is computed strictly from static `item` dimensions so it stays 100% immutable mid-drag
    /// (preventing handle layout churn while shrinking) and shrinks only after commit so tiny cards never overlap corners.
    private var cornerHitSide: CGFloat {
        min(48 * handleScale, max(24, min(CGFloat(item.width), CGFloat(item.height)) * 0.44))
    }
    private var rotateHitSide: CGFloat {
        min(44 * handleScale, max(24, CGFloat(item.height) * 0.44))
    }
    private var effectiveRotation: Double { item.rotationDegrees + liveRotationDelta }
    private var effectiveRadius: CGFloat {
        globalRoundedCorners ? CGFloat(item.cornerRadius) : 0
    }
    private var isActivelyTransforming: Bool {
        isDraggingMove || isResizing || isRotating
    }

    var body: some View {
        let centerX = CGFloat(item.x) + CGFloat(item.width) * 0.5 + moveOffset.width + liveRectDelta.centerShiftX
        let centerY = CGFloat(item.y) + CGFloat(item.height) * 0.5 + moveOffset.height + liveRectDelta.centerShiftY

        let targetPxBucket = DraftStore.mediaDimensionBucket(
            for: max(800, min(2600, max(CGFloat(item.width), CGFloat(item.height)) * max(1.6, min(3.0, canvasZoomScale * 2.0))))
        )
        return ZStack {
            rotatableImageStage(centerX: centerX, centerY: centerY)
            transformReadoutPill
            floatingToolbarOverlay
        }
        .position(x: centerX, y: centerY)
        .transaction { txn in
            if isActivelyTransforming { txn.animation = nil }
        }
        .task(id: "\(item.fileName)#\(targetPxBucket)") {
            guard let loader = loadImageAsync else { return }
            let loaded = await loader(item.fileName, CGFloat(targetPxBucket))
            if !Task.isCancelled, let loaded {
                asyncLoadedImage = loaded
            }
        }
        .onDisappear {
            asyncLoadedImage = nil
            liveOpacityOverride = nil
        }
        .zIndex(isSelected ? 50 : 1)
    }

    private func rotatableImageStage(centerX: CGFloat, centerY: CGFloat) -> some View {
        let rotHandleDist = max(24, cornerHitSide * 0.5 + 14)
        let stagePadX = max(handlePad, rotHandleDist + rotateHitSide * 0.5 + 10)
        let stageW = effectiveW + stagePadX * 2
        let stageH = effectiveH + handlePad * 2
        let registry = hitTestRegistry

        return ZStack {
            // Core image + native UIKit world-drag (yields cleanly to 2-finger pinch/pan!)
            imageBodyView
                .frame(width: effectiveW, height: effectiveH)
                .contentShape(Rectangle())
                .overlay {
                    if isCanvasSelectMode && !isResizing && !isRotating {
                        CanvasWorldDragOverlay(
                            worldViewProvider: { registry?.canvasWorldView },
                            slopThreshold: 6.5,
                            onBegan: { _ in
                                if !isSelected { onSelect() }
                                isDraggingMove = true
                                moveOffset = .zero
                            },
                            onChanged: { startWorld, currentWorld in
                                guard isCanvasSelectMode && !isResizing && !isRotating else { return }
                                isDraggingMove = true
                                moveOffset = CGSize(width: currentWorld.x - startWorld.x, height: currentWorld.y - startWorld.y)
                            },
                            onEnded: { startWorld, finalWorld in
                                isDraggingMove = false
                                var copy = item
                                copy.x += Double(finalWorld.x - startWorld.x)
                                copy.y += Double(finalWorld.y - startWorld.y)
                                onUpdate(copy)
                                moveOffset = .zero
                            },
                            onCancelled: {
                                isDraggingMove = false
                                moveOffset = .zero
                            }
                        )
                    }
                }
                .onTapGesture {
                    guard isCanvasSelectMode else { return }
                    withAnimation(InkMotion.popover) {
                        onSelect()
                    }
                }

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
                    .position(x: stagePadX, y: handlePad)
                cornerHandle(corner: .topTrailing)
                    .position(x: stagePadX + effectiveW, y: handlePad)
                cornerHandle(corner: .bottomLeading)
                    .position(x: stagePadX, y: handlePad + effectiveH)
                cornerHandle(corner: .bottomTrailing)
                    .position(x: stagePadX + effectiveW, y: handlePad + effectiveH)

                rotationHandleView
                    .position(x: stagePadX + effectiveW + rotHandleDist, y: handlePad + effectiveH * 0.5)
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
        .opacity(liveOpacityOverride ?? item.opacity)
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
        let shownOpacity = liveOpacityOverride ?? item.opacity
        return HStack(spacing: 12) {
            HStack(spacing: 6) {
                Text("透明度")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: { liveOpacityOverride ?? item.opacity },
                        set: { val in
                            liveOpacityOverride = val
                        }
                    ),
                    in: 0.2...1.0,
                    onEditingChanged: { editing in
                        if !editing, let committed = liveOpacityOverride {
                            var copy = item
                            copy.opacity = committed
                            onUpdate(copy)
                            liveOpacityOverride = nil
                        }
                    }
                )
                .frame(width: 100)
                Text("\(Int((shownOpacity * 100).rounded()))%")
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

    // MARK: - Native UIKit Canvas-World Corner Resize & 360-Degree Vector Orange Rotation Handles

    private enum ResizeCorner { case topLeading, topTrailing, bottomLeading, bottomTrailing }

    private func cornerHandle(corner: ResizeCorner) -> some View {
        let signX: CGFloat = (corner == .topTrailing || corner == .bottomTrailing) ? 1 : -1
        let signY: CGFloat = (corner == .bottomLeading || corner == .bottomTrailing) ? 1 : -1
        let origCX = CGFloat(item.x) + CGFloat(item.width) * 0.5
        let origCY = CGFloat(item.y) + CGFloat(item.height) * 0.5
        let origW = max(48, CGFloat(item.width))
        let origH = max(48, CGFloat(item.height))
        let rot = item.rotationDegrees
        let locked = item.isAspectLocked
        let registry = hitTestRegistry

        return ProdraftsSelectionDot(color: Color(hex: "#007AFF"), size: 11 * min(1.3, handleScale))
            .frame(width: cornerHitSide, height: cornerHitSide)
            .overlay(
                CanvasWorldDragOverlay(
                    worldViewProvider: { registry?.canvasWorldView },
                    onBegan: { _ in
                        isResizing = true
                        liveRectDelta = .zero
                    },
                    onChanged: { startWorld, currentWorld in
                        isResizing = true
                        liveRectDelta = CanvasResizeMath.monotonicCornerDelta(
                            centerX: origCX,
                            centerY: origCY,
                            origWidth: origW,
                            origHeight: origH,
                            rotationDegrees: rot,
                            signX: signX,
                            signY: signY,
                            startWorld: startWorld,
                            currentWorld: currentWorld,
                            minWidth: 48,
                            maxWidth: 2400,
                            minHeight: 48,
                            maxHeight: 2400,
                            aspectLocked: locked
                        )
                    },
                    onEnded: { startWorld, finalWorld in
                        let delta = CanvasResizeMath.monotonicCornerDelta(
                            centerX: origCX,
                            centerY: origCY,
                            origWidth: origW,
                            origHeight: origH,
                            rotationDegrees: rot,
                            signX: signX,
                            signY: signY,
                            startWorld: startWorld,
                            currentWorld: finalWorld,
                            minWidth: 48,
                            maxWidth: 2400,
                            minHeight: 48,
                            maxHeight: 2400,
                            aspectLocked: locked
                        )
                        var copy = item
                        let newW = max(48, min(2400, item.width + Double(delta.widthDelta)))
                        let newH = max(48, min(2400, item.height + Double(delta.heightDelta)))
                        let newCenterX = item.x + item.width * 0.5 + Double(delta.centerShiftX)
                        let newCenterY = item.y + item.height * 0.5 + Double(delta.centerShiftY)
                        copy.width = newW
                        copy.height = newH
                        copy.x = newCenterX - newW * 0.5
                        copy.y = newCenterY - newH * 0.5
                        onUpdate(copy)
                        liveRectDelta = .zero
                        isResizing = false
                    },
                    onCancelled: {
                        liveRectDelta = .zero
                        isResizing = false
                    }
                )
            )
    }

    private var rotationHandleView: some View {
        let origCX = CGFloat(item.x) + CGFloat(item.width) * 0.5
        let origCY = CGFloat(item.y) + CGFloat(item.height) * 0.5
        let registry = hitTestRegistry

        return HStack(spacing: 0) {
            Rectangle()
                .fill(Color(hex: "#007AFF").opacity(0.45))
                .frame(width: 14, height: 1.5)
            ProdraftsSelectionDot(color: Color(hex: "#FF9500"), size: 11 * min(1.3, handleScale))
        }
        .frame(width: rotateHitSide, height: rotateHitSide)
        .overlay(
            CanvasWorldDragOverlay(
                worldViewProvider: { registry?.canvasWorldView },
                onBegan: { _ in
                    isRotating = true
                    liveRotationDelta = 0
                },
                onChanged: { startWorld, currentWorld in
                    isRotating = true
                    let startAngle = Double(atan2(startWorld.y - origCY, startWorld.x - origCX) * 180 / .pi)
                    let currentAngle = Double(atan2(currentWorld.y - origCY, currentWorld.x - origCX) * 180 / .pi)
                    let delta = currentAngle - startAngle
                    let rawTotal = item.rotationDegrees + delta
                    liveRotationDelta = snappedAngle(rawTotal) - item.rotationDegrees
                },
                onEnded: { startWorld, finalWorld in
                    let startAngle = Double(atan2(startWorld.y - origCY, startWorld.x - origCX) * 180 / .pi)
                    let finalAngle = Double(atan2(finalWorld.y - origCY, finalWorld.x - origCX) * 180 / .pi)
                    let rawTotal = item.rotationDegrees + (finalAngle - startAngle)
                    var copy = item
                    copy.rotationDegrees = normalizedDegrees(snappedAngle(rawTotal))
                    onUpdate(copy)
                    liveRotationDelta = 0
                    isRotating = false
                },
                onCancelled: {
                    liveRotationDelta = 0
                    isRotating = false
                }
            )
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
    var hitTestRegistry: CanvasHitTestRegistry? = nil

    @State private var localText: String = ""
    @State private var isEditingText = false
    @State private var isDeleted = false
    @State private var measuredBoxHeight: CGFloat = 0
    @State private var frozenResizeOrigH: CGFloat? = nil
    @FocusState private var isTextFieldFocused: Bool
    @State private var moveOffset: CGSize = .zero
    @State private var isDraggingMove = false
    @State private var liveWidthDelta: CGFloat = 0
    @State private var liveHeightDelta: CGFloat = 0
    @State private var liveCenterShiftX: CGFloat = 0
    @State private var liveCenterShiftY: CGFloat = 0
    @State private var isResizing = false
    @State private var liveFontSizeOverride: Double? = nil
    @State private var activeSubPanel: TextSubPanel? = nil
    @GestureState private var isMoveGestureActive = false

    private enum TextSubPanel { case color, fontSize, style }

    private let handlePad: CGFloat = 44
    private let textColors = ["#1C1C1E", "#007AFF", "#FF3B30", "#34C759", "#FF9500", "#AF52DE", "#FFFFFF"]
    private let stickyColors = ["#FFF3B0", "#D8F5E3", "#FFE0EC", "#DCEEFF", "#FFFFFF", "#EDE4FF"]

    private var handleScale: CGFloat {
        max(0.28, min(1.85, 1.0 / max(0.35, canvasZoomScale)))
    }

    private var displayedFontSize: Double {
        liveFontSizeOverride ?? item.fontSize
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
        let displayH = renderedBoxHeight
        let centerX = CGFloat(item.x) + CGFloat(item.width) * 0.5 + moveOffset.width + liveCenterShiftX
        let centerY = CGFloat(item.y) + displayH * 0.5 + moveOffset.height + liveCenterShiftY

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
        .onDisappear {
            hitTestRegistry?.measuredRects.removeValue(forKey: item.id)
            liveFontSizeOverride = nil
            if !isDeleted && (isEditingText || localText != item.text) {
                commitTextEdit()
            }
        }
    }

    // CRITICAL: Single-tap selects (renders pure Text -> ZERO TextField/Scribble stealing corner or move drags!).
    // Double-tap OR tap "编辑" (pencil) in top bar activates TextField; while editing, outer drag yields to subviews without destroying view identity!
    private var cardWithHandlesView: some View {
        let editingActive = isCanvasSelectMode && isSelected && isEditingText
        let registry = hitTestRegistry

        return textContentBox
            .contentShape(Rectangle())
            .overlay {
                if isCanvasSelectMode && !editingActive && !isResizing {
                    CanvasWorldDragOverlay(
                        worldViewProvider: { registry?.canvasWorldView },
                        slopThreshold: 6.5,
                        onBegan: { _ in
                            if !isSelected { onSelect() }
                            isDraggingMove = true
                            moveOffset = .zero
                        },
                        onChanged: { startWorld, currentWorld in
                            guard isCanvasSelectMode && !isEditingText else { return }
                            isDraggingMove = true
                            moveOffset = CGSize(width: currentWorld.x - startWorld.x, height: currentWorld.y - startWorld.y)
                        },
                        onEnded: { startWorld, finalWorld in
                            isDraggingMove = false
                            var copy = item
                            copy.x += Double(finalWorld.x - startWorld.x)
                            copy.y += Double(finalWorld.y - startWorld.y)
                            onUpdate(copy)
                            moveOffset = .zero
                        },
                        onCancelled: {
                            isDraggingMove = false
                            moveOffset = .zero
                        }
                    )
                }
            }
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
            .padding(handlePad)
            .overlay {
                if isCanvasSelectMode && isSelected && !isEditingText {
                    selectionHandlesOverlay
                }
            }
            .rotationEffect(.degrees(item.rotationDegrees))
    }

    private var textContentBox: some View {
        let cornerRadius: CGFloat = (item.isSticky || item.cardTitle != nil) ? 16 : 10
        let showBlueBorder = isCanvasSelectMode && isSelected
        let isStudyCard = (item.cardTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
        let accentColor = Color(hex: item.cardAccentHex ?? "#007AFF")
        let fillColor: Color = item.isSticky ? Color(hex: item.stickyColorHex).opacity(0.97) : (showBlueBorder ? Color.white.opacity(0.06) : .clear)
        let shadowColor: Color = item.isSticky ? Color.black.opacity(0.10) : .clear
        let borderColor: Color = showBlueBorder
            ? (isEditingText ? Color(hex: "#34C759") : Color(hex: "#007AFF"))
            : (isStudyCard ? accentColor.opacity(0.28) : (item.isSticky ? Color.black.opacity(0.06) : .clear))
        let borderWidth: CGFloat = showBlueBorder ? 1.8 : (isStudyCard ? 1.2 : 1.0)
        let textFont = Font.system(size: CGFloat(displayedFontSize), weight: item.isBold ? .bold : .regular, design: fontDesign)
        let placeholder = item.isSticky ? "输入便签内容..." : "输入文字..."

        return Group {
            if showBlueBorder && isEditingText {
                VStack(alignment: .leading, spacing: 8) {
                    if let title = item.cardTitle, !title.isEmpty {
                        studyCardHeaderStrip(title: title, accent: accentColor, iconName: item.cardIconName ?? "bookmark.fill")
                    }
                    TextField(placeholder, text: $localText, axis: .vertical)
                        .font(textFont)
                        .underline(item.isUnderlined)
                        .foregroundStyle(Color(hex: item.colorHex))
                        .textFieldStyle(.plain)
                        .focused($isTextFieldFocused)
                }
            } else if let title = item.cardTitle, !title.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    studyCardHeaderStrip(title: title, accent: accentColor, iconName: item.cardIconName ?? "bookmark.fill")
                    studyCardFormattedBody(bodyText: item.text, fontSize: CGFloat(displayedFontSize), inkColor: Color(hex: item.colorHex), accent: accentColor)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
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
        .padding(.leading, isStudyCard ? 18 : 14)
        .padding(.trailing, 14)
        .padding(.vertical, 12)
        .frame(minWidth: effectiveWidth, maxWidth: effectiveWidth, minHeight: effectiveMinHeight, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(fillColor)
                .shadow(color: shadowColor, radius: 10, y: 4)
        )
        .overlay(alignment: .leading) {
            if isStudyCard {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(accentColor.opacity(0.86))
                    .frame(width: 4.5)
                    .padding(.vertical, 10)
                    .padding(.leading, 6)
            }
        }
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        let h = geo.size.height
                        if h.isFinite && h > 10 && abs(measuredBoxHeight - h) > 1 {
                            measuredBoxHeight = h
                        }
                        let frame = geo.frame(in: .named("CanvasObjectsSpace"))
                        if frame.width > 10 && frame.height > 10 && frame.origin.x.isFinite && frame.origin.y.isFinite {
                            hitTestRegistry?.measuredRects[item.id] = frame
                        }
                    }
                    .onChange(of: geo.size.height) { _, h in
                        if h.isFinite && h > 10 && abs(measuredBoxHeight - h) > 1 {
                            measuredBoxHeight = h
                        }
                    }
                    .onChange(of: geo.frame(in: .named("CanvasObjectsSpace"))) { _, frame in
                        if frame.width > 10 && frame.height > 10 && frame.origin.x.isFinite && frame.origin.y.isFinite {
                            if let existing = hitTestRegistry?.measuredRects[item.id],
                               abs(existing.minX - frame.minX) < 1,
                               abs(existing.minY - frame.minY) < 1,
                               abs(existing.width - frame.width) < 1,
                               abs(existing.height - frame.height) < 1 {
                                return
                            }
                            hitTestRegistry?.measuredRects[item.id] = frame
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
        let edgeHitSide = min(48 * handleScale, max(24, CGFloat(item.width) * 0.36))
        let cornerHit = min(48 * handleScale, max(24, min(CGFloat(item.width), max(baseHeight, measuredBoxHeight)) * 0.40))
        let edgeInset = handlePad - edgeHitSide * 0.5
        let cornerInset = handlePad - cornerHit * 0.5
        return ZStack {
            edgeWidthHandle(isRight: false)
                .frame(maxWidth: .infinity, alignment: .leading)
                .offset(x: edgeInset)

            edgeWidthHandle(isRight: true)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .offset(x: -edgeInset)

            boxCornerResizeHandle(signX: -1, signY: -1, dotColor: Color(hex: "#007AFF"))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .offset(x: cornerInset, y: cornerInset)

            boxCornerResizeHandle(signX: 1, signY: -1, dotColor: Color(hex: "#007AFF"))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .offset(x: -cornerInset, y: cornerInset)

            boxCornerResizeHandle(signX: -1, signY: 1, dotColor: Color(hex: "#007AFF"))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .offset(x: cornerInset, y: -cornerInset)

            boxCornerResizeHandle(signX: 1, signY: 1, dotColor: Color(hex: "#34C759"))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .offset(x: -cornerInset, y: -cornerInset)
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
                        get: { liveFontSizeOverride ?? item.fontSize },
                        set: { val in
                            liveFontSizeOverride = val.rounded()
                        }
                    ),
                    in: 12...56,
                    step: 1,
                    onEditingChanged: { editing in
                        if !editing, let committed = liveFontSizeOverride {
                            var copy = itemWithPendingText()
                            copy.fontSize = committed
                            onUpdate(copy)
                            liveFontSizeOverride = nil
                        }
                    }
                )
                .frame(width: 130)

                Button {
                    var copy = itemWithPendingText()
                    copy.fontSize = min(56, (liveFontSizeOverride ?? copy.fontSize) + 2)
                    liveFontSizeOverride = nil
                    onUpdate(copy)
                } label: {
                    Image(systemName: "plus")
                        .font(.caption.bold())
                        .frame(width: 28, height: 28)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.tactile(0.90))

                Text("\(Int(displayedFontSize.rounded()))pt")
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

    // MARK: - Zero-Drift Native UIKit Canvas-World Resize Handles

    private func edgeWidthHandle(isRight: Bool) -> some View {
        let sign: CGFloat = isRight ? 1 : -1
        let origW = CGFloat(item.width)
        let origH = baseHeight
        let origCX = CGFloat(item.x) + origW * 0.5
        let origCY = CGFloat(item.y) + origH * 0.5
        let rot = item.rotationDegrees
        let hitSide = min(48 * handleScale, max(24, origW * 0.36))
        let registry = hitTestRegistry

        return ProdraftsSelectionDot(color: Color(hex: "#007AFF"), size: 11 * min(1.3, handleScale))
            .frame(width: hitSide, height: hitSide)
            .overlay(
                CanvasWorldDragOverlay(
                    worldViewProvider: { registry?.canvasWorldView },
                    onBegan: { _ in
                        isEditingText = false
                        isTextFieldFocused = false
                        isResizing = true
                    },
                    onChanged: { startWorld, currentWorld in
                        isEditingText = false
                        isTextFieldFocused = false
                        isResizing = true
                        let delta = CanvasResizeMath.monotonicCornerDelta(
                            centerX: origCX,
                            centerY: origCY,
                            origWidth: origW,
                            origHeight: origH,
                            rotationDegrees: rot,
                            signX: sign,
                            signY: 0,
                            startWorld: startWorld,
                            currentWorld: currentWorld,
                            minWidth: 120,
                            maxWidth: 1100,
                            minHeight: 48,
                            maxHeight: 1100,
                            aspectLocked: false
                        )
                        liveWidthDelta = delta.widthDelta
                        liveCenterShiftX = delta.centerShiftX
                        liveCenterShiftY = delta.centerShiftY
                    },
                    onEnded: { startWorld, finalWorld in
                        let delta = CanvasResizeMath.monotonicCornerDelta(
                            centerX: origCX,
                            centerY: origCY,
                            origWidth: origW,
                            origHeight: origH,
                            rotationDegrees: rot,
                            signX: sign,
                            signY: 0,
                            startWorld: startWorld,
                            currentWorld: finalWorld,
                            minWidth: 120,
                            maxWidth: 1100,
                            minHeight: 48,
                            maxHeight: 1100,
                            aspectLocked: false
                        )
                        var copy = item
                        let targetW = max(120, min(1100, origW + delta.widthDelta))
                        let newCenterX = item.x + item.width * 0.5 + Double(delta.centerShiftX)
                        let newCenterY = item.y + Double(origH) * 0.5 + Double(delta.centerShiftY)
                        copy.width = Double(targetW)
                        copy.x = newCenterX - Double(targetW) * 0.5
                        copy.y = newCenterY - Double(origH) * 0.5
                        onUpdate(copy)
                        liveWidthDelta = 0
                        liveCenterShiftX = 0
                        liveCenterShiftY = 0
                        isResizing = false
                    },
                    onCancelled: {
                        liveWidthDelta = 0
                        liveCenterShiftX = 0
                        liveCenterShiftY = 0
                        isResizing = false
                    }
                )
            )
    }

    private func boxCornerResizeHandle(signX: CGFloat, signY: CGFloat, dotColor: Color) -> some View {
        let origW = CGFloat(item.width)
        let origH = frozenResizeOrigH ?? renderedBoxHeight
        let origCX = CGFloat(item.x) + origW * 0.5
        let rot = item.rotationDegrees
        let hitSide = min(48 * handleScale, max(24, min(origW, max(origH, measuredBoxHeight)) * 0.40))
        let registry = hitTestRegistry

        return ProdraftsSelectionDot(color: dotColor, size: 11 * min(1.3, handleScale))
            .frame(width: hitSide, height: hitSide)
            .overlay(
                CanvasWorldDragOverlay(
                    worldViewProvider: { registry?.canvasWorldView },
                    onBegan: { _ in
                        isEditingText = false
                        isTextFieldFocused = false
                        frozenResizeOrigH = renderedBoxHeight
                        isResizing = true
                    },
                    onChanged: { startWorld, currentWorld in
                        let lockedH = frozenResizeOrigH ?? renderedBoxHeight
                        let lockedCY = CGFloat(item.y) + lockedH * 0.5
                        // Floor height to measured content height when shrinking vertically so the card never drifts away from anchored edge!
                        let safeMinH = max(48, min(lockedH, measuredBoxHeight))
                        isEditingText = false
                        isTextFieldFocused = false
                        isResizing = true
                        let delta = CanvasResizeMath.monotonicCornerDelta(
                            centerX: origCX,
                            centerY: lockedCY,
                            origWidth: origW,
                            origHeight: lockedH,
                            rotationDegrees: rot,
                            signX: signX,
                            signY: signY,
                            startWorld: startWorld,
                            currentWorld: currentWorld,
                            minWidth: 120,
                            maxWidth: 1100,
                            minHeight: safeMinH,
                            maxHeight: 1600,
                            aspectLocked: false
                        )
                        liveWidthDelta = delta.widthDelta
                        liveHeightDelta = (lockedH - baseHeight) + delta.heightDelta
                        liveCenterShiftX = delta.centerShiftX
                        liveCenterShiftY = delta.centerShiftY
                    },
                    onEnded: { startWorld, finalWorld in
                        let lockedH = frozenResizeOrigH ?? renderedBoxHeight
                        let lockedCY = CGFloat(item.y) + lockedH * 0.5
                        let safeMinH = max(48, min(lockedH, measuredBoxHeight))
                        let delta = CanvasResizeMath.monotonicCornerDelta(
                            centerX: origCX,
                            centerY: lockedCY,
                            origWidth: origW,
                            origHeight: lockedH,
                            rotationDegrees: rot,
                            signX: signX,
                            signY: signY,
                            startWorld: startWorld,
                            currentWorld: finalWorld,
                            minWidth: 120,
                            maxWidth: 1100,
                            minHeight: safeMinH,
                            maxHeight: 1600,
                            aspectLocked: false
                        )
                        var copy = item
                        let newW = max(120, min(1100, item.width + Double(delta.widthDelta)))
                        let newH = max(Double(safeMinH), min(1600, Double(lockedH) + Double(delta.heightDelta)))
                        let newCenterX = item.x + item.width * 0.5 + Double(delta.centerShiftX)
                        let newCenterY = item.y + Double(lockedH) * 0.5 + Double(delta.centerShiftY)
                        copy.width = newW
                        copy.height = newH
                        copy.x = newCenterX - newW * 0.5
                        copy.y = newCenterY - newH * 0.5
                        onUpdate(copy)
                        liveWidthDelta = 0
                        liveHeightDelta = 0
                        liveCenterShiftX = 0
                        liveCenterShiftY = 0
                        frozenResizeOrigH = nil
                        isResizing = false
                    },
                    onCancelled: {
                        liveWidthDelta = 0
                        liveHeightDelta = 0
                        liveCenterShiftX = 0
                        liveCenterShiftY = 0
                        frozenResizeOrigH = nil
                        isResizing = false
                    }
                )
            )
    }

    // MARK: - Structured AI Study Card Canvas Presentation

    private func studyCardHeaderStrip(title: String, accent: Color, iconName: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: iconName)
                .font(.system(size: max(12, CGFloat(item.fontSize) * 0.68), weight: .bold))
                .foregroundStyle(accent)
                .frame(width: max(24, CGFloat(item.fontSize) * 1.25), height: max(24, CGFloat(item.fontSize) * 1.25))
                .background(accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            Text(title)
                .font(.system(size: max(15, CGFloat(item.fontSize) * 0.96), weight: .bold, design: fontDesign))
                .foregroundStyle(accent)
                .lineLimit(2)

            Spacer(minLength: 4)

            Text("AI 卡片")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(accent.opacity(0.85))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(accent.opacity(0.12), in: Capsule())
        }
        .padding(.bottom, 2)
    }

    private enum CanvasStudyLine {
        case formula(String)
        case step(Int, String)
        case bullet(String)
        case text(String)
    }

    private static let studyStepRegex = try? NSRegularExpression(pattern: #"^(\d{1,2})[\.、\)]\s+(.+)$"#)

    private func parseStudyCardLines(_ raw: String) -> [CanvasStudyLine] {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var result: [CanvasStudyLine] = []
        var inMath = false
        var mathBuf: [String] = []
        let stepRegex = Self.studyStepRegex

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if inMath {
                if trimmed == "$$" || trimmed == "\\]" {
                    let body = mathBuf.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !body.isEmpty { result.append(.formula(body)) }
                    mathBuf.removeAll()
                    inMath = false
                } else {
                    mathBuf.append(line)
                }
                continue
            }
            if trimmed == "$$" || trimmed == "\\[" {
                inMath = true
                continue
            }
            if trimmed.hasPrefix("$$") && trimmed.hasSuffix("$$") && trimmed.count > 4 {
                let inner = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
                if !inner.isEmpty { result.append(.formula(inner)) }
                continue
            }
            if trimmed.hasPrefix("\\[") && trimmed.hasSuffix("\\]") && trimmed.count > 4 {
                let inner = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
                if !inner.isEmpty { result.append(.formula(inner)) }
                continue
            }
            if trimmed.hasPrefix("\\(") && trimmed.hasSuffix("\\)") && trimmed.count > 4 {
                let inner = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
                if !inner.isEmpty && !inner.contains("\\(") {
                    result.append(.formula(inner))
                    continue
                }
            }
            if trimmed.hasPrefix("$") && trimmed.hasSuffix("$") && trimmed.count > 2 {
                let inner = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                if !inner.isEmpty && !inner.contains("$") {
                    result.append(.formula(inner))
                    continue
                }
            }
            if trimmed.isEmpty { continue }
            if let rx = stepRegex {
                let ns = trimmed as NSString
                if let m = rx.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)),
                   m.numberOfRanges >= 3,
                   let num = Int(ns.substring(with: m.range(at: 1))) {
                    result.append(.step(num, ns.substring(with: m.range(at: 2))))
                    continue
                }
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                result.append(.bullet(String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)))
                continue
            }
            result.append(.text(trimmed))
        }
        if inMath && !mathBuf.isEmpty {
            result.append(.formula(mathBuf.joined(separator: "\n")))
        }
        return result
    }

    private func studyCardFormattedBody(bodyText: String, fontSize: CGFloat, inkColor: Color, accent: Color) -> some View {
        let parsed = parseStudyCardLines(bodyText)
        let bodyFontSize = max(13, fontSize * 0.86)
        return VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(parsed.enumerated()), id: \.offset) { _, entry in
                switch entry {
                case .formula(let latex):
                    ScrollView(.horizontal, showsIndicators: false) {
                        NativeMathFormulaView(
                            formula: latex,
                            fontSize: max(15.5, bodyFontSize * 1.15),
                            textColor: accent
                        )
                        .padding(.vertical, 3)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        (isDarkCanvas && !item.isSticky) ? Color.white.opacity(0.08) : Color.white.opacity(0.78),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(accent.opacity(0.24), lineWidth: 0.8)
                    )

                case .step(let num, let content):
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(num)")
                            .font(.system(size: max(10, bodyFontSize * 0.68), weight: .bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .frame(width: max(18, bodyFontSize * 1.15), height: max(18, bodyFontSize * 1.15))
                            .background(accent.gradient, in: Circle())
                            .padding(.top, 2)
                        InlineMathRichTextView(
                            text: content,
                            fontSize: bodyFontSize,
                            baseWeight: item.isBold ? .bold : .regular,
                            fontDesign: fontDesign,
                            textColor: inkColor,
                            mathColor: accent
                        )
                    }

                case .bullet(let content):
                    HStack(alignment: .top, spacing: 7) {
                        Circle()
                            .fill(accent)
                            .frame(width: 5.5, height: 5.5)
                            .padding(.top, bodyFontSize * 0.48)
                        InlineMathRichTextView(
                            text: content,
                            fontSize: bodyFontSize,
                            baseWeight: item.isBold ? .bold : .regular,
                            fontDesign: fontDesign,
                            textColor: inkColor,
                            mathColor: accent
                        )
                    }

                case .text(let content):
                    InlineMathRichTextView(
                        text: content,
                        fontSize: bodyFontSize,
                        baseWeight: item.isBold ? .bold : .regular,
                        fontDesign: fontDesign,
                        textColor: inkColor,
                        mathColor: accent
                    )
                }
            }
        }
    }
}
