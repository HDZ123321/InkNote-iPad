import SwiftUI
import UIKit

struct CanvasObjectsLayerView: View {
    let draft: Draft
    let settings: AppSettings
    let isInteractive: Bool
    let renderZoomScale: CGFloat
    let canvasZoomScale: CGFloat
    var visibleCanvasRect: CGRect? = nil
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
    var onMutateDraft: (((inout Draft) -> Void) -> Void)? = nil
    var cachedImage: ((String) -> UIImage?)? = nil
    var loadImageAsync: ((String, CGFloat) async -> UIImage?)? = nil
    var onCleanupMediaFile: ((String) -> Void)? = nil
    var onCleanupFileCard: ((String) -> Void)? = nil

    @Environment(\.displayScale) private var hostDisplayScale
    @State private var selectedObjectId: UUID? = nil

    private func applyMutation(_ mutate: (inout Draft) -> Void) {
        if let onMutateDraft {
            onMutateDraft(mutate)
        } else {
            var copy = draft
            mutate(&copy)
            onUpdateDraft(copy)
        }
    }

    private func snap(_ value: Double) -> Double {
        guard settings.autoAlignSnap else { return value }
        return (value / 12.0).rounded() * 12.0
    }

    private func smartSnapPosition(
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        excludingId: UUID
    ) -> (Double, Double) {
        guard settings.autoAlignSnap else { return (x, y) }
        let threshold = 10.0
        var bestX: Double? = nil
        var bestDX = threshold + 1.0
        var bestY: Double? = nil
        var bestDY = threshold + 1.0

        func considerRect(_ rx: Double, _ ry: Double, _ rw: Double, _ rh: Double) {
            let xPairs: [(Double, Double)] = [
                (x, rx),
                (x + width, rx + rw),
                (x + width * 0.5, rx + rw * 0.5)
            ]
            for (cand, ref) in xPairs {
                let d = abs(cand - ref)
                if d <= threshold && d < bestDX {
                    bestDX = d
                    bestX = x + (ref - cand)
                }
            }
            let yPairs: [(Double, Double)] = [
                (y, ry),
                (y + height, ry + rh),
                (y + height * 0.5, ry + rh * 0.5)
            ]
            for (cand, ref) in yPairs {
                let d = abs(cand - ref)
                if d <= threshold && d < bestDY {
                    bestDY = d
                    bestY = y + (ref - cand)
                }
            }
        }

        for item in draft.imageItems where item.id != excludingId {
            considerRect(item.x, item.y, item.width, item.height)
        }
        for item in draft.textItems where item.id != excludingId {
            considerRect(item.x, item.y, item.width, item.height ?? (item.isSticky ? 120 : 64))
        }
        for item in draft.fileCardItems where item.id != excludingId {
            considerRect(item.x, item.y, item.width, item.height)
        }
        for item in draft.shapeItems where item.id != excludingId {
            considerRect(item.x, item.y, item.width, item.height)
        }
        for item in draft.tableItems where item.id != excludingId {
            let cols = Double(max(1, item.rows.first?.count ?? 3))
            let rows = Double(max(1, item.rows.count))
            considerRect(item.x, item.y, cols * item.columnWidth, 32 + rows * (item.rowHeight ?? 44))
        }

        return (bestX ?? snap(x), bestY ?? snap(y))
    }

    private func shouldRenderObject(id: UUID, rect: CGRect) -> Bool {
        if selectedObjectId == id { return true }
        guard let cull = visibleCanvasRect else { return true }
        return cull.intersects(rect)
    }

    private var computedDisplayScale: CGFloat {
        let clampedZoom: CGFloat = max(1.0, renderZoomScale)
        let scaled: CGFloat = max(2.0, hostDisplayScale) * clampedZoom
        let maxScale: CGFloat
        if settings.performanceProfile == .eco || DiagnosticsService.isPowerSavingActiveSnapshot {
            maxScale = 2.5
        } else if settings.performanceProfile == .balanced {
            maxScale = 3.5
        } else {
            maxScale = 4.0
        }
        return min(maxScale, scaled)
    }

    private var itemCountSignature: [Int] {
        [
            draft.imageItems.count,
            draft.textItems.count,
            draft.mindMaps.count,
            draft.shapeItems.count,
            draft.tableItems.count,
            draft.formulaItems.count,
            draft.stickerItems.count,
            draft.fileCardItems.count,
            draft.webCardItems.count
        ]
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            backgroundDismissLayer
            primaryMediaAndDocsGroup
            shapesTablesTextMindMapsGroup
            pinsStickersWebFormulasGroup
        }
        .frame(width: CGFloat(draft.canvasWidth), height: CGFloat(draft.canvasHeight), alignment: .topLeading)
        .coordinateSpace(name: "CanvasObjectsSpace")
        .environment(\.displayScale, computedDisplayScale)
        .allowsHitTesting(isInteractive)
        .onChange(of: draft.id) { _, _ in
            selectedObjectId = nil
            hitTestRegistry?.activeSelectedId = nil
        }
        .onChange(of: selectedObjectId) { oldId, newId in
            if let newId {
                hitTestRegistry?.activeSelectedId = newId
            } else if let oldId, hitTestRegistry?.activeSelectedId == oldId {
                hitTestRegistry?.activeSelectedId = nil
            }
        }
        .modifier(CrossLayerSelectionObserver(relay: hitTestRegistry?.selectionRelay) { activeId in
            if let sel = selectedObjectId, activeId != sel {
                selectedObjectId = nil
            }
        })
        .onChange(of: isInteractive) { _, active in
            if !active {
                selectedObjectId = nil
                hitTestRegistry?.activeSelectedId = nil
            }
        }
        .onChange(of: itemCountSignature) { oldCounts, newCounts in
            guard oldCounts.count == 9, newCounts.count == 9 else { return }
            if newCounts[0] > oldCounts[0], let id = draft.imageItems.last?.id { selectedObjectId = id }
            else if newCounts[1] > oldCounts[1], let id = draft.textItems.last?.id { selectedObjectId = id }
            else if newCounts[2] > oldCounts[2], let id = draft.mindMaps.last?.id { selectedObjectId = id }
            else if newCounts[3] > oldCounts[3], let id = draft.shapeItems.last?.id { selectedObjectId = id }
            else if newCounts[4] > oldCounts[4], let id = draft.tableItems.last?.id { selectedObjectId = id }
            else if newCounts[5] > oldCounts[5], let id = draft.formulaItems.last?.id { selectedObjectId = id }
            else if newCounts[6] > oldCounts[6], let id = draft.stickerItems.last?.id { selectedObjectId = id }
            else if newCounts[7] > oldCounts[7], let id = draft.fileCardItems.last?.id { selectedObjectId = id }
            else if newCounts[8] > oldCounts[8], let id = draft.webCardItems.last?.id { selectedObjectId = id }
        }
    }

    private var backgroundDismissLayer: some View {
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
    }

    @ViewBuilder
    private var primaryMediaAndDocsGroup: some View {
        // 1. Prodrafts-Style Interactive Images (Viewport-culled RAM cache fast path + background ImageIO downsample!)
        ForEach(draft.imageItems) { item in
            let rad = item.rotationDegrees * .pi / 180.0
            let rw = CGFloat(item.width) * CGFloat(abs(cos(rad))) + CGFloat(item.height) * CGFloat(abs(sin(rad)))
            let rh = CGFloat(item.width) * CGFloat(abs(sin(rad))) + CGFloat(item.height) * CGFloat(abs(cos(rad)))
            let cx = CGFloat(item.x) + CGFloat(item.width) * 0.5
            let cy = CGFloat(item.y) + CGFloat(item.height) * 0.5
            let bounds = CGRect(
                x: cx - rw * 0.5 - 120,
                y: cy - rh * 0.5 - 120,
                width: rw + 240,
                height: rh + 240
            )
            if shouldRenderObject(id: item.id, rect: bounds) {
                let fastImage: UIImage? = cachedImage?(item.fileName) ?? (loadImageAsync == nil ? loadImage(item.fileName) : nil)
                ProdraftsImageCard(
                    item: item,
                    image: fastImage,
                    globalRoundedCorners: settings.mediaRoundedCorners,
                    showGuides: settings.showAlignmentGuides,
                    isCanvasSelectMode: isInteractive,
                    isSelected: selectedObjectId == item.id,
                    canvasZoomScale: canvasZoomScale,
                    onSelect: { selectedObjectId = item.id },
                    onUpdate: { updated in
                        applyMutation { d in
                            if let idx = d.imageItems.firstIndex(where: { $0.id == item.id }) {
                                var snapped = updated
                                let (sx, sy) = smartSnapPosition(x: snapped.x, y: snapped.y, width: snapped.width, height: snapped.height, excludingId: item.id)
                                snapped.x = sx
                                snapped.y = sy
                                d.imageItems[idx] = snapped
                            }
                        }
                    },
                    onDuplicate: {
                        let dupId = UUID()
                        applyMutation { d in
                            var dup = d.imageItems.first(where: { $0.id == item.id }) ?? item
                            dup.id = dupId
                            dup.x += 34
                            dup.y += 34
                            d.imageItems.append(dup)
                        }
                        selectedObjectId = dupId
                    },
                    onDelete: {
                        if selectedObjectId == item.id { selectedObjectId = nil }
                        applyMutation { d in
                            d.imageItems.removeAll { $0.id == item.id }
                        }
                        onCleanupMediaFile?(item.fileName)
                    },
                    onAskAI: { onAskAIWithImage(item) },
                    onPreview: onPreviewImage,
                    onConvertToMindMap: { onConvertImageToMindMap(item) },
                    onToast: onShowToast,
                    loadImageAsync: loadImageAsync,
                    hitTestRegistry: hitTestRegistry
                )
            }
        }

        // 2. Embedded Local Document Cards (PDF / Word / Office — viewport culled)
        ForEach(draft.fileCardItems) { card in
            let bounds = CGRect(x: CGFloat(card.x), y: CGFloat(card.y), width: CGFloat(card.width), height: CGFloat(card.height))
            if shouldRenderObject(id: card.id, rect: bounds) {
                CanvasFileCard(
                    item: card,
                    fileURL: resolveFileURL(card.fileName),
                    isInteractive: isInteractive,
                    isSelected: selectedObjectId == card.id,
                    canvasZoomScale: canvasZoomScale,
                    onSelect: { selectedObjectId = card.id },
                    onUpdate: { updated in
                        applyMutation { d in
                            if let idx = d.fileCardItems.firstIndex(where: { $0.id == card.id }) {
                                var snapped = updated
                                snapped.x = snap(snapped.x)
                                snapped.y = snap(snapped.y)
                                d.fileCardItems[idx] = snapped
                            }
                        }
                    },
                    onDuplicate: {
                        let dupId = UUID()
                        applyMutation { d in
                            var dup = d.fileCardItems.first(where: { $0.id == card.id }) ?? card
                            dup.id = dupId
                            dup.x += 36
                            dup.y += 36
                            d.fileCardItems.append(dup)
                        }
                        selectedObjectId = dupId
                        onShowToast("已复制文档卡片")
                    },
                    onRasterizeToImages: {
                        onRasterizeFileCard(card)
                    },
                    onDelete: {
                        if selectedObjectId == card.id { selectedObjectId = nil }
                        applyMutation { d in
                            d.fileCardItems.removeAll { $0.id == card.id }
                        }
                        onCleanupFileCard?(card.fileName)
                    },
                    hitTestRegistry: hitTestRegistry
                )
            }
        }
    }

    @ViewBuilder
    private var shapesTablesTextMindMapsGroup: some View {
        // 3. Resizable Geometric Shapes (4-corner drag + top Liquid Glass bar + Delete!)
        ForEach(draft.shapeItems) { shape in
            CanvasShapeCard(
                item: shape,
                isDarkCanvas: draft.canvasTheme.isDark,
                isInteractive: isInteractive,
                isSelected: selectedObjectId == shape.id,
                canvasZoomScale: canvasZoomScale,
                onSelect: { selectedObjectId = shape.id },
                onUpdate: { updated in
                    applyMutation { d in
                        if let idx = d.shapeItems.firstIndex(where: { $0.id == shape.id }) {
                            var snapped = updated
                            snapped.x = snap(snapped.x)
                            snapped.y = snap(snapped.y)
                            d.shapeItems[idx] = snapped
                        }
                    }
                },
                onDuplicate: {
                    let dupId = UUID()
                    applyMutation { d in
                        var dup = d.shapeItems.first(where: { $0.id == shape.id }) ?? shape
                        dup.id = dupId
                        dup.x += 32
                        dup.y += 32
                        d.shapeItems.append(dup)
                    }
                    selectedObjectId = dupId
                    onShowToast("已复制形状")
                },
                onDelete: {
                    if selectedObjectId == shape.id { selectedObjectId = nil }
                    applyMutation { d in
                        d.shapeItems.removeAll { $0.id == shape.id }
                    }
                },
                hitTestRegistry: hitTestRegistry
            )
        }

        // 4. Editable & Resizable Tables (strict table width, +行/-行/+列/-列 top bar, zero 6000pt stretch!)
        ForEach(draft.tableItems) { table in
            CanvasTableCard(
                item: table,
                isDarkCanvas: draft.canvasTheme.isDark,
                isInteractive: isInteractive,
                isSelected: selectedObjectId == table.id,
                canvasZoomScale: canvasZoomScale,
                onSelect: { selectedObjectId = table.id },
                onUpdate: { updated in
                    applyMutation { d in
                        if let idx = d.tableItems.firstIndex(where: { $0.id == table.id }) {
                            var snapped = updated
                            snapped.x = snap(snapped.x)
                            snapped.y = snap(snapped.y)
                            d.tableItems[idx] = snapped
                        }
                    }
                },
                onDuplicate: {
                    let dupId = UUID()
                    applyMutation { d in
                        var dup = d.tableItems.first(where: { $0.id == table.id }) ?? table
                        dup.id = dupId
                        dup.x += 36
                        dup.y += 36
                        d.tableItems.append(dup)
                    }
                    selectedObjectId = dupId
                    onShowToast("已复制对比表格")
                },
                onAskAI: onAskAIWithText,
                onToast: onShowToast,
                onDelete: {
                    if selectedObjectId == table.id { selectedObjectId = nil }
                    applyMutation { d in
                        d.tableItems.removeAll { $0.id == table.id }
                    }
                },
                hitTestRegistry: hitTestRegistry
            )
        }

        // 5. Prodrafts-Style Resizable Text Boxes & Sticky Notes
        ForEach(draft.textItems) { item in
            ProdraftsTextStickyCard(
                item: item,
                fontDesign: settings.handwritingFont.fontDesign,
                isDarkCanvas: draft.canvasTheme.isDark,
                isCanvasSelectMode: isInteractive,
                isSelected: selectedObjectId == item.id,
                canvasZoomScale: canvasZoomScale,
                onSelect: { selectedObjectId = item.id },
                onUpdate: { updated in
                    applyMutation { d in
                        if let idx = d.textItems.firstIndex(where: { $0.id == item.id }) {
                            var snapped = updated
                            let didMove = abs(updated.x - item.x) > 0.5 || abs(updated.y - item.y) > 0.5
                            if didMove {
                                let (sx, sy) = smartSnapPosition(
                                    x: snapped.x,
                                    y: snapped.y,
                                    width: snapped.width,
                                    height: snapped.height ?? (snapped.isSticky ? 120 : 64),
                                    excludingId: item.id
                                )
                                snapped.x = sx
                                snapped.y = sy
                            }
                            d.textItems[idx] = snapped
                        }
                    }
                },
                onDuplicate: {
                    let dupId = UUID()
                    applyMutation { d in
                        var dup = d.textItems.first(where: { $0.id == item.id }) ?? item
                        dup.id = dupId
                        dup.x += 34
                        dup.y += 34
                        d.textItems.append(dup)
                    }
                    selectedObjectId = dupId
                },
                onDelete: {
                    if selectedObjectId == item.id { selectedObjectId = nil }
                    applyMutation { d in
                        d.textItems.removeAll { $0.id == item.id }
                    }
                },
                onAskAI: onAskAIWithText,
                onToast: onShowToast,
                hitTestRegistry: hitTestRegistry
            )
        }

        // 6. Prodrafts-Style Minimalist Vector Bezier Mind Maps
        ForEach(draft.mindMaps) { map in
            ProdraftsMindMapCard(
                map: map,
                settings: settings,
                isDarkCanvas: draft.canvasTheme.isDark,
                isCanvasSelectMode: isInteractive,
                isMapSelected: selectedObjectId == map.id,
                canvasZoomScale: canvasZoomScale,
                hitTestRegistry: hitTestRegistry,
                onSelectMap: { selectedObjectId = map.id },
                onUpdateMap: { updatedMap in
                    applyMutation { d in
                        if let idx = d.mindMaps.firstIndex(where: { $0.id == map.id }) {
                            d.mindMaps[idx] = updatedMap
                        }
                    }
                },
                onDuplicateMap: {
                    let dupId = UUID()
                    applyMutation { d in
                        var dup = d.mindMaps.first(where: { $0.id == map.id }) ?? map
                        dup.id = dupId
                        dup.x += 44
                        dup.y += 44
                        d.mindMaps.append(dup)
                    }
                    selectedObjectId = dupId
                },
                onDeleteMap: {
                    if selectedObjectId == map.id { selectedObjectId = nil }
                    applyMutation { d in
                        d.mindMaps.removeAll { $0.id == map.id }
                    }
                },
                onAskAI: onAskAIWithText,
                onToast: onShowToast
            )
        }
    }

    @ViewBuilder
    private var pinsStickersWebFormulasGroup: some View {
        // 7. Visual Canvas Pins (PPT View Bookmarks)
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

        // 8. Stickers & Stamps (unified selection, 4-corner scale + top Liquid Glass bar!)
        ForEach(draft.stickerItems) { sticker in
            CanvasStickerCard(
                item: sticker,
                isInteractive: isInteractive,
                isSelected: selectedObjectId == sticker.id,
                canvasZoomScale: canvasZoomScale,
                onSelect: { selectedObjectId = sticker.id },
                onUpdate: { updated in
                    applyMutation { d in
                        if let idx = d.stickerItems.firstIndex(where: { $0.id == sticker.id }) {
                            var snapped = updated
                            snapped.x = snap(snapped.x)
                            snapped.y = snap(snapped.y)
                            d.stickerItems[idx] = snapped
                        }
                    }
                },
                onDuplicate: {
                    let dupId = UUID()
                    applyMutation { d in
                        var dup = d.stickerItems.first(where: { $0.id == sticker.id }) ?? sticker
                        dup.id = dupId
                        dup.x += 28
                        dup.y += 28
                        d.stickerItems.append(dup)
                    }
                    selectedObjectId = dupId
                },
                onDelete: {
                    if selectedObjectId == sticker.id { selectedObjectId = nil }
                    applyMutation { d in
                        d.stickerItems.removeAll { $0.id == sticker.id }
                    }
                },
                hitTestRegistry: hitTestRegistry
            )
        }

        // 9. Embedded Live Web Cards (4-corner resize + top Liquid Glass bar — viewport culled)
        ForEach(draft.webCardItems) { webCard in
            let bounds = CGRect(x: CGFloat(webCard.x), y: CGFloat(webCard.y), width: CGFloat(webCard.width), height: CGFloat(webCard.height))
            if shouldRenderObject(id: webCard.id, rect: bounds) {
                CanvasWebCardView(
                    item: webCard,
                    isInteractive: isInteractive,
                    isSelected: selectedObjectId == webCard.id,
                    canvasZoomScale: canvasZoomScale,
                    onSelect: { selectedObjectId = webCard.id },
                    onUpdate: { updated in
                        applyMutation { d in
                            if let idx = d.webCardItems.firstIndex(where: { $0.id == webCard.id }) {
                                var snapped = updated
                                snapped.x = snap(snapped.x)
                                snapped.y = snap(snapped.y)
                                d.webCardItems[idx] = snapped
                            }
                        }
                    },
                    onDuplicate: {
                        let dupId = UUID()
                        applyMutation { d in
                            var dup = d.webCardItems.first(where: { $0.id == webCard.id }) ?? webCard
                            dup.id = dupId
                            dup.x += 36
                            dup.y += 36
                            d.webCardItems.append(dup)
                        }
                        selectedObjectId = dupId
                    },
                    onDelete: {
                        if selectedObjectId == webCard.id { selectedObjectId = nil }
                        applyMutation { d in
                            d.webCardItems.removeAll { $0.id == webCard.id }
                        }
                    },
                    hitTestRegistry: hitTestRegistry
                )
            }
        }

        // 10. Math Formula Cards (resizes BOTH card & formula together + full top Liquid Glass bar!)
        ForEach(draft.formulaItems) { formula in
            CanvasFormulaCard(
                item: formula,
                isDarkCanvas: draft.canvasTheme.isDark,
                isInteractive: isInteractive,
                isSelected: selectedObjectId == formula.id,
                canvasZoomScale: canvasZoomScale,
                onSelect: { selectedObjectId = formula.id },
                onUpdate: { updated in
                    applyMutation { d in
                        if let idx = d.formulaItems.firstIndex(where: { $0.id == formula.id }) {
                            var snapped = updated
                            snapped.x = snap(snapped.x)
                            snapped.y = snap(snapped.y)
                            d.formulaItems[idx] = snapped
                        }
                    }
                },
                onDuplicate: {
                    let dupId = UUID()
                    applyMutation { d in
                        var dup = d.formulaItems.first(where: { $0.id == formula.id }) ?? formula
                        dup.id = dupId
                        dup.x += 34
                        dup.y += 34
                        d.formulaItems.append(dup)
                    }
                    selectedObjectId = dupId
                    onShowToast("已复制公式卡片")
                },
                onAskAI: onAskAIWithText,
                onToast: onShowToast,
                onDelete: {
                    if selectedObjectId == formula.id { selectedObjectId = nil }
                    applyMutation { d in
                        d.formulaItems.removeAll { $0.id == formula.id }
                    }
                },
                hitTestRegistry: hitTestRegistry
            )
        }
    }
}

// MARK: - Sticker Card (Unified Prodrafts Selection + 4-Corner Scale + Top Liquid Glass Bar)

private struct CanvasStickerCard: View {
    let item: CanvasStickerItem
    let isInteractive: Bool
    let isSelected: Bool
    let canvasZoomScale: CGFloat
    let onSelect: () -> Void
    let onUpdate: (CanvasStickerItem) -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void
    var hitTestRegistry: CanvasHitTestRegistry? = nil

    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var liveScaleDelta: Double = 0
    @State private var isScaling = false

    private let handlePad: CGFloat = 28
    private var effectiveScale: CGFloat {
        CGFloat(max(0.5, min(3.8, item.scale + liveScaleDelta)))
    }
    private var handleScale: CGFloat {
        max(0.28, min(1.85, 1.0 / max(0.35, canvasZoomScale)))
    }

    var body: some View {
        let registry = hitTestRegistry
        ZStack {
            stickerVisual
                .rotationEffect(.degrees(item.rotationDegrees))
                .padding(10)
                .contentShape(Rectangle())
                .overlay {
                    if isInteractive && !isScaling {
                        CanvasWorldDragOverlay(
                            worldViewProvider: { registry?.canvasWorldView },
                            slopThreshold: 6.5,
                            onBegan: { _ in
                                if !isSelected { onSelect() }
                                isDragging = true
                                dragOffset = .zero
                            },
                            onChanged: { startWorld, currentWorld in
                                guard isInteractive else { return }
                                isDragging = true
                                dragOffset = CGSize(width: currentWorld.x - startWorld.x, height: currentWorld.y - startWorld.y)
                            },
                            onEnded: { startWorld, finalWorld in
                                isDragging = false
                                var copy = item
                                copy.x += Double(finalWorld.x - startWorld.x)
                                copy.y += Double(finalWorld.y - startWorld.y)
                                onUpdate(copy)
                                dragOffset = .zero
                            },
                            onCancelled: {
                                isDragging = false
                                dragOffset = .zero
                            }
                        )
                    }
                }
                .onTapGesture {
                    guard isInteractive else { return }
                    withAnimation(InkMotion.popover) { onSelect() }
                }
                .padding(handlePad)
                .overlay {
                    if isInteractive && isSelected {
                        stickerSelectionOverlay
                    }
                }
                .overlay(alignment: .top) {
                    if isInteractive && isSelected && !isDragging && !isScaling {
                        stickerTopBar
                    }
                }
        }
        .position(x: CGFloat(item.x) + dragOffset.width, y: CGFloat(item.y) + dragOffset.height)
        .transaction { txn in
            if isDragging || isScaling { txn.animation = nil }
        }
        .zIndex(isSelected ? 51 : 4)
    }

    @ViewBuilder
    private var stickerVisual: some View {
        if item.isBadge {
            let baseColor = Color(hex: item.colorHex)
            let isLightBadge = item.colorHex.uppercased() == "#FFCC00"
            HStack(spacing: 6 * effectiveScale) {
                if let sym = item.symbolName, !sym.isEmpty {
                    Image(systemName: sym)
                        .font(.system(size: 16 * effectiveScale, weight: .bold))
                }
                Text(item.text)
                    .font(.system(size: 15 * effectiveScale, weight: .bold))
            }
            .foregroundStyle(isLightBadge ? Color(white: 0.14) : .white)
            .padding(.horizontal, 15 * effectiveScale)
            .padding(.vertical, 8.5 * effectiveScale)
            .background(
                ZStack {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [baseColor, baseColor.opacity(0.80)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    // Crystal resin glossy dome highlight
                    Capsule()
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.white.opacity(isLightBadge ? 0.52 : 0.38), location: 0.0),
                                    .init(color: Color.white.opacity(0.08), location: 0.44),
                                    .init(color: Color.clear, location: 0.58)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                }
            )
            .overlay(
                Capsule().strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.72), Color.black.opacity(0.14)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.05
                )
            )
            .shadow(color: baseColor.opacity(0.36), radius: 9, y: 4)
        } else {
            Text(item.text)
                .font(.system(size: 40 * effectiveScale, weight: .medium, design: .serif))
                .shadow(color: .black.opacity(0.14), radius: 4, y: 2)
        }
    }

    private var stickerSelectionOverlay: some View {
        let estHalf = max(32, 48 * CGFloat(item.scale))
        let hitSide = min(44 * handleScale, max(24, estHalf * 0.72))
        let inset = handlePad - hitSide * 0.5
        return ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color(hex: "#007AFF"), lineWidth: 1.5)
                .padding(handlePad)
                .allowsHitTesting(false)

            stickerCornerHandle(signX: -1, signY: -1, color: Color(hex: "#007AFF"))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .offset(x: inset, y: inset)
            stickerCornerHandle(signX: 1, signY: -1, color: Color(hex: "#007AFF"))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .offset(x: -inset, y: inset)
            stickerCornerHandle(signX: -1, signY: 1, color: Color(hex: "#007AFF"))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .offset(x: inset, y: -inset)
            stickerCornerHandle(signX: 1, signY: 1, color: Color(hex: "#34C759"))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .offset(x: -inset, y: -inset)
        }
    }

    private func stickerCornerHandle(signX: CGFloat, signY: CGFloat, color: Color) -> some View {
        let baseScale = CGFloat(item.scale)
        let estHalf = max(32, 48 * baseScale)
        let hitSide = min(44 * handleScale, max(24, estHalf * 0.72))
        let registry = hitTestRegistry

        return ProdraftsSelectionDot(color: color, size: 11 * min(1.3, handleScale))
            .frame(width: hitSide, height: hitSide)
            .overlay(
                CanvasWorldDragOverlay(
                    worldViewProvider: { registry?.canvasWorldView },
                    onBegan: { _ in
                        isScaling = true
                        liveScaleDelta = 0
                    },
                    onChanged: { startWorld, currentWorld in
                        isScaling = true
                        let nextScale = CanvasResizeMath.monotonicUniformScale(
                            baseScale: baseScale,
                            baseHalfWidth: estHalf,
                            baseHalfHeight: estHalf,
                            rotationDegrees: item.rotationDegrees,
                            signX: signX,
                            signY: signY,
                            startWorld: startWorld,
                            currentWorld: currentWorld,
                            minScale: 0.5,
                            maxScale: 3.8
                        )
                        liveScaleDelta = Double(nextScale - baseScale)
                    },
                    onEnded: { startWorld, finalWorld in
                        let finalScale = CanvasResizeMath.monotonicUniformScale(
                            baseScale: baseScale,
                            baseHalfWidth: estHalf,
                            baseHalfHeight: estHalf,
                            rotationDegrees: item.rotationDegrees,
                            signX: signX,
                            signY: signY,
                            startWorld: startWorld,
                            currentWorld: finalWorld,
                            minScale: 0.5,
                            maxScale: 3.8
                        )
                        var copy = item
                        copy.scale = Double(finalScale)
                        onUpdate(copy)
                        liveScaleDelta = 0
                        isScaling = false
                    },
                    onCancelled: {
                        liveScaleDelta = 0
                        isScaling = false
                    }
                )
            )
    }

    private var stickerTopBar: some View {
        let barScale = max(0.32, min(1.75, 1.0 / max(0.35, canvasZoomScale)))
        return HStack(spacing: 2) {
            ProdraftsToolbarIconButton(icon: "minus.magnifyingglass") {
                var copy = item
                copy.scale = max(0.5, copy.scale * 0.85)
                onUpdate(copy)
            }
            ProdraftsToolbarIconButton(icon: "plus.magnifyingglass") {
                var copy = item
                copy.scale = min(3.8, copy.scale * 1.18)
                onUpdate(copy)
            }
            ProdraftsToolbarIconButton(icon: "rotate.right") {
                var copy = item
                copy.rotationDegrees = (copy.rotationDegrees + 15).truncatingRemainder(dividingBy: 360)
                onUpdate(copy)
            }
            Divider().frame(height: 18).padding(.horizontal, 3)
            ProdraftsToolbarIconButton(icon: "plus.square.on.square") { onDuplicate() }
            ProdraftsToolbarIconButton(icon: "trash", tint: .red) { onDelete() }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .canvasFloatingBarSurface()
        .scaleEffect(barScale, anchor: .bottom)
        .offset(y: -(26 + 14 * barScale))
        .transition(.inkMaterialize(anchor: .bottom))
    }
}

// MARK: - Math Formula Card (Resizes BOTH Card Box + Formula Font + Full Top Liquid Glass Bar!)

private struct CanvasFormulaCard: View {
    let item: CanvasFormulaItem
    let isDarkCanvas: Bool
    let isInteractive: Bool
    let isSelected: Bool
    let canvasZoomScale: CGFloat
    let onSelect: () -> Void
    let onUpdate: (CanvasFormulaItem) -> Void
    let onDuplicate: () -> Void
    let onAskAI: (String) -> Void
    let onToast: (String) -> Void
    let onDelete: () -> Void
    var hitTestRegistry: CanvasHitTestRegistry? = nil

    @State private var formulaText: String = ""
    @State private var isEditingFormula = false
    @State private var isDeleted = false
    @FocusState private var isFieldFocused: Bool
    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var liveRectDelta: CanvasResizeDelta = .zero
    @State private var liveFontRatio: CGFloat = 1.0
    @State private var isResizing = false
    @State private var showColorRow = false

    private let handlePad: CGFloat = 42
    private let accentPalette = ["#5856D6", "#007AFF", "#FF3B30", "#34C759", "#FF9500", "#1C1C1E"]
    private let quickMathSymbols = ["∑", "∫", "√", "π", "α", "β", "θ", "Δ", "∞", "±", "×", "÷", "≤", "≥", "≠", "≈", "²", "³", "→", "^", "_", "(", ")", "/", "="]
    private let quickFormulaTemplates: [(label: String, formula: String)] = [
        ("二次公式", "x = (-b ± √(b² - 4ac)) / (2a)"),
        ("定积分", "∫₀^∞ e^(-x²) dx = √π / 2"),
        ("分式", "(a + b) / (c + d)"),
        ("勾股", "a² + b² = c²"),
        ("极限", "lim(x→0) (sin x)/x = 1"),
        ("求和", "∑(k=1..n) k = n(n+1)/2"),
        ("欧拉", "e^(iπ) + 1 = 0"),
        ("矩阵/向量", "|v⃗| = √(x² + y² + z²)")
    ]

    private var baseW: CGFloat { CGFloat(item.width ?? 360) }
    private var baseH: CGFloat { CGFloat(item.height ?? 124) }
    private var effectiveW: CGFloat { max(180, min(1100, baseW + liveRectDelta.widthDelta)) }
    private var effectiveH: CGFloat { max(74, min(720, baseH + liveRectDelta.heightDelta)) }
    private var editModeW: CGFloat { max(effectiveW, 380) }
    private var editModeH: CGFloat { max(effectiveH, 232) }
    private var displayW: CGFloat { isEditingFormula ? editModeW : effectiveW }
    private var displayH: CGFloat { isEditingFormula ? editModeH : effectiveH }
    private var effectiveFontSize: CGFloat {
        max(14, min(76, CGFloat(item.fontSize) * liveFontRatio))
    }
    private var handleScale: CGFloat {
        max(0.28, min(1.85, 1.0 / max(0.35, canvasZoomScale)))
    }
    private var isTransforming: Bool { isDragging || isResizing }

    private var prettifiedPreview: String {
        AIFormulaExtractor.prettifyLaTeX(formulaText)
    }

    private func commitFormulaEdit(prettify: Bool = false) {
        guard !isDeleted else { return }
        let trimmed = formulaText.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalText = prettify ? AIFormulaExtractor.prettifyLaTeX(trimmed) : trimmed
        if prettify && finalText != formulaText {
            formulaText = finalText
        }
        if finalText != item.formula {
            var copy = item
            copy.formula = finalText
            onUpdate(copy)
        }
    }

    private func finishFormulaEditing() {
        commitFormulaEdit()
        isFieldFocused = false
        isEditingFormula = false
    }

    var body: some View {
        let centerX = CGFloat(item.x) + dragOffset.width + liveRectDelta.centerShiftX
        let centerY = CGFloat(item.y) + dragOffset.height + liveRectDelta.centerShiftY

        ZStack {
            formulaStage
            formulaFloatingTopBar
        }
        .position(x: centerX, y: centerY)
        .transaction { txn in
            if isTransforming { txn.animation = nil }
        }
        .zIndex(isSelected ? 53 : 3)
        .onAppear { formulaText = item.formula }
        .onChange(of: item.formula) { _, val in
            if !isEditingFormula && formulaText != val {
                formulaText = val
            }
        }
        .onChange(of: isFieldFocused) { _, focused in
            if !focused && isEditingFormula {
                commitFormulaEdit()
            }
        }
        .onChange(of: isSelected) { _, sel in
            if !sel {
                if isEditingFormula {
                    commitFormulaEdit()
                }
                isEditingFormula = false
                isFieldFocused = false
                showColorRow = false
            }
        }
        .onDisappear {
            if !isDeleted && (isEditingFormula || formulaText != item.formula) {
                commitFormulaEdit()
            }
        }
    }

    @ViewBuilder
    private var formulaCardSurface: some View {
        let showBlue = isInteractive && isSelected
        let editingActive = showBlue && isEditingFormula

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "function")
                    .font(.caption.bold())
                    .foregroundStyle(Color(hex: item.accentHex))
                Text(editingActive ? "正在编辑公式" : "数学公式")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if editingActive {
                    Button {
                        formulaText = AIFormulaExtractor.prettifyLaTeX(formulaText)
                    } label: {
                        Label("美化 LaTeX", systemImage: "wand.and.stars")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color(hex: item.accentHex))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color(hex: item.accentHex).opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        finishFormulaEditing()
                    } label: {
                        Text("完成")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 3)
                            .background(Color(hex: "#34C759"), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            if editingActive {
                TextField("输入公式或 LaTeX，如 \\frac{a}{b}、\\sqrt{x^2+y^2}", text: $formulaText, axis: .vertical)
                    .font(.system(size: min(effectiveFontSize, 26), weight: .medium, design: .serif))
                    .italic()
                    .foregroundStyle(isDarkCanvas ? .white : Color(hex: item.accentHex))
                    .textFieldStyle(.plain)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .lineLimit(1...4)
                    .focused($isFieldFocused)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(isDarkCanvas ? 0.10 : 0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                // Live vector mathematical typesetting preview while editing
                let trimmedEdit = formulaText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedEdit.isEmpty {
                    HStack(spacing: 8) {
                        Text("矢量预览")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            NativeMathFormulaView(
                                formula: trimmedEdit,
                                fontSize: min(20, max(14, effectiveFontSize * 0.72)),
                                textColor: isDarkCanvas ? .white.opacity(0.94) : Color(hex: item.accentHex)
                            )
                            .padding(.vertical, 2)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color(hex: item.accentHex).opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                // Quick Formula Templates Strip
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(quickFormulaTemplates, id: \.label) { tpl in
                            Button {
                                formulaText = tpl.formula
                            } label: {
                                Text(tpl.label)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(isDarkCanvas ? .white.opacity(0.92) : Color(hex: item.accentHex))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Color(hex: item.accentHex).opacity(isDarkCanvas ? 0.24 : 0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Quick Math Symbol Strip
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(quickMathSymbols, id: \.self) { sym in
                            Button {
                                formulaText += sym
                            } label: {
                                Text(sym)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(isDarkCanvas ? .white : .primary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.primary.opacity(isDarkCanvas ? 0.16 : 0.08), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else {
                if item.formula.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("双击编辑公式...")
                        .font(.system(size: effectiveFontSize, weight: .medium, design: .serif))
                        .italic()
                        .foregroundStyle((isDarkCanvas ? Color.white : Color(hex: item.accentHex)).opacity(0.55))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                } else {
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        ScrollView(.horizontal, showsIndicators: false) {
                            NativeMathFormulaView(
                                formula: item.formula,
                                fontSize: effectiveFontSize,
                                textColor: isDarkCanvas ? .white : Color(hex: item.accentHex),
                                alignment: .leading
                            )
                            .padding(.vertical, 4)
                        }
                        .allowsHitTesting(isSelected)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(width: displayW, height: displayH, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(isDarkCanvas ? Color(white: 0.14).opacity(0.94) : Color.white.opacity(0.95))
                .shadow(color: Color.black.opacity(isDarkCanvas ? 0.28 : 0.08), radius: 10, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    showBlue ? (isEditingFormula ? Color(hex: "#34C759") : Color(hex: "#007AFF")) : Color(hex: item.accentHex).opacity(0.32),
                    lineWidth: showBlue ? 1.8 : 1.2
                )
                .allowsHitTesting(false)
        )
    }

    private var formulaStage: some View {
        let stageW = displayW + handlePad * 2
        let stageH = displayH + handlePad * 2
        let showBlue = isInteractive && isSelected
        let editingActive = showBlue && isEditingFormula
        let registry = hitTestRegistry

        return ZStack {
            formulaCardSurface
                .contentShape(Rectangle())
                .overlay {
                    if isInteractive && !editingActive && !isResizing {
                        CanvasWorldDragOverlay(
                            worldViewProvider: { registry?.canvasWorldView },
                            slopThreshold: 6.5,
                            onBegan: { _ in
                                if !isSelected { onSelect() }
                                isDragging = true
                                dragOffset = .zero
                            },
                            onChanged: { startWorld, currentWorld in
                                guard isInteractive && !isEditingFormula else { return }
                                isDragging = true
                                dragOffset = CGSize(width: currentWorld.x - startWorld.x, height: currentWorld.y - startWorld.y)
                            },
                            onEnded: { startWorld, finalWorld in
                                isDragging = false
                                var copy = item
                                copy.x += Double(finalWorld.x - startWorld.x)
                                copy.y += Double(finalWorld.y - startWorld.y)
                                onUpdate(copy)
                                dragOffset = .zero
                            },
                            onCancelled: {
                                isDragging = false
                                dragOffset = .zero
                            }
                        )
                    }
                }
                .onTapGesture(count: 2) {
                    guard isInteractive && !editingActive else { return }
                    onSelect()
                    formulaText = item.formula
                    isEditingFormula = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { isFieldFocused = true }
                }
                .onTapGesture(count: 1) {
                    guard isInteractive && !editingActive else { return }
                    withAnimation(InkMotion.popover) { onSelect() }
                }

            // 4-Corner Resize Handles (Scales BOTH Card Size + Formula Font Together!)
            if showBlue && !isEditingFormula {
                formulaCornerHandle(signX: -1, signY: -1, color: Color(hex: "#007AFF"))
                    .position(x: handlePad, y: handlePad)
                formulaCornerHandle(signX: 1, signY: -1, color: Color(hex: "#007AFF"))
                    .position(x: handlePad + effectiveW, y: handlePad)
                formulaCornerHandle(signX: -1, signY: 1, color: Color(hex: "#007AFF"))
                    .position(x: handlePad, y: handlePad + effectiveH)
                formulaCornerHandle(signX: 1, signY: 1, color: Color(hex: "#34C759"))
                    .position(x: handlePad + effectiveW, y: handlePad + effectiveH)
            }
        }
        .frame(width: stageW, height: stageH)
    }

    private func formulaCornerHandle(signX: CGFloat, signY: CGFloat, color: Color) -> some View {
        let origW = baseW
        let origH = baseH
        let origCX = CGFloat(item.x)
        let origCY = CGFloat(item.y)
        let hitSide = min(48 * handleScale, max(24, min(origW, origH) * 0.42))
        let registry = hitTestRegistry

        return ProdraftsSelectionDot(color: color, size: 11 * min(1.3, handleScale))
            .frame(width: hitSide, height: hitSide)
            .overlay(
                CanvasWorldDragOverlay(
                    worldViewProvider: { registry?.canvasWorldView },
                    onBegan: { _ in
                        isEditingFormula = false
                        isFieldFocused = false
                        isResizing = true
                        liveRectDelta = .zero
                        liveFontRatio = 1.0
                    },
                    onChanged: { startWorld, currentWorld in
                        isEditingFormula = false
                        isFieldFocused = false
                        isResizing = true
                        let delta = CanvasResizeMath.monotonicCornerDelta(
                            centerX: origCX,
                            centerY: origCY,
                            origWidth: origW,
                            origHeight: origH,
                            signX: signX,
                            signY: signY,
                            startWorld: startWorld,
                            currentWorld: currentWorld,
                            minWidth: 180,
                            maxWidth: 1100,
                            minHeight: 74,
                            maxHeight: 720,
                            aspectLocked: false
                        )
                        liveRectDelta = delta
                        let newW = max(180, min(1100, origW + delta.widthDelta))
                        let newH = max(74, min(720, origH + delta.heightDelta))
                        let widthRatio = newW / max(120, origW)
                        let heightRatio = newH / max(60, origH)
                        // Geometric mean is invertible (expanding width then shrinking restores exact original font size!)
                        liveFontRatio = max(0.40, min(2.6, sqrt(max(0.05, widthRatio * heightRatio))))
                    },
                    onEnded: { startWorld, finalWorld in
                        let delta = CanvasResizeMath.monotonicCornerDelta(
                            centerX: origCX,
                            centerY: origCY,
                            origWidth: origW,
                            origHeight: origH,
                            signX: signX,
                            signY: signY,
                            startWorld: startWorld,
                            currentWorld: finalWorld,
                            minWidth: 180,
                            maxWidth: 1100,
                            minHeight: 74,
                            maxHeight: 720,
                            aspectLocked: false
                        )
                        var copy = item
                        let newW = max(180, min(1100, Double(origW + delta.widthDelta)))
                        let newH = max(74, min(720, Double(origH + delta.heightDelta)))
                        let widthRatio = CGFloat(newW) / max(120, origW)
                        let heightRatio = CGFloat(newH) / max(60, origH)
                        let finalRatio = max(0.40, min(2.6, sqrt(max(0.05, widthRatio * heightRatio))))
                        copy.width = newW
                        copy.height = newH
                        copy.x += Double(delta.centerShiftX)
                        copy.y += Double(delta.centerShiftY)
                        copy.fontSize = Double(max(14, min(76, CGFloat(item.fontSize) * finalRatio)).rounded())
                        onUpdate(copy)
                        liveRectDelta = .zero
                        liveFontRatio = 1.0
                        isResizing = false
                    },
                    onCancelled: {
                        liveRectDelta = .zero
                        liveFontRatio = 1.0
                        isResizing = false
                    }
                )
            )
    }

    @ViewBuilder
    private var formulaFloatingTopBar: some View {
        if isInteractive && isSelected && !isTransforming {
            let barScale = max(0.32, min(1.75, 1.0 / max(0.35, canvasZoomScale)))
            let unscaledHalfH: CGFloat = showColorRow ? 48 : 24
            let offsetY = -(displayH * 0.5 + unscaledHalfH + 16 * barScale)

            VStack(spacing: 8) {
                if showColorRow {
                    HStack(spacing: 10) {
                        ForEach(accentPalette, id: \.self) { hex in
                            Button {
                                var copy = item
                                if isEditingFormula && formulaText != item.formula { copy.formula = formulaText }
                                copy.accentHex = hex
                                onUpdate(copy)
                            } label: {
                                Circle()
                                    .fill(Color(hex: hex))
                                    .frame(width: 22, height: 22)
                                    .overlay(Circle().stroke(item.accentHex == hex ? Color.accentColor : Color.primary.opacity(0.22), lineWidth: item.accentHex == hex ? 2.5 : 1))
                            }
                            .buttonStyle(.tactile(0.90))
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .canvasFloatingBarSurface()
                    .transition(.inkMaterialize(anchor: .bottom))
                }

                HStack(spacing: 2) {
                    ProdraftsToolbarIconButton(icon: isEditingFormula ? "checkmark.circle.fill" : "pencil", isActive: isEditingFormula) {
                        if isEditingFormula {
                            finishFormulaEditing()
                        } else {
                            formulaText = item.formula
                            isEditingFormula = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { isFieldFocused = true }
                        }
                    }
                    .help(isEditingFormula ? "完成编辑" : "编辑公式")

                    ProdraftsToolbarIconButton(icon: "sparkle") {
                        let currentFormula = isEditingFormula ? formulaText : item.formula
                        onAskAI("请帮我详细讲解并推导这个数学公式：\(currentFormula)")
                    }
                    .help("AI 讲解公式")

                    Button {
                        withAnimation(InkMotion.popover) { showColorRow.toggle() }
                    } label: {
                        Circle()
                            .fill(Color(hex: item.accentHex))
                            .frame(width: 19, height: 19)
                            .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1.5))
                            .frame(width: 34, height: 34)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.tactile(0.90))

                    ProdraftsToolbarIconButton(icon: "textformat.size.smaller") {
                        var copy = item
                        if isEditingFormula && formulaText != item.formula { copy.formula = formulaText }
                        copy.fontSize = max(14, copy.fontSize - 3)
                        onUpdate(copy)
                    }

                    ProdraftsToolbarIconButton(icon: "textformat.size.larger") {
                        var copy = item
                        if isEditingFormula && formulaText != item.formula { copy.formula = formulaText }
                        copy.fontSize = min(76, copy.fontSize + 3)
                        onUpdate(copy)
                    }

                    Divider().frame(height: 18).padding(.horizontal, 3)

                    ProdraftsToolbarIconButton(icon: "doc.on.doc") {
                        UIPasteboard.general.string = isEditingFormula ? formulaText : item.formula
                        onToast("已复制公式")
                    }

                    ProdraftsToolbarIconButton(icon: "plus.square.on.square") {
                        if isEditingFormula { commitFormulaEdit() }
                        onDuplicate()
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
            .scaleEffect(barScale, anchor: .bottom)
            .offset(y: offsetY)
            .transition(.inkMaterialize(anchor: .bottom))
        }
    }
}

// MARK: - Geometric Shape Card (4-Corner Resize + Proper Top Liquid Glass Bar + 100% Working Delete!)

private struct CanvasShapeCard: View {
    let item: CanvasShapeItem
    let isDarkCanvas: Bool
    let isInteractive: Bool
    let isSelected: Bool
    let canvasZoomScale: CGFloat
    let onSelect: () -> Void
    let onUpdate: (CanvasShapeItem) -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void
    var hitTestRegistry: CanvasHitTestRegistry? = nil

    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var liveRectDelta: CanvasResizeDelta = .zero
    @State private var isResizing = false
    @State private var isEditingLabel = false
    @State private var isDeleted = false
    @FocusState private var isLabelFocused: Bool
    @State private var localLabel: String = ""
    @State private var showColorRow = false
    @GestureState private var isDragGestureActive = false

    private let handlePad: CGFloat = 42
    private let strokePalette = ["#007AFF", "#FF3B30", "#34C759", "#FF9500", "#AF52DE", "#1C1C1E"]

    private var effectiveW: CGFloat { max(56, min(1600, CGFloat(item.width) + liveRectDelta.widthDelta)) }
    private var effectiveH: CGFloat { max(40, min(1400, CGFloat(item.height) + liveRectDelta.heightDelta)) }
    private var handleScale: CGFloat {
        max(0.28, min(1.85, 1.0 / max(0.35, canvasZoomScale)))
    }
    private var isTransforming: Bool { isDragging || isResizing }

    private func commitLabelEdit() {
        guard !isDeleted else { return }
        if localLabel != item.label {
            var copy = item
            copy.label = localLabel
            onUpdate(copy)
        }
    }

    private func itemWithPendingLabel() -> CanvasShapeItem {
        var copy = item
        if isEditingLabel || localLabel != item.label {
            copy.label = localLabel
        }
        return copy
    }

    var body: some View {
        let centerX = CGFloat(item.x) + CGFloat(item.width) * 0.5 + dragOffset.width + liveRectDelta.centerShiftX
        let centerY = CGFloat(item.y) + CGFloat(item.height) * 0.5 + dragOffset.height + liveRectDelta.centerShiftY

        ZStack {
            shapeStage
            shapeFloatingTopBar
        }
        .position(x: centerX, y: centerY)
        .transaction { txn in
            if isTransforming { txn.animation = nil }
        }
        .zIndex(isSelected ? 49 : 2)
        .onAppear { localLabel = item.label }
        .onChange(of: item.label) { _, v in
            if !isEditingLabel && localLabel != v {
                localLabel = v
            }
        }
        .onChange(of: isLabelFocused) { _, focused in
            if !focused && isEditingLabel {
                commitLabelEdit()
            }
        }
        .onChange(of: isSelected) { _, sel in
            if !sel {
                if isEditingLabel {
                    commitLabelEdit()
                }
                isEditingLabel = false
                isLabelFocused = false
                showColorRow = false
            }
        }
        .onDisappear {
            if !isDeleted && (isEditingLabel || localLabel != item.label) {
                commitLabelEdit()
            }
        }
    }

    private var shapeBodySurface: some View {
        let showBlue = isInteractive && isSelected

        return ZStack {
            shapeVisual
                .frame(width: effectiveW, height: effectiveH)

            if item.kind != .arrowRight {
                if showBlue && isEditingLabel {
                    TextField("输入标注...", text: $localLabel)
                        .multilineTextAlignment(.center)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(isDarkCanvas ? .white : .primary)
                        .padding(.horizontal, 12)
                        .focused($isLabelFocused)
                        .onSubmit {
                            commitLabelEdit()
                            isLabelFocused = false
                            isEditingLabel = false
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
    }

    private var shapeStage: some View {
        let stageW = effectiveW + handlePad * 2
        let stageH = effectiveH + handlePad * 2
        let showBlue = isInteractive && isSelected
        let editingActive = showBlue && isEditingLabel
        let registry = hitTestRegistry

        return ZStack {
            shapeBodySurface
                .contentShape(Rectangle())
                .overlay {
                    if isInteractive && !editingActive && !isResizing {
                        CanvasWorldDragOverlay(
                            worldViewProvider: { registry?.canvasWorldView },
                            slopThreshold: 6.5,
                            onBegan: { _ in
                                if !isSelected { onSelect() }
                                isDragging = true
                                dragOffset = .zero
                            },
                            onChanged: { startWorld, currentWorld in
                                guard isInteractive && !isEditingLabel else { return }
                                isDragging = true
                                dragOffset = CGSize(width: currentWorld.x - startWorld.x, height: currentWorld.y - startWorld.y)
                            },
                            onEnded: { startWorld, finalWorld in
                                isDragging = false
                                var copy = item
                                copy.x += Double(finalWorld.x - startWorld.x)
                                copy.y += Double(finalWorld.y - startWorld.y)
                                onUpdate(copy)
                                dragOffset = .zero
                            },
                            onCancelled: {
                                isDragging = false
                                dragOffset = .zero
                            }
                        )
                    }
                }
                .onTapGesture(count: 2) {
                    guard isInteractive && !editingActive && item.kind != .arrowRight else { return }
                    onSelect()
                    localLabel = item.label
                    isEditingLabel = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { isLabelFocused = true }
                }
                .onTapGesture(count: 1) {
                    guard isInteractive && !editingActive else { return }
                    withAnimation(InkMotion.popover) { onSelect() }
                }

            if showBlue {
                Rectangle()
                    .stroke((isEditingLabel ? Color(hex: "#34C759") : Color(hex: "#007AFF")).opacity(0.9), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    .frame(width: effectiveW, height: effectiveH)
                    .allowsHitTesting(false)

                if !isEditingLabel {
                    shapeCornerHandle(signX: -1, signY: -1, color: Color(hex: "#007AFF"))
                        .position(x: handlePad, y: handlePad)
                    shapeCornerHandle(signX: 1, signY: -1, color: Color(hex: "#007AFF"))
                        .position(x: handlePad + effectiveW, y: handlePad)
                    shapeCornerHandle(signX: -1, signY: 1, color: Color(hex: "#007AFF"))
                        .position(x: handlePad, y: handlePad + effectiveH)
                    shapeCornerHandle(signX: 1, signY: 1, color: Color(hex: "#34C759"))
                        .position(x: handlePad + effectiveW, y: handlePad + effectiveH)
                }
            }
        }
        .frame(width: stageW, height: stageH)
        .rotationEffect(.degrees(item.rotationDegrees))
    }

    @ViewBuilder
    private var shapeFloatingTopBar: some View {
        if isInteractive && isSelected && !isTransforming {
            let barScale = max(0.32, min(1.75, 1.0 / max(0.35, canvasZoomScale)))
            let unscaledHalfH: CGFloat = showColorRow ? 48 : 24
            let offsetY = -(effectiveH * 0.5 + unscaledHalfH + 16 * barScale)

            VStack(spacing: 8) {
                if showColorRow {
                    HStack(spacing: 10) {
                        ForEach(strokePalette, id: \.self) { hex in
                            Button {
                                var copy = itemWithPendingLabel()
                                copy.strokeColorHex = hex
                                onUpdate(copy)
                            } label: {
                                Circle()
                                    .fill(Color(hex: hex))
                                    .frame(width: 22, height: 22)
                                    .overlay(Circle().stroke(item.strokeColorHex == hex ? Color.accentColor : Color.primary.opacity(0.22), lineWidth: item.strokeColorHex == hex ? 2.5 : 1))
                            }
                            .buttonStyle(.tactile(0.90))
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .canvasFloatingBarSurface()
                    .transition(.inkMaterialize(anchor: .bottom))
                }

                HStack(spacing: 2) {
                    if item.kind != .arrowRight {
                        ProdraftsToolbarIconButton(icon: isEditingLabel ? "checkmark.circle.fill" : "pencil", isActive: isEditingLabel) {
                            if isEditingLabel {
                                commitLabelEdit()
                                isLabelFocused = false
                                isEditingLabel = false
                            } else {
                                localLabel = item.label
                                isEditingLabel = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { isLabelFocused = true }
                            }
                        }
                        .help("编辑标注文字")
                    }

                    Button {
                        withAnimation(InkMotion.popover) { showColorRow.toggle() }
                    } label: {
                        Circle()
                            .fill(Color(hex: item.strokeColorHex))
                            .frame(width: 19, height: 19)
                            .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1.5))
                            .frame(width: 34, height: 34)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.tactile(0.90))
                    .help("形状颜色")

                    ProdraftsToolbarIconButton(icon: item.fillOpacity > 0.05 ? "circle.inset.filled" : "circle", isActive: item.fillOpacity > 0.05) {
                        var copy = itemWithPendingLabel()
                        copy.fillOpacity = (copy.fillOpacity < 0.05) ? 0.16 : (copy.fillOpacity < 0.28 ? 0.35 : 0.0)
                        onUpdate(copy)
                    }
                    .help("切换填充透明度")

                    ProdraftsToolbarIconButton(icon: "rotate.right") {
                        var copy = itemWithPendingLabel()
                        copy.rotationDegrees = (copy.rotationDegrees + 45).truncatingRemainder(dividingBy: 360)
                        onUpdate(copy)
                    }
                    .help("顺时针旋转 45°")

                    Divider().frame(height: 18).padding(.horizontal, 3)

                    ProdraftsToolbarIconButton(icon: "plus.square.on.square") {
                        if isEditingLabel { commitLabelEdit() }
                        onDuplicate()
                    }
                    .help("复制形状")

                    ProdraftsToolbarIconButton(icon: "trash", tint: .red) {
                        isDeleted = true
                        onDelete()
                    }
                    .help("删除形状")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .canvasFloatingBarSurface()
            }
            .scaleEffect(barScale, anchor: .bottom)
            .offset(y: offsetY)
            .transition(.inkMaterialize(anchor: .bottom))
        }
    }

    private func shapeCornerHandle(signX: CGFloat, signY: CGFloat, color: Color) -> some View {
        let origW = CGFloat(item.width)
        let origH = CGFloat(item.height)
        let origCX = CGFloat(item.x) + origW * 0.5
        let origCY = CGFloat(item.y) + origH * 0.5
        let hitSide = min(48 * handleScale, max(24, min(origW, origH) * 0.44))
        let registry = hitTestRegistry

        return ProdraftsSelectionDot(color: color, size: 11 * min(1.3, handleScale))
            .frame(width: hitSide, height: hitSide)
            .overlay(
                CanvasWorldDragOverlay(
                    worldViewProvider: { registry?.canvasWorldView },
                    onBegan: { _ in
                        isEditingLabel = false
                        isLabelFocused = false
                        isResizing = true
                        liveRectDelta = .zero
                    },
                    onChanged: { startWorld, currentWorld in
                        isEditingLabel = false
                        isLabelFocused = false
                        isResizing = true
                        liveRectDelta = CanvasResizeMath.monotonicCornerDelta(
                            centerX: origCX,
                            centerY: origCY,
                            origWidth: origW,
                            origHeight: origH,
                            rotationDegrees: item.rotationDegrees,
                            signX: signX,
                            signY: signY,
                            startWorld: startWorld,
                            currentWorld: currentWorld,
                            minWidth: 56,
                            maxWidth: 1600,
                            minHeight: 40,
                            maxHeight: 1400,
                            aspectLocked: false
                        )
                    },
                    onEnded: { startWorld, finalWorld in
                        let delta = CanvasResizeMath.monotonicCornerDelta(
                            centerX: origCX,
                            centerY: origCY,
                            origWidth: origW,
                            origHeight: origH,
                            rotationDegrees: item.rotationDegrees,
                            signX: signX,
                            signY: signY,
                            startWorld: startWorld,
                            currentWorld: finalWorld,
                            minWidth: 56,
                            maxWidth: 1600,
                            minHeight: 40,
                            maxHeight: 1400,
                            aspectLocked: false
                        )
                        var copy = item
                        let newW = max(56, min(1600, item.width + Double(delta.widthDelta)))
                        let newH = max(40, min(1400, item.height + Double(delta.heightDelta)))
                        let newCX = item.x + item.width * 0.5 + Double(delta.centerShiftX)
                        let newCY = item.y + item.height * 0.5 + Double(delta.centerShiftY)
                        copy.width = newW
                        copy.height = newH
                        copy.x = newCX - newW * 0.5
                        copy.y = newCY - newH * 0.5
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
        let padX = min(8, rect.width * 0.06)
        let headLen = max(10, min(rect.width * 0.28, rect.height * 0.45))
        let wingY = max(8, min(rect.height * 0.42, headLen * 0.85))
        p.move(to: CGPoint(x: rect.minX + padX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX - padX - 2, y: rect.midY))
        p.move(to: CGPoint(x: rect.maxX - padX - headLen, y: rect.midY - wingY))
        p.addLine(to: CGPoint(x: rect.maxX - padX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX - padX - headLen, y: rect.midY + wingY))
        return p
    }
}

// MARK: - Editable & Resizable Canvas Table Card (Strict Exact Width — Zero 6000pt Stretch + Full Top Liquid Glass Bar!)

private struct CanvasTableCard: View {
    let item: CanvasTableItem
    let isDarkCanvas: Bool
    let isInteractive: Bool
    let isSelected: Bool
    let canvasZoomScale: CGFloat
    let onSelect: () -> Void
    let onUpdate: (CanvasTableItem) -> Void
    let onDuplicate: () -> Void
    let onAskAI: (String) -> Void
    let onToast: (String) -> Void
    let onDelete: () -> Void
    var hitTestRegistry: CanvasHitTestRegistry? = nil

    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var liveColWidthDelta: Double = 0
    @State private var liveRowHeightDelta: Double = 0
    @State private var isResizing = false
    @State private var isEditingCells = false
    @State private var isDeleted = false
    @State private var pendingCellEdits: [String: String] = [:]
    @State private var localTitle: String = ""

    private let handlePad: CGFloat = 38

    private func itemWithPendingCellEdits() -> CanvasTableItem {
        var copy = item
        if isEditingCells && !localTitle.isEmpty {
            copy.title = localTitle
        }
        for (key, val) in pendingCellEdits {
            let parts = key.split(separator: "_")
            if parts.count == 2,
               let r = Int(parts[0]), let c = Int(parts[1]),
               r < copy.rows.count, c < copy.rows[r].count {
                copy.rows[r][c] = val
            }
        }
        return copy
    }
    private var colCount: Int { max(1, item.rows.first?.count ?? 3) }
    private var rowCount: Int { max(1, item.rows.count) }
    private var effectiveColWidth: CGFloat {
        CGFloat(max(84, min(360, item.columnWidth + liveColWidthDelta)))
    }
    private var effectiveRowHeight: CGFloat {
        CGFloat(max(36, min(140, (item.rowHeight ?? 44.0) + liveRowHeightDelta)))
    }
    private var totalTableWidth: CGFloat {
        CGFloat(colCount) * effectiveColWidth
    }
    private var totalTableHeight: CGFloat {
        32 + CGFloat(rowCount) * effectiveRowHeight
    }
    private var handleScale: CGFloat {
        max(0.28, min(1.85, 1.0 / max(0.35, canvasZoomScale)))
    }
    private var isTransforming: Bool { isDragging || isResizing }

    var body: some View {
        let centerX = CGFloat(item.x) + totalTableWidth * 0.5 + dragOffset.width
        let centerY = CGFloat(item.y) + totalTableHeight * 0.5 + dragOffset.height

        ZStack {
            tableStage
            tableFloatingTopBar
        }
        .position(x: centerX, y: centerY)
        .transaction { txn in
            if isTransforming { txn.animation = nil }
        }
        .zIndex(isSelected ? 54 : 3)
        .onAppear {
            localTitle = item.title
        }
        .onChange(of: item.title) { _, newTitle in
            if !isEditingCells { localTitle = newTitle }
        }
        .onChange(of: isSelected) { _, sel in
            if !sel {
                if isEditingCells && (!pendingCellEdits.isEmpty || localTitle != item.title) {
                    let copy = itemWithPendingCellEdits()
                    pendingCellEdits.removeAll()
                    onUpdate(copy)
                }
                isEditingCells = false
            }
        }
    }

    private var tableBodySurface: some View {
        let showBlue = isInteractive && isSelected

        return VStack(alignment: .leading, spacing: 0) {
            // Compact header strip strictly bounded to totalTableWidth (NEVER stretches to 6000pt!)
            HStack(spacing: 6) {
                Image(systemName: "tablecells")
                    .font(.caption.bold())
                    .foregroundStyle(Color.accentColor)
                if showBlue && isEditingCells {
                    TextField("表格标题", text: $localTitle)
                        .font(.caption.weight(.semibold))
                        .textFieldStyle(.plain)
                        .onSubmit {
                            let trimmed = localTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                            var copy = itemWithPendingCellEdits()
                            copy.title = trimmed.isEmpty ? "对比表格" : trimmed
                            pendingCellEdits.removeAll()
                            onUpdate(copy)
                        }
                } else {
                    Text(item.title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text("\(rowCount)行 × \(colCount)列")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(width: totalTableWidth, height: 32)
            .background(Color.accentColor.opacity(0.10))

            // Grid rows strictly bounded to totalTableWidth!
            VStack(spacing: 0) {
                ForEach(Array(item.rows.enumerated()), id: \.offset) { rIdx, row in
                    HStack(spacing: 0) {
                        ForEach(Array(row.enumerated()), id: \.offset) { cIdx, cell in
                            TableCellField(
                                value: cell,
                                isHeader: rIdx == 0,
                                isDarkCanvas: isDarkCanvas,
                                isEditing: showBlue && isEditingCells,
                                isParentDeleted: isDeleted,
                                width: effectiveColWidth,
                                height: effectiveRowHeight,
                                onDraftChange: { liveVal in
                                    pendingCellEdits["\(rIdx)_\(cIdx)"] = liveVal
                                },
                                onCommit: { newVal in
                                    guard !isDeleted else { return }
                                    pendingCellEdits.removeValue(forKey: "\(rIdx)_\(cIdx)")
                                    var copy = itemWithPendingCellEdits()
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
            .frame(width: totalTableWidth)
        }
        .frame(width: totalTableWidth, height: totalTableHeight)
        .background(isDarkCanvas ? Color(white: 0.14) : Color.white.opacity(0.96))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    showBlue ? (isEditingCells ? Color(hex: "#34C759") : Color(hex: "#007AFF")) : Color.primary.opacity(0.16),
                    lineWidth: showBlue ? 1.8 : 1.0
                )
                .allowsHitTesting(false)
        )
        .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
    }

    private var tableStage: some View {
        let stageW = totalTableWidth + handlePad * 2
        let stageH = totalTableHeight + handlePad * 2
        let showBlue = isInteractive && isSelected
        let editingActive = showBlue && isEditingCells
        let registry = hitTestRegistry

        return ZStack {
            tableBodySurface
                .contentShape(Rectangle())
                .overlay {
                    if isInteractive && !editingActive && !isResizing {
                        CanvasWorldDragOverlay(
                            worldViewProvider: { registry?.canvasWorldView },
                            slopThreshold: 6.5,
                            onBegan: { _ in
                                if !isSelected { onSelect() }
                                isDragging = true
                                dragOffset = .zero
                            },
                            onChanged: { startWorld, currentWorld in
                                guard isInteractive && !isEditingCells else { return }
                                isDragging = true
                                dragOffset = CGSize(width: currentWorld.x - startWorld.x, height: currentWorld.y - startWorld.y)
                            },
                            onEnded: { startWorld, finalWorld in
                                isDragging = false
                                var copy = item
                                copy.x += Double(finalWorld.x - startWorld.x)
                                copy.y += Double(finalWorld.y - startWorld.y)
                                onUpdate(copy)
                                dragOffset = .zero
                            },
                            onCancelled: {
                                isDragging = false
                                dragOffset = .zero
                            }
                        )
                    }
                }
                .onTapGesture(count: 2) {
                    guard isInteractive && !editingActive else { return }
                    onSelect()
                    localTitle = item.title
                    isEditingCells = true
                }
                .onTapGesture(count: 1) {
                    guard isInteractive && !editingActive else { return }
                    withAnimation(InkMotion.popover) { onSelect() }
                }

            // Right-edge blue column-width handle + bottom-right green W+H handle (Native UIKit World Drag!)
            if showBlue && !isEditingCells {
                let registry = hitTestRegistry
                let staticW = CGFloat(Double(colCount) * item.columnWidth)
                let staticH = CGFloat(32.0 + Double(rowCount) * (item.rowHeight ?? 44.0))
                let hitSide = min(48 * handleScale, max(26, min(staticW, staticH) * 0.42))
                ProdraftsSelectionDot(color: Color(hex: "#007AFF"), size: 11 * min(1.3, handleScale))
                    .frame(width: hitSide, height: hitSide)
                    .overlay(
                        CanvasWorldDragOverlay(
                            worldViewProvider: { registry?.canvasWorldView },
                            onBegan: { _ in
                                isResizing = true
                                liveColWidthDelta = 0
                            },
                            onChanged: { startWorld, currentWorld in
                                isResizing = true
                                let dx = Double(currentWorld.x - startWorld.x)
                                let nextColW = max(84.0, min(360.0, item.columnWidth + dx / Double(colCount)))
                                liveColWidthDelta = nextColW - item.columnWidth
                            },
                            onEnded: { startWorld, finalWorld in
                                let dx = Double(finalWorld.x - startWorld.x)
                                let nextColW = max(84.0, min(360.0, item.columnWidth + dx / Double(colCount)))
                                var copy = item
                                copy.columnWidth = nextColW
                                onUpdate(copy)
                                liveColWidthDelta = 0
                                isResizing = false
                            },
                            onCancelled: {
                                liveColWidthDelta = 0
                                isResizing = false
                            }
                        )
                    )
                    .position(x: handlePad + totalTableWidth, y: handlePad + totalTableHeight * 0.5)

                ProdraftsSelectionDot(color: Color(hex: "#34C759"), size: 11 * min(1.3, handleScale))
                    .frame(width: hitSide, height: hitSide)
                    .overlay(
                        CanvasWorldDragOverlay(
                            worldViewProvider: { registry?.canvasWorldView },
                            onBegan: { _ in
                                isResizing = true
                                liveColWidthDelta = 0
                                liveRowHeightDelta = 0
                            },
                            onChanged: { startWorld, currentWorld in
                                isResizing = true
                                let baseRowH = item.rowHeight ?? 44.0
                                let dx = Double(currentWorld.x - startWorld.x)
                                let dy = Double(currentWorld.y - startWorld.y)
                                let nextColW = max(84.0, min(360.0, item.columnWidth + dx / Double(colCount)))
                                let nextRowH = max(36.0, min(140.0, baseRowH + dy / Double(rowCount)))
                                liveColWidthDelta = nextColW - item.columnWidth
                                liveRowHeightDelta = nextRowH - baseRowH
                            },
                            onEnded: { startWorld, finalWorld in
                                let baseRowH = item.rowHeight ?? 44.0
                                let dx = Double(finalWorld.x - startWorld.x)
                                let dy = Double(finalWorld.y - startWorld.y)
                                let nextColW = max(84.0, min(360.0, item.columnWidth + dx / Double(colCount)))
                                let nextRowH = max(36.0, min(140.0, baseRowH + dy / Double(rowCount)))
                                var copy = item
                                copy.columnWidth = nextColW
                                copy.rowHeight = nextRowH
                                onUpdate(copy)
                                liveColWidthDelta = 0
                                liveRowHeightDelta = 0
                                isResizing = false
                            },
                            onCancelled: {
                                liveColWidthDelta = 0
                                liveRowHeightDelta = 0
                                isResizing = false
                            }
                        )
                    )
                    .position(x: handlePad + totalTableWidth, y: handlePad + totalTableHeight)
            }
        }
        .frame(width: stageW, height: stageH)
    }

    @ViewBuilder
    private var tableFloatingTopBar: some View {
        if isInteractive && isSelected && !isTransforming {
            let barScale = max(0.32, min(1.75, 1.0 / max(0.35, canvasZoomScale)))
            let offsetY = -(totalTableHeight * 0.5 + 24 + 16 * barScale)

            HStack(spacing: 3) {
                ProdraftsToolbarIconButton(icon: isEditingCells ? "checkmark.circle.fill" : "pencil", isActive: isEditingCells) {
                    if isEditingCells {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        if !pendingCellEdits.isEmpty || localTitle != item.title {
                            let copy = itemWithPendingCellEdits()
                            pendingCellEdits.removeAll()
                            onUpdate(copy)
                        }
                    } else {
                        localTitle = item.title
                    }
                    isEditingCells.toggle()
                }
                .help(isEditingCells ? "完成单元格编辑" : "编辑表格内容")

                ProdraftsToolbarIconButton(icon: "sparkle") {
                    onAskAI("请帮我分析或补充以下表格内容：\n\(markdownRepresentation)")
                }
                .help("AI 分析表格")

                Divider().frame(height: 18).padding(.horizontal, 2)

                tableActionPill("+行", tint: .accentColor) {
                    var copy = itemWithPendingCellEdits()
                    pendingCellEdits.removeAll()
                    let cols = max(1, copy.rows.first?.count ?? 3)
                    copy.rows.append(Array(repeating: "", count: cols))
                    onUpdate(copy)
                    onToast("已添加第 \(copy.rows.count) 行")
                }

                tableActionPill("-行", tint: .secondary) {
                    var copy = itemWithPendingCellEdits()
                    guard copy.rows.count > 1 else { return }
                    pendingCellEdits.removeAll()
                    copy.rows.removeLast()
                    onUpdate(copy)
                }

                tableActionPill("+列", tint: .accentColor) {
                    var copy = itemWithPendingCellEdits()
                    pendingCellEdits.removeAll()
                    for idx in copy.rows.indices {
                        copy.rows[idx].append(idx == 0 ? "新列" : "")
                    }
                    onUpdate(copy)
                    onToast("已添加第 \(copy.rows.first?.count ?? 1) 列")
                }

                tableActionPill("-列", tint: .secondary) {
                    var copy = itemWithPendingCellEdits()
                    guard (copy.rows.first?.count ?? 0) > 1 else { return }
                    pendingCellEdits.removeAll()
                    for idx in copy.rows.indices where copy.rows[idx].count > 1 {
                        copy.rows[idx].removeLast()
                    }
                    onUpdate(copy)
                }

                Divider().frame(height: 18).padding(.horizontal, 2)

                ProdraftsToolbarIconButton(icon: "doc.on.doc") {
                    UIPasteboard.general.string = markdownRepresentation
                    onToast("已复制为 Markdown 表格")
                }

                ProdraftsToolbarIconButton(icon: "plus.square.on.square") {
                    if !pendingCellEdits.isEmpty || localTitle != item.title {
                        let copy = itemWithPendingCellEdits()
                        pendingCellEdits.removeAll()
                        onUpdate(copy)
                    }
                    onDuplicate()
                }

                ProdraftsToolbarIconButton(icon: "trash", tint: .red) {
                    isDeleted = true
                    onDelete()
                }
                .help("删除表格")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .canvasFloatingBarSurface()
            .scaleEffect(barScale, anchor: .bottom)
            .offset(y: offsetY)
            .transition(.inkMaterialize(anchor: .bottom))
        }
    }

    private func tableActionPill(_ title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(tint.opacity(0.12), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.tactile(0.92))
    }

    private var markdownRepresentation: String {
        let current = itemWithPendingCellEdits()
        guard !current.rows.isEmpty else { return "" }
        let cols = max(1, current.rows.map(\.count).max() ?? 1)
        var lines: [String] = []
        for (i, row) in current.rows.enumerated() {
            let escaped = (0..<cols).map { idx -> String in
                let raw = idx < row.count ? row[idx] : ""
                return raw
                    .replacingOccurrences(of: "|", with: "\\|")
                    .replacingOccurrences(of: "\n", with: "<br>")
            }
            lines.append("| " + escaped.joined(separator: " | ") + " |")
            if i == 0 {
                lines.append("| " + Array(repeating: "---", count: cols).joined(separator: " | ") + " |")
            }
        }
        return lines.joined(separator: "\n")
    }
}

private struct TableCellField: View {
    let value: String
    let isHeader: Bool
    let isDarkCanvas: Bool
    let isEditing: Bool
    let isParentDeleted: Bool
    let width: CGFloat
    let height: CGFloat
    var onDraftChange: ((String) -> Void)? = nil
    let onCommit: (String) -> Void

    @State private var draftText: String = ""
    @State private var lastCommittedValue: String = ""
    @FocusState private var isCellFocused: Bool

    private func commitIfNeeded() {
        guard !isParentDeleted else { return }
        if draftText != value && draftText != lastCommittedValue {
            lastCommittedValue = draftText
            onCommit(draftText)
        }
    }

    var body: some View {
        Group {
            if isEditing {
                TextField(isHeader ? "列标题" : "内容", text: $draftText, axis: .vertical)
                    .font(isHeader ? .subheadline.bold() : .subheadline)
                    .textFieldStyle(.plain)
                    .lineLimit(1...4)
                    .focused($isCellFocused)
                    .onChange(of: draftText) { _, v in
                        onDraftChange?(v)
                    }
                    .onSubmit {
                        commitIfNeeded()
                        isCellFocused = false
                    }
            } else {
                Text(value.isEmpty ? " " : value)
                    .font(isHeader ? .subheadline.bold() : .subheadline)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .foregroundStyle(isDarkCanvas ? .white : .primary)
        .padding(.horizontal, 10)
        .frame(width: width, height: height, alignment: .leading)
        .background(isHeader ? Color.accentColor.opacity(0.12) : Color.clear)
        .overlay(Rectangle().stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
        .onAppear {
            draftText = value
            lastCommittedValue = value
        }
        .onChange(of: value) { _, v in
            if !isCellFocused && draftText != v {
                draftText = v
                lastCommittedValue = v
            }
        }
        .onChange(of: isCellFocused) { _, focused in
            if !focused {
                commitIfNeeded()
            }
        }
        .onChange(of: isEditing) { _, editing in
            if !editing {
                commitIfNeeded()
            }
        }
        .onDisappear {
            if !isParentDeleted && isEditing {
                commitIfNeeded()
            }
        }
    }
}
