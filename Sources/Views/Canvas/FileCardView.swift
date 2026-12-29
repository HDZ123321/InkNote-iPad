import PDFKit
import QuickLook
import QuickLookThumbnailing
import SwiftUI
import WebKit

/// WKWebView subclass that lets Apple Pencil touches pass directly through to the outer PencilKit canvas
/// so users can annotate freely over embedded file & web cards without accidentally scrolling the WebView.
final class PencilPassthroughWKWebView: WKWebView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let touches = event?.allTouches, touches.contains(where: { $0.type == .pencil }) {
            return nil
        }
        return super.hitTest(point, with: event)
    }
}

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
    @State private var cachedFileExists: Bool? = nil
    @State private var staticCover: UIImage? = nil
    @State private var isWebLoading: Bool = false
    @State private var webErrorText: String? = nil
    @State private var webReloadToken: Int = 0
    @GestureState private var isDragGestureActive = false

    private let handlePad: CGFloat = 42
    private var effectiveW: CGFloat { max(180, min(1600, CGFloat(item.width) + liveRectDelta.widthDelta)) }
    private var effectiveH: CGFloat { max(220, min(2000, CGFloat(item.height) + liveRectDelta.heightDelta)) }
    private var handleScale: CGFloat { max(0.28, min(1.85, 1.0 / max(0.35, canvasZoomScale))) }
    private var cornerHitSide: CGFloat { min(48 * handleScale, max(28, min(CGFloat(item.width), CGFloat(item.height)) * 0.42)) }
    private var isTransforming: Bool { isDragging || isResizing }
    private var fileExists: Bool { cachedFileExists ?? false }
    private var isPDFFile: Bool { item.fileExtension.lowercased() == "pdf" }

    private var badgeColor: Color {
        switch item.fileExtension.lowercased() {
        case "pdf": return .red
        case "doc", "docx", "rtf", "wps": return .blue
        case "ppt", "pptx", "dps": return .orange
        case "xls", "xlsx", "et": return .green
        default: return .indigo
        }
    }

    private var badgeIcon: String {
        switch item.fileExtension.lowercased() {
        case "pdf": return "doc.richtext.fill"
        case "doc", "docx", "rtf", "wps": return "doc.text.fill"
        case "ppt", "pptx", "dps": return "rectangle.on.rectangle.angled"
        case "xls", "xlsx", "et": return "tablecells.fill"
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
            let url = fileURL
            let isPDF = isPDFFile
            let thumbW = max(360, min(900, CGFloat(item.width) * 1.6))
            let thumbH = max(360, min(1100, CGFloat(item.height) * 1.6))
            let result: (Bool, UIImage?) = await Task.detached(priority: .utility) {
                let exists = FileManager.default.fileExists(atPath: path)
                guard exists else { return (false, nil) }
                if isPDF {
                    return autoreleasepool {
                        guard let doc = PDFDocument(url: url), let page = doc.page(at: 0) else {
                            return (true, nil)
                        }
                        let box = page.bounds(for: .cropBox)
                        let aspect = max(0.4, min(2.4, box.height / max(1, box.width)))
                        let img = page.thumbnail(of: CGSize(width: thumbW, height: thumbW * aspect), for: .cropBox)
                        return (true, img)
                    }
                }
                let qlImage = await Self.generateQuickLookCover(for: url, size: CGSize(width: thumbW, height: thumbH))
                return (true, qlImage)
            }.value
            if !Task.isCancelled {
                cachedFileExists = result.0
                staticCover = result.1
            }
        }
        .onDisappear {
            staticCover = nil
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
                            .foregroundStyle(.primary)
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
                .overlay {
                    if isInteractive {
                        let registry = hitTestRegistry
                        CanvasWorldDragOverlay(
                            worldViewProvider: { registry?.canvasWorldView },
                            onBegan: { _ in
                                isDragging = true
                                dragOffset = .zero
                            },
                            onChanged: { startWorld, currentWorld in
                                isDragging = true
                                dragOffset = CGSize(width: currentWorld.x - startWorld.x, height: currentWorld.y - startWorld.y)
                            },
                            onEnded: { startWorld, finalWorld in
                                isDragging = false
                                let dx = Double(finalWorld.x - startWorld.x)
                                let dy = Double(finalWorld.y - startWorld.y)
                                if abs(dx) > 1.5 || abs(dy) > 1.5 {
                                    var copy = item
                                    copy.x += dx
                                    copy.y += dy
                                    onUpdate(copy)
                                }
                                if !isSelected { onSelect() }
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

                Divider()

                if cachedFileExists == nil {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(uiColor: .secondarySystemBackground))
                } else if fileExists {
                    ZStack {
                        // Mount WKWebView ONLY when selected; unselected PDF/Office cards render lightweight static covers (zero idle WebContent RAM!)
                        if !isSelected {
                            if let cover = staticCover {
                                Image(uiImage: cover)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(Color.white)
                                    .allowsHitTesting(false)
                            } else {
                                VStack(spacing: 10) {
                                    Image(systemName: badgeIcon)
                                        .font(.system(size: 38, weight: .light))
                                        .foregroundStyle(badgeColor)
                                    Text(item.displayName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.center)
                                        .padding(.horizontal, 18)
                                    Text("轻点选中以滚动浏览 \(item.fileExtension.uppercased()) 文档")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color(uiColor: .secondarySystemBackground))
                                .allowsHitTesting(false)
                            }
                        } else {
                            LocalFileWebPreview(
                                fileURL: fileURL,
                                reloadToken: webReloadToken,
                                onLoadingChanged: { isWebLoading = $0 },
                                onErrorChanged: { webErrorText = $0 }
                            )
                            .allowsHitTesting(isInteractive && isSelected && !isTransforming)

                            if isWebLoading {
                                VStack {
                                    ProgressView()
                                        .progressViewStyle(.linear)
                                        .tint(Color.accentColor)
                                    Spacer()
                                }
                                .allowsHitTesting(false)
                            }

                            if let err = webErrorText {
                                VStack(spacing: 8) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(.orange)
                                    Text("预览加载受限")
                                        .font(.subheadline.weight(.semibold))
                                    Text(err)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.center)
                                        .padding(.horizontal, 16)
                                    Button("重新加载") {
                                        webErrorText = nil
                                        webReloadToken += 1
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color(uiColor: .systemBackground).opacity(0.95))
                            }
                        }

                        // Stable hit-tested overlay (NEVER unmounted mid-drag when selection changes -> zero first-frame snap-back!)
                        let registry = hitTestRegistry
                        CanvasWorldDragOverlay(
                            worldViewProvider: { registry?.canvasWorldView },
                            onBegan: { _ in
                                isDragging = true
                                dragOffset = .zero
                            },
                            onChanged: { startWorld, currentWorld in
                                isDragging = true
                                dragOffset = CGSize(width: currentWorld.x - startWorld.x, height: currentWorld.y - startWorld.y)
                            },
                            onEnded: { startWorld, finalWorld in
                                isDragging = false
                                let dx = Double(finalWorld.x - startWorld.x)
                                let dy = Double(finalWorld.y - startWorld.y)
                                if abs(dx) > 1.5 || abs(dy) > 1.5 {
                                    var copy = item
                                    copy.x += dx
                                    copy.y += dy
                                    onUpdate(copy)
                                }
                                onSelect()
                                dragOffset = .zero
                            },
                            onCancelled: {
                                isDragging = false
                                dragOffset = .zero
                            }
                        )
                        .allowsHitTesting(isInteractive && !isSelected)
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
            .background(Color(uiColor: .systemBackground))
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

    nonisolated private static func generateQuickLookCover(for url: URL, size: CGSize) async -> UIImage? {
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: size,
            scale: 2.0,
            representationTypes: .thumbnail
        )
        return await withCheckedContinuation { cont in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
                cont.resume(returning: rep?.uiImage)
            }
        }
    }
}

private struct LocalFileWebPreview: UIViewRepresentable {
    let fileURL: URL
    let reloadToken: Int
    var onLoadingChanged: ((Bool) -> Void)? = nil
    var onErrorChanged: ((String?) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let wv = PencilPassthroughWKWebView(frame: .zero, configuration: config)
        wv.backgroundColor = .white
        wv.isOpaque = true
        wv.scrollView.bounces = true
        // Disable internal pinch zoom so two-finger canvas zoom never fights WebView scrollView
        wv.scrollView.pinchGestureRecognizer?.isEnabled = false
        wv.navigationDelegate = context.coordinator
        context.coordinator.loadedStandardizedPath = fileURL.standardizedFileURL.path
        context.coordinator.lastReloadToken = reloadToken
        // Strictly scope read access to this single file only (prevent cross-file reads in filesDir)
        wv.loadFileURL(fileURL, allowingReadAccessTo: fileURL)
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.parent = self
        let nextPath = fileURL.standardizedFileURL.path
        if context.coordinator.loadedStandardizedPath != nextPath || context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.loadedStandardizedPath = nextPath
            context.coordinator.lastReloadToken = reloadToken
            uiView.loadFileURL(fileURL, allowingReadAccessTo: fileURL)
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.stopLoading()
        uiView.navigationDelegate = nil
        uiView.uiDelegate = nil
        uiView.configuration.userContentController.removeAllScriptMessageHandlers()
        uiView.configuration.userContentController.removeAllUserScripts()
        uiView.loadHTMLString("", baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: LocalFileWebPreview
        var loadedStandardizedPath: String = ""
        var lastReloadToken: Int = -1

        init(parent: LocalFileWebPreview) {
            self.parent = parent
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            DispatchQueue.main.async { [weak self] in
                self?.parent.onErrorChanged?(nil)
                self?.parent.onLoadingChanged?(true)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async { [weak self] in
                self?.parent.onLoadingChanged?(false)
                self?.parent.onErrorChanged?(nil)
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let nsErr = error as NSError
            if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled { return }
            DispatchQueue.main.async { [weak self] in
                self?.parent.onLoadingChanged?(false)
                self?.parent.onErrorChanged?(error.localizedDescription)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            let nsErr = error as NSError
            if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled { return }
            DispatchQueue.main.async { [weak self] in
                self?.parent.onLoadingChanged?(false)
                self?.parent.onErrorChanged?(error.localizedDescription)
            }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            // Auto-recover from iPadOS Jetsam WebContent eviction so cards never stay permanently blank
            DispatchQueue.main.async { [weak self, weak webView] in
                guard let self, let webView else { return }
                webView.loadFileURL(self.parent.fileURL, allowingReadAccessTo: self.parent.fileURL)
            }
        }
    }
}
