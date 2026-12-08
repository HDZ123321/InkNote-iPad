import SwiftUI

struct CanvasObjectsLayerView: View {
    let draft: Draft
    let settings: AppSettings
    let isInteractive: Bool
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
                }

            // 1. Prodrafts-Style Interactive Images (4 Corner Blue Resize + Orange Rotate + Floating Liquid Glass Capsule)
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
                    onScale: { factor in
                        var copy = draft
                        if let idx = copy.fileCardItems.firstIndex(where: { $0.id == card.id }) {
                            copy.fileCardItems[idx].width = max(280, min(1200, copy.fileCardItems[idx].width * factor))
                            copy.fileCardItems[idx].height = max(320, min(1600, copy.fileCardItems[idx].height * factor))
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

            // 2. Geometric Shapes (形状工具)
            ForEach(draft.shapeItems) { shape in
                CanvasShapeCard(
                    item: shape,
                    isDarkCanvas: draft.canvasTheme.isDark,
                    isInteractive: isInteractive,
                    onChangeLabel: { newLabel in
                        updateShape(shape.id) { $0.label = newLabel }
                    },
                    onMove: { dx, dy in
                        updateShape(shape.id) {
                            $0.x += dx
                            $0.y += dy
                        }
                    },
                    onScale: { factor in
                        updateShape(shape.id) {
                            $0.width = max(60, min(900, $0.width * factor))
                            $0.height = max(44, min(700, $0.height * factor))
                        }
                    },
                    onDelete: {
                        var copy = draft
                        copy.shapeItems.removeAll { $0.id == shape.id }
                        onUpdateDraft(copy)
                    }
                )
            }

            // 3. Editable Tables (画布表格)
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

            // 5. Prodrafts-Style Minimalist Bezier Mind Maps
            ForEach(draft.mindMaps) { map in
                ProdraftsMindMapCard(
                    map: map,
                    settings: settings,
                    isDarkCanvas: draft.canvasTheme.isDark,
                    isCanvasSelectMode: isInteractive,
                    isMapSelected: selectedObjectId == map.id,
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

            // 6. Visual Canvas Pins (大头针)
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
            }

            // 7. Review Occlusion Tape (胶带遮挡与揭示)
            ForEach(draft.tapeItems) { tape in
                CanvasTapeCard(
                    item: tape,
                    isInteractive: isInteractive,
                    onToggleReveal: {
                        updateTape(tape.id) { $0.isRevealed.toggle() }
                    },
                    onMove: { dx, dy in
                        updateTape(tape.id) {
                            $0.x = snap($0.x + dx)
                            $0.y = snap($0.y + dy)
                        }
                    },
                    onResize: { dw, dh in
                        updateTape(tape.id) {
                            $0.width = max(80, min(900, $0.width + dw))
                            $0.height = max(28, min(300, $0.height + dh))
                        }
                    },
                    onDelete: {
                        var copy = draft
                        copy.tapeItems.removeAll { $0.id == tape.id }
                        onUpdateDraft(copy)
                    }
                )
            }

            // 8. Stickers & Stamps (贴纸与学科素材)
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
                    onScale: { factor in
                        var copy = draft
                        if let idx = copy.stickerItems.firstIndex(where: { $0.id == sticker.id }) {
                            copy.stickerItems[idx].scale = max(0.5, min(3.0, copy.stickerItems[idx].scale * factor))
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

            // 9. Embedded Live Web Cards (网页卡片)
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

            // 10. Math Formula Cards (数学公式卡片)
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
        .allowsHitTesting(isInteractive)
        .onChange(of: isInteractive) { _, active in
            if !active { selectedObjectId = nil }
        }
        .onChange(of: draft.imageItems.count) { oldCount, newCount in
            if newCount > oldCount, let last = draft.imageItems.last {
                selectedObjectId = last.id
            }
        }
        .onChange(of: draft.textItems.count) { oldCount, newCount in
            if newCount > oldCount, let last = draft.textItems.last {
                selectedObjectId = last.id
            }
        }
        .onChange(of: draft.mindMaps.count) { oldCount, newCount in
            if newCount > oldCount, let last = draft.mindMaps.last {
                selectedObjectId = last.id
            }
        }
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

    private func updateShape(_ id: UUID, mutate: (inout CanvasShapeItem) -> Void) {
        var copy = draft
        guard let idx = copy.shapeItems.firstIndex(where: { $0.id == id }) else { return }
        mutate(&copy.shapeItems[idx])
        onUpdateDraft(copy)
    }

    private func updateTape(_ id: UUID, mutate: (inout CanvasTapeItem) -> Void) {
        var copy = draft
        guard let idx = copy.tapeItems.firstIndex(where: { $0.id == id }) else { return }
        mutate(&copy.tapeItems[idx])
        onUpdateDraft(copy)
    }
}

// MARK: - Sticker Card (贴纸与学习图章)

private struct CanvasStickerCard: View {
    let item: CanvasStickerItem
    let isInteractive: Bool
    let onMove: (Double, Double) -> Void
    let onScale: (Double) -> Void
    let onDelete: () -> Void

    @State private var dragOffset: CGSize = .zero

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if item.isBadge {
                    HStack(spacing: 6) {
                        if let sym = item.symbolName, !sym.isEmpty {
                            Image(systemName: sym)
                                .font(.body.bold())
                        }
                        Text(item.text)
                            .font(.subheadline.bold())
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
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
                        .font(.system(size: 40))
                        .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
                }
            }
            .scaleEffect(CGFloat(item.scale))
            .rotationEffect(.degrees(item.rotationDegrees))
            .padding(isInteractive ? 12 : 0)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isInteractive ? Color.accentColor.opacity(0.6) : .clear, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )

            if isInteractive {
                HStack(spacing: 4) {
                    Button { onScale(0.85) } label: {
                        Image(systemName: "minus")
                            .font(.caption2.bold())
                            .padding(5)
                            .liquidGlassCircle(interactive: true)
                    }
                    .buttonStyle(.plain)
                    Button { onScale(1.18) } label: {
                        Image(systemName: "plus")
                            .font(.caption2.bold())
                            .padding(5)
                            .liquidGlassCircle(interactive: true)
                    }
                    .buttonStyle(.plain)
                    Button(role: .destructive, action: onDelete) {
                        Image(systemName: "xmark")
                            .font(.caption2.bold())
                            .padding(5)
                            .liquidGlassCircle(interactive: true)
                    }
                    .buttonStyle(.plain)
                }
                .offset(x: 10, y: -12)
            }
        }
        .position(x: CGFloat(item.x) + dragOffset.width, y: CGFloat(item.y) + dragOffset.height)
        .gesture(
            DragGesture()
                .onChanged { val in
                    guard isInteractive else { return }
                    dragOffset = val.translation
                }
                .onEnded { val in
                    guard isInteractive else { return }
                    onMove(Double(val.translation.width), Double(val.translation.height))
                    dragOffset = .zero
                }
        )
    }
}

// MARK: - Math Formula Card (数学公式卡片)

private struct CanvasFormulaCard: View {
    let item: CanvasFormulaItem
    let isDarkCanvas: Bool
    let isInteractive: Bool
    let onUpdate: (CanvasFormulaItem) -> Void
    let onDelete: () -> Void

    @State private var formulaText: String = ""
    @State private var dragOffset: CGSize = .zero

    private let quickMathSymbols = ["∑", "∫", "√", "π", "α", "β", "θ", "Δ", "∞", "±", "×", "÷", "≤", "≥", "≠", "≈", "²", "³", "→"]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isInteractive {
                HStack(spacing: 8) {
                    Image(systemName: "function")
                        .font(.caption.bold())
                        .foregroundStyle(Color(hex: item.accentHex))
                    Text("公式卡片（拖动移动）")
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
                    DragGesture()
                        .onChanged { dragOffset = $0.translation }
                        .onEnded { val in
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
                    .font(.system(size: CGFloat(item.fontSize), weight: .medium, design: .serif))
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
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else {
                Text(item.formula)
                    .font(.system(size: CGFloat(item.fontSize), weight: .medium, design: .serif))
                    .italic()
                    .foregroundStyle(isDarkCanvas ? .white : Color(hex: item.accentHex))
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(minWidth: 260, maxWidth: 480, alignment: .leading)
        .liquidGlassCard(cornerRadius: 18, clear: true)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color(hex: item.accentHex).opacity(isInteractive ? 0.65 : 0.25), lineWidth: 1.4)
        )
        .position(x: CGFloat(item.x) + dragOffset.width, y: CGFloat(item.y) + dragOffset.height)
        .onAppear { formulaText = item.formula }
        .onChange(of: item.formula) { _, val in if formulaText != val { formulaText = val } }
    }
}

// MARK: - Review Occlusion Tape Card (胶带遮挡与揭示)

private struct CanvasTapeCard: View {
    let item: CanvasTapeItem
    let isInteractive: Bool
    let onToggleReveal: () -> Void
    let onMove: (Double, Double) -> Void
    let onResize: (Double, Double) -> Void
    let onDelete: () -> Void

    @State private var dragOffset: CGSize = .zero

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(hex: item.colorHex).opacity(item.isRevealed ? 0.14 : 0.94))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            Color(hex: item.colorHex),
                            style: StrokeStyle(lineWidth: item.isRevealed ? 1.5 : 1, dash: item.isRevealed ? [6, 4] : [])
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

            if isInteractive {
                HStack(spacing: 4) {
                    Spacer()
                    Button { onResize(48, 0) } label: {
                        Image(systemName: "arrow.left.and.right")
                            .font(.caption2)
                            .padding(5)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)

                    Button(role: .destructive, action: onDelete) {
                        Image(systemName: "xmark")
                            .font(.caption2.bold())
                            .padding(5)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.trailing, 4)
            }
        }
        .frame(width: CGFloat(item.width), height: CGFloat(item.height))
        .position(
            x: CGFloat(item.x) + CGFloat(item.width) / 2 + dragOffset.width,
            y: CGFloat(item.y) + CGFloat(item.height) / 2 + dragOffset.height
        )
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.18)) {
                onToggleReveal()
            }
        }
        .gesture(
            DragGesture()
                .onChanged { val in
                    guard isInteractive else { return }
                    dragOffset = val.translation
                }
                .onEnded { val in
                    guard isInteractive else { return }
                    onMove(Double(val.translation.width), Double(val.translation.height))
                    dragOffset = .zero
                }
        )
    }
}

// MARK: - Geometric Shape Card

private struct CanvasShapeCard: View {
    let item: CanvasShapeItem
    let isDarkCanvas: Bool
    let isInteractive: Bool
    let onChangeLabel: (String) -> Void
    let onMove: (Double, Double) -> Void
    let onScale: (Double) -> Void
    let onDelete: () -> Void

    @State private var dragOffset: CGSize = .zero
    @State private var localLabel: String = ""

    var body: some View {
        ZStack {
            shapeVisual
                .frame(width: CGFloat(item.width), height: CGFloat(item.height))

            if item.kind != .arrowRight {
                if isInteractive {
                    TextField("标注...", text: $localLabel)
                        .multilineTextAlignment(.center)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(isDarkCanvas ? .white : .primary)
                        .padding(.horizontal, 12)
                        .onChange(of: localLabel) { _, val in
                            if val != item.label { onChangeLabel(val) }
                        }
                } else if !item.label.isEmpty {
                    Text(item.label)
                        .multilineTextAlignment(.center)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(isDarkCanvas ? .white : .primary)
                        .padding(.horizontal, 12)
                }
            }

            if isInteractive {
                VStack {
                    HStack(spacing: 4) {
                        Spacer()
                        Button { onScale(0.85) } label: {
                            Image(systemName: "minus")
                                .font(.caption2.bold())
                                .padding(5)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                        Button { onScale(1.18) } label: {
                            Image(systemName: "plus")
                                .font(.caption2.bold())
                                .padding(5)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                        Button(role: .destructive, action: onDelete) {
                            Image(systemName: "xmark")
                                .font(.caption2.bold())
                                .padding(5)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .padding(4)
                .frame(width: CGFloat(item.width), height: CGFloat(item.height))
            }
        }
        .position(
            x: CGFloat(item.x) + CGFloat(item.width) / 2 + dragOffset.width,
            y: CGFloat(item.y) + CGFloat(item.height) / 2 + dragOffset.height
        )
        .onAppear { localLabel = item.label }
        .gesture(
            DragGesture()
                .onChanged { val in
                    guard isInteractive else { return }
                    dragOffset = val.translation
                }
                .onEnded { val in
                    guard isInteractive else { return }
                    onMove(Double(val.translation.width), Double(val.translation.height))
                    dragOffset = .zero
                }
        )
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

// MARK: - Editable Canvas Table Card (画布表格)

private struct CanvasTableCard: View {
    let item: CanvasTableItem
    let isDarkCanvas: Bool
    let isInteractive: Bool
    let onUpdate: (CanvasTableItem) -> Void
    let onDelete: () -> Void

    @State private var dragOffset: CGSize = .zero

    var body: some View {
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
                    DragGesture()
                        .onChanged { dragOffset = $0.translation }
                        .onEnded { val in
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
                                width: CGFloat(item.columnWidth),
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
        )
        .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
        .offset(x: CGFloat(item.x) + dragOffset.width, y: CGFloat(item.y) + dragOffset.height)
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

// MARK: - Draggable Text Box Card

private struct CanvasTextCard: View {
    let item: CanvasTextItem
    let fontDesign: Font.Design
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
                        .onChanged { dragOffset = $0.translation }
                        .onEnded { value in
                            onMove(Double(value.translation.width), Double(value.translation.height))
                            dragOffset = .zero
                        }
                )
            }

            TextField("输入文字...", text: $localText, axis: .vertical)
                .font(.system(size: CGFloat(item.fontSize), design: fontDesign))
                .foregroundStyle(Color(hex: item.colorHex))
                .textFieldStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
                .padding(.top, isInteractive ? 2 : 10)
                .onChange(of: localText) { _, newValue in
                    if newValue != item.text { onChangeText(newValue) }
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
        .onChange(of: item.text) { _, newVal in if localText != newVal { localText = newVal } }
    }
}

// MARK: - Draggable / Scalable Image Card

private struct CanvasImageCard: View {
    let item: CanvasImageItem
    let image: UIImage?
    let roundedCorners: Bool
    let showGuides: Bool
    let isInteractive: Bool
    let onMove: (Double, Double) -> Void
    let onScale: (Double) -> Void
    let onDelete: () -> Void

    @State private var dragOffset: CGSize = .zero

    private var cornerRadius: CGFloat { roundedCorners ? 14 : 0 }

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
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(isInteractive ? Color.accentColor : Color.clear, lineWidth: 2)
            )
            .overlay {
                if showGuides && dragOffset != .zero {
                    ZStack {
                        Rectangle().fill(Color.cyan.opacity(0.65)).frame(height: 1)
                        Rectangle().fill(Color.cyan.opacity(0.65)).frame(width: 1)
                    }
                    .allowsHitTesting(false)
                }
            }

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
    let settings: AppSettings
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
                settings: settings,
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
    let settings: AppSettings
    let isRoot: Bool
    let isDarkCanvas: Bool
    let isInteractive: Bool
    let onUpdate: (MindMapNode) -> Void
    let onDeleteSelf: (() -> Void)?

    @State private var editingText: String = ""
    private let branchPalette = ["#34C759", "#FF9500", "#AF52DE", "#FF2D55", "#5AC8FA", "#007AFF"]

    var body: some View {
        HStack(alignment: .center, spacing: settings.mindMapDensity.horizontalSpacing) {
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
                        let colorHex: String
                        switch settings.mindMapNewNodeStyle {
                        case .duplicateNode:
                            colorHex = isRoot ? branchPalette[copy.children.count % branchPalette.count] : node.colorHex
                        case .defaultColor:
                            colorHex = "#007AFF"
                        case .rainbow:
                            colorHex = branchPalette[copy.children.count % branchPalette.count]
                        }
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

            if !node.isCollapsed && !node.children.isEmpty {
                VStack(alignment: .leading, spacing: settings.mindMapDensity.verticalSpacing) {
                    ForEach(Array(node.children.enumerated()), id: \.element.id) { idx, child in
                        HStack(alignment: .center, spacing: 8) {
                            if settings.mindMapShowConnectors {
                                branchConnectorView(color: Color(hex: child.colorHex))
                            }

                            MindMapNodeBranchView(
                                node: child,
                                settings: settings,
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
                .padding(.leading, settings.mindMapShowConnectors ? 4 : 0)
                .overlay(alignment: .leading) {
                    if settings.mindMapShowConnectors {
                        Rectangle()
                            .fill(Color(hex: node.colorHex).opacity(0.35))
                            .frame(width: 2)
                            .padding(.vertical, 14)
                    }
                }
            }
        }
        .onAppear { editingText = node.title }
        .onChange(of: node.title) { _, val in if editingText != val { editingText = val } }
    }

    @ViewBuilder
    private func branchConnectorView(color: Color) -> some View {
        switch settings.mindMapConnectorStyle {
        case .curved:
            Path { p in
                p.move(to: CGPoint(x: 0, y: 8))
                p.addCurve(to: CGPoint(x: 20, y: 8), control1: CGPoint(x: 8, y: 2), control2: CGPoint(x: 12, y: 14))
            }
            .stroke(color.opacity(0.72), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .frame(width: 20, height: 16)
        case .orthogonal:
            RoundedRectangle(cornerRadius: 1)
                .fill(color.opacity(0.7))
                .frame(width: 18, height: 2)
        case .straight:
            HStack(spacing: 2) {
                Rectangle().fill(color.opacity(0.75)).frame(width: 14, height: 1.5)
                Image(systemName: "arrowtriangle.right.fill")
                    .font(.system(size: 6))
                    .foregroundStyle(color.opacity(0.8))
            }
        }
    }
}
