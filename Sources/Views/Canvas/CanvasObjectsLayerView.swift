import SwiftUI
import UIKit

struct CanvasObjectsLayerView: View {
    let draft: Draft
    let settings: AppSettings
    let isInteractive: Bool
    let renderZoomScale: CGFloat
    let hitTestRegistry: CanvasHitTestRegistry?
    let loadImage: (String) -> UIImage?
    let resolveFileURL: (String) -> URL
    let onRasterizeFileCard: (CanvasFileCardItem) -> Void
    let onUpdateDraft: (Draft) -> Void
    let onAskAIWithText: (String) -> Void
    let onAskAIWithImage: (CanvasImageItem) -> Void
    let onPreviewImage: (UIImage) -> Void
    let onConvertImageToMindMap: (CanvasImageItem) -> Void
    let onShowToast: (String) -> Void

    @State private var selectedObjectId: UUID? = nil

    private func snap(_ value: Double) -> Double {
        guard settings.autoAlignSnap else { return value }
        return (value / 12.0).rounded() * 12.0
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    if selectedObjectId != nil {
                        withAnimation(InkMotion.popover) {
                            selectedObjectId = nil
                        }
                    }
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }

            // 1. Prodrafts-Style Interactive Images
            ForEach(draft.imageItems) { item in
                ProdraftsImageCard(
                    item: item,
                    image: loadImage(item.fileName),
                    globalRoundedCorners: settings.mediaRoundedCorners,
                    showGuides: settings.showAlignmentGuides,
                    isCanvasSelectMode: isInteractive,
                    isSelected: selectedObjectId == item.id,
                    onSelect: { selectedObjectId = item.id },
                    onUpdate: { updated in
                        var copy = draft
                        if let idx = copy.imageItems.firstIndex(where: { $0.id == item.id }) {
                            var snapped = updated
                            snapped.x = snap(snapped.x)
                            snapped.y = snap(snapped.y)
                            copy.imageItems[idx] = snapped
                            onUpdateDraft(copy)
                        }
                    },
                    onDuplicate: {
                        var copy = draft
                        var dup = item
                        dup.id = UUID()
                        dup.x += 34
                        dup.y += 34
                        copy.imageItems.append(dup)
                        onUpdateDraft(copy)
                        selectedObjectId = dup.id
                    },
                    onDelete: {
                        var copy = draft
                        copy.imageItems.removeAll { $0.id == item.id }
                        if selectedObjectId == item.id { selectedObjectId = nil }
                        onUpdateDraft(copy)
                    },
                    onAskAI: { onAskAIWithImage(item) },
                    onPreview: onPreviewImage,
                    onConvertToMindMap: { onConvertImageToMindMap(item) },
                    onToast: onShowToast
                )
            }

            // 1.5 Embedded Local Document Cards (PDF / Word / Office)
            ForEach(draft.fileCardItems) { card in
                CanvasFileCard(
                    item: card,
                    fileURL: resolveFileURL(card.fileName),
                    isInteractive: isInteractive,
                    onMove: { dx, dy in
                        var copy = draft
                        if let idx = copy.fileCardItems.firstIndex(where: { $0.id == card.id }) {
                            copy.fileCardItems[idx].x = snap(copy.fileCardItems[idx].x + dx)
                            copy.fileCardItems[idx].y = snap(copy.fileCardItems[idx].y + dy)
                            onUpdateDraft(copy)
                        }
                    },
                    onResize: { newW, newH in
                        var copy = draft
                        if let idx = copy.fileCardItems.firstIndex(where: { $0.id == card.id }) {
                            copy.fileCardItems[idx].width = max(260, min(1400, newW))
                            copy.fileCardItems[idx].height = max(300, min(1800, newH))
                            onUpdateDraft(copy)
                        }
                    },
                    onScale: { factor in
                        var copy = draft
                        if let idx = copy.fileCardItems.firstIndex(where: { $0.id == card.id }) {
                            copy.fileCardItems[idx].width = max(260, min(1400, copy.fileCardItems[idx].width * factor))
                            copy.fileCardItems[idx].height = max(300, min(1800, copy.fileCardItems[idx].height * factor))
                            onUpdateDraft(copy)
                        }
                    },
                    onRasterizeToImages: {
                        onRasterizeFileCard(card)
                    },
                    onDelete: {
                        var copy = draft
                        copy.fileCardItems.removeAll { $0.id == card.id }
                        onUpdateDraft(copy)
                    }
                )
            }

            // 2. Resizable Geometric Shapes (4-corner drag resize!)
            ForEach(draft.shapeItems) { shape in
                CanvasShapeCard(
                    item: shape,
                    isDarkCanvas: draft.canvasTheme.isDark,
                    isInteractive: isInteractive,
                    isSelected: selectedObjectId == shape.id,
                    onSelect: { selectedObjectId = shape.id },
                    onUpdate: { updated in
                        var copy = draft
                        if let idx = copy.shapeItems.firstIndex(where: { $0.id == shape.id }) {
                            var snapped = updated
                            snapped.x = snap(snapped.x)
                            snapped.y = snap(snapped.y)
                            copy.shapeItems[idx] = snapped
                            onUpdateDraft(copy)
                        }
                    },
                    onDelete: {
                        var copy = draft
                        copy.shapeItems.removeAll { $0.id == shape.id }
                        if selectedObjectId == shape.id { selectedObjectId = nil }
                        onUpdateDraft(copy)
                    }
                )
            }

            // 3. Editable & Resizable Tables (drag right edge to resize column width!)
            ForEach(draft.tableItems) { table in
                CanvasTableCard(
                    item: table,
                    isDarkCanvas: draft.canvasTheme.isDark,
                    isInteractive: isInteractive,
                    onUpdate: { updated in
                        var copy = draft
                        if let idx = copy.tableItems.firstIndex(where: { $0.id == table.id }) {
                            copy.tableItems[idx] = updated
                            onUpdateDraft(copy)
                        }
                    },
                    onDelete: {
                        var copy = draft
                        copy.tableItems.removeAll { $0.id == table.id }
                        onUpdateDraft(copy)
                    }
                )
            }

            // 4. Prodrafts-Style Resizable Text Boxes & Sticky Notes
            ForEach(draft.textItems) { item in
                ProdraftsTextStickyCard(
                    item: item,
                    fontDesign: settings.handwritingFont.fontDesign,
                    isDarkCanvas: draft.canvasTheme.isDark,
                    isCanvasSelectMode: isInteractive,
                    isSelected: selectedObjectId == item.id,
                    onSelect: { selectedObjectId = item.id },
                    onUpdate: { updated in
                        var copy = draft
                        if let idx = copy.textItems.firstIndex(where: { $0.id == item.id }) {
                            copy.textItems[idx] = updated
                            onUpdateDraft(copy)
                        }
                    },
                    onDuplicate: {
                        var copy = draft
                        var dup = item
                        dup.id = UUID()
                        dup.x += 34
                        dup.y += 34
                        copy.textItems.append(dup)
                        onUpdateDraft(copy)
                        selectedObjectId = dup.id
                    },
                    onDelete: {
                        var copy = draft
                        copy.textItems.removeAll { $0.id == item.id }
                        if selectedObjectId == item.id { selectedObjectId = nil }
                        onUpdateDraft(copy)
                    },
                    onAskAI: onAskAIWithText,
                    onToast: onShowToast
                )
            }

            // 5. Prodrafts-Style Minimalist Vector Bezier Mind Maps
            ForEach(draft.mindMaps) { map in
                ProdraftsMindMapCard(
                    map: map,
                    settings: settings,
                    isDarkCanvas: draft.canvasTheme.isDark,
                    isCanvasSelectMode: isInteractive,
                    isMapSelected: selectedObjectId == map.id,
                    hitTestRegistry: hitTestRegistry,
                    onSelectMap: { selectedObjectId = map.id },
                    onUpdateMap: { updatedMap in
                        var copy = draft
                        if let idx = copy.mindMaps.firstIndex(where: { $0.id == map.id }) {
                            copy.mindMaps[idx] = updatedMap
                            onUpdateDraft(copy)
                        }
                    },
                    onDuplicateMap: {
                        var copy = draft
                        var dup = map
                        dup.id = UUID()
                        dup.x += 44
                        dup.y += 44
                        copy.mindMaps.append(dup)
                        onUpdateDraft(copy)
                        selectedObjectId = dup.id
                    },
                    onDeleteMap: {
                        var copy = draft
                        copy.mindMaps.removeAll { $0.id == map.id }
                        if selectedObjectId == map.id { selectedObjectId = nil }
                        onUpdateDraft(copy)
                    },
                    onAskAI: onAskAIWithText,
                    onToast: onShowToast
                )
            }

            // 6. Visual Canvas Pins (PPT View Bookmarks)
            ForEach(draft.bookmarks) { pin in
                HStack(spacing: 4) {
                    Image(systemName: "mappin.circle.fill")
                        .foregroundStyle(Color(hex: pin.colorHex))
                    Text(pin.name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color(hex: pin.colorHex).opacity(0.6), lineWidth: 1))
                .shadow(color: .black.opacity(0.1), radius: 4, y: 2)
                .position(x: CGFloat(pin.pinX), y: CGFloat(pin.pinY))
                .allowsHitTesting(false)
            }

            // 7. Review Occlusion Tape (freely drag-resizable W & H!)
            ForEach(draft.tapeItems) { tape in
                CanvasTapeCard(
                    item: tape,
                    isInteractive: isInteractive,
                    isSelected: selectedObjectId == tape.id,
                    onSelect: { selectedObjectId = tape.id },
                    onToggleReveal: {
                        updateTape(tape.id) { $0.isRevealed.toggle() }
                    },
                    onUpdate: { updated in
                        var copy = draft
                        if let idx = copy.tapeItems.firstIndex(where: { $0.id == tape.id }) {
                            var snapped = updated
                            snapped.x = snap(snapped.x)
                            snapped.y = snap(snapped.y)
                            copy.tapeItems[idx] = snapped
                            onUpdateDraft(copy)
                        }
                    },
                    onDelete: {
                        var copy = draft
                        copy.tapeItems.removeAll { $0.id == tape.id }
                        if selectedObjectId == tape.id { selectedObjectId = nil }
                        onUpdateDraft(copy)
                    }
                )
            }

            // 8. Stickers & Stamps (drag-scalable!)
            ForEach(draft.stickerItems) { sticker in
                CanvasStickerCard(
                    item: sticker,
                    isInteractive: isInteractive,
                    onMove: { dx, dy in
                        var copy = draft
                        if let idx = copy.stickerItems.firstIndex(where: { $0.id == sticker.id }) {
                            copy.stickerItems[idx].x = snap(copy.stickerItems[idx].x + dx)
                            copy.stickerItems[idx].y = snap(copy.stickerItems[idx].y + dy)
                            onUpdateDraft(copy)
                        }
                    },
                    onSetScale: { newScale in
                        var copy = draft
                        if let idx = copy.stickerItems.firstIndex(where: { $0.id == sticker.id }) {
                            copy.stickerItems[idx].scale = max(0.5, min(3.5, newScale))
                            onUpdateDraft(copy)
                        }
                    },
                    onDelete: {
                        var copy = draft
                        copy.stickerItems.removeAll { $0.id == sticker.id }
                        onUpdateDraft(copy)
                    }
                )
            }

            // 9. Embedded Live Web Cards (drag-resizable!)
            ForEach(draft.webCardItems) { webCard in
                CanvasWebCardView(
                    item: webCard,
                    isInteractive: isInteractive,
                    onUpdate: { updated in
                        var copy = draft
                        if let idx = copy.webCardItems.firstIndex(where: { $0.id == webCard.id }) {
                            copy.webCardItems[idx] = updated
                            onUpdateDraft(copy)
                        }
                    },
                    onDelete: {
                        var copy = draft
                        copy.webCardItems.removeAll { $0.id == webCard.id }
                        onUpdateDraft(copy)
                    }
                )
            }

            // 10. Math Formula Cards (drag-scalable font size!)
            ForEach(draft.formulaItems) { formula in
                CanvasFormulaCard(
                    item: formula,
                    isDarkCanvas: draft.canvasTheme.isDark,
                    isInteractive: isInteractive,
                    onUpdate: { updated in
                        var copy = draft
                        if let idx = copy.formulaItems.firstIndex(where: { $0.id == formula.id }) {
                            copy.formulaItems[idx] = updated
                            onUpdateDraft(copy)
                        }
                    },
                    onDelete: {
                        var copy = draft
                        copy.formulaItems.removeAll { $0.id == formula.id }
                        onUpdateDraft(copy)
                    }
                )
            }
        }
        .frame(width: CGFloat(draft.canvasWidth), height: CGFloat(draft.canvasHeight), alignment: .topLeading)
        .coordinateSpace(name: "CanvasObjectsSpace")
        .environment(\.displayScale, min(8.0, UIScreen.main.scale * max(1.0, renderZoomScale)))
        .allowsHitTesting(isInteractive)
        .onChange(of: selectedObjectId) { _, newId in
            hitTestRegistry?.activeSelectedId = newId
        }
        .onChange(of: isInteractive) { _, active in
            if !active {
                selectedObjectId = nil
                hitTestRegistry?.activeSelectedId = nil
            }
        }
        .onChange(of: draft.imageItems.count) { oldCount, newCount in
            if newCount > oldCount, let last = draft.imageItems.last { selectedObjectId = last.id }
        }
        .onChange(of: draft.textItems.count) { oldCount, newCount in
            if newCount > oldCount, let last = draft.textItems.last { selectedObjectId = last.id }
        }
        .onChange(of: draft.mindMaps.count) { oldCount, newCount in
            if newCount > oldCount, let last = draft.mindMaps.last { selectedObjectId = last.id }
        }
        .onChange(of: draft.shapeItems.count) { oldCount, newCount in
            if newCount > oldCount, let last = draft.shapeItems.last { selectedObjectId = last.id }
        }
        .onChange(of: draft.tapeItems.count) { oldCount, newCount in
            if newCount > oldCount, let last = draft.tapeItems.last { selectedObjectId = last.id }
        }
    }

    private func updateTape(_ id: UUID, mutate: (inout CanvasTapeItem) -> Void) {
        var copy = draft
        guard let idx = copy.tapeItems.firstIndex(where: { $0.id == id }) else { return }
        mutate(&copy.tapeItems[idx])
        onUpdateDraft(copy)
    }
}

// MARK: - Sticker Card (Zero-Ghosting CanvasObjectsSpace Drag + Drag Scale Handle!)

private struct CanvasStickerCard: View {
    let item: CanvasStickerItem
    let isInteractive: Bool
    let onMove: (Double, Double) -> Void
    let onSetScale: (Double) -> Void
    let onDelete: () -> Void

    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var liveScaleDelta: Double = 0
    @State private var isScaling = false

    private var effectiveScale: CGFloat {
        CGFloat(max(0.5, min(3.5, item.scale + liveScaleDelta)))
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            // Vector-sized sticker content (scales real font size -> razor-sharp!)
            Group {
                if item.isBadge {
                    HStack(spacing: 6 * effectiveScale) {
                        if let sym = item.symbolName, !sym.isEmpty {
                            Image(systemName: sym)
                                .font(.system(size: 16 * effectiveScale, weight: .bold))
                        }
                        Text(item.text)
                            .font(.system(size: 15 * effectiveScale, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14 * effectiveScale)
                    .padding(.vertical, 8 * effectiveScale)
                    .background(
                        LinearGradient(
                            colors: [Color(hex: item.colorHex), Color(hex: item.colorHex).opacity(0.82)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: Capsule()
                    )
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.45), lineWidth: 1))
                    .shadow(color: Color(hex: item.colorHex).opacity(0.32), radius: 8, y: 4)
                } else {
                    Text(item.text)
                        .font(.system(size: 40 * effectiveScale))
                        .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
                }
            }
            .rotationEffect(.degrees(item.rotationDegrees))
            .padding(isInteractive ? 14 : 0)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isInteractive ? Color(hex: "#007AFF").opacity(0.65) : .clear, style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                    .allowsHitTesting(false)
            )
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .named("CanvasObjectsSpace"))
                    .onChanged { val in
                        guard isInteractive else { return }
                        isDragging = true
                        dragOffset = val.translation
                    }
                    .onEnded { val in
                        guard isInteractive else { return }
                        isDragging = false
                        onMove(Double(val.translation.width), Double(val.translation.height))
                        dragOffset = .zero
                    }
            )
            .padding(18)

            if isInteractive {
                HStack(spacing: 4) {
                    Button { onSetScale(item.scale * 0.85) } label: {
                        Image(systemName: "minus")
                            .font(.caption2.bold())
                            .frame(width: 26, height: 26)
                            .liquidGlassCircle(interactive: false)
                    }
                    .buttonStyle(.tactile(0.90))

                    Button { onSetScale(item.scale * 1.18) } label: {
                        Image(systemName: "plus")
                            .font(.caption2.bold())
                            .frame(width: 26, height: 26)
                            .liquidGlassCircle(interactive: false)
                    }
                    .buttonStyle(.tactile(0.90))

                    Button(role: .destructive, action: onDelete) {
                        Image(systemName: "xmark")
                            .font(.caption2.bold())
                            .foregroundStyle(.red)
                            .frame(width: 26, height: 26)
                            .liquidGlassCircle(interactive: false)
                    }
                    .buttonStyle(.tactile(0.90))
                }
                .padding(.top, 2)
                .padding(.trailing, 4)

                // Bottom-Right Green Drag-to-Scale Handle
                ProdraftsSelectionDot(color: Color(hex: "#34C759"), size: 10)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named("CanvasObjectsSpace"))
                            .onChanged { val in
                                isScaling = true
                                liveScaleDelta = Double((val.translation.width + val.translation.height) * 0.008)
                            }
                            .onEnded { _ in
                                onSetScale(Double(effectiveScale))
                                liveScaleDelta = 0
                                isScaling = false
                            }
                    )
            }
        }
        .position(x: CGFloat(item.x) + dragOffset.width, y: CGFloat(item.y) + dragOffset.height)
        .transaction { txn in
            if isDragging || isScaling { txn.animation = nil }
        }
    }
}

// MARK: - Math Formula Card (Zero-Ghosting Drag + Green Drag-to-Scale Font Size!)

private struct CanvasFormulaCard: View {
    let item: CanvasFormulaItem
    let isDarkCanvas: Bool
    let isInteractive: Bool
    let onUpdate: (CanvasFormulaItem) -> Void
    let onDelete: () -> Void

    @State private var formulaText: String = ""
    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var liveFontDelta: Double = 0
    @State private var isScaling = false

    private let quickMathSymbols = ["∑", "∫", "√", "π", "α", "β", "θ", "Δ", "∞", "±", "×", "÷", "≤", "≥", "≠", "≈", "²", "³", "→"]

    private var effectiveFontSize: CGFloat {
        CGFloat(max(14, min(56, item.fontSize + liveFontDelta)))
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(alignment: .leading, spacing: 8) {
                if isInteractive {
                    HStack(spacing: 8) {
                        Image(systemName: "function")
                            .font(.caption.bold())
                            .foregroundStyle(Color(hex: item.accentHex))
                        Text("公式卡片（拖动移动 · 绿点放大）")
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
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 3, coordinateSpace: .named("CanvasObjectsSpace"))
                            .onChanged { val in
                                isDragging = true
                                dragOffset = val.translation
                            }
                            .onEnded { val in
                                isDragging = false
                                var copy = item
                                copy.x += Double(val.translation.width)
                                copy.y += Double(val.translation.height)
                                onUpdate(copy)
                                dragOffset = .zero
                            }
                    )
                }

                if isInteractive {
                    TextField("输入公式，如 ∫₀^∞ e^(-x²) dx = √π/2", text: $formulaText, axis: .vertical)
                        .font(.system(size: effectiveFontSize, weight: .medium, design: .serif))
                        .italic()
                        .foregroundStyle(isDarkCanvas ? .white : Color(hex: item.accentHex))
                        .onChange(of: formulaText) { _, val in
                            if val != item.formula {
                                var copy = item
                                copy.formula = val
                                onUpdate(copy)
                            }
                        }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(quickMathSymbols, id: \.self) { sym in
                                Button(sym) {
                                    formulaText += sym
                                }
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                                .buttonStyle(.tactile(0.92))
                            }
                        }
                    }
                } else {
                    Text(item.formula)
                        .font(.system(size: effectiveFontSize, weight: .medium, design: .serif))
                        .italic()
                        .foregroundStyle(isDarkCanvas ? .white : Color(hex: item.accentHex))
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(minWidth: 260, maxWidth: 640, alignment: .leading)
            .liquidGlassCard(cornerRadius: 18, clear: true)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color(hex: item.accentHex).opacity(isInteractive ? 0.65 : 0.25), lineWidth: 1.4)
                    .allowsHitTesting(false)
            )
            .padding(18)

            if isInteractive {
                ProdraftsSelectionDot(color: Color(hex: "#34C759"), size: 10)
                    .frame(width: 38, height: 38)
                    .contentShape(Circle())
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named("CanvasObjectsSpace"))
                            .onChanged { val in
                                isScaling = true
                                liveFontDelta = Double((val.translation.width + val.translation.height) * 0.14)
                            }
                            .onEnded { _ in
                                var copy = item
                                copy.fontSize = Double(effectiveFontSize.rounded())
                                onUpdate(copy)
                                liveFontDelta = 0
                                isScaling = false
                            }
                    )
            }
        }
        .position(x: CGFloat(item.x) + dragOffset.width, y: CGFloat(item.y) + dragOffset.height)
        .transaction { txn in
            if isDragging || isScaling { txn.animation = nil }
        }
        .onAppear { formulaText = item.formula }
        .onChange(of: item.formula) { _, val in if formulaText != val { formulaText = val } }
    }
}

// MARK: - Review Occlusion Tape Card (Zero-Ghosting Drag + Full Edge & Corner Drag Resize!)

private struct CanvasTapeCard: View {
    let item: CanvasTapeItem
    let isInteractive: Bool
    let isSelected: Bool
    let onSelect: () -> Void
    let onToggleReveal: () -> Void
    let onUpdate: (CanvasTapeItem) -> Void
    let onDelete: () -> Void

    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var liveRectDelta: CGRect = .zero
    @State private var isResizing = false

    private let handlePad: CGFloat = 24
    private var effectiveW: CGFloat { max(72, min(1400, CGFloat(item.width) + liveRectDelta.width)) }
    private var effectiveH: CGFloat { max(28, min(500, CGFloat(item.height) + liveRectDelta.height)) }

    var body: some View {
        let centerX = CGFloat(item.x) + CGFloat(item.width) * 0.5 + dragOffset.width + liveRectDelta.origin.x
        let centerY = CGFloat(item.y) + CGFloat(item.height) * 0.5 + dragOffset.height + liveRectDelta.origin.y

        ZStack {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(hex: item.colorHex).opacity(item.isRevealed ? 0.14 : 0.94))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                (isInteractive && isSelected) ? Color(hex: "#007AFF") : Color(hex: item.colorHex),
                                style: StrokeStyle(lineWidth: (isInteractive && isSelected) ? 1.8 : (item.isRevealed ? 1.5 : 1), dash: item.isRevealed ? [6, 4] : [])
                            )
                    )
                    .shadow(color: item.isRevealed ? .clear : .black.opacity(0.1), radius: 4, y: 2)

                if !item.isRevealed {
                    HStack(spacing: 6) {
                        Image(systemName: "eye.slash")
                            .font(.caption2)
                        Text(item.label)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.black.opacity(0.68))
                    .padding(.horizontal, 8)
                }
            }
            .frame(width: effectiveW, height: effectiveH)
            .contentShape(Rectangle())
            .onTapGesture {
                if isInteractive { onSelect() }
                withAnimation(.easeInOut(duration: 0.18)) {
                    onToggleReveal()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named("CanvasObjectsSpace"))
                    .onChanged { val in
                        guard isInteractive else { return }
                        if !isSelected { onSelect() }
                        isDragging = true
                        dragOffset = val.translation
                    }
                    .onEnded { val in
                        guard isInteractive else { return }
                        isDragging = false
                        var copy = item
                        copy.x += Double(val.translation.width)
                        copy.y += Double(val.translation.height)
                        onUpdate(copy)
                        dragOffset = .zero
                    }
            )
            .padding(handlePad)

            if isInteractive {
                // Top-right delete pill
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "xmark")
                        .font(.caption2.bold())
                        .foregroundStyle(.red)
                        .frame(width: 24, height: 24)
                        .liquidGlassCircle(interactive: false)
                }
                .buttonStyle(.tactile(0.90))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .offset(x: -(handlePad - 12), y: handlePad - 16)

                // Left & Right blue width handles + Bottom-right green W+H handle (100% inside handlePad!)
                tapeHandle(signX: -1, signY: 0, color: Color(hex: "#007AFF"))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .offset(x: handlePad - 19)

                tapeHandle(signX: 1, signY: 0, color: Color(hex: "#007AFF"))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .offset(x: -(handlePad - 19))

                tapeHandle(signX: 1, signY: 1, color: Color(hex: "#34C759"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .offset(x: -(handlePad - 19), y: -(handlePad - 19))
            }
        }
        .frame(width: effectiveW + handlePad * 2, height: effectiveH + handlePad * 2)
        .position(x: centerX, y: centerY)
        .transaction { txn in
            if isDragging || isResizing { txn.animation = nil }
        }
        .zIndex(isSelected ? 48 : 2)
    }

    private func tapeHandle(signX: CGFloat, signY: CGFloat, color: Color) -> some View {
        ProdraftsSelectionDot(color: color, size: 10)
            .frame(width: 38, height: 38)
            .contentShape(Circle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("CanvasObjectsSpace"))
                    .onChanged { val in
                        isResizing = true
                        liveRectDelta = computeDelta(signX: signX, signY: signY, translation: val.translation)
                    }
                    .onEnded { val in
                        let delta = computeDelta(signX: signX, signY: signY, translation: val.translation)
                        var copy = item
                        let newW = max(72, min(1400, item.width + Double(delta.width)))
                        let newH = max(28, min(500, item.height + Double(delta.height)))
                        let newCX = item.x + item.width * 0.5 + Double(delta.origin.x)
                        let newCY = item.y + item.height * 0.5 + Double(delta.origin.y)
                        copy.width = newW
                        copy.height = newH
                        copy.x = newCX - newW * 0.5
                        copy.y = newCY - newH * 0.5
                        onUpdate(copy)
                        liveRectDelta = .zero
                        isResizing = false
                    }
            )
    }

    private func computeDelta(signX: CGFloat, signY: CGFloat, translation: CGSize) -> CGRect {
        let rawW = CGFloat(item.width) + translation.width * signX
        let rawH = CGFloat(item.height) + translation.height * signY
        let clampedW = max(72, min(1400, rawW))
        let clampedH = max(28, min(500, rawH))
        let dw = signX == 0 ? 0 : (clampedW - CGFloat(item.width))
        let dh = signY == 0 ? 0 : (clampedH - CGFloat(item.height))
        return CGRect(x: dw * 0.5 * signX, y: dh * 0.5 * signY, width: dw, height: dh)
    }
}

// MARK: - Geometric Shape Card (Zero-Ghosting Drag + Full 4-Corner Drag Resize!)

private struct CanvasShapeCard: View {
    let item: CanvasShapeItem
    let isDarkCanvas: Bool
    let isInteractive: Bool
    let isSelected: Bool
    let onSelect: () -> Void
    let onUpdate: (CanvasShapeItem) -> Void
    let onDelete: () -> Void

    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var liveRectDelta: CGRect = .zero
    @State private var isResizing = false
    @State private var localLabel: String = ""

    private let handlePad: CGFloat = 30
    private var effectiveW: CGFloat { max(56, min(1600, CGFloat(item.width) + liveRectDelta.width)) }
    private var effectiveH: CGFloat { max(40, min(1400, CGFloat(item.height) + liveRectDelta.height)) }

    var body: some View {
        let centerX = CGFloat(item.x) + CGFloat(item.width) * 0.5 + dragOffset.width + liveRectDelta.origin.x
        let centerY = CGFloat(item.y) + CGFloat(item.height) * 0.5 + dragOffset.height + liveRectDelta.origin.y

        ZStack {
            ZStack {
                shapeVisual
                    .frame(width: effectiveW, height: effectiveH)

                if item.kind != .arrowRight {
                    if isInteractive && isSelected {
                        TextField("标注...", text: $localLabel)
                            .multilineTextAlignment(.center)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(isDarkCanvas ? .white : .primary)
                            .padding(.horizontal, 12)
                            .onChange(of: localLabel) { _, val in
                                if val != item.label {
                                    var copy = item
                                    copy.label = val
                                    onUpdate(copy)
                                }
                            }
                    } else if !item.label.isEmpty {
                        Text(item.label)
                            .multilineTextAlignment(.center)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(isDarkCanvas ? .white : .primary)
                            .padding(.horizontal, 12)
                    }
                }
            }
            .frame(width: effectiveW, height: effectiveH)
            .contentShape(Rectangle())
            .onTapGesture {
                guard isInteractive else { return }
                withAnimation(InkMotion.popover) { onSelect() }
            }
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named("CanvasObjectsSpace"))
                    .onChanged { val in
                        guard isInteractive else { return }
                        if !isSelected { onSelect() }
                        isDragging = true
                        dragOffset = val.translation
                    }
                    .onEnded { val in
                        guard isInteractive else { return }
                        isDragging = false
                        var copy = item
                        copy.x += Double(val.translation.width)
                        copy.y += Double(val.translation.height)
                        onUpdate(copy)
                        dragOffset = .zero
                    }
            )
            .padding(handlePad)

            if isInteractive && isSelected {
                Rectangle()
                    .stroke(Color(hex: "#007AFF").opacity(0.85), style: StrokeStyle(lineWidth: 1.4, dash: [5, 3]))
                    .frame(width: effectiveW, height: effectiveH)
                    .allowsHitTesting(false)

                shapeCornerHandle(signX: -1, signY: -1, color: Color(hex: "#007AFF"))
                    .position(x: handlePad, y: handlePad)
                shapeCornerHandle(signX: 1, signY: -1, color: Color(hex: "#007AFF"))
                    .position(x: handlePad + effectiveW, y: handlePad)
                shapeCornerHandle(signX: -1, signY: 1, color: Color(hex: "#007AFF"))
                    .position(x: handlePad, y: handlePad + effectiveH)
                shapeCornerHandle(signX: 1, signY: 1, color: Color(hex: "#34C759"))
                    .position(x: handlePad + effectiveW, y: handlePad + effectiveH)

                // Floating mini action pill above shape
                if !isDragging && !isResizing {
                    HStack(spacing: 4) {
                        ProdraftsToolbarIconButton(icon: "trash", tint: .red) {
                            onDelete()
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .liquidGlassPill(interactive: false)
                    .position(x: handlePad + effectiveW * 0.5, y: max(12, handlePad - 26))
                }
            }
        }
        .frame(width: effectiveW + handlePad * 2, height: effectiveH + handlePad * 2)
        .position(x: centerX, y: centerY)
        .transaction { txn in
            if isDragging || isResizing { txn.animation = nil }
        }
        .zIndex(isSelected ? 49 : 2)
        .onAppear { localLabel = item.label }
        .onChange(of: item.label) { _, v in if localLabel != v { localLabel = v } }
    }

    private func shapeCornerHandle(signX: CGFloat, signY: CGFloat, color: Color) -> some View {
        ProdraftsSelectionDot(color: color, size: 10)
            .frame(width: 38, height: 38)
            .contentShape(Circle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("CanvasObjectsSpace"))
                    .onChanged { val in
                        isResizing = true
                        liveRectDelta = computeDelta(signX: signX, signY: signY, translation: val.translation)
                    }
                    .onEnded { val in
                        let delta = computeDelta(signX: signX, signY: signY, translation: val.translation)
                        var copy = item
                        let newW = max(56, min(1600, item.width + Double(delta.width)))
                        let newH = max(40, min(1400, item.height + Double(delta.height)))
                        let newCX = item.x + item.width * 0.5 + Double(delta.origin.x)
                        let newCY = item.y + item.height * 0.5 + Double(delta.origin.y)
                        copy.width = newW
                        copy.height = newH
                        copy.x = newCX - newW * 0.5
                        copy.y = newCY - newH * 0.5
                        onUpdate(copy)
                        liveRectDelta = .zero
                        isResizing = false
                    }
            )
    }

    private func computeDelta(signX: CGFloat, signY: CGFloat, translation: CGSize) -> CGRect {
        let clampedW = max(56, min(1600, CGFloat(item.width) + translation.width * signX))
        let clampedH = max(40, min(1400, CGFloat(item.height) + translation.height * signY))
        let dw = clampedW - CGFloat(item.width)
        let dh = clampedH - CGFloat(item.height)
        return CGRect(x: dw * 0.5 * signX, y: dh * 0.5 * signY, width: dw, height: dh)
    }

    @ViewBuilder
    private var shapeVisual: some View {
        let stroke = Color(hex: item.strokeColorHex)
        let fill = stroke.opacity(item.fillOpacity)

        switch item.kind {
        case .rectangle:
            Rectangle().fill(fill).overlay(Rectangle().stroke(stroke, lineWidth: 2.5))
        case .roundedRect:
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(fill)
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(stroke, lineWidth: 2.5))
        case .circle:
            Ellipse().fill(fill).overlay(Ellipse().stroke(stroke, lineWidth: 2.5))
        case .diamond:
            DiamondShape().fill(fill).overlay(DiamondShape().stroke(stroke, lineWidth: 2.5))
        case .triangle:
            TriangleShape().fill(fill).overlay(TriangleShape().stroke(stroke, lineWidth: 2.5))
        case .arrowRight:
            ArrowRightShape().stroke(stroke, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
        }
    }
}

private struct DiamondShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        p.closeSubpath()
        return p
    }
}

private struct TriangleShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

private struct ArrowRightShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + 6, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX - 10, y: rect.midY))
        p.move(to: CGPoint(x: rect.maxX - 24, y: rect.midY - 14))
        p.addLine(to: CGPoint(x: rect.maxX - 6, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX - 24, y: rect.midY + 14))
        return p
    }
}

// MARK: - Editable & Resizable Canvas Table Card (Zero-Ghosting Drag + Drag Right Edge to Widen Columns!)

private struct CanvasTableCard: View {
    let item: CanvasTableItem
    let isDarkCanvas: Bool
    let isInteractive: Bool
    let onUpdate: (CanvasTableItem) -> Void
    let onDelete: () -> Void

    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var liveColWidthDelta: Double = 0
    @State private var isResizing = false

    private var effectiveColWidth: CGFloat {
        CGFloat(max(80, min(320, item.columnWidth + liveColWidthDelta)))
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            VStack(alignment: .leading, spacing: 0) {
                if isInteractive {
                    HStack(spacing: 8) {
                        Image(systemName: "tablecells")
                            .foregroundStyle(Color.accentColor)
                        Text(item.title)
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Button("+行") {
                            var copy = item
                            let cols = max(1, copy.rows.first?.count ?? 3)
                            copy.rows.append(Array(repeating: "", count: cols))
                            onUpdate(copy)
                        }
                        .font(.caption2.bold())
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button("+列") {
                            var copy = item
                            for idx in copy.rows.indices {
                                copy.rows[idx].append(idx == 0 ? "新列" : "")
                            }
                            onUpdate(copy)
                        }
                        .font(.caption2.bold())
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button(role: .destructive, action: onDelete) {
                            Image(systemName: "trash")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.red)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.accentColor.opacity(0.08))
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 3, coordinateSpace: .named("CanvasObjectsSpace"))
                            .onChanged { val in
                                isDragging = true
                                dragOffset = val.translation
                            }
                            .onEnded { val in
                                isDragging = false
                                var copy = item
                                copy.x += Double(val.translation.width)
                                copy.y += Double(val.translation.height)
                                onUpdate(copy)
                                dragOffset = .zero
                            }
                    )
                }

                VStack(spacing: 0) {
                    ForEach(Array(item.rows.enumerated()), id: \.offset) { rIdx, row in
                        HStack(spacing: 0) {
                            ForEach(Array(row.enumerated()), id: \.offset) { cIdx, cell in
                                TableCellField(
                                    value: cell,
                                    isHeader: rIdx == 0,
                                    isDarkCanvas: isDarkCanvas,
                                    isInteractive: isInteractive,
                                    width: effectiveColWidth,
                                    onCommit: { newVal in
                                        var copy = item
                                        if rIdx < copy.rows.count && cIdx < copy.rows[rIdx].count {
                                            copy.rows[rIdx][cIdx] = newVal
                                            onUpdate(copy)
                                        }
                                    }
                                )
                            }
                        }
                    }
                }
            }
            .background(isDarkCanvas ? Color(white: 0.14) : Color.white.opacity(0.95))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
                    .allowsHitTesting(false)
            )
            .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
            .padding(.trailing, 20)

            // Right-edge blue drag handle to widen/narrow all columns smoothly!
            if isInteractive {
                let colCount = Double(max(1, item.rows.first?.count ?? 3))
                ProdraftsSelectionDot(color: Color(hex: "#007AFF"), size: 10)
                    .frame(width: 38, height: 38)
                    .contentShape(Circle())
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named("CanvasObjectsSpace"))
                            .onChanged { val in
                                isResizing = true
                                liveColWidthDelta = Double(val.translation.width) / colCount
                            }
                            .onEnded { _ in
                                var copy = item
                                copy.columnWidth = Double(effectiveColWidth)
                                onUpdate(copy)
                                liveColWidthDelta = 0
                                isResizing = false
                            }
                    )
            }
        }
        .offset(x: CGFloat(item.x) + dragOffset.width, y: CGFloat(item.y) + dragOffset.height)
        .transaction { txn in
            if isDragging || isResizing { txn.animation = nil }
        }
    }
}

private struct TableCellField: View {
    let value: String
    let isHeader: Bool
    let isDarkCanvas: Bool
    let isInteractive: Bool
    let width: CGFloat
    let onCommit: (String) -> Void

    @State private var draftText: String = ""

    var body: some View {
        Group {
            if isInteractive {
                TextField(isHeader ? "列标题" : "内容", text: $draftText)
                    .font(isHeader ? .subheadline.bold() : .subheadline)
                    .onChange(of: draftText) { _, val in
                        if val != value { onCommit(val) }
                    }
            } else {
                Text(value.isEmpty ? " " : value)
                    .font(isHeader ? .subheadline.bold() : .subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .foregroundStyle(isDarkCanvas ? .white : .primary)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: width, alignment: .leading)
        .background(isHeader ? Color.accentColor.opacity(0.12) : Color.clear)
        .overlay(Rectangle().stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
        .onAppear { draftText = value }
        .onChange(of: value) { _, v in if draftText != v { draftText = v } }
    }
}
