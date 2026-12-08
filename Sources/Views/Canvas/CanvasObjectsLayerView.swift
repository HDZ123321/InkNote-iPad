import SwiftUI

struct CanvasObjectsLayerView: View {
    let draft: Draft
    let isInteractive: Bool
    let loadImage: (String) -> UIImage?
    let onUpdateDraft: (Draft) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear

            // 1. Images
            ForEach(draft.imageItems) { item in
                CanvasImageCard(
                    item: item,
                    image: loadImage(item.fileName),
                    isInteractive: isInteractive,
                    onMove: { dx, dy in
                        updateImage(item.id) { img in
                            img.x += dx
                            img.y += dy
                        }
                    },
                    onScale: { factor in
                        updateImage(item.id) { img in
                            img.width = max(120, min(1400, img.width * factor))
                            img.height = max(100, min(1400, img.height * factor))
                        }
                    },
                    onDelete: {
                        var copy = draft
                        copy.imageItems.removeAll { $0.id == item.id }
                        onUpdateDraft(copy)
                    }
                )
            }

            // 2. Text boxes & sticky notes
            ForEach(draft.textItems) { item in
                CanvasTextCard(
                    item: item,
                    isDarkCanvas: draft.canvasTheme.isDark,
                    isInteractive: isInteractive,
                    onChangeText: { newText in
                        updateText(item.id) { $0.text = newText }
                    },
                    onMove: { dx, dy in
                        updateText(item.id) {
                            $0.x += dx
                            $0.y += dy
                        }
                    },
                    onDelete: {
                        var copy = draft
                        copy.textItems.removeAll { $0.id == item.id }
                        onUpdateDraft(copy)
                    }
                )
            }

            // 3. Interactive Mind Maps
            ForEach(draft.mindMaps) { map in
                MindMapCanvasCard(
                    map: map,
                    isDarkCanvas: draft.canvasTheme.isDark,
                    isInteractive: isInteractive,
                    onUpdateRoot: { newRoot in
                        var copy = draft
                        if let idx = copy.mindMaps.firstIndex(where: { $0.id == map.id }) {
                            copy.mindMaps[idx].root = newRoot
                            onUpdateDraft(copy)
                        }
                    },
                    onMove: { dx, dy in
                        var copy = draft
                        if let idx = copy.mindMaps.firstIndex(where: { $0.id == map.id }) {
                            copy.mindMaps[idx].x += dx
                            copy.mindMaps[idx].y += dy
                            onUpdateDraft(copy)
                        }
                    },
                    onDelete: {
                        var copy = draft
                        copy.mindMaps.removeAll { $0.id == map.id }
                        onUpdateDraft(copy)
                    }
                )
            }
        }
        .frame(width: CGFloat(draft.canvasWidth), height: CGFloat(draft.canvasHeight), alignment: .topLeading)
        .allowsHitTesting(isInteractive)
    }

    private func updateText(_ id: UUID, mutate: (inout CanvasTextItem) -> Void) {
        var copy = draft
        guard let idx = copy.textItems.firstIndex(where: { $0.id == id }) else { return }
        mutate(&copy.textItems[idx])
        onUpdateDraft(copy)
    }

    private func updateImage(_ id: UUID, mutate: (inout CanvasImageItem) -> Void) {
        var copy = draft
        guard let idx = copy.imageItems.firstIndex(where: { $0.id == id }) else { return }
        mutate(&copy.imageItems[idx])
        onUpdateDraft(copy)
    }
}

// MARK: - Draggable Text Box Card

private struct CanvasTextCard: View {
    let item: CanvasTextItem
    let isDarkCanvas: Bool
    let isInteractive: Bool
    let onChangeText: (String) -> Void
    let onMove: (Double, Double) -> Void
    let onDelete: () -> Void

    @State private var localText: String = ""
    @State private var dragOffset: CGSize = .zero

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isInteractive {
                HStack(spacing: 8) {
                    Image(systemName: "line.3.horizontal")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(item.isSticky ? "便签" : "文本框")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(role: .destructive, action: onDelete) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.top, 6)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            dragOffset = value.translation
                        }
                        .onEnded { value in
                            onMove(Double(value.translation.width), Double(value.translation.height))
                            dragOffset = .zero
                        }
                )
            }

            TextField("输入文字...", text: $localText, axis: .vertical)
                .font(.system(size: CGFloat(item.fontSize)))
                .foregroundStyle(Color(hex: item.colorHex))
                .textFieldStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
                .padding(.top, isInteractive ? 2 : 10)
                .onChange(of: localText) { _, newValue in
                    if newValue != item.text {
                        onChangeText(newValue)
                    }
                }
        }
        .frame(width: CGFloat(item.width), alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(item.isSticky ? Color(hex: item.stickyColorHex).opacity(0.92) : (isInteractive ? Color.primary.opacity(0.05) : Color.clear))
                .shadow(color: item.isSticky ? Color.black.opacity(0.08) : .clear, radius: 8, y: 3)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isInteractive ? Color.accentColor.opacity(0.45) : (item.isSticky ? Color.black.opacity(0.06) : Color.clear),
                    style: StrokeStyle(lineWidth: 1, dash: isInteractive ? [5, 4] : [])
                )
        )
        .position(
            x: CGFloat(item.x) + CGFloat(item.width) / 2 + dragOffset.width,
            y: CGFloat(item.y) + 65 + dragOffset.height
        )
        .onAppear { localText = item.text }
        .onChange(of: item.text) { _, newVal in
            if localText != newVal { localText = newVal }
        }
    }
}

// MARK: - Draggable / Scalable Image Card

private struct CanvasImageCard: View {
    let item: CanvasImageItem
    let image: UIImage?
    let isInteractive: Bool
    let onMove: (Double, Double) -> Void
    let onScale: (Double) -> Void
    let onDelete: () -> Void

    @State private var dragOffset: CGSize = .zero

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        Color.secondary.opacity(0.15)
                        Image(systemName: "photo")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: CGFloat(item.width), height: CGFloat(item.height))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isInteractive ? Color.accentColor : Color.clear, lineWidth: 2)
            )

            if isInteractive {
                HStack(spacing: 6) {
                    Button { onScale(0.85) } label: {
                        Image(systemName: "minus.magnifyingglass")
                            .padding(6)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    Button { onScale(1.18) } label: {
                        Image(systemName: "plus.magnifyingglass")
                            .padding(6)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    Button(role: .destructive, action: onDelete) {
                        Image(systemName: "trash")
                            .padding(6)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                }
                .font(.caption)
                .padding(8)
            }
        }
        .position(
            x: CGFloat(item.x) + CGFloat(item.width) / 2 + dragOffset.width,
            y: CGFloat(item.y) + CGFloat(item.height) / 2 + dragOffset.height
        )
        .gesture(
            DragGesture()
                .onChanged { value in
                    guard isInteractive else { return }
                    dragOffset = value.translation
                }
                .onEnded { value in
                    guard isInteractive else { return }
                    onMove(Double(value.translation.width), Double(value.translation.height))
                    dragOffset = .zero
                }
        )
    }
}

// MARK: - Interactive Mind Map Card

struct MindMapCanvasCard: View {
    let map: MindMapCanvasItem
    let isDarkCanvas: Bool
    let isInteractive: Bool
    let onUpdateRoot: (MindMapNode) -> Void
    let onMove: (Double, Double) -> Void
    let onDelete: () -> Void

    @State private var dragOffset: CGSize = .zero

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isInteractive {
                HStack(spacing: 8) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .foregroundStyle(Color.accentColor)
                    Text("思维导图（拖动此处移动）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(role: .destructive, action: onDelete) {
                        Label("删除导图", systemImage: "trash")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.red)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .gesture(
                    DragGesture()
                        .onChanged { value in dragOffset = value.translation }
                        .onEnded { value in
                            onMove(Double(value.translation.width), Double(value.translation.height))
                            dragOffset = .zero
                        }
                )
            }

            MindMapNodeBranchView(
                node: map.root,
                isRoot: true,
                isDarkCanvas: isDarkCanvas,
                isInteractive: isInteractive,
                onUpdate: { updated in onUpdateRoot(updated) },
                onDeleteSelf: nil
            )
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(isDarkCanvas ? Color.white.opacity(0.04) : Color.white.opacity(0.45))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    isInteractive ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.06),
                    lineWidth: 1
                )
        )
        .offset(x: CGFloat(map.x) + dragOffset.width, y: CGFloat(map.y) + dragOffset.height)
    }
}

private struct MindMapNodeBranchView: View {
    let node: MindMapNode
    let isRoot: Bool
    let isDarkCanvas: Bool
    let isInteractive: Bool
    let onUpdate: (MindMapNode) -> Void
    let onDeleteSelf: (() -> Void)?

    @State private var editingText: String = ""

    private let branchPalette = ["#34C759", "#FF9500", "#AF52DE", "#FF2D55", "#5AC8FA", "#007AFF"]

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            // Node pill
            HStack(spacing: 6) {
                if isInteractive {
                    TextField("主题", text: $editingText)
                        .font(isRoot ? .headline : .subheadline)
                        .foregroundStyle(isRoot ? Color.white : (isDarkCanvas ? Color.white : Color.primary))
                        .frame(minWidth: 72, maxWidth: 190)
                        .fixedSize(horizontal: true, vertical: false)
                        .onChange(of: editingText) { _, val in
                            if val != node.title {
                                var copy = node
                                copy.title = val
                                onUpdate(copy)
                            }
                        }
                } else {
                    Text(node.title.isEmpty ? "未命名节点" : node.title)
                        .font(isRoot ? .headline : .subheadline)
                        .foregroundStyle(isRoot ? Color.white : (isDarkCanvas ? Color.white : Color.primary))
                }

                if !node.children.isEmpty {
                    Button {
                        var copy = node
                        copy.isCollapsed.toggle()
                        onUpdate(copy)
                    } label: {
                        Image(systemName: node.isCollapsed ? "chevron.right.circle.fill" : "chevron.down.circle")
                            .font(.caption)
                            .foregroundStyle(isRoot ? Color.white.opacity(0.85) : Color(hex: node.colorHex))
                    }
                    .buttonStyle(.plain)
                }

                if isInteractive {
                    Button {
                        var copy = node
                        let colorHex = isRoot
                            ? branchPalette[copy.children.count % branchPalette.count]
                            : node.colorHex
                        copy.isCollapsed = false
                        copy.children.append(MindMapNode(title: "新节点", colorHex: colorHex))
                        onUpdate(copy)
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.caption)
                            .foregroundStyle(isRoot ? Color.white.opacity(0.9) : Color(hex: node.colorHex))
                    }
                    .buttonStyle(.plain)

                    if let onDeleteSelf {
                        Button(action: onDeleteSelf) {
                            Image(systemName: "minus.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.red.opacity(0.8))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, isRoot ? 16 : 12)
            .padding(.vertical, isRoot ? 10 : 7)
            .background(
                RoundedRectangle(cornerRadius: isRoot ? 14 : 10, style: .continuous)
                    .fill(isRoot ? Color(hex: node.colorHex) : (isDarkCanvas ? Color(white: 0.16) : Color.white))
                    .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: isRoot ? 14 : 10, style: .continuous)
                    .strokeBorder(Color(hex: node.colorHex), lineWidth: isRoot ? 0 : 1.6)
            )

            // Children column with visual connector line
            if !node.isCollapsed && !node.children.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(node.children.enumerated()), id: \.element.id) { idx, child in
                        HStack(alignment: .center, spacing: 8) {
                            RoundedRectangle(cornerRadius: 1)
                                .fill(Color(hex: child.colorHex).opacity(0.65))
                                .frame(width: 18, height: 2)

                            MindMapNodeBranchView(
                                node: child,
                                isRoot: false,
                                isDarkCanvas: isDarkCanvas,
                                isInteractive: isInteractive,
                                onUpdate: { updatedChild in
                                    var copy = node
                                    if idx < copy.children.count {
                                        copy.children[idx] = updatedChild
                                        onUpdate(copy)
                                    }
                                },
                                onDeleteSelf: {
                                    var copy = node
                                    copy.children.removeAll { $0.id == child.id }
                                    onUpdate(copy)
                                }
                            )
                        }
                    }
                }
                .padding(.leading, 4)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Color(hex: node.colorHex).opacity(0.35))
                        .frame(width: 2)
                        .padding(.vertical, 16)
                }
            }
        }
        .onAppear { editingText = node.title }
        .onChange(of: node.title) { _, val in
            if editingText != val { editingText = val }
        }
    }
}
