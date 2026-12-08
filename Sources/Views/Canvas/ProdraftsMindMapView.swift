import SwiftUI
import UIKit

// MARK: - Anchor Preference Key for Pixel-Exact Cubic Bezier Mind Map Branches

private struct MindMapNodeBoundsKey: PreferenceKey {
    static var defaultValue: [UUID: Anchor<CGRect>] = [:]
    static func reduce(value: inout [UUID: Anchor<CGRect>], nextValue: () -> [UUID: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

// MARK: - Prodrafts-Style Minimalist Bezier Mind Map
// Matches Screenshots 1, 2, 3, 5:
// - Borderless crisp typography on canvas ("一个概念" -> "任何问题或话题", "一个想法", "一个念头")
// - Smooth cubic Bezier S-curves from parent edge to child edge (bidirectional left & right branches!)
// - Whole-map selection: blue bounding box + 4 corner resize dots + whole-map Liquid Glass bar
// - Individual node selection: blue box around node + green scale dot + blue circular quick-add child/sibling buttons + node styling bar

struct ProdraftsMindMapCard: View {
    let map: MindMapCanvasItem
    let settings: AppSettings
    let isDarkCanvas: Bool
    let isCanvasSelectMode: Bool
    let isMapSelected: Bool
    let onSelectMap: () -> Void
    let onUpdateMap: (MindMapCanvasItem) -> Void
    let onDuplicateMap: () -> Void
    let onDeleteMap: () -> Void
    let onAskAI: (String) -> Void
    let onToast: (String) -> Void

    @State private var selectedNodeId: UUID? = nil
    @State private var moveOffset: CGSize = .zero
    @State private var liveScaleDelta: CGFloat = 0
    @State private var activeNodePanel: NodeSubPanel? = nil

    private enum NodeSubPanel { case color, fontSize, style }

    private let nodeColors = ["#1C1C1E", "#007AFF", "#FF3B30", "#34C759", "#FF9500", "#AF52DE", "#5AC8FA", "#FFFFFF"]
    private let branchPalette = ["#34C759", "#FF9500", "#AF52DE", "#FF2D55", "#007AFF", "#30B0C7"]

    private var effectiveScale: CGFloat {
        max(0.55, min(2.4, CGFloat(map.scale) + liveScaleDelta))
    }

    private var isWholeMapBoxVisible: Bool {
        isCanvasSelectMode && isMapSelected && selectedNodeId == nil
    }

    private var selectedNode: MindMapNode? {
        guard let id = selectedNodeId else { return nil }
        return findNode(id: id, in: map.root)
    }

    var body: some View {
        VStack(spacing: 14) {
            // Mind Map Tree + Bezier Curve Layer + Optional Whole-Map Blue Selection Box
            mindMapTreeCanvas
                .scaleEffect(effectiveScale)
                .padding(isWholeMapBoxVisible ? 16 : 6)
                .overlay {
                    if isWholeMapBoxVisible {
                        ZStack {
                            Rectangle()
                                .stroke(Color(hex: "#007AFF"), lineWidth: 1.5)
                                .allowsHitTesting(false)

                            wholeMapCornerHandle(signX: -1, signY: -1)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .offset(x: -14, y: -14)
                            wholeMapCornerHandle(signX: 1, signY: -1)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                                .offset(x: 14, y: -14)
                            wholeMapCornerHandle(signX: -1, signY: 1)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                                .offset(x: -14, y: 14)
                            wholeMapCornerHandle(signX: 1, signY: 1)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                                .offset(x: 14, y: 14)
                        }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    guard isCanvasSelectMode else { return }
                    withAnimation(InkMotion.popover) {
                        onSelectMap()
                        selectedNodeId = nil
                        activeNodePanel = nil
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 5)
                        .onChanged { val in
                            guard isCanvasSelectMode else { return }
                            if !isMapSelected { onSelectMap() }
                            moveOffset = val.translation
                        }
                        .onEnded { val in
                            guard isCanvasSelectMode else { return }
                            var copy = map
                            copy.x += Double(val.translation.width)
                            copy.y += Double(val.translation.height)
                            onUpdateMap(copy)
                            moveOffset = .zero
                        }
                )

            // Floating Liquid Glass Bar Below Mind Map (Whole-Map Bar OR Individual Node Bar!)
            if isCanvasSelectMode && isMapSelected {
                if let node = selectedNode {
                    VStack(spacing: 8) {
                        if let panel = activeNodePanel {
                            nodeSubPanelView(panel, node: node)
                                .transition(.inkMaterialize(anchor: .top))
                        }
                        nodeActionCapsule(node: node)
                    }
                    .transition(.inkMaterialize(anchor: .top))
                } else {
                    wholeMapActionCapsule
                        .transition(.inkMaterialize(anchor: .top))
                }
            }
        }
        .offset(x: CGFloat(map.x) + moveOffset.width, y: CGFloat(map.y) + moveOffset.height)
        .zIndex(isMapSelected ? 55 : 3)
        .onChange(of: isMapSelected) { _, selected in
            if !selected {
                selectedNodeId = nil
                activeNodePanel = nil
            }
        }
    }

    // MARK: - Bidirectional Tree Layout + Smooth Bezier S-Curves

    private var mindMapTreeCanvas: some View {
        let leftChildren = map.root.children.filter { $0.side == "left" }
        let rightChildren = map.root.children.filter { $0.side != "left" }

        return HStack(alignment: .center, spacing: 46) {
            // Left-side branches (when user taps left '+' on root!)
            if !map.root.isCollapsed && !leftChildren.isEmpty {
                VStack(alignment: .trailing, spacing: max(18, settings.mindMapDensity.verticalSpacing + 6)) {
                    ForEach(leftChildren) { child in
                        branchSubtree(node: child, isLeftSide: true, depth: 1)
                    }
                }
            }

            // Root Node ("一个概念")
            nodeView(node: map.root, isRoot: true, isLeftSide: false)

            // Right-side branches (default Prodrafts layout!)
            if !map.root.isCollapsed && !rightChildren.isEmpty {
                VStack(alignment: .leading, spacing: max(18, settings.mindMapDensity.verticalSpacing + 6)) {
                    ForEach(rightChildren) { child in
                        branchSubtree(node: child, isLeftSide: false, depth: 1)
                    }
                }
            }
        }
        .padding(.horizontal, 36)
        .padding(.vertical, 26)
        .backgroundPreferenceValue(MindMapNodeBoundsKey.self) { anchors in
            GeometryReader { proxy in
                Canvas { ctx, _ in
                    drawConnections(from: map.root, anchors: anchors, proxy: proxy, ctx: &ctx, isRoot: true, isLeftSide: false)
                }
            }
            .allowsHitTesting(false)
        }
    }

    private func branchSubtree(node: MindMapNode, isLeftSide: Bool, depth: Int) -> AnyView {
        AnyView(
            HStack(alignment: .center, spacing: 40) {
                if isLeftSide {
                    if !node.isCollapsed && !node.children.isEmpty {
                        VStack(alignment: .trailing, spacing: max(12, settings.mindMapDensity.verticalSpacing)) {
                            ForEach(node.children) { child in
                                branchSubtree(node: child, isLeftSide: true, depth: depth + 1)
                            }
                        }
                    }
                    nodeView(node: node, isRoot: false, isLeftSide: true)
                } else {
                    nodeView(node: node, isRoot: false, isLeftSide: false)
                    if !node.isCollapsed && !node.children.isEmpty {
                        VStack(alignment: .leading, spacing: max(12, settings.mindMapDensity.verticalSpacing)) {
                            ForEach(node.children) { child in
                                branchSubtree(node: child, isLeftSide: false, depth: depth + 1)
                            }
                        }
                    }
                }
            }
        )
    }

    // Draws silky smooth Prodrafts cubic Bezier S-curves from parent edge to every child edge!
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
                    return Color(hex: child.colorHex).opacity(0.75)
                }
                return isDarkCanvas ? Color.white.opacity(0.36) : Color.black.opacity(0.28)
            }()

            ctx.stroke(
                path,
                with: .color(lineColor),
                style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
            )

            drawConnections(from: child, anchors: anchors, proxy: proxy, ctx: &ctx, isRoot: false, isLeftSide: childLeft)
        }
    }

    // MARK: - Individual Node View (Screenshots 2, 3, 5)

    private func nodeView(node: MindMapNode, isRoot: Bool, isLeftSide: Bool) -> some View {
        let isNodeSelected = isCanvasSelectMode && isMapSelected && (selectedNodeId == node.id)
        let fontSize = CGFloat(node.fontSize ?? (isRoot ? 28 : 17))
        let isBold = node.isBold ?? isRoot
        let resolvedTextColor: Color = {
            if map.themeStyle == "minimal" && node.colorHex == "#1C1C1E" {
                return isDarkCanvas ? .white : Color(hex: "#1C1C1E")
            }
            if isDarkCanvas && node.colorHex == "#1C1C1E" {
                return .white
            }
            return Color(hex: node.colorHex)
        }()

        let effectiveFill = (map.themeStyle == "cards" && node.fillStyle == "plain") ? "card" : node.fillStyle

        return ProdraftsMindMapNodeCell(
            node: node,
            isRoot: isRoot,
            isLeftSide: isLeftSide,
            isNodeSelected: isNodeSelected,
            isCanvasSelectMode: isCanvasSelectMode,
            fontSize: fontSize,
            isBold: isBold,
            textColor: resolvedTextColor,
            fillStyle: effectiveFill,
            isDarkCanvas: isDarkCanvas,
            onTapSelect: {
                guard isCanvasSelectMode else { return }
                withAnimation(InkMotion.popover) {
                    onSelectMap()
                    selectedNodeId = node.id
                }
            },
            onCommitTitle: { newTitle in
                updateNode(id: node.id) { $0.title = newTitle }
            },
            onScaleFontSize: { newSize in
                updateNode(id: node.id) { $0.fontSize = Double(newSize) }
            },
            onAddChildRight: {
                addChild(to: node.id, side: isRoot ? "right" : (isLeftSide ? "left" : "right"))
            },
            onAddChildLeft: {
                addChild(to: node.id, side: "left")
            },
            onAddSiblingBelow: {
                addSibling(after: node.id)
            }
        )
        .anchorPreference(key: MindMapNodeBoundsKey.self, value: .bounds) { [node.id: $0] }
    }

    // MARK: - Whole-Map Floating Liquid Glass Capsule (Screenshot 1)

    private var wholeMapActionCapsule: some View {
        HStack(spacing: 2) {
            // Ask AI to expand this Mind Map
            ProdraftsToolbarIconButton(icon: "sparkle") {
                onAskAI("请帮我扩展以下思维导图的内容与分支：\n\(renderMarkdown(map.root, level: 0))")
            }
            .help("AI 扩展思维导图")

            // Contrast / Theme Cycle (Minimal Gray <-> Colorful <-> Cards)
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

            // Copy as Markdown / Focus
            ProdraftsToolbarIconButton(icon: "viewfinder") {
                UIPasteboard.general.string = renderMarkdown(map.root, level: 0)
                onToast("已复制 Markdown 大纲到剪贴板")
            }
            .help("复制为 Markdown 文本")

            Divider().frame(height: 18).padding(.horizontal, 4)

            // Copy
            ProdraftsToolbarIconButton(icon: "doc.on.doc") {
                UIPasteboard.general.string = renderMarkdown(map.root, level: 0)
                onToast("已复制思维导图内容")
            }

            // Cut
            ProdraftsToolbarIconButton(icon: "scissors") {
                UIPasteboard.general.string = renderMarkdown(map.root, level: 0)
                onDeleteMap()
                onToast("已剪切思维导图")
            }

            // Duplicate
            ProdraftsToolbarIconButton(icon: "plus.square.on.square") {
                onDuplicateMap()
                onToast("已创建思维导图副本")
            }

            // Delete (Red)
            ProdraftsToolbarIconButton(icon: "trash", tint: .red) {
                onDeleteMap()
            }

            // More (...)
            Menu {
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
        .liquidGlassPill(interactive: false)
    }

    // MARK: - Selected Node Floating Liquid Glass Capsule (Screenshots 2, 3, 5)

    private func nodeActionCapsule(node: MindMapNode) -> some View {
        let isRoot = (node.id == map.root.id)
        let currentSize = Int((node.fontSize ?? (isRoot ? 28 : 17)).rounded())
        let isBold = node.isBold ?? isRoot

        return HStack(spacing: 2) {
            // AI Expand Node
            ProdraftsToolbarIconButton(icon: "sparkle") {
                onAskAI("请帮我深入拆解思维导图节点「\(node.title)」，给出 3-5 个子要点。")
            }
            .help("AI 展开此节点")

            // Color Dot
            Button {
                withAnimation(InkMotion.popover) {
                    activeNodePanel = (activeNodePanel == .color) ? nil : .color
                }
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

            // Font Size Readout (28 / 17)
            Button {
                withAnimation(InkMotion.popover) {
                    activeNodePanel = (activeNodePanel == .fontSize) ? nil : .fontSize
                }
            } label: {
                Text("\(currentSize)")
                    .font(.system(size: 15, weight: .bold).monospacedDigit())
                    .foregroundStyle(activeNodePanel == .fontSize ? Color.accentColor : .primary)
                    .frame(minWidth: 32, minHeight: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.tactile(0.90))
            .help("调节节点字号")

            // B & U
            Button {
                updateNode(id: node.id) { $0.isBold = !isBold }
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
            } label: {
                Text("U")
                    .font(.system(size: 15, weight: .semibold))
                    .underline()
                    .foregroundStyle(node.isUnderlined ? Color.accentColor : .primary)
                    .frame(width: 26, height: 34)
                    .background(RoundedRectangle(cornerRadius: 7).fill(node.isUnderlined ? Color.accentColor.opacity(0.14) : .clear))
            }
            .buttonStyle(.tactile(0.90))

            // Style Brush
            ProdraftsToolbarIconButton(icon: "paintbrush", isActive: activeNodePanel == .style) {
                withAnimation(InkMotion.popover) {
                    activeNodePanel = (activeNodePanel == .style) ? nil : .style
                }
            }
            .help("切换节点背景样式")

            Divider().frame(height: 18).padding(.horizontal, 4)

            // Select Whole Mind Map (switch to Screenshot 1 box!)
            ProdraftsToolbarIconButton(icon: "viewfinder") {
                withAnimation(InkMotion.popover) {
                    selectedNodeId = nil
                    activeNodePanel = nil
                }
            }
            .help("选中整个思维导图")

            // Branch / Collapse Toggle
            ProdraftsToolbarIconButton(
                icon: "point.3.connected.trianglepath.dotted",
                isActive: node.isCollapsed
            ) {
                if node.children.isEmpty {
                    addChild(to: node.id, side: isRoot ? "right" : node.side)
                } else {
                    updateNode(id: node.id) { $0.isCollapsed.toggle() }
                }
            }
            .help(node.children.isEmpty ? "添加子节点" : (node.isCollapsed ? "展开子节点" : "折叠子节点"))

            Divider().frame(height: 18).padding(.horizontal, 4)

            // Copy Node Text
            ProdraftsToolbarIconButton(icon: "doc.on.doc") {
                UIPasteboard.general.string = node.title
                onToast("已复制「\(node.title)」")
            }

            // Cut Node
            ProdraftsToolbarIconButton(icon: "scissors") {
                UIPasteboard.general.string = node.title
                if isRoot {
                    onDeleteMap()
                } else {
                    deleteNode(id: node.id)
                }
                onToast("已剪切节点")
            }

            // Duplicate Node (adds sibling copy)
            ProdraftsToolbarIconButton(icon: "plus.square.on.square") {
                if isRoot {
                    onDuplicateMap()
                } else {
                    addSibling(after: node.id, initialTitle: node.title)
                }
                onToast("已复制节点")
            }

            // Delete Node (Red)
            ProdraftsToolbarIconButton(icon: "trash", tint: .red) {
                if isRoot {
                    onDeleteMap()
                } else {
                    deleteNode(id: node.id)
                }
            }

            // More (...)
            Menu {
                Button {
                    addChild(to: node.id, side: isRoot ? "right" : node.side)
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
        .liquidGlassPill(interactive: false)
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
            .liquidGlassPill(interactive: false)

        case .fontSize:
            HStack(spacing: 10) {
                Button {
                    updateNode(id: node.id) { $0.fontSize = max(12, currentSize - 2) }
                } label: {
                    Image(systemName: "minus")
                        .font(.caption.bold())
                        .frame(width: 28, height: 28)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.tactile(0.90))

                Slider(
                    value: Binding(
                        get: { currentSize },
                        set: { val in updateNode(id: node.id) { $0.fontSize = val.rounded() } }
                    ),
                    in: 12...48,
                    step: 1
                )
                .frame(width: 130)

                Button {
                    updateNode(id: node.id) { $0.fontSize = min(48, currentSize + 2) }
                } label: {
                    Image(systemName: "plus")
                        .font(.caption.bold())
                        .frame(width: 28, height: 28)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.tactile(0.90))

                Text("\(Int(currentSize.rounded()))pt")
                    .font(.caption.bold().monospacedDigit())
                    .frame(width: 36)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .liquidGlassPill(interactive: false)

        case .style:
            HStack(spacing: 8) {
                ForEach([("plain", "极简无框"), ("pill", "柔和胶囊"), ("card", "描边卡片")], id: \.0) { styleId, label in
                    let active = (node.fillStyle == styleId)
                    Button {
                        updateNode(id: node.id) { $0.fillStyle = styleId }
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
            .liquidGlassPill(interactive: false)
        }
    }

    // MARK: - Whole-Map Corner Scale Handle

    private func wholeMapCornerHandle(signX: CGFloat, signY: CGFloat) -> some View {
        ProdraftsSelectionDot(color: Color(hex: "#007AFF"), size: 10)
            .frame(width: 28, height: 28)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { val in
                        let proj = (val.translation.width * signX + val.translation.height * signY) * 0.0032
                        liveScaleDelta = proj
                    }
                    .onEnded { _ in
                        var copy = map
                        copy.scale = Double(effectiveScale)
                        onUpdateMap(copy)
                        liveScaleDelta = 0
                    }
            )
    }

    // MARK: - Tree Mutation Helpers

    private func findNode(id: UUID, in node: MindMapNode) -> MindMapNode? {
        if node.id == id { return node }
        for child in node.children {
            if let found = findNode(id: id, in: child) { return found }
        }
        return nil
    }

    private func updateNode(id: UUID, mutate: (inout MindMapNode) -> Void) {
        var copy = map
        mutateRecursive(id: id, in: &copy.root, mutate: mutate)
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

    private func addChild(to parentId: UUID, side: String) {
        let newChildColor: String = {
            if map.themeStyle == "colorful" {
                return branchPalette[Int.random(in: 0..<branchPalette.count)]
            }
            return "#1C1C1E"
        }()
        let newNode = MindMapNode(
            title: "新想法",
            colorHex: newChildColor,
            fontSize: 17,
            side: side
        )
        updateNode(id: parentId) { parent in
            parent.isCollapsed = false
            parent.children.append(newNode)
        }
        withAnimation(InkMotion.popover) {
            selectedNodeId = newNode.id
        }
    }

    private func addSibling(after targetId: UUID, initialTitle: String = "新想法") {
        var copy = map
        var createdId: UUID? = nil
        insertSiblingRecursive(targetId: targetId, in: &copy.root, title: initialTitle, createdId: &createdId)
        onUpdateMap(copy)
        if let createdId {
            withAnimation(InkMotion.popover) {
                selectedNodeId = createdId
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
        var copy = map
        removeNodeRecursive(id: id, in: &copy.root)
        onUpdateMap(copy)
        selectedNodeId = nil
        activeNodePanel = nil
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

// MARK: - Individual Interactive Node Cell (Screenshots 2, 3, 5)

private struct ProdraftsMindMapNodeCell: View {
    let node: MindMapNode
    let isRoot: Bool
    let isLeftSide: Bool
    let isNodeSelected: Bool
    let isCanvasSelectMode: Bool
    let fontSize: CGFloat
    let isBold: Bool
    let textColor: Color
    let fillStyle: String
    let isDarkCanvas: Bool
    let onTapSelect: () -> Void
    let onCommitTitle: (String) -> Void
    let onScaleFontSize: (CGFloat) -> Void
    let onAddChildRight: () -> Void
    let onAddChildLeft: () -> Void
    let onAddSiblingBelow: () -> Void

    @State private var editingText: String = ""
    @State private var liveFontDelta: CGFloat = 0

    private var displayFontSize: CGFloat {
        max(12, min(48, fontSize + liveFontDelta))
    }

    var body: some View {
        ZStack {
            // Node Text (inline editable when selected!)
            Group {
                if isNodeSelected {
                    TextField("输入想法...", text: $editingText)
                        .font(.system(size: displayFontSize, weight: isBold ? .bold : .regular))
                        .underline(node.isUnderlined)
                        .foregroundStyle(textColor)
                        .fixedSize(horizontal: true, vertical: false)
                        .onChange(of: editingText) { _, val in
                            if val != node.title { onCommitTitle(val) }
                        }
                } else {
                    Text(node.title.isEmpty ? "新想法" : node.title)
                        .font(.system(size: displayFontSize, weight: isBold ? .bold : .regular))
                        .underline(node.isUnderlined)
                        .foregroundStyle(textColor)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.horizontal, fillStyle == "plain" ? 8 : 14)
            .padding(.vertical, fillStyle == "plain" ? 5 : 8)
            .background {
                if fillStyle == "pill" {
                    Capsule()
                        .fill(textColor.opacity(0.12))
                } else if fillStyle == "card" {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isDarkCanvas ? Color(white: 0.16) : Color.white.opacity(0.92))
                        .shadow(color: .black.opacity(0.06), radius: 4, y: 2)
                }
            }
            .overlay {
                if fillStyle == "card" && !isNodeSelected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(textColor.opacity(0.45), lineWidth: 1.4)
                }
            }
            // Prodrafts Selected Node Chrome: Blue Box + Left/Right Blue Dots + Bottom-Right Green Scale Dot + Blue Quick-Add Circles!
            .overlay {
                if isNodeSelected {
                    ZStack {
                        Rectangle()
                            .stroke(Color(hex: "#007AFF"), lineWidth: 1.4)
                            .allowsHitTesting(false)

                        // Left & Right blue anchor dots
                        ProdraftsSelectionDot(color: Color(hex: "#007AFF"), size: 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .offset(x: -4)
                            .allowsHitTesting(false)

                        ProdraftsSelectionDot(color: Color(hex: "#007AFF"), size: 8)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .offset(x: 4)
                            .allowsHitTesting(false)

                        // Bottom-Right Green Dot: drag diagonally to scale this node's font size!
                        ProdraftsSelectionDot(color: Color(hex: "#34C759"), size: 9)
                            .frame(width: 24, height: 24)
                            .contentShape(Circle())
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                            .offset(x: 11, y: 11)
                            .gesture(
                                DragGesture(minimumDistance: 1)
                                    .onChanged { val in
                                        liveFontDelta = (val.translation.width + val.translation.height) * 0.14
                                    }
                                    .onEnded { _ in
                                        onScaleFontSize(displayFontSize.rounded())
                                        liveFontDelta = 0
                                    }
                            )
                    }
                }
            }
            // Floating Sky-Blue Circular Quick-Add Buttons outside node bounds (exact match to Screenshots 2, 3, 5!)
            .overlay(alignment: isLeftSide ? .leading : .trailing) {
                if isNodeSelected {
                    quickAddNodeCircle(
                        icon: isLeftSide ? "arrow.left" : "arrow.right",
                        action: isLeftSide ? onAddChildLeft : onAddChildRight
                    )
                    .offset(x: isLeftSide ? -36 : 36)
                }
            }
            .overlay(alignment: .leading) {
                if isNodeSelected && isRoot {
                    // Root node gets BOTH left & right quick-add buttons (Screenshot 2!)
                    quickAddNodeCircle(icon: "arrow.left", action: onAddChildLeft)
                        .offset(x: -36)
                }
            }
            .overlay(alignment: .bottom) {
                if isNodeSelected && !isRoot {
                    // Child nodes get a bottom quick-add SIBLING button (Screenshots 3 & 5!)
                    quickAddNodeCircle(icon: "arrow.turn.down.right", action: onAddSiblingBelow)
                        .offset(y: 34)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                onTapSelect()
            }
        }
        .onAppear { editingText = node.title }
        .onChange(of: node.title) { _, val in if editingText != val { editingText = val } }
    }

    private func quickAddNodeCircle(icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Color(hex: "#6EA8FE"), in: Circle())
                .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                .shadow(color: Color(hex: "#007AFF").opacity(0.28), radius: 5, y: 2)
        }
        .buttonStyle(.tactile(0.88))
    }
}
