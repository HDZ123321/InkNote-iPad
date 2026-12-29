import SwiftUI
import UIKit

/// Reactive cross-layer selection bridge so selecting a top-layer tape instantly deselects any bottom-layer object and vice versa.
struct CrossLayerSelectionObserver: ViewModifier {
    let relay: CanvasHitTestRegistry.SelectionRelay?
    let onChanged: (UUID?) -> Void

    func body(content: Content) -> some View {
        if let relay {
            content.onReceive(relay.$activeSelectedId) { activeId in
                onChanged(activeId)
            }
        } else {
            content
        }
    }
}

/// Dedicated TOP-LAYER Occlusion Tape (背题复习遮挡胶带) rendered ABOVE PKCanvasView!
/// Guarantees 100% solid opaque coverage of BOTH Apple Pencil handwriting strokes AND text/images/PDFs underneath.
struct CanvasTapeOverlayLayerView: View {
    let draft: Draft
    let autoAlignSnap: Bool
    let isSelectMode: Bool
    let renderZoomScale: CGFloat
    let canvasZoomScale: CGFloat
    var visibleCanvasRect: CGRect? = nil
    let onUpdateDraft: (Draft) -> Void
    let onShowToast: (String) -> Void
    var hitTestRegistry: CanvasHitTestRegistry? = nil
    var onMutateDraft: (((inout Draft) -> Void) -> Void)? = nil

    @Environment(\.displayScale) private var hostDisplayScale
    @State private var selectedTapeId: UUID? = nil

    private var computedDisplayScale: CGFloat {
        let clampedZoom: CGFloat = max(1.0, renderZoomScale)
        let baseScale: CGFloat = max(2.0, hostDisplayScale)
        let scaled: CGFloat = baseScale * clampedZoom
        let maxScale: CGFloat = DiagnosticsService.isPowerSavingActiveSnapshot ? 2.5 : 3.5
        return min(maxScale, scaled)
    }

    private func shouldRenderTape(_ tape: CanvasTapeItem) -> Bool {
        if selectedTapeId == tape.id { return true }
        guard let cull = visibleCanvasRect else { return true }
        let rect = CGRect(x: CGFloat(tape.x), y: CGFloat(tape.y), width: CGFloat(tape.width), height: CGFloat(tape.height))
        return cull.intersects(rect)
    }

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
        guard autoAlignSnap else { return value }
        return (value / 12.0).rounded() * 12.0
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(draft.tapeItems) { tape in
                if shouldRenderTape(tape) {
                    let allRevealed = !draft.tapeItems.isEmpty && draft.tapeItems.allSatisfy(\.isRevealed)
                    OpaqueReviewTapeCard(
                        item: tape,
                        isSelectMode: isSelectMode,
                        isSelected: isSelectMode && selectedTapeId == tape.id,
                        canvasZoomScale: canvasZoomScale,
                        allTapesRevealed: allRevealed,
                        tapeCount: draft.tapeItems.count,
                        onSelect: { selectedTapeId = tape.id },
                        onToggleReveal: {
                            applyMutation { d in
                                if let idx = d.tapeItems.firstIndex(where: { $0.id == tape.id }) {
                                    d.tapeItems[idx].isRevealed.toggle()
                                }
                            }
                        },
                        onToggleAllTapes: { revealAll in
                            applyMutation { d in
                                for idx in d.tapeItems.indices {
                                    d.tapeItems[idx].isRevealed = revealAll
                                }
                            }
                            onShowToast(revealAll ? "已揭示全部胶带" : "已重新遮挡全部胶带")
                        },
                        onUpdate: { updated, shouldSnap in
                            applyMutation { d in
                                if let idx = d.tapeItems.firstIndex(where: { $0.id == tape.id }) {
                                    var next = updated
                                    if shouldSnap {
                                        next.x = snap(next.x)
                                        next.y = snap(next.y)
                                    }
                                    d.tapeItems[idx] = next
                                }
                            }
                        },
                        onDuplicate: {
                            var dup = tape
                            dup.id = UUID()
                            dup.x += 28
                            dup.y += 28
                            applyMutation { d in
                                d.tapeItems.append(dup)
                            }
                            selectedTapeId = dup.id
                            onShowToast("已复制遮挡胶带")
                        },
                        onDelete: {
                            if selectedTapeId == tape.id { selectedTapeId = nil }
                            applyMutation { d in
                                d.tapeItems.removeAll { $0.id == tape.id }
                            }
                        },
                        hitTestRegistry: hitTestRegistry
                    )
                }
            }
        }
        .frame(width: CGFloat(draft.canvasWidth), height: CGFloat(draft.canvasHeight), alignment: .topLeading)
        .coordinateSpace(name: "CanvasTapeSpace")
        .environment(\.displayScale, computedDisplayScale)
        .onChange(of: draft.id) { _, _ in
            selectedTapeId = nil
        }
        .onChange(of: selectedTapeId) { oldId, newId in
            if let newId {
                hitTestRegistry?.activeSelectedId = newId
            } else if let oldId, hitTestRegistry?.activeSelectedId == oldId {
                hitTestRegistry?.activeSelectedId = nil
            }
        }
        .onChange(of: isSelectMode) { _, active in
            if !active { selectedTapeId = nil }
        }
        .onChange(of: draft.tapeItems.count) { oldCount, newCount in
            if isSelectMode && newCount > oldCount, let last = draft.tapeItems.last {
                selectedTapeId = last.id
            } else if let sel = selectedTapeId, !draft.tapeItems.contains(where: { $0.id == sel }) {
                selectedTapeId = nil
            }
        }
        .modifier(CrossLayerSelectionObserver(relay: hitTestRegistry?.selectionRelay) { activeId in
            if let sel = selectedTapeId, activeId != sel {
                selectedTapeId = nil
            }
        })
    }
}

// MARK: - 100% Opaque Masking Tape Card (Covers Handwriting + Text Completely!)

private struct OpaqueReviewTapeCard: View {
    let item: CanvasTapeItem
    let isSelectMode: Bool
    let isSelected: Bool
    let canvasZoomScale: CGFloat
    let allTapesRevealed: Bool
    let tapeCount: Int
    let onSelect: () -> Void
    let onToggleReveal: () -> Void
    let onToggleAllTapes: (Bool) -> Void
    let onUpdate: (CanvasTapeItem, Bool) -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void
    var hitTestRegistry: CanvasHitTestRegistry? = nil

    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var liveRectDelta: CanvasResizeDelta = .zero
    @State private var isResizing = false
    @State private var isEditingLabel = false
    @State private var labelDraft: String = ""

    private let handlePad: CGFloat = 40
    private let tapePalette = ["#FFCC00", "#34C759", "#5AC8FA", "#FF9500", "#AF52DE", "#FF6B81"]

    private var effectiveW: CGFloat { max(64, min(1600, CGFloat(item.width) + liveRectDelta.widthDelta)) }
    private var effectiveH: CGFloat { max(28, min(600, CGFloat(item.height) + liveRectDelta.heightDelta)) }
    private var isTransforming: Bool { isDragging || isResizing }

    private var handleScale: CGFloat {
        max(0.28, min(1.85, 1.0 / max(0.35, canvasZoomScale)))
    }

    var body: some View {
        let centerX = CGFloat(item.x) + CGFloat(item.width) * 0.5 + dragOffset.width + liveRectDelta.centerShiftX
        let centerY = CGFloat(item.y) + CGFloat(item.height) * 0.5 + dragOffset.height + liveRectDelta.centerShiftY

        ZStack {
            tapeBodyStage
            floatingToolbarOverlay
        }
        .position(x: centerX, y: centerY)
        .transaction { txn in
            if isTransforming { txn.animation = nil }
        }
        .zIndex(isSelected ? 60 : 5)
    }

    private var tapeBodyStage: some View {
        let stageW = effectiveW + handlePad * 2
        let stageH = effectiveH + handlePad * 2

        return ZStack {
            // Core opaque masking tape surface
            ZStack {
                if item.isRevealed {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(hex: item.colorHex).opacity(0.13))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color(hex: item.colorHex), style: StrokeStyle(lineWidth: 1.6, dash: [6, 4]))
                        )
                } else {
                    // 100% SOLID OPAQUE WASHI TAPE BASE (Zero bleed-through of handwriting strokes or text!)
                    let baseColor = Color(hex: item.colorHex)
                    let isLightTape = ["#FFCC00", "#5AC8FA", "#34C759", "#FF9500"].contains(item.colorHex.uppercased())

                    WashiTapeShape()
                        .fill(baseColor)
                        .overlay(
                            // Refined woven washi diagonal stripes + micro-dot accent pattern (100% opaque underneath)
                            Canvas { ctx, sz in
                                var stripes = Path()
                                var x: CGFloat = -sz.height
                                while x < sz.width + sz.height {
                                    stripes.move(to: CGPoint(x: x, y: sz.height))
                                    stripes.addLine(to: CGPoint(x: x + sz.height, y: 0))
                                    x += 15
                                }
                                ctx.stroke(stripes, with: .color(Color.white.opacity(isLightTape ? 0.28 : 0.16)), lineWidth: 3.2)

                                var fine = Path()
                                var fx: CGFloat = -sz.height + 7.5
                                while fx < sz.width + sz.height {
                                    fine.move(to: CGPoint(x: fx, y: sz.height))
                                    fine.addLine(to: CGPoint(x: fx + sz.height, y: 0))
                                    fx += 15
                                }
                                ctx.stroke(fine, with: .color(Color.black.opacity(0.05)), lineWidth: 1.0)
                            }
                            .environment(\.displayScale, min(2.0, 2048.0 / max(1, max(effectiveW, effectiveH))))
                            .clipShape(WashiTapeShape())
                            .allowsHitTesting(false)
                        )
                        .overlay(
                            // Soft top studio tape highlight edge
                            WashiTapeShape()
                                .stroke(
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.55), Color.black.opacity(0.14)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: 1.0
                                )
                        )
                        .shadow(color: .black.opacity(0.16), radius: 5, y: 2.5)

                    HStack(spacing: 5) {
                        Image(systemName: "eye.slash.fill")
                            .font(.caption2.bold())
                        Text(item.label)
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isLightTape ? Color(white: 0.14) : Color.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3.5)
                    .background(
                        Capsule()
                            .fill(isLightTape ? Color.white.opacity(0.45) : Color.black.opacity(0.24))
                    )
                    .allowsHitTesting(false)
                }
            }
            .frame(width: effectiveW, height: effectiveH)
            .contentShape(Rectangle())
            .overlay {
                if isSelectMode {
                    let registry = hitTestRegistry
                    CanvasWorldDragOverlay(
                        worldViewProvider: { registry?.tapeWorldView },
                        slopThreshold: 6.5,
                        onBegan: { _ in
                            if !isSelected { onSelect() }
                            isDragging = true
                            dragOffset = .zero
                        },
                        onChanged: { startWorld, currentWorld in
                            isDragging = true
                            dragOffset = CGSize(width: currentWorld.x - startWorld.x, height: currentWorld.y - startWorld.y)
                        },
                        onEnded: { startWorld, finalWorld in
                            isDragging = false
                            var copy = item
                            copy.x += Double(finalWorld.x - startWorld.x)
                            copy.y += Double(finalWorld.y - startWorld.y)
                            onUpdate(copy, true)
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
                if isSelectMode {
                    if isSelected {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.easeInOut(duration: 0.16)) { onToggleReveal() }
                    } else {
                        withAnimation(InkMotion.popover) { onSelect() }
                    }
                } else {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.easeInOut(duration: 0.16)) { onToggleReveal() }
                }
            }

            // Selected blue border + 6 generous handles (4 corners + left/right width dots)
            if isSelectMode && isSelected {
                Rectangle()
                    .stroke(Color(hex: "#007AFF"), lineWidth: 1.6)
                    .frame(width: effectiveW, height: effectiveH)
                    .allowsHitTesting(false)

                tapeHandle(signX: -1, signY: 0, color: Color(hex: "#007AFF"))
                    .position(x: handlePad, y: handlePad + effectiveH * 0.5)
                tapeHandle(signX: 1, signY: 0, color: Color(hex: "#007AFF"))
                    .position(x: handlePad + effectiveW, y: handlePad + effectiveH * 0.5)

                tapeHandle(signX: -1, signY: -1, color: Color(hex: "#007AFF"))
                    .position(x: handlePad, y: handlePad)
                tapeHandle(signX: 1, signY: -1, color: Color(hex: "#007AFF"))
                    .position(x: handlePad + effectiveW, y: handlePad)
                tapeHandle(signX: -1, signY: 1, color: Color(hex: "#007AFF"))
                    .position(x: handlePad, y: handlePad + effectiveH)
                tapeHandle(signX: 1, signY: 1, color: Color(hex: "#34C759"))
                    .position(x: handlePad + effectiveW, y: handlePad + effectiveH)
            }
        }
        .frame(width: stageW, height: stageH)
    }

    @ViewBuilder
    private var floatingToolbarOverlay: some View {
        if isSelectMode && isSelected && !isTransforming {
            let barScale = max(0.45, min(1.75, 1.0 / max(0.35, canvasZoomScale)))
            let offsetY = -(effectiveH * 0.5 + 24 + 16 * barScale)

            HStack(spacing: 4) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.easeInOut(duration: 0.16)) { onToggleReveal() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: item.isRevealed ? "eye.slash.fill" : "eye.fill")
                            .font(.caption.bold())
                        Text(item.isRevealed ? "重新遮挡" : "揭示答案")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.tactile(0.92))

                Divider().frame(height: 18).padding(.horizontal, 2)

                ForEach(tapePalette, id: \.self) { hex in
                    Button {
                        var copy = item
                        copy.colorHex = hex
                        onUpdate(copy, false)
                    } label: {
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 20, height: 20)
                            .overlay(
                                Circle().stroke(item.colorHex == hex ? Color.accentColor : Color.black.opacity(0.18), lineWidth: item.colorHex == hex ? 2.5 : 1)
                            )
                            .frame(width: 26, height: 32)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.tactile(0.90))
                }

                Divider().frame(height: 18).padding(.horizontal, 2)

                if tapeCount > 1 {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.easeInOut(duration: 0.16)) {
                            onToggleAllTapes(!allTapesRevealed)
                        }
                    } label: {
                        Text(allTapesRevealed ? "全部遮挡" : "全部揭示")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.tactile(0.92))
                    .help(allTapesRevealed ? "重新遮挡画布上所有胶带" : "一次性揭示画布上所有胶带")
                }

                if isEditingLabel {
                    HStack(spacing: 4) {
                        TextField("标签", text: $labelDraft)
                            .font(.caption)
                            .textFieldStyle(.plain)
                            .frame(width: 84)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                            .onSubmit {
                                commitLabelEdit()
                            }
                        Button {
                            commitLabelEdit()
                        } label: {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.callout)
                                .foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    ProdraftsToolbarIconButton(icon: "tag") {
                        labelDraft = item.label
                        isEditingLabel = true
                    }
                    .help("编辑胶带标签")
                }

                ProdraftsToolbarIconButton(icon: "plus.square.on.square") {
                    onDuplicate()
                }
                .help("复制胶带")

                ProdraftsToolbarIconButton(icon: "trash", tint: .red) {
                    onDelete()
                }
                .help("删除胶带")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .canvasFloatingBarSurface()
            .scaleEffect(barScale, anchor: .bottom)
            .offset(y: offsetY)
            .transition(.inkMaterialize(anchor: .bottom))
            .onChange(of: isSelected) { _, sel in
                if !sel && isEditingLabel {
                    commitLabelEdit()
                }
            }
        }
    }

    private func commitLabelEdit() {
        let trimmed = labelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        var copy = item
        copy.label = trimmed.isEmpty ? "重点遮挡" : String(trimmed.prefix(16))
        onUpdate(copy, false)
        isEditingLabel = false
    }

    private func tapeHandle(signX: CGFloat, signY: CGFloat, color: Color) -> some View {
        let origW = CGFloat(item.width)
        let origH = CGFloat(item.height)
        let origCX = CGFloat(item.x) + origW * 0.5
        let origCY = CGFloat(item.y) + origH * 0.5
        let hitSide = min(46 * handleScale, max(24, min(origW, origH) * 0.44))
        let registry = hitTestRegistry

        return ProdraftsSelectionDot(color: color, size: 11 * min(1.3, handleScale))
            .frame(width: hitSide, height: hitSide)
            .overlay(
                CanvasWorldDragOverlay(
                    worldViewProvider: { registry?.tapeWorldView },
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
                            signX: signX,
                            signY: signY,
                            startWorld: startWorld,
                            currentWorld: currentWorld,
                            minWidth: 64,
                            maxWidth: 1600,
                            minHeight: 28,
                            maxHeight: 600,
                            aspectLocked: false
                        )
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
                            minWidth: 64,
                            maxWidth: 1600,
                            minHeight: 28,
                            maxHeight: 600,
                            aspectLocked: false
                        )
                        var copy = item
                        let newW = max(64, min(1600, item.width + Double(delta.widthDelta)))
                        let newH = max(28, min(600, item.height + Double(delta.heightDelta)))
                        let newCX = item.x + item.width * 0.5 + Double(delta.centerShiftX)
                        let newCY = item.y + item.height * 0.5 + Double(delta.centerShiftY)
                        copy.width = newW
                        copy.height = newH
                        copy.x = newCX - newW * 0.5
                        copy.y = newCY - newH * 0.5
                        onUpdate(copy, false)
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
}

/// Hand-torn stationery washi tape silhouette whose teeth extend OUTWARD beyond `rect`
/// so the full `effectiveW × effectiveH` bounding box stays 100% opaque with zero ink bleed at edges.
private struct WashiTapeShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let toothDepth: CGFloat = min(4.5, max(2.0, rect.width * 0.05))
        let toothCount = max(3, min(14, Int((rect.height / 7.5).rounded())))
        let stepY = rect.height / CGFloat(toothCount)

        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))

        // Right serrated torn edge extending outward by toothDepth
        for i in 0..<toothCount {
            let yMid = rect.minY + (CGFloat(i) + 0.5) * stepY
            let yEnd = rect.minY + CGFloat(i + 1) * stepY
            p.addLine(to: CGPoint(x: rect.maxX + toothDepth, y: yMid))
            p.addLine(to: CGPoint(x: rect.maxX, y: yEnd))
        }

        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))

        // Left serrated torn edge extending outward by toothDepth
        for i in (0..<toothCount).reversed() {
            let yMid = rect.minY + (CGFloat(i) + 0.5) * stepY
            let yTop = rect.minY + CGFloat(i) * stepY
            p.addLine(to: CGPoint(x: rect.minX - toothDepth, y: yMid))
            p.addLine(to: CGPoint(x: rect.minX, y: yTop))
        }

        p.closeSubpath()
        return p
    }
}
