import QuickLook
import SwiftUI
import WebKit

/// Interactive local document card (PDF, Word .docx/.doc, PowerPoint, Excel, RTF) pasted directly onto a canvas.
/// Unified Prodrafts selection, 4-corner zoom-compensated drag resize, top Liquid Glass bar & QuickLook preview!
struct CanvasFileCard: View {
    let item: CanvasFileCardItem
    let fileURL: URL
    let isInteractive: Bool
    let isSelected: Bool
    let canvasZoomScale: CGFloat
    let onSelect: () -> Void
    let onUpdate: (CanvasFileCardItem) -> Void
    let onDuplicate: () -> Void
    let onRasterizeToImages: () -> Void
    let onDelete: () -> Void
    var hitTestRegistry: CanvasHitTestRegistry? = nil

    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var liveRectDelta: CanvasResizeDelta = .zero
    @State private var isResizing = false
    @State private var isRasterizing = false
    @State private var quickLookURL: URL? = nil
    @State private var cachedFileExists: Bool = true
    @GestureState private var isDragGestureActive = false

    private let handlePad: CGFloat = 42
    private var effectiveW: CGFloat { max(180, min(1600, CGFloat(item.width) + liveRectDelta.widthDelta)) }
    private var effectiveH: CGFloat { max(220, min(2000, CGFloat(item.height) + liveRectDelta.heightDelta)) }
    private var handleScale: CGFloat { max(0.28, min(1.85, 1.0 / max(0.35, canvasZoomScale))) }
    private var cornerHitSide: CGFloat { min(48 * handleScale, max(28, min(CGFloat(item.width), CGFloat(item.height)) * 0.42)) }
    private var isTransforming: Bool { isDragging || isResizing }
    private var fileExists: Bool { cachedFileExists }

    private var badgeColor: Color {
        switch item.fileExtension.lowercased() {
        case "pdf": return .red
        case "doc", "docx", "rtf": return .blue
        case "ppt", "pptx": return .orange
        case "xls", "xlsx": return .green
        default: return .indigo
        }
    }

    private var badgeIcon: String {
        switch item.fileExtension.lowercased() {
        case "pdf": return "doc.richtext.fill"
        case "doc", "docx", "rtf": return "doc.text.fill"
        case "ppt", "pptx": return "rectangle.on.rectangle.angled"
        case "xls", "xlsx": return "tablecells.fill"
        default: return "doc.fill"
        }
    }

    var body: some View {
        let centerX = CGFloat(item.x) + CGFloat(item.width) * 0.5 + dragOffset.width + liveRectDelta.centerShiftX
        let centerY = CGFloat(item.y) + CGFloat(item.height) * 0.5 + dragOffset.height + liveRectDelta.centerShiftY

        ZStack {
            fileCardStage
            fileFloatingTopBar
        }
        .position(x: centerX, y: centerY)
        .transaction { txn in
            if isTransforming { txn.animation = nil }
        }
        .zIndex(isSelected ? 52 : 2)
        .onChange(of: isDragGestureActive) { _, active in
            if !active && (isDragging || dragOffset != .zero) {
                isDragging = false
                dragOffset = .zero
            }
        }
        .task(id: fileURL.path) {
            let path = fileURL.path
            let exists = await Task.detached(priority: .utility) {
                FileManager.default.fileExists(atPath: path)
            }.value
            cachedFileExists = exists
        }
        .quickLookPreview($quickLookURL)
    }

    private var fileCardStage: some View {
        let stageW = effectiveW + handlePad * 2
        let stageH = effectiveH + handlePad * 2
        let showBlue = isInteractive && isSelected

        return ZStack {
            VStack(spacing: 0) {
                // Header bar (100% effortless drag handle!)
                HStack(spacing: 8) {
                    Image(systemName: badgeIcon)
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(badgeColor.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.displayName)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Text(item.fileExtension.uppercased() + " · 拖动标题移动 · 四角放大")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard isInteractive else { return }
                    withAnimation(InkMotion.popover) { onSelect() }
                }
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .named("CanvasObjectsSpace"))
                        .updating($isDragGestureActive) { _, state, _ in
                            state = true
                        }
                        .onChanged { value in
                            guard isInteractive else { return }
                            if !isSelected { onSelect() }
                            isDragging = true
                            dragOffset = value.translation
                        }
                        .onEnded { value in
                            guard isInteractive else { return }
                            isDragging = false
                            var copy = item
                            copy.x += Double(value.translation.width)
                            copy.y += Double(value.translation.height)
                            onUpdate(copy)
                            dragOffset = .zero
                        }
                )

                Divider()

                if fileExists {
                    ZStack {
                        LocalFileWebPreview(fileURL: fileURL)
                            .allowsHitTesting(isInteractive && isSelected && !isTransforming)
                        if isInteractive && !isSelected {
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    withAnimation(InkMotion.popover) { onSelect() }
                                }
                                .gesture(
                                    DragGesture(minimumDistance: 2, coordinateSpace: .named("CanvasObjectsSpace"))
                                        .updating($isDragGestureActive) { _, state, _ in state = true }
                                        .onChanged { value in
                                            onSelect()
                                            isDragging = true
                                            dragOffset = value.translation
                                        }
                                        .onEnded { value in
                                            isDragging = false
                                            var copy = item
                                            copy.x += Double(value.translation.width)
                                            copy.y += Double(value.translation.height)
                                            onUpdate(copy)
                                            dragOffset = .zero
                                        }
                                )
                        }
                    }
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "doc.questionmark")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(.secondary)
                        Text("文件已缺失或被清理")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(item.displayName)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(uiColor: .secondarySystemBackground))
                }
            }
            .frame(width: effectiveW, height: effectiveH)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(showBlue ? Color(hex: "#007AFF") : Color.black.opacity(0.10), lineWidth: showBlue ? 1.8 : 1)
                    .allowsHitTesting(false)
            )
            .shadow(color: .black.opacity(0.12), radius: 12, y: 5)

            if showBlue {
                fileCornerHandle(signX: -1, signY: -1, color: Color(hex: "#007AFF"))
                    .position(x: handlePad, y: handlePad)
                fileCornerHandle(signX: 1, signY: -1, color: Color(hex: "#007AFF"))
                    .position(x: handlePad + effectiveW, y: handlePad)
                fileCornerHandle(signX: -1, signY: 1, color: Color(hex: "#007AFF"))
                    .position(x: handlePad, y: handlePad + effectiveH)
                fileCornerHandle(signX: 1, signY: 1, color: Color(hex: "#34C759"))
                    .position(x: handlePad + effectiveW, y: handlePad + effectiveH)
            }
        }
        .frame(width: stageW, height: stageH)
    }

    @ViewBuilder
    private var fileFloatingTopBar: some View {
        if isInteractive && isSelected && !isTransforming {
            let barScale = max(0.32, min(1.75, 1.0 / max(0.35, canvasZoomScale)))
            let offsetY = -(effectiveH * 0.5 + 24 + 16 * barScale)

            HStack(spacing: 4) {
                Button {
                    guard fileExists else { return }
                    quickLookURL = fileURL
                } label: {
                    Label("系统预览", systemImage: "eye")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(fileExists ? .primary : .secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                }
                .disabled(!fileExists)
                .buttonStyle(.tactile(0.92))

                Button {
                    guard fileExists && !isRasterizing else { return }
                    isRasterizing = true
                    onRasterizeToImages()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                        isRasterizing = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        if isRasterizing {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "pencil.tip.crop.circle")
                                .font(.caption)
                        }
                        Text("转为可涂写页")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(fileExists ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.accentColor.opacity(fileExists ? 0.14 : 0.06), in: Capsule())
                }
                .disabled(!fileExists || isRasterizing)
                .buttonStyle(.tactile(0.92))

                Divider().frame(height: 18).padding(.horizontal, 2)

                ProdraftsToolbarIconButton(icon: "plus.square.on.square") {
                    onDuplicate()
                }

                ProdraftsToolbarIconButton(icon: "trash", tint: .red) {
                    onDelete()
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .canvasFloatingBarSurface()
            .scaleEffect(barScale, anchor: .bottom)
            .offset(y: offsetY)
            .transition(.inkMaterialize(anchor: .bottom))
        }
    }

    private func fileCornerHandle(signX: CGFloat, signY: CGFloat, color: Color) -> some View {
        let origW = CGFloat(item.width)
        let origH = CGFloat(item.height)
        let origCX = CGFloat(item.x) + origW * 0.5
        let origCY = CGFloat(item.y) + origH * 0.5
        let registry = hitTestRegistry

        return ProdraftsSelectionDot(color: color, size: 11 * min(1.3, handleScale))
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
                            signX: signX,
                            signY: signY,
                            startWorld: startWorld,
                            currentWorld: currentWorld,
                            minWidth: 180,
                            maxWidth: 1600,
                            minHeight: 220,
                            maxHeight: 2000,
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
                            minWidth: 180,
                            maxWidth: 1600,
                            minHeight: 220,
                            maxHeight: 2000,
                            aspectLocked: false
                        )
                        var copy = item
                        let newW = max(180, min(1600, item.width + Double(delta.widthDelta)))
                        let newH = max(220, min(2000, item.height + Double(delta.heightDelta)))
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
}

private struct LocalFileWebPreview: UIViewRepresentable {
    let fileURL: URL

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let wv = WKWebView(frame: .zero)
        wv.backgroundColor = .white
        wv.isOpaque = true
        wv.scrollView.bounces = true
        context.coordinator.loadedStandardizedPath = fileURL.standardizedFileURL.path
        wv.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        let nextPath = fileURL.standardizedFileURL.path
        if context.coordinator.loadedStandardizedPath != nextPath {
            context.coordinator.loadedStandardizedPath = nextPath
            uiView.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.stopLoading()
        uiView.navigationDelegate = nil
        uiView.uiDelegate = nil
        uiView.loadHTMLString("", baseURL: nil)
    }

    final class Coordinator {
        var loadedStandardizedPath: String = ""
    }
}
