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

    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var liveRectDelta: CGRect = .zero
    @State private var isResizing = false
    @State private var isRasterizing = false
    @State private var quickLookURL: URL? = nil

    private let handlePad: CGFloat = 34
    private var effectiveW: CGFloat { max(260, min(1400, CGFloat(item.width) + liveRectDelta.width)) }
    private var effectiveH: CGFloat { max(300, min(1800, CGFloat(item.height) + liveRectDelta.height)) }
    private var handleScale: CGFloat { max(0.85, min(1.85, 1.0 / max(0.4, canvasZoomScale))) }
    private var isTransforming: Bool { isDragging || isResizing }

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
        let centerX = CGFloat(item.x) + CGFloat(item.width) * 0.5 + dragOffset.width + liveRectDelta.origin.x
        let centerY = CGFloat(item.y) + CGFloat(item.height) * 0.5 + dragOffset.height + liveRectDelta.origin.y

        ZStack {
            fileCardStage
            fileFloatingTopBar
        }
        .position(x: centerX, y: centerY)
        .transaction { txn in
            if isTransforming { txn.animation = nil }
        }
        .zIndex(isSelected ? 52 : 2)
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

                LocalFileWebPreview(fileURL: fileURL)
                    .allowsHitTesting(isInteractive && !isTransforming)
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
            let barScale = max(0.45, min(1.75, 1.0 / max(0.35, canvasZoomScale)))
            let offsetY = -(effectiveH * 0.5 + 24 + 16 * barScale)

            HStack(spacing: 4) {
                Button {
                    quickLookURL = fileURL
                } label: {
                    Label("系统预览", systemImage: "eye")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.tactile(0.92))

                Button {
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
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                }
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
            .liquidGlassPill(interactive: false)
            .scaleEffect(barScale, anchor: .bottom)
            .offset(y: offsetY)
            .transition(.inkMaterialize(anchor: .bottom))
        }
    }

    private func fileCornerHandle(signX: CGFloat, signY: CGFloat, color: Color) -> some View {
        ProdraftsSelectionDot(color: color, size: 11 * min(1.3, handleScale))
            .frame(width: 48 * handleScale, height: 48 * handleScale)
            .contentShape(Circle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("CanvasObjectsSpace"))
                    .onChanged { val in
                        isResizing = true
                        let newW = max(260, min(1400, CGFloat(item.width) + val.translation.width * signX))
                        let newH = max(300, min(1800, CGFloat(item.height) + val.translation.height * signY))
                        let dw = newW - CGFloat(item.width)
                        let dh = newH - CGFloat(item.height)
                        liveRectDelta = CGRect(x: dw * 0.5 * signX, y: dh * 0.5 * signY, width: dw, height: dh)
                    }
                    .onEnded { _ in
                        var copy = item
                        let newW = max(260, min(1400, item.width + Double(liveRectDelta.width)))
                        let newH = max(300, min(1800, item.height + Double(liveRectDelta.height)))
                        let newCX = item.x + item.width * 0.5 + Double(liveRectDelta.origin.x)
                        let newCY = item.y + item.height * 0.5 + Double(liveRectDelta.origin.y)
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
}

private struct LocalFileWebPreview: UIViewRepresentable {
    let fileURL: URL

    func makeUIView(context: Context) -> WKWebView {
        let wv = WKWebView(frame: .zero)
        wv.backgroundColor = .white
        wv.isOpaque = true
        wv.scrollView.bounces = true
        wv.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if uiView.url != fileURL {
            uiView.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
        }
    }
}
