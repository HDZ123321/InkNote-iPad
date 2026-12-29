import SwiftUI
import UIKit

// MARK: - Anchor Preference Key for Pixel-Exact Cubic Bezier Branches & Top-Layer Quick-Add Arrows

private struct MindMapNodeBoundsKey: PreferenceKey {
    static var defaultValue: [UUID: Anchor<CGRect>] = [:]
    static func reduce(value: inout [UUID: Anchor<CGRect>], nextValue: () -> [UUID: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

// MARK: - Prodrafts-Style Minimalist Vector Bezier Mind Map
// - True vector typography & Bezier scaling (NO .scaleEffect -> 100% razor-sharp at 240% map scale & 500% canvas zoom!)
// - Top-overlay quick-add arrows via overlayPreferenceValue (ALWAYS above sibling nodes, 100% hittable!)
// - Zero-ghosting "CanvasObjectsSpace" move, whole-map 4-corner scale & node green font-size drag!

struct ProdraftsMindMapCard: View {
    let map: MindMapCanvasItem
    let settings: AppSettings
    let isDarkCanvas: Bool
    let isCanvasSelectMode: Bool
    let isMapSelected: Bool
    let canvasZoomScale: CGFloat
    let hitTestRegistry: CanvasHitTestRegistry?
    let onSelectMap: () -> Void
    let onUpdateMap: (MindMapCanvasItem) -> Void
    let onDuplicateMap: () -> Void
    let onDeleteMap: () -> Void
    let onAskAI: (String) -> Void
    let onToast: (String) -> Void

    @State private var selectedNodeId: UUID? = nil
    @State private var editingNodeId: UUID? = nil
    @State private var focusRestoreToken: Int = 0
    @State private var moveOffset: CGSize = .zero
    @State private var isDraggingMap = false
    @State private var liveScaleDelta: CGFloat = 0
    @State private var isScalingMap = false
    @State private var frozenResizeHalfSize: CGSize? = nil
    @State private var treeMeasuredSize: CGSize = CGSize(width: 360, height: 220)
    @State private var deletingNodeIds: Set<UUID> = []
    @State private var liveNodeFontDelta: CGFloat = 0
    @State private var isScalingNodeFont = false
    @State private var activeNodePanel: NodeSubPanel? = nil
    @State private var pendingEditingTitle: (nodeId: UUID, text: String)? = nil
    @GestureState private var isScaleNodeFontGestureActive = false

    private enum NodeSubPanel { case color, fontSize, style }

    @State private var liveOriginShift: CGSize = .zero
    @State private var liveSliderFontOverride: (nodeId: UUID, size: Double)? = nil
    private let nodeColors = ["#1C1C1E", "#007AFF", "#FF3B30", "#34C759", "#FF9500", "#AF52DE", "#5AC8FA", "#FFFFFF"]
    private let branchPalette = ["#34C759", "#FF9500", "#AF52DE", "#FF2D55", "#007AFF", "#30B0C7"]
    private let wholeBoxHandlePad: CGFloat = 28

    private var handleScale: CGFloat {
        max(0.28, min(1.85, 1.0 / max(0.35, canvasZoomScale)))
    }

    private var effectiveScale: CGFloat {
        max(0.55, min(2.6, CGFloat(map.scale) + liveScaleDelta))
    }

    private var isWholeMapBoxVisible: Bool {
        isCanvasSelectMode && isMapSelected && selectedNodeId == nil
    }

    private var isActivelyTransforming: Bool {
        isDraggingMap || isScalingMap || isScalingNodeFont
    }

    private var selectedNodeInfo: (node: MindMapNode, isRoot: Bool, isLeftSide: Bool)? {
        guard let id = selectedNodeId else { return nil }
        return findNodeInfo(id: id, in: map.root, isRoot: true, inheritedLeft: false)
    }

    var body: some View {
        VStack(spacing: 12) {
            mindMapInteractiveStage
            floatingActionBar
        }
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        let rect = geo.frame(in: .named("CanvasObjectsSpace"))
                        if isValidMeasuredRect(rect) {
                            hitTestRegistry?.measuredRects[map.id] = rect
                        }
                    }
                    .onChange(of: geo.frame(in: .named("CanvasObjectsSpace"))) { _, newRect in
                        guard isValidMeasuredRect(newRect) else { return }
                        if let existing = hitTestRegistry?.measuredRects[map.id],
                           abs(existing.minX - newRect.minX) < 0.5,
                           abs(existing.minY - newRect.minY) < 0.5,
                           abs(existing.width - newRect.width) < 0.5,
                           abs(existing.height - newRect.height) < 0.5 {
                            return
                        }
                        hitTestRegistry?.measuredRects[map.id] = newRect
                    }
            }
        )
        .offset(x: CGFloat(map.x) + moveOffset.width + liveOriginShift.width, y: CGFloat(map.y) + moveOffset.height + liveOriginShift.height)
        .transaction { txn in
            if isActivelyTransforming { txn.animation = nil }
        }
        .zIndex(isMapSelected ? 55 : 3)
        .onChange(of: isMapSelected) { _, selected in
            if !selected {
                selectedNodeId = nil
                editingNodeId = nil
                activeNodePanel = nil
                pendingEditingTitle = nil
            }
        }
        .onChange(of: isScaleNodeFontGestureActive) { _, active in
            if !active && (isScalingNodeFont || liveNodeFontDelta != 0) {
                isScalingNodeFont = false
                liveNodeFontDelta = 0
            }
        }
        .onDisappear {
            hitTestRegistry?.measuredRects.removeValue(forKey: map.id)
        }
    }

    // MARK: - Stage (Tree + Whole-Map Blue Selection Box + 100%-Hittable Corner Scale Dots)
    // CRITICAL: Background tap and selection handles are attached via .background / .overlay
    // on mindMapTreeCanvas so they NEVER expand greedily to 6000x6000!

    private var mindMapInteractiveStage: some View {
        mindMapTreeCanvas
            .background(
                GeometryReader { treeGeo in
                    Color.clear
                        .onAppear {
                            if treeGeo.size.width > 20 && treeGeo.size.height > 20 {
                                treeMeasuredSize = treeGeo.size
                            }
                        }
                        .onChange(of: treeGeo.size) { _, newSize in
                            if !isScalingMap && newSize.width > 20 && newSize.height > 20 {
                                treeMeasuredSize = newSize
                            }
                        }
                }
            )
            .background {
                let registry = hitTestRegistry
                Color.clear
                    .contentShape(Rectangle())
                    .overlay {
                        if isCanvasSelectMode && editingNodeId == nil && !isScalingMap {
                            CanvasWorldDragOverlay(
                                worldViewProvider: { registry?.canvasWorldView },
                                slopThreshold: 6.5,
                                onBegan: { _ in
                                    if !isMapSelected { onSelectMap() }
                                    isDraggingMap = true
                                    moveOffset = .zero
                                },
                                onChanged: { startWorld, currentWorld in
                                    guard isCanvasSelectMode && editingNodeId == nil else { return }
                                    isDraggingMap = true
                                    moveOffset = CGSize(width: currentWorld.x - startWorld.x, height: currentWorld.y - startWorld.y)
                                },
                                onEnded: { startWorld, finalWorld in
                                    isDraggingMap = false
                                    var copy = map
                                    copy.x += Double(finalWorld.x - startWorld.x)
                                    copy.y += Double(finalWorld.y - startWorld.y)
                                    onUpdateMap(copy)
                                    moveOffset = .zero
                                },
                                onCancelled: {
                                    isDraggingMap = false
                                    moveOffset = .zero
                                }
                            )
                        }
                    }
                    .onTapGesture {
                        guard isCanvasSelectMode else { return }
                        withAnimation(InkMotion.popover) {
                            onSelectMap()
                            selectedNodeId = nil
                            editingNodeId = nil
                            activeNodePanel = nil
                        }
                    }
            }
            .padding(wholeBoxHandlePad)
            .overlay {
                if isWholeMapBoxVisible {
                    wholeMapSelectionOverlay
                }
            }
            .overlay(alignment: .top) {
                if isScalingMap {
                    Text("\(Int((effectiveScale * 100).rounded()))%")
                        .font(.caption2.bold().monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.black.opacity(0.74), in: Capsule())
                        .offset(y: -14)
                        .allowsHitTesting(false)
                }
            }
    }

    private var wholeMapSelectionOverlay: some View {
        let baseScale = CGFloat(map.scale)
        let measured = hitTestRegistry?.measuredRects[map.id]
        let baseHalfW = max(90, (measured?.width ?? (360 * baseScale)) * 0.5)
        let baseHalfH = max(70, (measured?.height ?? (220 * baseScale)) * 0.5)
        let hitSide = min(48 * handleScale, max(26, min(baseHalfW, baseHalfH) * 0.72))
        let inset = wholeBoxHandlePad - hitSide * 0.5
        return ZStack {
            Rectangle()
                .stroke(Color(hex: "#007AFF"), lineWidth: 1.5)
                .padding(wholeBoxHandlePad)
                .allowsHitTesting(false)

            wholeMapCornerHandle(signX: -1, signY: -1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .offset(x: inset, y: inset)

            wholeMapCornerHandle(signX: 1, signY: -1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .offset(x: -inset, y: inset)

            wholeMapCornerHandle(signX: -1, signY: 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .offset(x: inset, y: -inset)

            wholeMapCornerHandle(signX: 1, signY: 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .offset(x: -inset, y: -inset)
        }
    }

    @ViewBuilder
    private var floatingActionBar: some View {
        if isCanvasSelectMode && isMapSelected && !isDraggingMap && !isScalingMap {
            let barScale = max(0.32, min(1.75, 1.0 / max(0.35, canvasZoomScale)))
            Group {
                if let info = selectedNodeInfo {
                    VStack(spacing: 8) {
                        if let panel = activeNodePanel {
                            nodeSubPanelView(panel, node: info.node)
                                .transition(.inkMaterialize(anchor: .top))
                        }
                        nodeActionCapsule(node: info.node, isRoot: info.isRoot, isLeftSide: info.isLeftSide)
                    }
                    .transition(.inkMaterialize(anchor: .top))
                } else {
                    wholeMapActionCapsule
                        .transition(.inkMaterialize(anchor: .top))
                }
            }
            .scaleEffect(barScale, anchor: .top)
        }
    }

    // MARK: - Bidirectional Vector Tree Layout + Smooth Bezier S-Curves + Top-Overlay Quick-Add Arrows

    private var mindMapTreeCanvas: some View {
        let s = effectiveScale
        let leftChildren = map.root.children.filter { $0.side == "left" }
        let rightChildren = map.root.children.filter { $0.side != "left" }
        let rootHSpacing = 48 * s
        let rootVSpacing = max(24, settings.mindMapDensity.verticalSpacing + 12) * s

        return HStack(alignment: .center, spacing: rootHSpacing) {
            if !map.root.isCollapsed && !leftChildren.isEmpty {
                VStack(alignment: .trailing, spacing: rootVSpacing) {
                    ForEach(leftChildren) { child in
                        branchSubtree(node: child, isLeftSide: true, depth: 1)
                    }
                }
            }

            nodeView(node: map.root, isRoot: true, isLeftSide: false)

            if !map.root.isCollapsed && !rightChildren.isEmpty {
                VStack(alignment: .leading, spacing: rootVSpacing) {
                    ForEach(rightChildren) { child in
                        branchSubtree(node: child, isLeftSide: false, depth: 1)
                    }
                }
            }
        }
        // Generous inner padding guarantees all floating quick-add arrows stay 100% INSIDE hit-testing bounds!
        .padding(.horizontal, max(54, 48 * s))
        .padding(.vertical, max(48, 42 * s))
        .backgroundPreferenceValue(MindMapNodeBoundsKey.self) { anchors in
            if settings.mindMapShowConnectors {
                GeometryReader { proxy in
                    let maxDim = max(1, max(proxy.size.width, proxy.size.height))
                    let safeConnectorScale = min(2.0, 4096.0 / maxDim)
                    Canvas { ctx, _ in
                        drawConnections(from: map.root, anchors: anchors, proxy: proxy, ctx: &ctx, isRoot: true, isLeftSide: false)
                    }
                    .environment(\.displayScale, safeConnectorScale)
                }
                .allowsHitTesting(false)
            }
        }
        // CRITICAL: Selected node chrome, green font-scale dot & sky-blue quick-add arrows render in a TOP overlay
        // above EVERY node in the tree -> NEVER covered by sibling nodes, NEVER clipped, 100% instant tap response!
        .overlayPreferenceValue(MindMapNodeBoundsKey.self) { anchors in
            GeometryReader { proxy in
                if isCanvasSelectMode, isMapSelected,
                   let info = selectedNodeInfo,
                   let anchor = anchors[info.node.id] {
                    let rect = proxy[anchor]
                    selectedNodeFloatingControls(info: info, rect: rect)
                }
            }
        }
    }

    @ViewBuilder
    private func selectedNodeFloatingControls(
        info: (node: MindMapNode, isRoot: Bool, isLeftSide: Bool),
        rect: CGRect
    ) -> some View {
        let node = info.node
        let isRoot = info.isRoot
        let isLeft = info.isLeftSide
        let baseFontSize = CGFloat(node.fontSize ?? (isRoot ? 28 : 17))
        let arrowOffset: CGFloat = 28

        ZStack {
            // Blue selection frame & left/right anchor dots
            Rectangle()
                .stroke(Color(hex: "#007AFF"), lineWidth: 1.5)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .allowsHitTesting(false)

            ProdraftsSelectionDot(color: Color(hex: "#007AFF"), size: 8)
                .position(x: rect.minX, y: rect.midY)
                .allowsHitTesting(false)

            ProdraftsSelectionDot(color: Color(hex: "#007AFF"), size: 8)
                .position(x: rect.maxX, y: rect.midY)
                .allowsHitTesting(false)

            // Bottom-Right Green Dot: drag diagonally in unzoomed Canvas World coordinates to scale this node's font size!
            let registry = hitTestRegistry
            ProdraftsSelectionDot(color: Color(hex: "#34C759"), size: 11 * min(1.3, handleScale))
                .frame(width: 44 * handleScale, height: 44 * handleScale)
                .contentShape(Circle())
                .overlay(
                    CanvasWorldDragOverlay(
                        worldViewProvider: { registry?.canvasWorldView },
                        onBegan: { _ in
                            editingNodeId = nil
                            isScalingNodeFont = true
                            liveNodeFontDelta = 0
                        },
                        onChanged: { startWorld, currentWorld in
                            editingNodeId = nil
                            isScalingNodeFont = true
                            let dx = currentWorld.x - startWorld.x
                            let dy = currentWorld.y - startWorld.y
                            liveNodeFontDelta = (dx + dy) * 0.14 / max(0.55, effectiveScale)
                        },
                        onEnded: { _, _ in
                            let committed = max(12, min(52, (baseFontSize + liveNodeFontDelta).rounded()))
                            updateNode(id: node.id) { $0.fontSize = Double(committed) }
                            liveNodeFontDelta = 0
                            isScalingNodeFont = false
                        },
                        onCancelled: {
                            liveNodeFontDelta = 0
                            isScalingNodeFont = false
                        }
                    )
                )
                .position(x: rect.maxX, y: rect.maxY)

            // 1. Outward Child Quick-Add Arrow (Right on root & right-branch; Left on left-branch)
            quickAddNodeCircle(icon: isLeft ? "arrow.left" : "arrow.right") {
                addChild(to: node.id, side: isRoot ? "right" : (isLeft ? "left" : "right"))
            }
            .position(
                x: isLeft ? (rect.minX - arrowOffset) : (rect.maxX + arrowOffset),
                y: rect.midY
            )

            // 2. Root ALSO gets Left Quick-Add Arrow (bidirectional mind map!)
            if isRoot {
                quickAddNodeCircle(icon: "arrow.left") {
                    addChild(to: node.id, side: "left")
                }
                .position(x: rect.minX - arrowOffset, y: rect.midY)
            }

            // 3. Child nodes get Bottom Sibling Quick-Add Arrow (offset below green font dot to avoid overlap!)
            if !isRoot {
                quickAddNodeCircle(icon: "arrow.turn.down.right") {
                    addSibling(after: node.id)
                }
                .position(x: rect.midX, y: rect.maxY + max(28, 22 * handleScale))
            }
        }
    }

    private func quickAddNodeCircle(icon: String, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            ZStack {
                Circle()
                    .fill(Color(hex: "#589BFF"))
                    .frame(width: 26, height: 26)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.8))
                    .shadow(color: Color(hex: "#007AFF").opacity(0.32), radius: 5, y: 2)
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 40, height: 40)
            .contentShape(Circle())
        }
        .buttonStyle(.tactile(0.86))
    }

    private func branchSubtree(node: MindMapNode, isLeftSide: Bool, depth: Int) -> some View {
        let s = effectiveScale
        let hSpacing = 42 * s
        let vSpacing = max(16, settings.mindMapDensity.verticalSpacing + 4) * s
        return MindMapBranchSubtreeView(
            node: node,
            isLeftSide: isLeftSide,
            hSpacing: hSpacing,
            vSpacing: vSpacing
        ) { targetNode, targetLeft in
            nodeView(node: targetNode, isRoot: false, isLeftSide: targetLeft)
        }
    }

    private func drawConnections(
        from parent: MindMapNode,
        anchors: [UUID: Anchor<CGRect>],
        proxy: GeometryProxy,
        ctx: inout GraphicsContext,
        isRoot: Bool,
        isLeftSide: Bool
    ) {
        guard !parent.isCollapsed, let parentAnchor = anchors[parent.id] else { return }
        let pRect = proxy[parentAnchor]
        let strokeW = max(1.5, 1.85 * sqrt(effectiveScale))

        for child in parent.children {
            let childLeft = isRoot ? (child.side == "left") : isLeftSide
            guard let childAnchor = anchors[child.id] else { continue }
            let cRect = proxy[childAnchor]

            let startPt = CGPoint(
                x: childLeft ? pRect.minX - 2 : pRect.maxX + 2,
                y: pRect.midY
            )
            let endPt = CGPoint(
                x: childLeft ? cRect.maxX + 2 : cRect.minX - 2,
                y: cRect.midY
            )

            var path = Path()
            path.move(to: startPt)

            switch settings.mindMapConnectorStyle {
            case .curved:
                let midX = (startPt.x + endPt.x) * 0.5
                path.addCurve(
                    to: endPt,
                    control1: CGPoint(x: midX, y: startPt.y),
                    control2: CGPoint(x: midX, y: endPt.y)
                )
            case .orthogonal:
                let midX = (startPt.x + endPt.x) * 0.5
                path.addLine(to: CGPoint(x: midX, y: startPt.y))
                path.addLine(to: CGPoint(x: midX, y: endPt.y))
                path.addLine(to: endPt)
            case .straight:
                path.addLine(to: endPt)
            }

            let lineColor: Color = {
                if map.themeStyle == "colorful" {
                    return Color(hex: child.colorHex).opacity(0.78)
                }
                return isDarkCanvas ? Color.white.opacity(0.38) : Color.black.opacity(0.28)
            }()

            ctx.stroke(
                path,
                with: .color(lineColor),
                style: StrokeStyle(lineWidth: strokeW, lineCap: .round, lineJoin: .round)
            )

            drawConnections(from: child, anchors: anchors, proxy: proxy, ctx: &ctx, isRoot: false, isLeftSide: childLeft)
        }
    }

    // MARK: - Individual Vector-Scaled Node View

    private func nodeView(node: MindMapNode, isRoot: Bool, isLeftSide: Bool) -> some View {
        let isNodeSelected = isCanvasSelectMode && isMapSelected && (selectedNodeId == node.id)
        let sliderSize = (liveSliderFontOverride?.nodeId == node.id) ? liveSliderFontOverride?.size : nil
        let baseSize = CGFloat(sliderSize ?? node.fontSize ?? (isRoot ? 28 : 17))
        let adjustedBase = isNodeSelected ? max(12, min(52, baseSize + liveNodeFontDelta)) : baseSize
        let scaledFontSize = adjustedBase * effectiveScale
        let isBold = node.isBold ?? isRoot
        let resolvedTextColor: Color = {
            if map.themeStyle == "cards" && node.colorHex == "#1C1C1E" {
                return isRoot ? Color.accentColor : (isDarkCanvas ? .white : Color(hex: "#1C1C1E"))
            }
            if map.themeStyle == "minimal" && node.colorHex == "#1C1C1E" {
                return isDarkCanvas ? .white : Color(hex: "#1C1C1E")
            }
            if isDarkCanvas && node.colorHex == "#1C1C1E" {
                return .white
            }
            return Color(hex: node.colorHex)
        }()

        let effectiveFill: String = {
            if map.themeStyle == "cards" && node.fillStyle == "plain" {
                return isRoot ? "pill" : "card"
            }
            return node.fillStyle
        }()

        return HStack(spacing: 4 * effectiveScale) {
            if isLeftSide && node.isCollapsed && !node.children.isEmpty {
                collapsedCountBadge(for: node)
            }
            ProdraftsMindMapNodeCell(
                node: node,
                isCanvasSelectMode: isCanvasSelectMode,
                isNodeSelected: isNodeSelected,
                isEditingTitle: isNodeSelected && editingNodeId == node.id,
                focusRestoreToken: focusRestoreToken,
                scaledFontSize: scaledFontSize,
                mapScale: effectiveScale,
                isBold: isBold,
                textColor: resolvedTextColor,
                fillStyle: effectiveFill,
                isDarkCanvas: isDarkCanvas,
                hitTestRegistry: hitTestRegistry,
                onTapSelect: {
                    guard isCanvasSelectMode else { return }
                    withAnimation(InkMotion.popover) {
                        onSelectMap()
                        if selectedNodeId != node.id { editingNodeId = nil }
                        selectedNodeId = node.id
                    }
                },
                onDoubleTapEdit: {
                    guard isCanvasSelectMode else { return }
                    onSelectMap()
                    selectedNodeId = node.id
                    editingNodeId = node.id
                },
                onDraftTitleChange: { draftText in
                    pendingEditingTitle = (nodeId: node.id, text: draftText)
                },
                onCommitTitle: { newTitle in
                    if pendingEditingTitle?.nodeId == node.id {
                        pendingEditingTitle = nil
                    }
                    updateNode(id: node.id) { $0.title = newTitle }
                },
                onFinishEditing: {
                    if editingNodeId == node.id {
                        editingNodeId = nil
                    }
                },
                onMapDragBegan: {
                    if !isMapSelected { onSelectMap() }
                    isDraggingMap = true
                    moveOffset = .zero
                },
                onMapDragChanged: { dx, dy in
                    guard isCanvasSelectMode && editingNodeId == nil else { return }
                    isDraggingMap = true
                    moveOffset = CGSize(width: dx, height: dy)
                },
                onMapDragEnded: { dx, dy in
                    isDraggingMap = false
                    var copy = map
                    copy.x += Double(dx)
                    copy.y += Double(dy)
                    onUpdateMap(copy)
                    moveOffset = .zero
                },
                onMapDragCancelled: {
                    isDraggingMap = false
                    moveOffset = .zero
                }
            )
            .anchorPreference(key: MindMapNodeBoundsKey.self, value: .bounds) { [node.id: $0] }

            if !isLeftSide && node.isCollapsed && !node.children.isEmpty {
                collapsedCountBadge(for: node)
            }
        }
    }

    private func collapsedCountBadge(for node: MindMapNode) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            updateNode(id: node.id) { $0.isCollapsed = false }
        } label: {
            Text("+\(node.children.count)")
                .font(.system(size: max(10, 11 * effectiveScale), weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 6 * effectiveScale)
                .padding(.vertical, 2.5 * effectiveScale)
                .background(Color.accentColor, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Whole-Map Floating Liquid Glass Capsule

    private var wholeMapActionCapsule: some View {
        HStack(spacing: 2) {
            ProdraftsToolbarIconButton(icon: "sparkle") {
                onAskAI("请帮我扩展以下思维导图的内容与分支：\n\(renderMarkdown(map.root, level: 0))")
            }
            .help("AI 扩展思维导图")

            ProdraftsToolbarIconButton(icon: "circle.lefthalf.filled") {
                var copy = map
                switch copy.themeStyle {
                case "minimal": copy.themeStyle = "colorful"
                case "colorful": copy.themeStyle = "cards"
                default: copy.themeStyle = "minimal"
                }
                onUpdateMap(copy)
                let label = copy.themeStyle == "minimal" ? "极简灰线" : (copy.themeStyle == "colorful" ? "彩色分支" : "卡片风格")
                onToast("导图风格：\(label)")
            }
            .help("切换导图配色风格")

            ProdraftsToolbarIconButton(icon: "viewfinder") {
                UIPasteboard.general.string = renderMarkdown(map.root, level: 0)
                onToast("已复制 Markdown 大纲到剪贴板")
            }
            .help("复制为 Markdown 文本")

            Divider().frame(height: 18).padding(.horizontal, 4)

            ProdraftsToolbarIconButton(icon: "doc.on.doc") {
                UIPasteboard.general.string = renderMarkdown(map.root, level: 0)
                onToast("已复制思维导图内容")
            }

            ProdraftsToolbarIconButton(icon: "scissors") {
                UIPasteboard.general.string = renderMarkdown(map.root, level: 0)
                onDeleteMap()
                onToast("已剪切思维导图")
            }

            ProdraftsToolbarIconButton(icon: "plus.square.on.square") {
                onDuplicateMap()
                onToast("已创建思维导图副本")
            }

            ProdraftsToolbarIconButton(icon: "trash", tint: .red) {
                onDeleteMap()
            }

            Menu {
                Button {
                    balanceBranchesLayout()
                } label: {
                    Label("美化排版（左右平衡）", systemImage: "rectangle.3.group")
                }

                Button {
                    var copy = map
                    copy.scale = 1.0
                    onUpdateMap(copy)
                } label: {
                    Label("重置缩放 (100%)", systemImage: "arrow.counterclockwise")
                }

                Button {
                    var copy = map
                    copy.root.isCollapsed.toggle()
                    onUpdateMap(copy)
                } label: {
                    Label(map.root.isCollapsed ? "展开所有分支" : "折叠所有分支", systemImage: "chevron.down.circle")
                }

                Button {
                    addChild(to: map.root.id, side: "right")
                } label: {
                    Label("向右侧添加主题", systemImage: "arrow.right.circle")
                }

                Button {
                    addChild(to: map.root.id, side: "left")
                } label: {
                    Label("向左侧添加主题", systemImage: "arrow.left.circle")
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

    // MARK: - Selected Node Floating Liquid Glass Capsule

    private func nodeActionCapsule(node: MindMapNode, isRoot: Bool, isLeftSide: Bool) -> some View {
        let currentSize = Int((node.fontSize ?? (isRoot ? 28 : 17)).rounded())
        let isBold = node.isBold ?? isRoot

        return HStack(spacing: 2) {
            ProdraftsToolbarIconButton(
                icon: editingNodeId == node.id ? "checkmark.circle.fill" : "pencil",
                isActive: editingNodeId == node.id
            ) {
                editingNodeId = (editingNodeId == node.id) ? nil : node.id
            }
            .help(editingNodeId == node.id ? "完成编辑" : "编辑节点文字")

            ProdraftsToolbarIconButton(icon: "sparkle") {
                onAskAI("请帮我深入拆解思维导图节点「\(node.title)」，给出 3-5 个子要点。")
            }
            .help("AI 展开此节点")

            Button {
                withAnimation(InkMotion.popover) {
                    activeNodePanel = (activeNodePanel == .color) ? nil : .color
                }
                preserveKeyboardFocusIfEditing(node.id)
            } label: {
                Circle()
                    .fill(Color(hex: node.colorHex))
                    .frame(width: 19, height: 19)
                    .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1.5))
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
            }
            .buttonStyle(.tactile(0.90))
            .help("节点颜色")

            Button {
                withAnimation(InkMotion.popover) {
                    activeNodePanel = (activeNodePanel == .fontSize) ? nil : .fontSize
                }
                preserveKeyboardFocusIfEditing(node.id)
            } label: {
                Text("\(currentSize)")
                    .font(.system(size: 15, weight: .bold).monospacedDigit())
                    .foregroundStyle(activeNodePanel == .fontSize ? Color.accentColor : .primary)
                    .frame(minWidth: 32, minHeight: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.tactile(0.90))
            .help("调节节点字号")

            Button {
                updateNode(id: node.id) { $0.isBold = !isBold }
                preserveKeyboardFocusIfEditing(node.id)
            } label: {
                Text("B")
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundStyle(isBold ? Color.accentColor : .primary)
                    .frame(width: 26, height: 34)
                    .background(RoundedRectangle(cornerRadius: 7).fill(isBold ? Color.accentColor.opacity(0.14) : .clear))
            }
            .buttonStyle(.tactile(0.90))

            Button {
                updateNode(id: node.id) { $0.isUnderlined.toggle() }
                preserveKeyboardFocusIfEditing(node.id)
            } label: {
                Text("U")
                    .font(.system(size: 15, weight: .semibold))
                    .underline()
                    .foregroundStyle(node.isUnderlined ? Color.accentColor : .primary)
                    .frame(width: 26, height: 34)
                    .background(RoundedRectangle(cornerRadius: 7).fill(node.isUnderlined ? Color.accentColor.opacity(0.14) : .clear))
            }
            .buttonStyle(.tactile(0.90))

            ProdraftsToolbarIconButton(icon: "paintbrush", isActive: activeNodePanel == .style) {
                withAnimation(InkMotion.popover) {
                    activeNodePanel = (activeNodePanel == .style) ? nil : .style
                }
                preserveKeyboardFocusIfEditing(node.id)
            }
            .help("切换节点背景样式")

            Divider().frame(height: 18).padding(.horizontal, 4)

            ProdraftsToolbarIconButton(icon: "viewfinder") {
                withAnimation(InkMotion.popover) {
                    selectedNodeId = nil
                    editingNodeId = nil
                    activeNodePanel = nil
                }
            }
            .help("选中整个思维导图")

            ProdraftsToolbarIconButton(
                icon: "point.3.connected.trianglepath.dotted",
                isActive: node.isCollapsed
            ) {
                if node.children.isEmpty {
                    addChild(to: node.id, side: isRoot ? "right" : (isLeftSide ? "left" : "right"))
                } else {
                    updateNode(id: node.id) { $0.isCollapsed.toggle() }
                    preserveKeyboardFocusIfEditing(node.id)
                }
            }
            .help(node.children.isEmpty ? "新增子分支" : (node.isCollapsed ? "展开子节点" : "折叠子节点"))

            Divider().frame(height: 18).padding(.horizontal, 4)

            ProdraftsToolbarIconButton(icon: "doc.on.doc") {
                UIPasteboard.general.string = node.title
                onToast("已复制「\(node.title)」")
                preserveKeyboardFocusIfEditing(node.id)
            }

            ProdraftsToolbarIconButton(icon: "scissors") {
                UIPasteboard.general.string = node.title
                if isRoot {
                    onDeleteMap()
                } else {
                    deleteNode(id: node.id)
                }
                onToast("已剪切节点")
            }

            ProdraftsToolbarIconButton(icon: "plus.square.on.square") {
                if isRoot {
                    onDuplicateMap()
                } else {
                    addSibling(after: node.id, initialTitle: node.title)
                }
                onToast("已复制节点")
            }

            ProdraftsToolbarIconButton(icon: "trash", tint: .red) {
                if isRoot {
                    onDeleteMap()
                } else {
                    deleteNode(id: node.id)
                }
            }

            Menu {
                Button {
                    addChild(to: node.id, side: isRoot ? "right" : (isLeftSide ? "left" : "right"))
                } label: {
                    Label("添加子节点", systemImage: "arrow.turn.down.right")
                }
                if isRoot {
                    Button {
                        addChild(to: node.id, side: "left")
                    } label: {
                        Label("向左侧添加子节点", systemImage: "arrow.turn.down.left")
                    }
                } else {
                    Button {
                        addSibling(after: node.id)
                    } label: {
                        Label("在下方添加同级节点", systemImage: "plus.circle")
                    }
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

    @ViewBuilder
    private func nodeSubPanelView(_ panel: NodeSubPanel, node: MindMapNode) -> some View {
        let isRoot = (node.id == map.root.id)
        let currentSize = node.fontSize ?? (isRoot ? 28 : 17)

        switch panel {
        case .color:
            HStack(spacing: 10) {
                ForEach(nodeColors, id: \.self) { hex in
                    Button {
                        updateNode(id: node.id) { $0.colorHex = hex }
                        preserveKeyboardFocusIfEditing(node.id)
                    } label: {
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 22, height: 22)
                            .overlay(
                                Circle().stroke(node.colorHex == hex ? Color.accentColor : Color.primary.opacity(0.22), lineWidth: node.colorHex == hex ? 2.5 : 1)
                            )
                    }
                    .buttonStyle(.tactile(0.90))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .canvasFloatingBarSurface()

        case .fontSize:
            let shownSize = (liveSliderFontOverride?.nodeId == node.id) ? (liveSliderFontOverride?.size ?? currentSize) : currentSize
            HStack(spacing: 10) {
                Button {
                    liveSliderFontOverride = nil
                    updateNode(id: node.id) { $0.fontSize = max(12, shownSize - 2) }
                    preserveKeyboardFocusIfEditing(node.id)
                } label: {
                    Image(systemName: "minus")
                        .font(.caption.bold())
                        .frame(width: 28, height: 28)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.tactile(0.90))

                Slider(
                    value: Binding(
                        get: { (liveSliderFontOverride?.nodeId == node.id) ? (liveSliderFontOverride?.size ?? currentSize) : currentSize },
                        set: { val in
                            liveSliderFontOverride = (node.id, val.rounded())
                        }
                    ),
                    in: 12...52,
                    step: 1,
                    onEditingChanged: { editing in
                        if !editing, let override = liveSliderFontOverride, override.nodeId == node.id {
                            updateNode(id: node.id) { $0.fontSize = override.size }
                            liveSliderFontOverride = nil
                            preserveKeyboardFocusIfEditing(node.id)
                        }
                    }
                )
                .frame(width: 130)

                Button {
                    liveSliderFontOverride = nil
                    updateNode(id: node.id) { $0.fontSize = min(52, shownSize + 2) }
                    preserveKeyboardFocusIfEditing(node.id)
                } label: {
                    Image(systemName: "plus")
                        .font(.caption.bold())
                        .frame(width: 28, height: 28)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.tactile(0.90))

                Text("\(Int(shownSize.rounded()))pt")
                    .font(.caption.bold().monospacedDigit())
                    .frame(width: 36)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .canvasFloatingBarSurface()

        case .style:
            HStack(spacing: 8) {
                ForEach([("plain", "极简无框"), ("pill", "柔和胶囊"), ("card", "描边卡片")], id: \.0) { styleId, label in
                    let active = (node.fillStyle == styleId)
                    Button {
                        updateNode(id: node.id) { $0.fillStyle = styleId }
                        preserveKeyboardFocusIfEditing(node.id)
                    } label: {
                        Text(label)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(active ? Color.accentColor : .primary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(active ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06), in: Capsule())
                    }
                    .buttonStyle(.tactile(0.94))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .canvasFloatingBarSurface()
        }
    }

    // MARK: - Whole-Map Corner Scale Handle (Native UIKit Canvas-World Drag with Frozen Snapshot!)

    private func wholeMapCornerHandle(signX: CGFloat, signY: CGFloat) -> some View {
        let baseScale = CGFloat(map.scale)
        let snapSize = frozenResizeHalfSize ?? CGSize(
            width: max(90, treeMeasuredSize.width * 0.5),
            height: max(70, treeMeasuredSize.height * 0.5)
        )
        let hitSide = min(48 * handleScale, max(26, min(snapSize.width, snapSize.height) * 0.72))
        let registry = hitTestRegistry

        return ProdraftsSelectionDot(color: Color(hex: "#007AFF"), size: 11 * min(1.3, handleScale))
            .frame(width: hitSide, height: hitSide)
            .overlay(
                CanvasWorldDragOverlay(
                    worldViewProvider: { registry?.canvasWorldView },
                    onBegan: { _ in
                        // Freeze tree size at drag start so live layout growth never creates a scale feedback oscillation!
                        frozenResizeHalfSize = CGSize(
                            width: max(90, treeMeasuredSize.width * 0.5),
                            height: max(70, treeMeasuredSize.height * 0.5)
                        )
                        isScalingMap = true
                        liveScaleDelta = 0
                        liveOriginShift = .zero
                    },
                    onChanged: { startWorld, currentWorld in
                        let half = frozenResizeHalfSize ?? CGSize(width: max(90, treeMeasuredSize.width * 0.5), height: max(70, treeMeasuredSize.height * 0.5))
                        isScalingMap = true
                        let nextScale = CanvasResizeMath.monotonicUniformScale(
                            baseScale: baseScale,
                            baseHalfWidth: half.width,
                            baseHalfHeight: half.height,
                            signX: signX,
                            signY: signY,
                            startWorld: startWorld,
                            currentWorld: currentWorld,
                            minScale: 0.55,
                            maxScale: 2.6
                        )
                        liveScaleDelta = nextScale - baseScale
                        let ratio = nextScale / max(0.1, baseScale)
                        // Compensate origin live during drag so opposite corner stays rock-solid with zero snap jump on release!
                        liveOriginShift = CGSize(
                            width: signX < 0 ? -(ratio - 1.0) * half.width * 2.0 : 0,
                            height: signY < 0 ? -(ratio - 1.0) * half.height * 2.0 : 0
                        )
                    },
                    onEnded: { startWorld, finalWorld in
                        let half = frozenResizeHalfSize ?? CGSize(width: max(90, treeMeasuredSize.width * 0.5), height: max(70, treeMeasuredSize.height * 0.5))
                        let finalScale = CanvasResizeMath.monotonicUniformScale(
                            baseScale: baseScale,
                            baseHalfWidth: half.width,
                            baseHalfHeight: half.height,
                            signX: signX,
                            signY: signY,
                            startWorld: startWorld,
                            currentWorld: finalWorld,
                            minScale: 0.55,
                            maxScale: 2.6
                        )
                        var copy = map
                        let scaleRatio = finalScale / max(0.1, baseScale)
                        if signX < 0 {
                            copy.x -= Double((scaleRatio - 1.0) * half.width * 2.0)
                        }
                        if signY < 0 {
                            copy.y -= Double((scaleRatio - 1.0) * half.height * 2.0)
                        }
                        copy.scale = Double(finalScale)
                        onUpdateMap(copy)
                        liveScaleDelta = 0
                        liveOriginShift = .zero
                        frozenResizeHalfSize = nil
                        isScalingMap = false
                    },
                    onCancelled: {
                        liveScaleDelta = 0
                        liveOriginShift = .zero
                        frozenResizeHalfSize = nil
                        isScalingMap = false
                    }
                )
            )
    }

    // MARK: - Tree Query & Mutation Helpers

    private func findNodeInfo(
        id: UUID,
        in node: MindMapNode,
        isRoot: Bool,
        inheritedLeft: Bool
    ) -> (node: MindMapNode, isRoot: Bool, isLeftSide: Bool)? {
        if node.id == id {
            return (node, isRoot, isRoot ? false : inheritedLeft)
        }
        for child in node.children {
            let childIsLeft = isRoot ? (child.side == "left") : inheritedLeft
            if let found = findNodeInfo(id: id, in: child, isRoot: false, inheritedLeft: childIsLeft) {
                return found
            }
        }
        return nil
    }

    private func updateNode(id: UUID, mutate: (inout MindMapNode) -> Void) {
        guard !deletingNodeIds.contains(id) else { return }
        var copy = map
        if let pending = pendingEditingTitle, !deletingNodeIds.contains(pending.nodeId) {
            mutateRecursive(id: pending.nodeId, in: &copy.root) { $0.title = pending.text }
        }
        guard mutateRecursive(id: id, in: &copy.root, mutate: mutate) else { return }
        onUpdateMap(copy)
    }

    @discardableResult
    private func mutateRecursive(id: UUID, in node: inout MindMapNode, mutate: (inout MindMapNode) -> Void) -> Bool {
        if node.id == id {
            mutate(&node)
            return true
        }
        for idx in node.children.indices {
            if mutateRecursive(id: id, in: &node.children[idx], mutate: mutate) {
                return true
            }
        }
        return false
    }

    private func isValidMeasuredRect(_ rect: CGRect) -> Bool {
        !rect.isNull && !rect.isInfinite &&
        rect.origin.x.isFinite && rect.origin.y.isFinite &&
        rect.width.isFinite && rect.height.isFinite &&
        rect.width > 1 && rect.height > 1
    }

    private func preserveKeyboardFocusIfEditing(_ nodeId: UUID) {
        if editingNodeId == nodeId {
            focusRestoreToken &+= 1
        }
    }

    private func balanceBranchesLayout() {
        var copy = map
        copy.root.isCollapsed = false
        for idx in copy.root.children.indices {
            copy.root.children[idx].side = (idx % 2 == 0) ? "right" : "left"
        }
        onUpdateMap(copy)
        onToast("已自动左右平衡导图排版")
    }

    private func addChild(to parentId: UUID, side: String) {
        let keepEditing = (editingNodeId != nil)
        let parentNode = findNodeInfo(id: parentId, in: map.root, isRoot: true, inheritedLeft: false)?.node
        let resolvedColor: String
        let resolvedFill: String
        switch settings.mindMapNewNodeStyle {
        case .duplicateNode:
            resolvedColor = parentNode?.colorHex ?? "#1C1C1E"
            resolvedFill = parentNode?.fillStyle ?? "plain"
        case .rainbow:
            resolvedColor = branchPalette[Int.random(in: 0..<branchPalette.count)]
            resolvedFill = "plain"
        case .defaultColor:
            resolvedColor = (map.themeStyle == "colorful")
                ? branchPalette[Int.random(in: 0..<branchPalette.count)]
                : "#1C1C1E"
            resolvedFill = "plain"
        }
        let newNode = MindMapNode(
            title: "新想法",
            colorHex: resolvedColor,
            fontSize: 17,
            fillStyle: resolvedFill,
            side: side
        )
        updateNode(id: parentId) { parent in
            parent.isCollapsed = false
            parent.children.append(newNode)
        }
        withAnimation(InkMotion.popover) {
            selectedNodeId = newNode.id
            if keepEditing {
                editingNodeId = newNode.id
            }
        }
    }

    private func addSibling(after targetId: UUID, initialTitle: String = "新想法") {
        let keepEditing = (editingNodeId != nil)
        var copy = map
        var createdId: UUID? = nil
        insertSiblingRecursive(targetId: targetId, in: &copy.root, title: initialTitle, createdId: &createdId)
        onUpdateMap(copy)
        if let createdId {
            withAnimation(InkMotion.popover) {
                selectedNodeId = createdId
                if keepEditing {
                    editingNodeId = createdId
                }
            }
        }
    }

    @discardableResult
    private func insertSiblingRecursive(targetId: UUID, in parent: inout MindMapNode, title: String, createdId: inout UUID?) -> Bool {
        if let idx = parent.children.firstIndex(where: { $0.id == targetId }) {
            let siblingTemplate = parent.children[idx]
            let newNode = MindMapNode(
                title: title,
                colorHex: siblingTemplate.colorHex,
                fontSize: siblingTemplate.fontSize ?? 17,
                fillStyle: siblingTemplate.fillStyle,
                side: siblingTemplate.side
            )
            parent.children.insert(newNode, at: idx + 1)
            createdId = newNode.id
            return true
        }
        for idx in parent.children.indices {
            if insertSiblingRecursive(targetId: targetId, in: &parent.children[idx], title: title, createdId: &createdId) {
                return true
            }
        }
        return false
    }

    private func deleteNode(id: UUID) {
        deletingNodeIds.insert(id)
        if editingNodeId == id {
            editingNodeId = nil
        }
        selectedNodeId = nil
        activeNodePanel = nil
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        var copy = map
        removeNodeRecursive(id: id, in: &copy.root)
        onUpdateMap(copy)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            deletingNodeIds.remove(id)
        }
    }

    @discardableResult
    private func removeNodeRecursive(id: UUID, in parent: inout MindMapNode) -> Bool {
        if let idx = parent.children.firstIndex(where: { $0.id == id }) {
            parent.children.remove(at: idx)
            return true
        }
        for idx in parent.children.indices {
            if removeNodeRecursive(id: id, in: &parent.children[idx]) {
                return true
            }
        }
        return false
    }

    private func renderMarkdown(_ node: MindMapNode, level: Int) -> String {
        let indent = String(repeating: "  ", count: level)
        var lines = ["\(indent)- \(node.title)"]
        for child in node.children {
            lines.append(renderMarkdown(child, level: level + 1))
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Clean Individual Node Cell (Chrome & Arrows Rendered on Top Layer for 100% Reliability!)

private struct ProdraftsMindMapNodeCell: View {
    let node: MindMapNode
    let isCanvasSelectMode: Bool
    let isNodeSelected: Bool
    let isEditingTitle: Bool
    let focusRestoreToken: Int
    let scaledFontSize: CGFloat
    let mapScale: CGFloat
    let isBold: Bool
    let textColor: Color
    let fillStyle: String
    let isDarkCanvas: Bool
    let hitTestRegistry: CanvasHitTestRegistry?
    let onTapSelect: () -> Void
    let onDoubleTapEdit: () -> Void
    let onDraftTitleChange: (String) -> Void
    let onCommitTitle: (String) -> Void
    let onFinishEditing: () -> Void
    let onMapDragBegan: () -> Void
    let onMapDragChanged: (CGFloat, CGFloat) -> Void
    let onMapDragEnded: (CGFloat, CGFloat) -> Void
    let onMapDragCancelled: () -> Void

    @State private var editingText: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        let registry = hitTestRegistry
        nodeSurface
            .contentShape(Rectangle())
            .overlay {
                if isCanvasSelectMode && !isEditingTitle {
                    CanvasWorldDragOverlay(
                        worldViewProvider: { registry?.canvasWorldView },
                        slopThreshold: 6.5,
                        onBegan: { _ in onMapDragBegan() },
                        onChanged: { startWorld, currentWorld in
                            onMapDragChanged(currentWorld.x - startWorld.x, currentWorld.y - startWorld.y)
                        },
                        onEnded: { startWorld, finalWorld in
                            onMapDragEnded(finalWorld.x - startWorld.x, finalWorld.y - startWorld.y)
                        },
                        onCancelled: { onMapDragCancelled() }
                    )
                }
            }
            .onTapGesture(count: 2) {
                guard !isEditingTitle else { return }
                onDoubleTapEdit()
            }
            .onTapGesture(count: 1) {
                guard !isEditingTitle else { return }
                onTapSelect()
            }
            .onAppear {
                editingText = node.title
                if isEditingTitle {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { isFocused = true }
                }
            }
            .onChange(of: editingText) { _, val in
                if isEditingTitle {
                    onDraftTitleChange(val)
                }
            }
            .onChange(of: node.title) { _, val in
                if !isEditingTitle && editingText != val {
                    editingText = val
                }
            }
            .onChange(of: isFocused) { _, focused in
                if !focused && isEditingTitle {
                    commitIfNeeded()
                }
            }
            .onChange(of: isEditingTitle) { _, editing in
                if editing {
                    editingText = node.title
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { isFocused = true }
                } else {
                    commitIfNeeded()
                    isFocused = false
                }
            }
            .onChange(of: focusRestoreToken) { _, _ in
                guard isEditingTitle else { return }
                commitIfNeeded()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                    if isEditingTitle {
                        isFocused = true
                    }
                }
            }
            .onDisappear {
                // Only commit pending edits when this node was actually in active editing mode
                // (prevents deleted nodes or unedited nodes from writing back stale values on disappear)
                if isEditingTitle && isFocused {
                    commitIfNeeded()
                }
            }
    }

    private var nodeSurface: some View {
        Group {
            if isEditingTitle {
                TextField("输入想法...", text: $editingText, axis: .vertical)
                    .font(.system(size: scaledFontSize, weight: isBold ? .bold : .regular))
                    .underline(node.isUnderlined)
                    .foregroundStyle(textColor)
                    .lineLimit(1...4)
                    .frame(minWidth: max(68, 84 * mapScale), maxWidth: max(220, 360 * mapScale), alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .focused($isFocused)
                    .submitLabel(.done)
                    .onSubmit {
                        commitIfNeeded()
                        isFocused = false
                        onFinishEditing()
                    }
            } else {
                Text(node.title.isEmpty ? "新想法" : node.title)
                    .font(.system(size: scaledFontSize, weight: isBold ? .bold : .regular))
                    .underline(node.isUnderlined)
                    .foregroundStyle(textColor)
                    .lineLimit(4)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: max(220, 360 * mapScale), alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, (fillStyle == "plain" ? 8 : 14) * mapScale)
        .padding(.vertical, (fillStyle == "plain" ? 5 : 8) * mapScale)
        .background {
            if fillStyle == "pill" {
                Capsule()
                    .fill(textColor.opacity(0.12))
            } else if fillStyle == "card" {
                RoundedRectangle(cornerRadius: 10 * mapScale, style: .continuous)
                    .fill(isDarkCanvas ? Color(white: 0.16) : Color.white.opacity(0.92))
                    .shadow(color: .black.opacity(0.06), radius: 4, y: 2)
            }
        }
        .overlay {
            if fillStyle == "card" && !isNodeSelected {
                RoundedRectangle(cornerRadius: 10 * mapScale, style: .continuous)
                    .strokeBorder(textColor.opacity(0.45), lineWidth: 1.4)
            }
        }
    }

    private func commitIfNeeded() {
        if editingText != node.title {
            onCommitTitle(editingText)
        }
    }
}

/// Concrete recursive subtree container (replaces `AnyView` type-erasure so SwiftUI diffs Mind Map branches natively).
private struct MindMapBranchSubtreeView<NodeContent: View>: View {
    let node: MindMapNode
    let isLeftSide: Bool
    let hSpacing: CGFloat
    let vSpacing: CGFloat
    @ViewBuilder let nodeBuilder: (MindMapNode, Bool) -> NodeContent

    var body: some View {
        HStack(alignment: .center, spacing: hSpacing) {
            if isLeftSide {
                if !node.isCollapsed && !node.children.isEmpty {
                    VStack(alignment: .trailing, spacing: vSpacing) {
                        ForEach(node.children) { child in
                            MindMapBranchSubtreeView(
                                node: child,
                                isLeftSide: true,
                                hSpacing: hSpacing,
                                vSpacing: vSpacing,
                                nodeBuilder: nodeBuilder
                            )
                        }
                    }
                }
                nodeBuilder(node, true)
            } else {
                nodeBuilder(node, false)
                if !node.isCollapsed && !node.children.isEmpty {
                    VStack(alignment: .leading, spacing: vSpacing) {
                        ForEach(node.children) { child in
                            MindMapBranchSubtreeView(
                                node: child,
                                isLeftSide: false,
                                hSpacing: hSpacing,
                                vSpacing: vSpacing,
                                nodeBuilder: nodeBuilder
                            )
                        }
                    }
                }
            }
        }
    }
}
